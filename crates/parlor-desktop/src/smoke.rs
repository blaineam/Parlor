// SPDX-License-Identifier: AGPL-3.0-or-later
//! `parlor --smoke <core> <rom>`: boots a core without a window and checks what a person would notice:
//! a picture that is not blank and moves, audio that arrives and survives the resampler/ring, and
//! input that reaches the game. Exit code 0 only when all hold. CI runs this on Linux and Windows.
use crate::audio::Resampler;
use crate::emu::Session;
use crate::pad::{self, PadState, Pads, PORTS};
use parlor_host::Frame;
use std::collections::HashSet;

fn hash(f: &Frame) -> u64 {
    let mut h = 0xcbf29ce484222325u64;
    for b in &f.bgra {
        h = (h ^ *b as u64).wrapping_mul(0x100000001b3);
    }
    h
}

fn colours(f: &Frame) -> usize {
    f.bgra
        .chunks_exact(4)
        .take(200_000)
        .map(|p| [p[0], p[1], p[2]])
        .collect::<HashSet<_>>()
        .len()
}

/// Run `frames`, optionally holding START on port 0 from frame 60 for 10 frames. Returns (last frame, audio frames out of the resampler).
fn play(
    core: &str,
    rom: &str,
    frames: u32,
    press_start: bool,
    input_from: u32,
) -> Result<(Frame, usize, f64, f64, f64), String> {
    let d = std::env::temp_dir().join(format!("parlor-smoke-{}", std::process::id()));
    std::fs::create_dir_all(&d).map_err(|e| e.to_string())?;
    let d = d.to_string_lossy().into_owned();
    let mut s = Session::open(core, rom, &d, &d, false)?;
    let mut rs = Resampler::new(s.audio_rate, 48_000.0, 2);
    let (mut frame, mut last, mut resampled) = (Frame::default(), Frame::default(), Vec::new());
    let mut pads = [PadState::default(); PORTS];
    let mut buf = vec![0i16; 8192];
    let mut audio_in = 0usize;
    for i in 0..frames {
        pads[0].mask = if press_start && i >= input_from && i < input_from + 10 {
            pad::START
        } else {
            0
        };
        s.set_pads(&pads);
        s.host.run_frame();
        loop {
            let n = s.host.read_audio(&mut buf);
            if n == 0 {
                break;
            }
            audio_in += n;
            rs.process(&buf[..n * 2], &mut resampled);
        }
        if s.host.copy_frame_into(s.seq, &mut frame) {
            s.seq = frame.seq;
            std::mem::swap(&mut last, &mut frame);
        }
    }
    let _ = audio_in;
    let want = audio_in as f64 * 48_000.0 / s.audio_rate;
    Ok((last, resampled.len() / 2, want, s.fps, s.audio_rate))
}

pub fn run(core: &str, rom: &str, shot: Option<&str>) -> i32 {
    let mut ok = true;
    let mut check = |name: &str, pass: bool, detail: String| {
        println!("{} {name}: {detail}", if pass { "PASS" } else { "FAIL" });
        ok &= pass;
    };
    const FRAMES: u32 = 240;
    let (with, n_audio, want, fps, rate) = match play(core, rom, FRAMES, true, 60) {
        Ok(r) => r,
        Err(e) => {
            println!("FAIL boot: {e}");
            return 1;
        }
    };
    println!(
        "core ok: {}x{} at {fps:.2} fps, audio {rate:.0} Hz",
        with.width, with.height
    );
    check(
        "picture",
        with.width > 0 && with.height > 0 && colours(&with) >= 4,
        format!(
            "{}x{}, {} distinct colours",
            with.width,
            with.height,
            colours(&with)
        ),
    );
    let audio_s = FRAMES as f64 / fps;
    check(
        "audio from core",
        want > rate * audio_s * 0.5,
        format!("{want:.0} frames resampled-equivalent for {audio_s:.1} s of play"),
    );
    check(
        "audio ring path",
        (n_audio as f64 - want).abs() <= want * 0.02 + 8.0,
        format!("{n_audio} frames out at 48 kHz, expected about {want:.0}"),
    );
    // Input reaches the game: same run without START must end on a different picture.
    match play(core, rom, FRAMES, false, 0) {
        Ok((without, ..)) => check(
            "input reaches the game",
            hash(&with) != hash(&without),
            format!(
                "frame hash {:016x} with START vs {:016x} without",
                hash(&with),
                hash(&without)
            ),
        ),
        Err(e) => check("input rerun", false, e),
    }
    // Gamepad stack: initialises, enumerates, and (when CI created a virtual pad) maps its buttons to port 0.
    let mut pads = Pads::new();
    pads.poll();
    let expect = std::env::var("PARLOR_PAD_EXPECT")
        .ok()
        .and_then(|v| v.parse::<usize>().ok())
        .unwrap_or(0);
    check(
        "gamepad subsystem",
        pads.init_error.is_none(),
        format!(
            "{} pad(s) {:?}{}",
            pads.connected(),
            pads.names(),
            pads.init_error
                .clone()
                .map(|e| format!(", error {e}"))
                .unwrap_or_default()
        ),
    );
    if expect > 0 {
        // The CI virtual pad toggles START; wait for it to show up on port 0 through the real gilrs -> mask path.
        let t = std::time::Instant::now();
        while pads.state[0].mask & pad::START == 0 && t.elapsed().as_secs() < 5 {
            std::thread::sleep(std::time::Duration::from_millis(20));
            pads.poll();
        }
        check(
            "virtual pad START reaches port 0",
            pads.connected() >= expect && pads.state[0].mask & pad::START != 0,
            format!(
                "{} pad(s) {:?}, mask {:#06x}",
                pads.connected(),
                pads.names(),
                pads.state[0].mask
            ),
        );
    }
    if let Some(p) = shot {
        write_png(p, &with);
    }
    println!("{}", if ok { "SMOKE OK" } else { "SMOKE FAILED" });
    if ok {
        0
    } else {
        1
    }
}

pub fn write_png(path: &str, f: &Frame) {
    let Ok(file) = std::fs::File::create(path) else {
        return;
    };
    let mut enc = png::Encoder::new(std::io::BufWriter::new(file), f.width, f.height);
    enc.set_color(png::ColorType::Rgb);
    enc.set_depth(png::BitDepth::Eight);
    let rgb: Vec<u8> = f
        .bgra
        .chunks_exact(4)
        .flat_map(|p| [p[2], p[1], p[0]])
        .collect();
    if let Ok(mut w) = enc.write_header() {
        let _ = w.write_image_data(&rgb);
    }
}
