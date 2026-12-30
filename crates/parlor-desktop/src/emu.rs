// SPDX-License-Identifier: AGPL-3.0-or-later
//! The emulation side: one `Session` (core + content) stepped either by the window's emulation thread (audio-paced) or
//! synchronously by the headless smoke check. The thread owns the core; the window talks to it through `Cmd` and `Shared`.
//! Saving follows `AutosavePolicy` on Apple: battery save (`Saves/<GAME>.srm`) every 20 s and on exit, a resume state
//! (`States/<GAME>/auto.state` + `lastframe.jpg`) every 30 s and on exit, numbered slots (`slotN.state`, club_policy.rs says how many), and the same
//! guard that sets a resume state aside if restoring it crashed the app.
use crate::audio::{Output, Resampler};
use crate::pad::{PadState, PORTS};
use parlor_host::rewind::{Rewind, RewindConfig};
use parlor_host::{Frame, Host};
use parlor_import::Paths;
use std::path::{Path, PathBuf};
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
    pub rewind: Rewind,
    pub cheats: parlor_host::cheats::Engine,
    /// RetroAchievements client when this game has a set (frames feed rcheevos).
    pub ra: Option<crate::ra::Handle>,
    /// A remote-seat session taps the picture and sound and takes over seated guests' ports (seat.rs).
    pub tap: Option<Arc<crate::seat::Tap>>,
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
    pub fn open(core: &str, rom: &str, system_dir: &str, save_dir: &str, netplay: bool) -> Result<Session, Failure> {
        let mut host = Host::open(core, system_dir, save_dir).map_err(|e| Failure::Core(format!("{e:?}")))?;
        if netplay {
            host.enter_netplay_mode(); // the deterministic options go in before the game loads
        }
        let mut data = if rom.is_empty() { Vec::new() } else { std::fs::read(rom).map_err(|e| Failure::File(rom.to_string(), e.to_string()))? };
        // Interleaved Super Magic Drive dumps are de-interleaved in memory, so every core sees the plain image.
        if rom.to_lowercase().ends_with(".smd") {
            if let Some(plain) = parlor_import::hash::deinterleave_smd(&data) {
                data = plain;
            }
        }
        let r = if host.need_fullpath { host.load(rom, &[]) } else { host.load(rom, &data) };
        r.map_err(|e| Failure::Load(format!("{e:?}")))?;
        let av = host.av_info();
        let aspect = if av.geometry.aspect_ratio > 0.0 { av.geometry.aspect_ratio } else { av.geometry.base_width as f32 / av.geometry.base_height.max(1) as f32 };
        Ok(Session {
            fps: av.timing.fps.max(1.0),
            audio_rate: av.timing.sample_rate.max(8000.0),
            aspect,
            host,
            resampler: None,
            scratch: vec![0; 4096],
            mixed: Vec::new(),
            seq: 0,
            rewind: Rewind::new(),
            cheats: Default::default(),
            ra: None,
            tap: None,
        })
    }
    /// Replaces every active cheat. `list` is (code, enabled) per slot; returns how each was applied (0 none, 1 core, 2 memory).
    pub fn set_cheats(&mut self, system: &str, list: &[(String, bool)]) -> Vec<u8> {
        parlor_host::cheats::clear_all(&mut self.cheats, &self.host);
        list.iter()
            .enumerate()
            .map(|(i, (code, on))| if *on { parlor_host::cheats::set_slot(&mut self.cheats, &self.host, i as u32, true, system, code, false) } else { 0 })
            .collect()
    }
    pub fn set_pads(&self, pads: &[PadState; PORTS]) {
        for (i, p) in pads.iter().enumerate() {
            self.host.set_input(i, p.mask, p.lx, p.ly, p.rx, p.ry);
        }
    }
    /// Run one frame; copy the picture into `frame` when new; push audio to `out` (or just drain it).
    pub fn step(&mut self, frame: &mut Frame, out: Option<&Output>) -> bool {
        self.host.run_frame();
        if !self.cheats.is_empty() {
            self.cheats.apply(&self.host);
        }
        if let Some(h) = self.ra {
            h.do_frame();
        }
        if self.rewind.enabled() {
            let host = &self.host;
            self.rewind.after_frame(|buf| host.serialize_into(buf));
        }
        self.finish_frame(frame, out)
    }
    /// One remote-play frame: the netcode decides whether the core steps (it may stall, or roll back and replay first).
    /// Returns (advanced, new picture). Pads are read per local slot, in controller order.
    pub fn step_net(&mut self, net: &mut crate::netcode::Net, pads: &[PadState; PORTS], frame: &mut Frame, out: Option<&Output>) -> (bool, bool) {
        let masks: Vec<u16> = (0..net.local_count()).map(|i| pads[i.min(PORTS - 1)].mask).collect();
        match net.tick(&mut self.host, &masks) {
            parlor_netplay::Tick::Advanced { .. } => (true, self.finish_frame(frame, out)),
            _ => (false, false),
        }
    }
    /// Audio out and the picture, after a frame ran.
    fn finish_frame(&mut self, frame: &mut Frame, out: Option<&Output>) -> bool {
        loop {
            let n = self.host.read_audio(&mut self.scratch);
            if n == 0 {
                break;
            }
            if let Some(t) = &self.tap {
                t.audio(self.audio_rate, &self.scratch[..n * 2]);
            }
            if let Some(o) = out {
                let rs = self.resampler.get_or_insert_with(|| Resampler::new(self.audio_rate, o.rate, o.channels));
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
    /// Fast forward: `n - 1` frames with the sound dropped, then a normal step that is shown.
    pub fn step_fast(&mut self, n: u32, frame: &mut Frame) -> bool {
        self.host.set_audio_muted(true);
        for _ in 1..n.max(1) {
            self.host.run_frame();
            if !self.cheats.is_empty() {
                self.cheats.apply(&self.host);
            }
            if let Some(h) = self.ra {
                h.do_frame();
            }
            if self.rewind.enabled() {
                let host = &self.host;
                self.rewind.after_frame(|buf| host.serialize_into(buf));
            }
        }
        let r = self.step(frame, None);
        self.host.set_audio_muted(false);
        r
    }
    /// One tick of hold-to-rewind: step back through the captured states and refresh the picture. False at the oldest point.
    pub fn rewind_tick(&mut self, steps: usize, frame: &mut Frame) -> bool {
        let Some(state) = self.rewind.rewind_back(steps.max(1)) else { return false };
        if !self.host.unserialize(state) {
            self.rewind.clear();
            return false;
        }
        self.host.set_audio_muted(true);
        self.host.run_frame();
        self.host.set_audio_muted(false);
        let fresh = self.host.copy_frame_into(self.seq, frame);
        if fresh {
            self.seq = frame.seq;
        }
        fresh
    }
    /// Let go of rewind: play resumes from where it reached.
    pub fn rewind_end(&mut self) {
        if let Some(state) = self.rewind.rewind_commit() {
            self.host.unserialize(&state);
        }
    }
    /// Jump back about `seconds`. Returns the frames jumped (0 = nothing older).
    pub fn jump_back(&mut self, seconds: u32, frame: &mut Frame) -> u64 {
        let frames = (seconds as f64 * self.fps).round() as u64;
        let Some((state, jumped)) = self.rewind.jump_back(frames) else { return 0 };
        if !self.host.unserialize(&state) {
            self.rewind.clear();
            return 0;
        }
        self.host.set_audio_muted(true);
        self.host.run_frame();
        self.host.set_audio_muted(false);
        self.host.unserialize(&state);
        if self.host.copy_frame_into(self.seq, frame) {
            self.seq = frame.seq;
        }
        jumped
    }
}

// ------------------------------------------------------------------ rewind policy (port of RewindPolicy.swift)

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RewindLevel {
    Off,
    Short,
    Long,
}

impl RewindLevel {
    pub fn from_str(s: &str) -> Option<RewindLevel> {
        match s {
            "off" => Some(RewindLevel::Off),
            "short" => Some(RewindLevel::Short),
            "long" => Some(RewindLevel::Long),
            _ => None,
        }
    }
    pub fn as_str(self) -> &'static str {
        match self {
            RewindLevel::Off => "off",
            RewindLevel::Short => "short",
            RewindLevel::Long => "long",
        }
    }
}

/// (fine interval in frames, coarse seconds, default level, fine percent): how a system's core copes with being serialized over and over.
pub fn rewind_profile(system: &str) -> (u32, f64, RewindLevel, u32) {
    match system {
        "psx" => (6, 4.0, RewindLevel::Short, 50),
        "nds" => (0, 4.0, RewindLevel::Off, 0),
        "n64" => (0, 5.0, RewindLevel::Off, 0),
        "psp" => (0, 6.0, RewindLevel::Off, 0),
        "jaguar" => (0, 6.0, RewindLevel::Off, 0),
        _ => (1, 2.0, RewindLevel::Short, 35),
    }
}

/// The history plan for a game, or None when rewind is off for it (the player turned it off, or the state is too big to keep several of).
pub fn rewind_plan(system: &str, level: RewindLevel, fps: f64, state_bytes: usize) -> Option<RewindConfig> {
    if level == RewindLevel::Off || state_bytes == 0 || fps <= 1.0 {
        return None;
    }
    let (fine, coarse_s, _, pct) = rewind_profile(system);
    let (hold, jump) = if level == RewindLevel::Short { (30.0, 300.0) } else { (60.0, 900.0) };
    let mb = if level == RewindLevel::Short { 48 } else { 128 };
    let mut bytes = mb << 20;
    bytes = bytes.max(state_bytes * if fine > 0 { 8 } else { 4 });
    if bytes > (192 << 20) {
        return None;
    }
    let frames = |s: f64| (s * fps).round() as u64;
    Some(RewindConfig {
        fine_interval: fine,
        coarse_interval: ((coarse_s * fps).round() as u32).max(1),
        budget_bytes: bytes,
        fine_percent: pct,
        fine_max_frames: if fine > 0 { frames(hold) } else { 0 },
        coarse_max_frames: frames(jump),
    })
}

// ------------------------------------------------------------------ the thread

/// What the window shows and the emulation thread feeds.
#[derive(Default)]
pub struct Shared {
    pub frame: Frame,
    pub fresh: bool,
    pub frames_run: u64,
    pub aspect: f32,
    pub fps: f64,
    pub error: Option<Failure>,
    pub audio_status: String,
    pub core_name: String,
    /// A line for the player ("Saved to slot 2"): `notice_seq` changes with every new one.
    pub notice: String,
    pub notice_seq: u64,
    pub options_json: String,
    pub options_rev: u64,
    pub resumed: bool,
    pub can_rewind: bool,
    pub rewinding: bool,
    pub fast: bool,
    pub disc_count: u32,
    pub disc_index: u32,
    pub rumble: [(u16, u16); PORTS],
    pub controller_types: Vec<Vec<(String, u32)>>,
    /// How each cheat slot was applied by the last `Cmd::Cheats` (0 not applied, 1 by the core, 2 by memory writes).
    pub cheat_modes: Vec<u8>,
    pub cheat_rev: u64,
    /// The game was running long enough for a last frame to exist.
    pub started: bool,
}

pub enum Cmd {
    Pause(bool),
    Reset,
    Quit,
    SaveSlot(u8),
    LoadSlot(u8),
    FastForward(bool),
    Rewind(bool),
    JumpBack(u32),
    SetOption(String, String),
    ResetOption(String),
    SetDisc(u32),
    SetPortDevice(u32, u32),
    Screenshot(PathBuf),
    /// Replace the active cheats: (code, enabled) per slot.
    Cheats(Vec<(String, bool)>),
}

/// Everything the thread needs to start a game.
#[derive(Clone)]
#[allow(dead_code)] // core_id and title describe the launch for the log and later for netplay
pub struct Launch {
    pub core: String,
    pub rom: String,
    pub game_id: String,
    pub system_id: String,
    pub core_id: String,
    pub title: String,
    pub paths: Paths,
    /// "Resume where I left off" is on and the core can restore a state into a fresh process.
    pub resume: bool,
    pub core_can_resume: bool,
    pub rewind: RewindLevel,
    /// RetroAchievements console id when the player is signed in and the system has a set.
    pub ra_console: Option<u32>,
    /// A remote-play match: the netcode steps the core, and saves, rewind, fast forward, cheats and pause are off.
    pub net: Option<Arc<crate::netcode::NetShared>>,
    /// The app's remote-seat tap (inactive until a seat session has guests).
    pub seat: Option<Arc<crate::seat::Tap>>,
}

impl Launch {
    /// A bare core and file for development: nothing is read from or written to a library.
    pub fn bare(core: &str, rom: &str, paths: Paths) -> Launch {
        Launch { core: core.into(), rom: rom.into(), game_id: String::new(), system_id: String::new(), core_id: String::new(), title: String::new(), paths, resume: false, core_can_resume: false, rewind: RewindLevel::Off, ra_console: None, net: None, seat: None }
    }
}

pub struct Handle {
    pub shared: Arc<Mutex<Shared>>,
    pub pads: Arc<Mutex<[PadState; PORTS]>>,
    pub tx: std::sync::mpsc::Sender<Cmd>,
    #[allow(dead_code)]
    pub launch: Launch,
    join: Option<std::thread::JoinHandle<()>>,
}

impl Handle {
    pub fn start(launch: Launch, repaint: impl Fn() + Send + 'static) -> Handle {
        let shared = Arc::new(Mutex::new(Shared::default()));
        let pads = Arc::new(Mutex::new([PadState::default(); PORTS]));
        let (tx, rx) = std::sync::mpsc::channel();
        let (s2, p2, l2) = (shared.clone(), pads.clone(), launch.clone());
        let join = std::thread::spawn(move || run(l2, s2, p2, rx, repaint));
        Handle { shared, pads, tx, launch, join: Some(join) }
    }
    pub fn send(&self, c: Cmd) {
        let _ = self.tx.send(c);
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

fn notify(shared: &Arc<Mutex<Shared>>, text: impl Into<String>) {
    let mut g = shared.lock().unwrap();
    g.notice = text.into();
    g.notice_seq += 1;
}

fn write_file(p: &Path, bytes: &[u8]) -> std::io::Result<()> {
    if let Some(d) = p.parent() {
        let _ = std::fs::create_dir_all(d);
    }
    parlor_import::library::write_atomic(p, bytes)
}

/// A state outside this range is a failed serialize, not a save (nothing legitimate is near 1 GB).
fn plausible_state(n: usize) -> bool {
    (64..=1_000_000_000).contains(&n)
}

/// Writes the picture as the game's last-frame JPEG (the library cover mode "last frame" and the loading picture).
pub fn write_last_frame(path: &Path, f: &Frame) {
    if f.width == 0 || f.height == 0 {
        return;
    }
    let rgb: Vec<u8> = f.bgra.chunks_exact(4).flat_map(|p| [p[2], p[1], p[0]]).collect();
    let mut img = match image::RgbImage::from_raw(f.width, f.height, rgb) {
        Some(i) => i,
        None => return,
    };
    // 480 px on the long edge, like the Apple thumbnail.
    let long = f.width.max(f.height);
    if long > 480 {
        let k = 480.0 / long as f32;
        img = image::imageops::resize(&img, ((f.width as f32 * k) as u32).max(1), ((f.height as f32 * k) as u32).max(1), image::imageops::FilterType::Triangle);
    }
    let mut out = Vec::new();
    if image::codecs::jpeg::JpegEncoder::new_with_quality(&mut out, 85).encode_image(&img).is_ok() {
        let _ = write_file(path, &out);
    }
}

#[allow(unused_assignments)] // the exit save also tracks the last write, which nothing reads afterwards
fn run(l: Launch, shared: Arc<Mutex<Shared>>, pads: Arc<Mutex<[PadState; PORTS]>>, rx: std::sync::mpsc::Receiver<Cmd>, repaint: impl Fn()) {
    let sys_dir = l.paths.system().to_string_lossy().into_owned();
    let save_dir = l.paths.saves().to_string_lossy().into_owned();
    let mut s = match Session::open(&l.core, &l.rom, &sys_dir, &save_dir, l.net.is_some()) {
        Ok(s) => s,
        Err(e) => {
            shared.lock().unwrap().error = Some(e);
            repaint();
            return;
        }
    };
    s.tap = l.seat.clone();
    let has_game = !l.game_id.is_empty();
    // Battery save first, so the core starts with the player's progress.
    let srm_path = l.paths.srm(&l.game_id);
    let mut last_sram: Vec<u8> = Vec::new();
    if has_game {
        if let Ok(b) = std::fs::read(&srm_path) {
            s.host.set_sram(&b);
            last_sram = b;
        }
    }
    // Resume state, with the crash guard: a marker is down while the restore is unproven.
    let auto_path = l.paths.auto_state(&l.game_id);
    let marker = PathBuf::from(format!("{}.loading", auto_path.display()));
    let earlier = PathBuf::from(format!("{}.earlier", auto_path.display()));
    if has_game {
        if marker.exists() {
            let _ = std::fs::rename(&auto_path, &earlier); // the last restore may have crashed: keep that state aside, never throw it away
            let _ = std::fs::remove_file(&marker);
        }
    }
    let mut resumed = false;
    if has_game && l.resume && l.core_can_resume {
        if let Ok(b) = std::fs::read(&auto_path) {
            if plausible_state(b.len()) {
                let _ = std::fs::write(&marker, b"");
                resumed = s.host.unserialize(&b);
            }
        }
    }
    let out = Output::open();
    {
        let mut g = shared.lock().unwrap();
        g.aspect = s.aspect;
        g.fps = s.fps;
        g.audio_status = out.status.clone();
        g.core_name = s.host.name.clone();
        g.options_json = s.host.options_json();
        g.resumed = resumed;
        g.disc_count = s.host.disc_count();
        g.controller_types = (0..PORTS).map(|p| s.host.controller_types(p)).collect();
    }
    if resumed {
        notify(&shared, "Resumed where you left off");
    }
    if let Some(cfg) = rewind_plan(&l.system_id, l.rewind, s.fps, s.host.serialize_size()) {
        s.rewind.configure(cfg);
    }

    let mut net = match l.net.clone().map(crate::netcode::Net::new) {
        Some(Ok(n)) => Some(n),
        Some(Err(m)) => {
            shared.lock().unwrap().error = Some(Failure::Load(m));
            repaint();
            return;
        }
        None => None,
    };
    let period = Duration::from_secs_f64(1.0 / s.fps);
    // Keep about 80 ms of audio queued: the audio device is the clock when there is one.
    let target = (out.rate * out.channels as f64 * 0.08) as usize;
    let (mut paused, mut ff, mut rewinding) = (false, false, false);
    let mut next = Instant::now();
    let mut frame = Frame::default();
    let mut last_shown = Frame::default();
    let (mut last_sram_at, mut last_auto_at) = (Instant::now(), Instant::now());
    let mut frames_run = 0u64;
    let mut survived = !resumed;

    macro_rules! save_sram {
        () => {
            if has_game {
                if let Some(b) = s.host.sram() {
                    if !b.is_empty() && b != last_sram && b.iter().any(|&x| x != 0) {
                        if write_file(&srm_path, &b).is_ok() {
                            last_sram = b;
                        }
                    }
                }
            }
        };
    }
    macro_rules! save_auto {
        () => {
            if has_game && l.core_can_resume && l.resume && frames_run > 0 {
                if let Some(b) = s.host.serialize() {
                    if plausible_state(b.len()) {
                        let _ = write_file(&auto_path, &b);
                    }
                }
            }
        };
    }

    if let (Some(console), Some(h)) = (l.ra_console, crate::ra::client()) {
        if h.system_allowed(&s.host.name, console) {
            parlor_host::ffi_cheevos::attach_desktop_host(&s.host as *const _);
            let disc = ["cue", "chd", "m3u", "iso", "pbp", "cso"].iter().any(|e| l.rom.to_lowercase().ends_with(e));
            let data = if disc || l.rom.is_empty() { None } else { std::fs::read(&l.rom).ok() };
            h.load_game(console, &l.rom, data.as_deref());
            s.ra = Some(h);
        }
    }
    loop {
        while let Ok(c) = rx.try_recv() {
            match c {
                Cmd::Pause(_) if net.is_some() => {} // nobody freezes the table
                // A match keeps every peer on the same frames: nothing that moves one player's game alone.
                Cmd::SaveSlot(_) | Cmd::LoadSlot(_) | Cmd::Rewind(true) | Cmd::JumpBack(_) | Cmd::FastForward(true) | Cmd::Cheats(_) | Cmd::Reset if net.is_some() => notify(&shared, crate::i18n::tr("Not available during remote play")),
                Cmd::Quit => {
                    if let Some(h) = s.ra.take() {
                        h.unload_game();
                        parlor_host::ffi_cheevos::attach_desktop_host(std::ptr::null());
                    }
                    save_sram!();
                    save_auto!();
                    if has_game {
                        write_last_frame(&l.paths.last_frame(&l.game_id), &last_shown);
                    }
                    let _ = std::fs::remove_file(&marker);
                    return;
                }
                Cmd::Pause(p) => {
                    paused = p;
                    if p {
                        save_sram!();
                    }
                }
                Cmd::Reset => {
                    s.host.reset();
                    if let Some(h) = s.ra {
                        h.reset();
                    }
                    s.rewind.clear();
                    notify(&shared, "Reset");
                }
                Cmd::SaveSlot(n) => {
                    if !has_game {
                        continue;
                    }
                    match s.host.serialize() {
                        Some(b) if plausible_state(b.len()) => {
                            let r = write_file(&l.paths.slot(&l.game_id, n), &b);
                            notify(&shared, if r.is_ok() { format!("Saved to slot {n}") } else { "Could not save the state".to_string() });
                        }
                        _ => notify(&shared, "This core can't save states"),
                    }
                }
                Cmd::LoadSlot(_) | Cmd::Rewind(true) | Cmd::JumpBack(_) | Cmd::Cheats(_) if s.ra.map(|h| h.hardcore_active()).unwrap_or(false) => notify(&shared, crate::i18n::tr("Not allowed in hardcore mode")),
                Cmd::LoadSlot(n) => {
                    if !has_game {
                        continue;
                    }
                    match std::fs::read(l.paths.slot(&l.game_id, n)) {
                        Ok(b) => {
                            let ok = s.host.unserialize(&b);
                            s.rewind.clear();
                            notify(&shared, if ok { format!("Loaded slot {n}") } else { format!("Couldn't load slot {n}") });
                        }
                        Err(_) => notify(&shared, format!("Slot {n} is empty")),
                    }
                }
                Cmd::FastForward(on) => ff = on,
                Cmd::Rewind(on) => {
                    if rewinding && !on {
                        s.rewind_end();
                    }
                    rewinding = on && s.rewind.can_rewind();
                    if on && !rewinding {
                        notify(&shared, if s.rewind.enabled() { "Nothing to rewind yet" } else { "Rewind is off for this game" });
                    }
                }
                Cmd::JumpBack(secs) => {
                    let j = s.jump_back(secs, &mut frame);
                    notify(&shared, if j > 0 { format!("Back {} seconds", (j as f64 / s.fps).round() as u64) } else { "Nothing older to go back to".to_string() });
                    if j > 0 {
                        let mut g = shared.lock().unwrap();
                        std::mem::swap(&mut g.frame, &mut frame);
                        g.fresh = true;
                    }
                }
                Cmd::Cheats(list) => {
                    let modes = s.set_cheats(&l.system_id, &list);
                    let mut g = shared.lock().unwrap();
                    g.cheat_modes = modes;
                    g.cheat_rev += 1;
                }
                Cmd::SetOption(k, v) => {
                    s.host.set_option(&k, &v);
                    let mut g = shared.lock().unwrap();
                    g.options_json = s.host.options_json();
                    g.options_rev += 1;
                }
                Cmd::ResetOption(k) => {
                    s.host.reset_option(&k);
                    let mut g = shared.lock().unwrap();
                    g.options_json = s.host.options_json();
                    g.options_rev += 1;
                }
                Cmd::SetDisc(i) => {
                    let ok = s.host.set_disc(i);
                    notify(&shared, if ok { format!("Disc {}", i + 1) } else { "The core would not change discs".to_string() });
                }
                Cmd::SetPortDevice(p, d) => {
                    s.host.set_port_device(p, d);
                }
                Cmd::Screenshot(path) => {
                    if let Some(d) = path.parent() {
                        let _ = std::fs::create_dir_all(d);
                    }
                    crate::smoke::write_png(&path.to_string_lossy(), &last_shown);
                    notify(&shared, format!("Screenshot saved: {}", path.display()));
                }
            }
        }
        if paused {
            if let Some(h) = s.ra {
                h.idle();
            }
            std::thread::sleep(Duration::from_millis(8));
            next = Instant::now();
            continue;
        }
        let due = if out.live() && !ff && !rewinding { out.ring.lock().unwrap_or_else(|e| e.into_inner()).len() < target } else { Instant::now() >= next };
        if !due {
            std::thread::sleep(Duration::from_millis(1));
            continue;
        }
        next += period;
        if Instant::now() > next + period * 4 {
            next = Instant::now(); // fell behind: do not burst
        }
        let mut p = *pads.lock().unwrap();
        if let Some(t) = &l.seat {
            t.apply(&mut p); // seated guests drive their own ports
        }
        let fresh = if let Some(n) = net.as_mut() {
            let (advanced, fresh) = s.step_net(n, &p, &mut frame, Some(&out));
            if advanced {
                let scale = n.time_scale();
                if scale > 1.0 {
                    next += period.mul_f64(scale - 1.0); // a peer that runs ahead eases off
                }
            } else {
                std::thread::sleep(Duration::from_millis(1));
            }
            fresh
        } else if rewinding {
            s.set_pads(&p);
            let ok = s.rewind_tick(if s.rewind.config().fine_interval <= 1 { 2 } else { 1 }, &mut frame);
            if !s.rewind.can_rewind() {
                rewinding = false;
                s.rewind_end();
            }
            ok
        } else if ff {
            s.set_pads(&p);
            s.step_fast(4, &mut frame)
        } else {
            s.set_pads(&p);
            s.step(&mut frame, Some(&out))
        };
        if fresh {
            frames_run += 1;
            let mut g = shared.lock().unwrap();
            std::mem::swap(&mut g.frame, &mut frame);
            g.fresh = true;
            g.frames_run = frames_run;
            g.fast = ff;
            g.rewinding = rewinding;
            g.can_rewind = s.rewind.can_rewind();
            g.started = true;
            if let Some(t) = &l.seat {
                t.video(&g.frame);
            }
            for (i, r) in g.rumble.iter_mut().enumerate() {
                *r = s.host.rumble(i);
            }
            last_shown.width = g.frame.width;
            last_shown.height = g.frame.height;
            last_shown.bgra.clear();
            last_shown.bgra.extend_from_slice(&g.frame.bgra);
            if s.host.take_options_changed() {
                g.options_json = s.host.options_json();
                g.options_rev += 1;
            }
            g.disc_index = s.host.disc_index();
            drop(g);
            repaint();
        }
        if !survived && frames_run > 60 {
            survived = true;
            let _ = std::fs::remove_file(&marker); // the restore did not take the app down
        }
        if last_sram_at.elapsed() >= Duration::from_secs(20) {
            last_sram_at = Instant::now();
            save_sram!();
        }
        if last_auto_at.elapsed() >= Duration::from_secs(30) {
            last_auto_at = Instant::now();
            save_auto!();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rewind_plans_follow_the_apple_policy() {
        // 8/16-bit: a state per frame, 30 s of hold, 5 min of jump back
        let p = rewind_plan("nes", RewindLevel::Short, 60.0, 50_000).unwrap();
        assert_eq!((p.fine_interval, p.coarse_interval, p.fine_max_frames, p.coarse_max_frames), (1, 120, 1800, 18_000));
        assert!(p.budget_bytes >= 48 << 20);
        // heavy cores are off unless the player opts in, and still bounded
        assert_eq!(rewind_profile("n64").2, RewindLevel::Off);
        assert!(rewind_plan("psp", RewindLevel::Long, 60.0, 100 << 20).is_none(), "a 100 MB state cannot be kept several times");
        assert!(rewind_plan("nes", RewindLevel::Off, 60.0, 50_000).is_none());
        let psx = rewind_plan("psx", RewindLevel::Long, 60.0, 3 << 20).unwrap();
        assert_eq!(psx.fine_interval, 6);
    }

    #[test]
    fn state_sizes_are_sanity_checked() {
        assert!(!plausible_state(3));
        assert!(plausible_state(100_000));
        assert!(!plausible_state(2_000_000_000));
    }
}
