// SPDX-License-Identifier: AGPL-3.0-or-later
//! Boots a freely licensed or original homebrew title on every system added after the launch sixteen, in the real
//! core (skipped when the core is not built). For each: the picture changes when the scripted pad is pressed (the game
//! is alive and reads the input), audio is produced, a save state round-trips and replays identically, and the
//! emulation speed is printed (`cargo test -p parlor-host --test more_systems --release -- --nocapture`).
//! Cores come from build/cores/macosx or PARLOR_TEST_CORES_DIR; PARLOR_ONLY=<substring> filters; PARLOR_DUMP_DIR writes a PPM per case.
use parlor_host::Host;
use std::collections::HashSet;
use std::path::PathBuf;
use std::sync::Mutex;
use std::time::Instant;

static ONE_CORE: Mutex<()> = Mutex::new(());

#[allow(dead_code)]
const B: u16 = 1 << 0;
#[allow(dead_code)]
const START: u16 = 1 << 3;
#[allow(dead_code)]
const UP: u16 = 1 << 4;
#[allow(dead_code)]
const LEFT: u16 = 1 << 6;
#[allow(dead_code)]
const RIGHT: u16 = 1 << 7;
#[allow(dead_code)]
const A: u16 = 1 << 8;

struct Case {
    system: &'static str,
    core: &'static str,
    rom: &'static str,
    /// Pad mask for each frame.
    pad: fn(u32) -> u16,
    /// Minimum distinct colours in the final picture.
    colors: usize,
    /// Frames to run (computers and consoles with a start-up screen need longer).
    frames: u32,
    /// Core option overrides the app applies (CoreDefaults.swift).
    opts: &'static [(&'static str, &'static str)],
}

fn core(name: &str) -> Option<String> {
    let dir = std::env::var("PARLOR_TEST_CORES_DIR").map(PathBuf::from).unwrap_or_else(|_| PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../build/cores/macosx"));
    let p = dir.join(format!("{name}_libretro.dylib"));
    p.exists().then(|| p.to_string_lossy().into_owned())
}

fn hash(f: &parlor_host::Frame) -> u64 {
    f.bgra.iter().fold(0xcbf29ce484222325u64, |h, b| (h ^ *b as u64).wrapping_mul(0x100000001b3))
}

/// Press the fire button after a second, then sweep left and right.
fn sweep(i: u32) -> u16 {
    if i < 60 { 0 } else if i < 64 { B | A | START } else { if (i / 40) % 2 == 0 { LEFT } else { RIGHT } }
}

/// Tap fire every 1.5 s (menus and boot screens), steer left and right once play has had time to begin.
fn fire_and_sweep(i: u32) -> u16 {
    let fire = if i % 90 < 4 { B } else { 0 };
    if i < 360 { fire } else if (i / 50) % 2 == 0 { LEFT | fire } else { RIGHT | fire }
}

/// CHIP-8: any key starts, then the left (hex 4 = L) and right (hex 6 = A) keys slide the tray.
fn chip8_play(i: u32) -> u16 {
    const L: u16 = 1 << 10;
    if i < 10 { 0 } else if i < 14 { START } else if (i / 20) % 2 == 0 { L } else { A }
}

/// Uzebox Arkanoid: Start every 2 s to leave the title and launch the ball, A as well, then slide the paddle.
fn start_fire_sweep(i: u32) -> u16 {
    let tap = if i % 120 < 6 { START | A } else { 0 };
    if i < 240 { tap } else if (i / 25) % 2 == 0 { LEFT | tap } else { RIGHT | tap }
}

const CASES: &[Case] = &[
    Case { system: "sg1000", core: "gearsystem", rom: "../../Homebrew/sg1000/dewdrop.sg", pad: sweep, colors: 3, frames: 300, opts: &[] },
    Case { system: "atari800", core: "atari800", rom: "../../Homebrew/atari8/lane-run.xex", pad: fire_and_sweep, colors: 3, frames: 700, opts: &[("atari800_ntscpal", "NTSC")] },
    Case { system: "atari5200", core: "atari800", rom: "../../Homebrew/atari8/comet-lanes.a52", pad: fire_and_sweep, colors: 3, frames: 900, opts: &[("atari800_ntscpal", "NTSC")] },
    Case { system: "chip8", core: "jaxe", rom: "../../Homebrew/chip8/dropcatch.ch8", pad: chip8_play, colors: 2, frames: 400, opts: &[] },
    Case { system: "uzebox", core: "uzem", rom: "../../Homebrew/uzebox/arkanoid.uze", pad: start_fire_sweep, colors: 4, frames: 900, opts: &[] },
];

fn no_pad(_: u32) -> u16 { 0 }

/// Fresh core, scripted pad, hash of the picture after `frames`.
fn final_hash(path: &str, c: &Case, pad: fn(u32) -> u16) -> u64 {
    let rom = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join(c.rom);
    let data = std::fs::read(&rom).unwrap();
    let t = std::env::temp_dir().join(format!("parlor-more-{}", c.system)).to_string_lossy().into_owned();
    let mut h = Host::open(path, &t, &t).expect("open core");
    for (k, v) in c.opts { h.set_option(k, v); }
    let r = if h.need_fullpath { h.load(rom.to_str().unwrap(), &[]) } else { h.load(rom.to_str().unwrap(), &data) };
    r.expect("load");
    for i in 0..c.frames { h.set_input(0, pad(i), 0, 0, 0, 0); h.run_frame(); }
    hash(&h.take_frame(0).expect("frame"))
}

#[test]
fn homebrew_boots_plays_and_round_trips_on_every_added_system() {
    let _g = ONE_CORE.lock().unwrap_or_else(|e| e.into_inner());
    let mut ran = 0;
    for c in CASES {
        if let Ok(only) = std::env::var("PARLOR_ONLY") { if !c.system.contains(&only) && !c.core.contains(&only) { continue; } }
        let Some(path) = core(c.core) else { eprintln!("skip {}: core {} not built", c.system, c.core); continue };
        let rom = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join(c.rom);
        let data = std::fs::read(&rom).unwrap_or_else(|e| panic!("{}: {}: {e}", c.system, rom.display()));
        let tmp = std::env::temp_dir().join(format!("parlor-more-{}", c.system));
        let _ = std::fs::create_dir_all(&tmp);
        let t = tmp.to_string_lossy().into_owned();
        let mut h = Host::open(&path, &t, &t).expect("open core");
        for (k, v) in c.opts { h.set_option(k, v); }
        let r = if h.need_fullpath { h.load(rom.to_str().unwrap(), &[]) } else { h.load(rom.to_str().unwrap(), &data) };
        r.unwrap_or_else(|e| panic!("{}: load: {e}", c.system));
        let av = h.av_info();
        assert!(av.geometry.base_width > 0 && av.timing.fps > 20.0, "{}: av {av:?}", c.system);
        let t0 = Instant::now();
        for i in 0..c.frames {
            h.set_input(0, (c.pad)(i), 0, 0, 0, 0);
            h.run_frame();
        }
        let secs = t0.elapsed().as_secs_f64();
        let f = h.take_frame(0).unwrap_or_else(|| panic!("{}: no frame", c.system));
        if let Ok(dir) = std::env::var("PARLOR_DUMP_DIR") {
            let mut ppm = format!("P6\n{} {}\n255\n", f.width, f.height).into_bytes();
            for p in f.bgra.chunks_exact(4) { ppm.extend_from_slice(&[p[2], p[1], p[0]]); }
            std::fs::write(PathBuf::from(dir).join(format!("{}.ppm", c.system)), ppm).unwrap();
        }
        let colors = f.bgra.chunks_exact(4).map(|p| (p[0], p[1], p[2])).collect::<HashSet<_>>().len();
        assert!(colors >= c.colors, "{}: only {colors} colours", c.system);
        let played = hash(&f);
        assert!(h.audio_total_frames() > 10_000, "{}: no audio", c.system);
        let size = h.serialize_size();
        assert!(size > 0, "{}: no save state", c.system);
        let snap = h.serialize().expect("serialize");
        let run = |h: &mut Host| {
            let mut v = 0xcbf29ce484222325u64;
            for i in 0..60u32 {
                h.set_input(0, (c.pad)(c.frames + i), 0, 0, 0, 0);
                h.run_frame();
                if i > 0 { if let Some(fr) = h.take_frame(0) { for b in &fr.bgra { v = (v ^ *b as u64).wrapping_mul(0x100000001b3); } } }
            }
            v
        };
        let a = run(&mut h);
        assert!(h.unserialize(&snap), "{}: unserialize", c.system);
        let b = run(&mut h);
        assert_eq!(a, b, "{}: replay after restore diverged", c.system);
        eprintln!("{}: {} {}x{} @{:.2} fps, {colors} colours, state {size} B, speed {:.0} fps = {:.0}x real time (Mac, release build)", c.system, h.name, f.width, f.height, av.timing.fps, c.frames as f64 / secs, c.frames as f64 / secs / av.timing.fps as f64);
        drop(h);
        // The game reads the pad: the same boot with no input must end on a different picture (and boots deterministically).
        let (idle1, idle2) = (final_hash(&path, c, no_pad), final_hash(&path, c, no_pad));
        assert_eq!(idle1, idle2, "{}: boot is not deterministic", c.system);
        assert_ne!(played, idle1, "{}: the picture did not react to the pad", c.system);
        ran += 1;
    }
    assert!(ran > 0 || std::env::var("PARLOR_ONLY").is_ok(), "no core/ROM pairs available");
}
