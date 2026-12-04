// SPDX-License-Identifier: AGPL-3.0-or-later
//! Smoke tests against real cores built for macOS under build/cores/macosx (skipped if absent).
use parlor_host::Host;
use std::path::PathBuf;
use std::sync::Mutex;

/// Cores are process-global: tests that open one must not overlap.
static ONE_CORE: Mutex<()> = Mutex::new(());

fn core(name: &str) -> Option<String> {
    let dir = std::env::var("PARLOR_TEST_CORES_DIR").map(PathBuf::from).unwrap_or_else(|_| PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../build/cores/macosx"));
    let p = dir.join(format!("{name}_libretro.dylib"));
    p.exists().then(|| p.to_string_lossy().into_owned())
}

#[test]
fn bumperbash_runs_serializes_and_replays() {
    let _g = ONE_CORE.lock().unwrap_or_else(|e| e.into_inner());
    // Cores are process-global, so every scenario lives in this one test.
    let Some(path) = core("bumperbash") else { eprintln!("skip: bumperbash not built"); return };
    let mut h = Host::open(&path, "/tmp", "/tmp").expect("open");
    h.load("", &[]).expect("no-game load");
    let av = h.av_info();
    assert_eq!((av.geometry.base_width, av.geometry.base_height), (320, 240));
    for _ in 0..120 { h.run_frame(); }
    let f = h.take_frame(0).expect("a frame");
    assert_eq!((f.width, f.height), (320, 240));
    assert!(f.bgra.iter().any(|&b| b != 0 && b != 255), "frame is not blank");
    assert!(h.audio_total_frames() > 44_100 / 60 * 100, "audio produced");
    let mut pcm = vec![0i16; 2048];
    assert!(h.read_audio(&mut pcm) > 0);

    // Save at 120, run 90 frames with input, hash; restore; rerun: identical.
    let size = h.serialize_size();
    assert!(size > 1000, "state size {size}");
    let snap = h.serialize().expect("serialize");
    let run = |h: &mut Host| {
        let mut hash = 0xcbf29ce484222325u64;
        for i in 0..90u32 {
            h.set_input(0, if i % 7 < 3 { 1 << 7 } else { 1 << 8 }, 0, 0, 0, 0);
            h.run_frame();
            let st = h.serialize().unwrap();
            for b in st { hash = (hash ^ b as u64).wrapping_mul(0x100000001b3); }
        }
        hash
    };
    let a = run(&mut h);
    assert!(h.unserialize(&snap));
    let b = run(&mut h);
    assert_eq!(a, b, "rollback replay must be identical");
}

/// Real cores x real freely licensed ROMs (Showcase/roms). Skips whatever isn't built/present.
/// One test because cores are process-global; Host::drop closes each core before the next opens.
#[test]
fn rom_matrix_runs_serializes_and_replays() {
    let _g = ONE_CORE.lock().unwrap_or_else(|e| e.into_inner());
    let root = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../Showcase/roms");
    let cases = [
        ("mgba", "gb/tobu.gb"),
        ("mgba", "gba/the-hat-chooses-the-wizard.gba"),
        ("fceumm", "nes/rhde.nes"),
        ("fceumm", "nes/thwaite128.nes"),
        ("stella", "atari2600/2048.bin"),
        ("bsnes", "../../Homebrew/snes/aurora-veil.sfc"),
        ("gearsystem", "../../Homebrew/sms/gem-grotto.sms"),
        ("pce_fast", "../../Homebrew/pce/meteor-parade.pce"),
        ("prosystem", "../../Homebrew/atari7800/prism.a78"),
        ("handy", "../../Homebrew/lynx/lantern.lnx"),
        ("clownmdemu", "genesis/FIREBRAWL.bin"),
    ];
    let mut ran = 0;
    for (core_name, rom_rel) in cases {
        if let Ok(only) = std::env::var("PARLOR_ONLY") { if !core_name.contains(&only) { continue; } }
        let (Some(path), rom) = (core(core_name), root.join(rom_rel)) else { eprintln!("skip {core_name}"); continue };
        let Ok(data) = std::fs::read(&rom) else { eprintln!("skip {}", rom.display()); continue };
        let mut h = Host::open(&path, "/tmp", "/tmp").expect("open");
        h.load(rom.to_str().unwrap(), &data).unwrap_or_else(|e| panic!("{core_name}/{rom_rel}: {e}"));
        let av = h.av_info();
        assert!(av.geometry.base_width > 0 && av.timing.fps > 20.0, "{core_name}: av info {av:?}");
        for i in 0..240u32 {
            h.set_input(0, if i % 90 > 80 { 1 << 3 } else { 0 }, 0, 0, 0, 0); // tap Start now and then
            h.run_frame();
        }
        let f = h.take_frame(0).unwrap_or_else(|| panic!("{core_name}/{rom_rel}: no frame"));
        let distinct = f.bgra.chunks_exact(4).map(|p| (p[0], p[1], p[2])).collect::<std::collections::HashSet<_>>().len();
        assert!(distinct >= 2, "{core_name}/{rom_rel}: blank frame");
        assert!(h.audio_total_frames() > 1000, "{core_name}/{rom_rel}: no audio");
        let size = h.serialize_size();
        assert!(size > 0, "{core_name}: no savestate support");
        let snap = h.serialize().expect("serialize");
        // Replay check on what players see (video), plus the full state bytes
        // for information: some cores (mGBA) stamp wall-clock time into savestates, so raw state
        // bytes are NOT a valid netplay hash for them.
        let run = |h: &mut Host| {
            let (mut video, mut state) = (0xcbf29ce484222325u64, 0xcbf29ce484222325u64);
            let mut audio = 0xcbf29ce484222325u64;
            let mut pcm = vec![0i16; 4096];
            // Frame 0 after a restore may still show the pre-restore picture (bsnes), so it is not hashed.
            for i in 0..60u32 {
                h.set_input(0, if i % 5 == 0 { 1 << 8 } else { 0 }, 0, 0, 0, 0);
                h.run_frame();
                if let (true, Some(fr)) = (i > 0, h.take_frame(0)) { for b in &fr.bgra { video = (video ^ *b as u64).wrapping_mul(0x100000001b3); } }
                let n = h.read_audio(&mut pcm);
                for v in &pcm[..n * 2] { audio = (audio ^ (*v as u16 as u64)).wrapping_mul(0x100000001b3); }
                for b in h.serialize().unwrap() { state = (state ^ b as u64).wrapping_mul(0x100000001b3); }
            }
            let _ = audio; // audio output after a restore may differ (resampler state is not in savestates); we mute resim audio
            (video, state)
        };
        let a = run(&mut h);
        assert!(h.unserialize(&snap), "{core_name}: unserialize");
        let b = run(&mut h);
        eprintln!("{core_name}/{rom_rel}: {}x{} @{:.2} fps, state {size} B, {distinct} colors, replay video {} / raw state {}", f.width, f.height, av.timing.fps, if a.0 == b.0 { "identical" } else { "DIVERGED" }, if a.1 == b.1 { "identical" } else { "differs (timestamps?)" });
        assert_eq!(a.0, b.0, "{core_name}/{rom_rel}: rollback replay diverged (video)");
        ran += 1;
    }
    assert!(ran > 0, "no core/ROM pairs available");
}

/// Cross-process restore: run with PARLOR_XP=save:<core>:<rom>:<file> then PARLOR_XP=load:<core>:<rom>:<file>.
#[test]
fn cross_process_restore() {
    let Ok(spec) = std::env::var("PARLOR_XP") else { return };
    let _g = ONE_CORE.lock().unwrap_or_else(|e| e.into_inner());
    let p: Vec<&str> = spec.splitn(4, ':').collect();
    let (mode, core_name, rom, file) = (p[0], p[1], p[2], p[3]);
    let path = core(core_name).expect("core");
    let data = std::fs::read(rom).expect("rom");
    let mut h = Host::open(&path, "/tmp", "/tmp").unwrap();
    h.load(rom, &data).unwrap();
    let colors = |h: &Host| h.take_frame(0).map(|f| f.bgra.chunks_exact(4).map(|p| (p[0], p[1], p[2])).collect::<std::collections::HashSet<_>>().len()).unwrap_or(0);
    if mode == "save" {
        for _ in 0..400 { h.run_frame(); }
        eprintln!("XP save: {} colors, state {} B", colors(&h), h.serialize_size());
        std::fs::write(file, h.serialize().unwrap()).unwrap();
    } else {
        if std::env::var_os("PARLOR_XP_COLD").is_none() { h.run_frame(); }
        let st = std::fs::read(file).unwrap();
        assert!(h.unserialize(&st));
        for i in 0..40 { h.run_frame(); if i % 8 == 0 { eprintln!("XP load frame {i}: {} colors", colors(&h)); } }
    }
}

/// Hardware-render bridge: the original gltest core draws a spinning triangle with desktop GL on macOS.
#[test]
#[cfg(target_os = "macos")]
fn gltest_renders_through_the_gl_bridge() {
    let _g = ONE_CORE.lock().unwrap_or_else(|e| e.into_inner());
    let Some(path) = core("gltest") else { eprintln!("skip: gltest not built"); return };
    let mut h = Host::open(&path, "/tmp", "/tmp").expect("open");
    h.load("", &[]).expect("no-game load");
    assert!(h.gpu_renderer().is_some(), "core took the hardware path");
    for _ in 0..10 { h.run_frame(); }
    let f = h.take_frame(0).expect("a frame");
    assert_eq!((f.width, f.height), (320, 240));
    let px = |x: usize, y: usize| { let i = (y * 320 + x) * 4; [f.bgra[i], f.bgra[i + 1], f.bgra[i + 2]] };
    let bg = px(2, 2);                     // top-left corner is clear colour (0.05,0.1,0.3) as BGR
    assert!(bg[2] < 40 && bg[0] > 60 && bg[0] < 90, "clear colour {bg:?}");
    assert!((100..220).any(|y| (100..220).any(|x| px(x, y) != bg)), "triangle drawn in the middle");
}

/// DS (melonDS, software) and PSP (PPSSPP, GL bridge) boot freely licensed homebrew and draw their menus.
/// N64 (Mupen64Plus-Next + GLideN64) needs GLES, which macOS does not have: see docs/CORE-QA.md.
#[test]
fn ds_and_psp_boot_homebrew() {
    let _g = ONE_CORE.lock().unwrap_or_else(|e| e.into_inner());
    let root = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../Showcase/roms");
    let cases: [(&str, &str, usize, u32); 3] = [("melonds", "nds/quina.nds", 10, 600), ("melonds_ds", "nds/quina.nds", 10, 600), ("ppsspp", "psp/mazethingie.PBP", 3, 600)];
    let mut ran = 0;
    for (core_name, rom_rel, min_colours, frames) in cases {
        let (Some(path), rom) = (core(core_name), root.join(rom_rel)) else { eprintln!("skip {core_name}"); continue };
        let Ok(data) = std::fs::read(&rom) else { eprintln!("skip {}", rom.display()); continue };
        let mut h = Host::open(&path, "/tmp", "/tmp").expect("open");
        if h.need_fullpath { h.load(rom.to_str().unwrap(), &[]) } else { h.load(rom.to_str().unwrap(), &data) }.unwrap_or_else(|e| panic!("{core_name}: {e}"));
        for _ in 0..frames { h.run_frame(); }
        let f = h.take_frame(0).unwrap_or_else(|| panic!("{core_name}: no frame"));
        let distinct = f.bgra.chunks_exact(4).map(|p| (p[0], p[1], p[2])).collect::<std::collections::HashSet<_>>().len();
        assert!(distinct >= min_colours, "{core_name}: only {distinct} colours, the menu did not draw");
        assert!(h.audio_total_frames() > 1000, "{core_name}: no audio");
        ran += 1;
    }
    if ran == 0 { eprintln!("skip: no 3D cores built"); }
}

/// Regression: PPSSPP boots asynchronously, and `gpu` exists while the loader thread is still building the CPU. A frontend that
/// serializes/restores or sets options right after load (the app's autosave + resume probes) must not start the emulation thread
/// over a half-booted CPU (`MIPSState::RunLoopUntil` read a null jit on device).
#[test]
fn psp_early_serialize_does_not_start_the_emulation_thread_over_the_boot() {
    let _g = ONE_CORE.lock().unwrap_or_else(|e| e.into_inner());
    let rom = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../Showcase/roms/psp/mazethingie.PBP");
    let (Some(path), true) = (core("ppsspp"), rom.exists()) else { eprintln!("skip: ppsspp or its homebrew missing"); return };
    let mut h = Host::open(&path, "/tmp", "/tmp").expect("open");
    h.load(rom.to_str().unwrap(), &[]).expect("load");
    h.set_option("ppsspp_cpu_core", "IR JIT");
    for round in 0..400 {
        if let Some(state) = h.serialize() { let _ = h.unserialize(&state); }
        h.run_frame();
        if round % 50 == 0 { std::thread::sleep(std::time::Duration::from_millis(2)); }
    }
    for _ in 0..300 { h.run_frame(); }
    assert!(h.take_frame(0).is_some(), "no frame after an early serialize");
}
