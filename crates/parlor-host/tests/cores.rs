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
