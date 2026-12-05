// SPDX-License-Identifier: AGPL-3.0-or-later
//! Rewind against real cores: hold-rewind and jump-back land on the exact states the game passed through, and blocked
//! mode (hardcore, remote play) keeps the buffer off. Skips cores that are not built.
use parlor_host::ffi::*;
use std::ffi::CString;
use std::path::PathBuf;
use std::sync::Mutex;

static ONE_CORE: Mutex<()> = Mutex::new(());

fn core(name: &str) -> Option<String> {
    let dir = std::env::var("PARLOR_TEST_CORES_DIR").map(PathBuf::from).unwrap_or_else(|_| PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../build/cores/macosx"));
    let p = dir.join(format!("{name}_libretro.dylib"));
    p.exists().then(|| p.to_string_lossy().into_owned())
}

fn hash(core: *mut PHCore) -> u64 {
    let n = ph_serialize_size(core);
    let mut v = vec![0u8; n];
    assert_eq!(ph_serialize(core, v.as_mut_ptr(), n), n);
    v.iter().fold(0xcbf29ce484222325u64, |h, &b| (h ^ b as u64).wrapping_mul(0x100000001b3))
}

fn open(name: &str, rom: &std::path::Path) -> Option<*mut PHCore> {
    let path = core(name)?;
    let data = std::fs::read(rom).ok()?;
    let (p, tmp) = (CString::new(path).unwrap(), CString::new("/tmp").unwrap());
    let c = ph_open(p.as_ptr(), tmp.as_ptr(), tmp.as_ptr());
    assert!(!c.is_null(), "open {name}");
    let rp = CString::new(rom.to_str().unwrap()).unwrap();
    assert_eq!(ph_load(c, rp.as_ptr(), data.as_ptr(), data.len()), 0, "load {name}");
    Some(c)
}

fn press(c: *mut PHCore, i: u32) {
    ph_set_input(c, 0, if (i / 20) % 3 == 1 { 1 << 3 } else if i % 11 < 4 { 1 << 8 } else { 0 }, 0, 0, 0, 0);
}

#[test]
fn rewind_and_jump_land_on_exact_states_with_real_cores() {
    let _g = ONE_CORE.lock().unwrap_or_else(|e| e.into_inner());
    let root = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../Showcase/roms");
    let cases = [("mgba", "gb/tobu.gb"), ("fceumm", "nes/rhde.nes"), ("bsnes", "../../Homebrew/snes/aurora-veil.sfc")];
    let mut ran = 0;
    for (name, rom) in cases {
        let rom = root.join(rom);
        let Some(c) = open(name, &rom) else { eprintln!("skip {name}"); continue };
        for i in 0..120 {
            press(c, i);
            ph_run(c);
        }
        // Precondition for exact landings: restoring a state and serializing again gives the same bytes (cores where it does
        // not, if any, can only be checked for "moved", not for equality).
        let n = ph_serialize_size(c);
        let mut st = vec![0u8; n];
        ph_serialize(c, st.as_mut_ptr(), n);
        let h0 = hash(c);
        assert_eq!(ph_unserialize(c, st.as_ptr(), n), 1);
        let exact = hash(c) == h0;
        eprintln!("{name}: serialize idempotent after unserialize = {exact}");
        // Fine every frame, a keyframe every 60 frames, 64 MB.
        ph_rewind_configure(c, 1, 60, 64 << 20, 0, 0, 0);
        assert_eq!(ph_rewind_available(c), 0, "nothing recorded yet");
        let mut hashes = vec![hash(c)]; // hashes[n] = state after n recorded frames
        for i in 0..600u32 {
            press(c, 120 + i);
            ph_run(c);
            hashes.push(hash(c));
        }
        assert_eq!(ph_rewind_available(c), 1, "{name}");
        // Hold-rewind: 90 single steps, then let go. The core must sit on the state it had 90 frames ago.
        for _ in 0..90 {
            assert_eq!(ph_rewind_step(c, 1), 1, "{name}: step");
        }
        assert_eq!(ph_rewind_end(c), 1);
        // The first capture happens after recorded frame 1, so state n of the history is frame n.
        if exact {
            assert_eq!(hash(c), hashes[600 - 90], "{name}: released on the exact earlier state");
        } else {
            assert_ne!(hash(c), hashes[600], "{name}: released on an earlier state");
        }
        for i in 0..30u32 {
            press(c, i);
            ph_run(c);
        }
        let mut coarse = 0.0f64;
        let mut fine = 0.0f64;
        let bytes = ph_rewind_stats(c, &mut coarse, &mut fine);
        assert!(bytes > 0 && bytes <= 64 << 20 && coarse > 5.0 && fine > 5.0, "{name}: stats {bytes} {coarse} {fine}");
        // Jump back 5 s (300 frames): lands exactly on a recorded state, strictly earlier.
        let before = hash(c);
        let jumped = ph_rewind_jump(c, 300);
        assert!(jumped >= 299, "{name}: jumped {jumped}");
        // The replayed 30 frames after the rewind are a different timeline segment (inputs differ), so only
        // frames before the release point are comparable.
        let landed = 600 - 90 + 30 - jumped as usize;
        assert!(landed < 600 - 90, "{name}: landed {landed}");
        if exact {
            assert_eq!(hash(c), hashes[landed], "{name}: jump landed on frame {landed}");
        }
        assert_ne!(hash(c), before);
        // Blocked (hardcore / remote play): no capture, no history, no steps.
        ph_rewind_set_blocked(c, 1);
        assert_eq!(ph_rewind_available(c), 0);
        assert_eq!(ph_rewind_jump(c, 300), 0);
        assert_eq!(ph_rewind_step(c, 1), 0);
        ph_run(c);
        assert_eq!(ph_rewind_stats(c, std::ptr::null_mut(), std::ptr::null_mut()), 0);
        // Loading a state starts a new timeline.
        ph_rewind_set_blocked(c, 0);
        for _ in 0..10 {
            ph_run(c);
        }
        assert_eq!(ph_rewind_available(c), 1);
        let n = ph_serialize_size(c);
        let mut st = vec![0u8; n];
        ph_serialize(c, st.as_mut_ptr(), n);
        assert_eq!(ph_unserialize(c, st.as_ptr(), n), 1);
        assert_eq!(ph_rewind_available(c), 0, "state load drops the history");
        ph_close(c);
        ran += 1;
    }
    if ran == 0 {
        eprintln!("skip: no cores built");
    }
}
