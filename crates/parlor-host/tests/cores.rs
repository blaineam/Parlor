// SPDX-License-Identifier: AGPL-3.0-or-later
//! Smoke tests against real cores built for macOS under build/cores/macosx (skipped if absent).
use parlor_host::Host;
use std::path::PathBuf;

fn core(name: &str) -> Option<String> {
    let p = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../build/cores/macosx").join(format!("{name}_libretro.dylib"));
    p.exists().then(|| p.to_string_lossy().into_owned())
}

#[test]
fn bumperbash_runs_serializes_and_replays() {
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
    let root = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../Showcase/roms");
    let cases = [
        ("mgba", "gb/tobu.gb"),
        ("mgba", "gba/the-hat-chooses-the-wizard.gba"),
        ("fceumm", "nes/rhde.nes"),
        ("fceumm", "nes/thwaite128.nes"),
        ("stella", "atari2600/2048.bin"),
        ("bsnes", "snes/none.sfc"),
    ];
    let mut ran = 0;
    for (core_name, rom_rel) in cases {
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
            for i in 0..60u32 {
                h.set_input(0, if i % 5 == 0 { 1 << 8 } else { 0 }, 0, 0, 0, 0);
                h.run_frame();
                if let Some(fr) = h.take_frame(0) { for b in &fr.bgra { video = (video ^ *b as u64).wrapping_mul(0x100000001b3); } }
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
