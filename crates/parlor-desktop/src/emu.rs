// SPDX-License-Identifier: AGPL-3.0-or-later
//! The emulation side: one `Session` (core + content) stepped either by the window's emulation
//! thread (audio-paced) or synchronously by the headless smoke check.
use crate::audio::{Output, Resampler};
use crate::pad::{PadState, PORTS};
use parlor_host::{Frame, Host};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

pub struct Session {
    pub host: Host,
    pub fps: f64,
    pub audio_rate: f64,
    pub aspect: f32,
    resampler: Option<Resampler>,
    scratch: Vec<i16>,
    mixed: Vec<f32>,
    pub seq: u64,
}

/// Why a game did not start. The window shows it in the player's language; `Display` is the English text for logs and the smoke test.
#[derive(Clone, Debug)]
pub enum Failure {
    /// The emulation core could not be loaded.
    Core(String),
    /// The game file could not be read: (path, reason).
    File(String, String),
    /// The core refused the game.
    Load(String),
}

impl std::fmt::Display for Failure {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Failure::Core(d) => write!(f, "core: {d}"),
            Failure::File(p, d) => write!(f, "{p}: {d}"),
            Failure::Load(d) => write!(f, "load: {d}"),
        }
    }
}

impl From<Failure> for String {
    fn from(f: Failure) -> String {
        f.to_string()
    }
}

impl Session {
    pub fn open(
        core: &str,
        rom: &str,
        system_dir: &str,
        save_dir: &str,
    ) -> Result<Session, Failure> {
        let mut host =
            Host::open(core, system_dir, save_dir).map_err(|e| Failure::Core(format!("{e:?}")))?;
        let data = if rom.is_empty() {
            Vec::new()
        } else {
            std::fs::read(rom).map_err(|e| Failure::File(rom.to_string(), e.to_string()))?
        };
        let r = if host.need_fullpath {
            host.load(rom, &[])
        } else {
            host.load(rom, &data)
        };
        r.map_err(|e| Failure::Load(format!("{e:?}")))?;
        let av = host.av_info();
        let aspect = if av.geometry.aspect_ratio > 0.0 {
            av.geometry.aspect_ratio
        } else {
            av.geometry.base_width as f32 / av.geometry.base_height.max(1) as f32
        };
        Ok(Session {
            fps: av.timing.fps.max(1.0),
            audio_rate: av.timing.sample_rate.max(8000.0),
            aspect,
            host,
            resampler: None,
            scratch: vec![0; 4096],
            mixed: Vec::new(),
            seq: 0,
        })
    }
    pub fn set_pads(&self, pads: &[PadState; PORTS]) {
        for (i, p) in pads.iter().enumerate() {
            self.host.set_input(i, p.mask, p.lx, p.ly, p.rx, p.ry);
        }
    }
    /// Run one frame; copy the picture into `frame` when new; push audio to `out` (or just drain it).
    pub fn step(&mut self, frame: &mut Frame, out: Option<&Output>) -> bool {
        self.host.run_frame();
        loop {
            let n = self.host.read_audio(&mut self.scratch);
            if n == 0 {
                break;
            }
            if let Some(o) = out {
                let rs = self
                    .resampler
                    .get_or_insert_with(|| Resampler::new(self.audio_rate, o.rate, o.channels));
                self.mixed.clear();
                rs.process(&self.scratch[..n * 2], &mut self.mixed);
                let mut g = o.ring.lock().unwrap_or_else(|e| e.into_inner());
                g.extend(self.mixed.iter().copied());
            }
        }
        let fresh = self.host.copy_frame_into(self.seq, frame);
        if fresh {
            self.seq = frame.seq;
        }
        fresh
    }
}

/// What the window shows and the emulation thread feeds.
#[derive(Default)]
pub struct Shared {
    pub frame: Frame,
    pub fresh: bool,
    pub frames_run: u64,
    pub aspect: f32,
    pub error: Option<Failure>,
    pub audio_status: String,
}

pub enum Cmd {
    Pause(bool),
    Reset,
    Quit,
}

pub struct Handle {
    pub shared: Arc<Mutex<Shared>>,
    pub pads: Arc<Mutex<[PadState; PORTS]>>,
    pub tx: std::sync::mpsc::Sender<Cmd>,
    join: Option<std::thread::JoinHandle<()>>,
}

impl Handle {
    pub fn start(core: String, rom: String, repaint: impl Fn() + Send + 'static) -> Handle {
        let shared = Arc::new(Mutex::new(Shared::default()));
        let pads = Arc::new(Mutex::new([PadState::default(); PORTS]));
        let (tx, rx) = std::sync::mpsc::channel();
        let (s2, p2) = (shared.clone(), pads.clone());
        let join = std::thread::spawn(move || run(core, rom, s2, p2, rx, repaint));
        Handle {
            shared,
            pads,
            tx,
            join: Some(join),
        }
    }
}

impl Drop for Handle {
    fn drop(&mut self) {
        let _ = self.tx.send(Cmd::Quit);
        if let Some(j) = self.join.take() {
            let _ = j.join();
        }
    }
}

fn run(
    core: String,
    rom: String,
    shared: Arc<Mutex<Shared>>,
    pads: Arc<Mutex<[PadState; PORTS]>>,
    rx: std::sync::mpsc::Receiver<Cmd>,
    repaint: impl Fn(),
) {
    let dir = std::env::temp_dir().join("parlor-desktop");
    let _ = std::fs::create_dir_all(&dir);
    let d = dir.to_string_lossy().into_owned();
    let mut s = match Session::open(&core, &rom, &d, &d) {
        Ok(s) => s,
        Err(e) => {
            shared.lock().unwrap().error = Some(e);
            repaint();
            return;
        }
    };
    let out = Output::open();
    {
        let mut g = shared.lock().unwrap();
        g.aspect = s.aspect;
        g.audio_status = out.status.clone();
    }
    let period = Duration::from_secs_f64(1.0 / s.fps);
    // Keep about 80 ms of audio queued: the audio device is the clock when there is one.
    let target = (out.rate * out.channels as f64 * 0.08) as usize;
    let mut paused = false;
    let mut next = Instant::now();
    let mut frame = Frame::default();
    loop {
        while let Ok(c) = rx.try_recv() {
            match c {
                Cmd::Quit => return,
                Cmd::Pause(p) => paused = p,
                Cmd::Reset => s.host.reset(),
            }
        }
        if paused {
            std::thread::sleep(Duration::from_millis(8));
            next = Instant::now();
            continue;
        }
        let due = if out.live() {
            out.ring.lock().unwrap_or_else(|e| e.into_inner()).len() < target
        } else {
            Instant::now() >= next
        };
        if !due {
            std::thread::sleep(Duration::from_millis(1));
            continue;
        }
        next += period;
        if Instant::now() > next + period * 4 {
            next = Instant::now(); // fell behind: do not burst
        }
        let p = *pads.lock().unwrap();
        s.set_pads(&p);
        if s.step(&mut frame, Some(&out)) {
            let mut g = shared.lock().unwrap();
            std::mem::swap(&mut g.frame, &mut frame);
            g.fresh = true;
            g.frames_run += 1;
            drop(g);
            repaint();
        }
    }
}
