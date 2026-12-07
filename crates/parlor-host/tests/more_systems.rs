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

const CASES: &[Case] = &[
    Case { system: "sg1000", core: "gearsystem", rom: "../../Homebrew/sg1000/dewdrop.sg", pad: sweep, colors: 3 },
];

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
        let r = if h.need_fullpath { h.load(rom.to_str().unwrap(), &[]) } else { h.load(rom.to_str().unwrap(), &data) };
        r.unwrap_or_else(|e| panic!("{}: load: {e}", c.system));
        let av = h.av_info();
        assert!(av.geometry.base_width > 0 && av.timing.fps > 20.0, "{}: av {av:?}", c.system);
        let mut still = 0u64;
        let t0 = Instant::now();
        for i in 0..300u32 {
            h.set_input(0, (c.pad)(i), 0, 0, 0, 0);
            h.run_frame();
            if i == 50 { still = hash(&h.take_frame(0).expect("frame")); }
        }
        let secs = t0.elapsed().as_secs_f64();
        let f = h.take_frame(0).unwrap_or_else(|| panic!("{}: no frame", c.system));
        let colors = f.bgra.chunks_exact(4).map(|p| (p[0], p[1], p[2])).collect::<HashSet<_>>().len();
        assert!(colors >= c.colors, "{}: only {colors} colours", c.system);
        assert_ne!(hash(&f), still, "{}: picture did not react to the pad", c.system);
        assert!(h.audio_total_frames() > 10_000, "{}: no audio", c.system);
        if let Ok(dir) = std::env::var("PARLOR_DUMP_DIR") {
            let mut ppm = format!("P6\n{} {}\n255\n", f.width, f.height).into_bytes();
            for p in f.bgra.chunks_exact(4) { ppm.extend_from_slice(&[p[2], p[1], p[0]]); }
            std::fs::write(PathBuf::from(dir).join(format!("{}.ppm", c.system)), ppm).unwrap();
        }
        let size = h.serialize_size();
        assert!(size > 0, "{}: no save state", c.system);
        let snap = h.serialize().expect("serialize");
        let run = |h: &mut Host| {
            let mut v = 0xcbf29ce484222325u64;
            for i in 0..60u32 {
                h.set_input(0, (c.pad)(300 + i), 0, 0, 0, 0);
                h.run_frame();
                if i > 0 { if let Some(fr) = h.take_frame(0) { for b in &fr.bgra { v = (v ^ *b as u64).wrapping_mul(0x100000001b3); } } }
            }
            v
        };
        let a = run(&mut h);
        assert!(h.unserialize(&snap), "{}: unserialize", c.system);
        let b = run(&mut h);
        assert_eq!(a, b, "{}: replay after restore diverged", c.system);
        eprintln!("{}: {} {}x{} @{:.2} fps, {colors} colours, state {size} B, speed {:.0} fps = {:.0}x real time (Mac, release build)", c.system, h.name, f.width, f.height, av.timing.fps, 300.0 / secs, 300.0 / secs / av.timing.fps as f64);
        ran += 1;
    }
    assert!(ran > 0 || std::env::var("PARLOR_ONLY").is_ok(), "no core/ROM pairs available");
}
