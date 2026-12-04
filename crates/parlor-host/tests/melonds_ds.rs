// SPDX-License-Identifier: AGPL-3.0-or-later
//! melonDS DS (JesseTG/melonds-ds, the DS core with Wi-Fi) against the built macOS core under build/cores/macosx (skipped if absent).
//! Uses only the freely licensed homebrew in Showcase/roms/nds (Fizzpop, Quina). Covers what Parlor depends on:
//! the option keys and values it sends exist, the frame is exactly the two stacked (256x384) or side by side (512x192) screens,
//! save states round-trip, the touch screen answers the host's pointer, and the Wi-Fi switch reaches the running core.
use parlor_host::Host;
use serde_json::Value;
use std::path::PathBuf;
use std::sync::Mutex;

static ONE_CORE: Mutex<()> = Mutex::new(());

fn core() -> Option<String> {
    let p = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../build/cores/macosx/melonds_ds_libretro.dylib");
    p.exists().then(|| p.to_string_lossy().into_owned())
}
fn root() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../..")
}
fn catalog(h: &Host) -> Value {
    serde_json::from_str(&h.options_json()).expect("catalog is JSON")
}
fn opt<'a>(c: &'a Value, key: &str) -> Option<&'a Value> {
    c["options"].as_array().unwrap().iter().find(|o| o["key"] == key)
}
fn has(o: &Value, v: &str) -> bool {
    o["values"].as_array().unwrap().iter().any(|x| x["value"] == v)
}

/// The options CoreDefaults.swift sets for melonds_ds, as the app sets them.
const DEFAULTS: &[(&str, &str)] = &[
    ("melonds_network_mode", "disabled"),
    ("melonds_touch_mode", "touch"),
    ("melonds_show_cursor", "disabled"),
    ("melonds_number_of_screen_layouts", "1"),
    ("melonds_screen_gap", "0"),
    ("melonds_mic_input", "silence"),
    ("melonds_show_mic_state", "disabled"),
    ("melonds_show_camera_state", "disabled"),
    ("melonds_show_lid_state", "disabled"),
    ("melonds_show_sensor_reading", "disabled"),
    ("melonds_show_current_layout", "disabled"),
    ("melonds_show_unsupported_features", "disabled"),
];

#[test]
fn melonds_ds_options_frame_layouts_state_touch_and_wifi_switch() {
    let _g = ONE_CORE.lock().unwrap_or_else(|e| e.into_inner());
    let rom = root().join("Showcase/roms/nds/fizzpop.nds");
    let Some(path) = core() else { eprintln!("skip: melonds_ds not built"); return };
    if !rom.exists() { eprintln!("skip: homebrew missing"); return }
    let sys = std::env::temp_dir().join("parlor-melonds-ds-test");
    let _ = std::fs::remove_dir_all(&sys);
    std::fs::create_dir_all(&sys).unwrap();
    let mut h = Host::open(&path, sys.to_str().unwrap(), sys.to_str().unwrap()).expect("open");

    // 1. Boot with Parlor's defaults, stacked layout: the frame is the two screens, 256x384. (This core registers its option list
    // when the game loads, so the catalog is read after.)
    for (k, v) in DEFAULTS { h.set_option(k, v); }
    h.set_option("melonds_screen_layout1", "top-bottom");
    let data = std::fs::read(&rom).unwrap();
    h.load(rom.to_str().unwrap(), &data).expect("load");
    // 2. Every key Parlor sets exists, with a value the core accepts. Wi-Fi is on in the core by default (hence Parlor's explicit "disabled").
    let c = catalog(&h);
    assert_eq!(opt(&c, "melonds_network_mode").unwrap()["default"], "indirect", "the core's own default is Wi-Fi on");
    for (k, v) in DEFAULTS {
        let o = opt(&c, k).unwrap_or_else(|| panic!("core has no option {k}"));
        assert!(has(o, v), "{k} does not accept {v}: {o}");
    }
    for v in ["top-bottom", "left-right"] { assert!(has(opt(&c, "melonds_screen_layout1").unwrap(), v), "layout {v}"); }
    assert!(has(opt(&c, "melonds_network_mode").unwrap(), "indirect") && has(opt(&c, "melonds_network_mode").unwrap(), "disabled"));
    // Direct (libpcap) mode is compiled out of Parlor's build: neither the mode nor its interface option exists.
    assert!(!has(opt(&c, "melonds_network_mode").unwrap(), "direct"), "direct mode must not be offered");
    assert!(opt(&c, "melonds_direct_network_interface").is_none(), "no libpcap interface option");
    // No OpenGL, no JIT in this build.
    assert!(opt(&c, "melonds_jit_enable").is_none(), "no JIT option: JIT is compiled out");
    assert!(opt(&c, "melonds_opengl_resolution").is_none(), "no OpenGL options: OpenGL is compiled out");
    // DNS override: the three community servers are core values; an arbitrary IPv4 is also read (the core parses the value as an address).
    for ip in ["178.62.43.212", "95.217.77.181", "172.104.88.237"] { assert!(has(opt(&c, "melonds_firmware_wfc_dns").unwrap(), ip), "wfc {ip}"); }

    for _ in 0..180 { h.run_frame(); }
    let f = h.take_frame(0).expect("frame");
    assert_eq!((f.width, f.height), (256, 384), "stacked frame");
    let colours = |f: &parlor_host::Frame| f.bgra.chunks_exact(4).map(|p| (p[0], p[1], p[2])).collect::<std::collections::HashSet<_>>().len();
    assert!(colours(&f) >= 8, "homebrew drew something ({} colours)", colours(&f));
    assert!(h.audio_total_frames() > 1000, "audio runs");

    // 3. Side by side, live: the frame becomes 512x192.
    h.set_option("melonds_screen_layout1", "left-right");
    for _ in 0..30 { h.run_frame(); }
    let f = h.take_frame(0).expect("frame");
    assert_eq!((f.width, f.height), (512, 192), "side-by-side frame");
    h.set_option("melonds_screen_layout1", "top-bottom");
    for _ in 0..30 { h.run_frame(); }
    assert_eq!(h.take_frame(0).map(|f| (f.width, f.height)), Some((256, 384)));

    // 4. Save state round trip (what Resume uses): serialize, run, restore, state size is stable.
    let size = h.serialize_size();
    assert!(size > 1_000_000, "state size {size}");
    let snap = h.serialize().expect("serialize");
    assert_eq!(snap.len(), size);
    for _ in 0..60 { h.run_frame(); }
    assert!(h.unserialize(&snap), "unserialize");
    for _ in 0..30 { h.run_frame(); }
    let after = h.serialize().expect("serialize again");
    assert_eq!(after.len(), size);

    // 5. Touch: a stylus press on the bottom screen changes the picture of a program that reacts to it; a press on the top screen
    // does not reach the touch screen. (Pointer coordinates are libretro's -32767..32767 over the whole frame.)
    let before = h.take_frame(0).unwrap();
    h.set_pointer(0, 16000, true); // centre of the bottom screen
    for _ in 0..20 { h.run_frame(); }
    let touched = h.take_frame(0).unwrap();
    h.set_pointer(0, 16000, false);
    for _ in 0..20 { h.run_frame(); }
    assert_ne!(before.bgra, touched.bgra, "a tap on the bottom screen changed the picture");

    // 5b. Fizzpop is a stylus game: a long drag across the touch screen pops bubbles, and the score on the TOP screen (rows 20..60,
    // x 8..120 of the stacked frame) changes from its "0". Nothing is dragged in the control run, so only the stylus can cause it.
    let score_region = |f: &parlor_host::Frame| -> Vec<u8> {
        let w = f.width as usize;
        (20..60).flat_map(|y| f.bgra[(y * w + 8) * 4..(y * w + 120) * 4].to_vec()).collect()
    };
    let idle = { for _ in 0..600 { h.run_frame(); } score_region(&h.take_frame(0).unwrap()) };
    for i in 0..900i32 {
        let x = -30000 + ((i * 520) % 60000);
        let y = 1000 + ((i * 331) % 30000);
        h.set_pointer(x as i16, y as i16, true);
        h.run_frame();
    }
    h.set_pointer(0, 16000, false);
    h.run_frame();
    let dragged = score_region(&h.take_frame(0).unwrap());
    assert_ne!(idle, dragged, "dragging the stylus popped bubbles and changed the score on the top screen");

    // 6. The Wi-Fi switch reaches the running core and the game keeps running (Indirect mode starts libslirp; nothing connects until a
    // game asks). A custom DNS server that is not in the core's list is accepted as a value too.
    h.set_option("melonds_network_mode", "indirect");
    h.set_option("melonds_firmware_wfc_dns", "203.0.113.7");
    for _ in 0..120 { h.run_frame(); }
    let c2 = catalog(&h);
    assert_eq!(opt(&c2, "melonds_network_mode").unwrap()["value"], "indirect");
    assert_eq!(opt(&c2, "melonds_firmware_wfc_dns").unwrap()["value"], "203.0.113.7");
    assert!(h.take_frame(0).is_some());
    h.set_option("melonds_network_mode", "disabled");
    for _ in 0..30 { h.run_frame(); }
    assert_eq!(opt(&catalog(&h), "melonds_network_mode").unwrap()["value"], "disabled");
}

/// Resume in a fresh process (what "Resume where I left off" does): run with `PARLOR_DS_PHASE=save`, then again (a new process) with
/// `PARLOR_DS_PHASE=load`. The second process must draw the saved picture, not a black frame.
/// `PARLOR_DS_PHASE=save cargo test -p parlor-host --test melonds_ds -- --ignored fresh_process_resume`
#[test]
#[ignore]
fn fresh_process_resume() {
    let _g = ONE_CORE.lock().unwrap_or_else(|e| e.into_inner());
    let phase = std::env::var("PARLOR_DS_PHASE").unwrap_or_default();
    let rom = root().join("Showcase/roms/nds/fizzpop.nds");
    let Some(path) = core() else { eprintln!("skip: melonds_ds not built"); return };
    let sys = std::env::temp_dir().join("parlor-melonds-ds-resume");
    std::fs::create_dir_all(&sys).unwrap();
    let state = sys.join("state.bin");
    let hash = |f: &parlor_host::Frame| f.bgra.iter().fold(0xcbf29ce484222325u64, |h, &b| (h ^ b as u64).wrapping_mul(0x100000001b3));
    let mut h = Host::open(&path, sys.to_str().unwrap(), sys.to_str().unwrap()).expect("open");
    for (k, v) in DEFAULTS { h.set_option(k, v); }
    h.set_option("melonds_screen_layout1", "top-bottom");
    h.load(rom.to_str().unwrap(), &std::fs::read(&rom).unwrap()).expect("load");
    match phase.as_str() {
        "save" => {
            for _ in 0..120 { h.run_frame(); }
            h.set_pointer(0, 16000, true);
            for _ in 0..10 { h.run_frame(); }
            h.set_pointer(0, 16000, false);
            for _ in 0..90 { h.run_frame(); } // the game is running now
            let snap = h.serialize().expect("serialize");
            std::fs::write(&state, &snap).unwrap();
            h.run_frame();
            let f = h.take_frame(0).unwrap();
            eprintln!("RESUME saved {} bytes, frame hash {:016x}", snap.len(), hash(&f));
        }
        "load" => {
            let snap = std::fs::read(&state).expect("run the save phase first");
            assert!(h.unserialize(&snap), "unserialize into a fresh process");
            h.run_frame();
            let f = h.take_frame(0).unwrap();
            let colours = f.bgra.chunks_exact(4).map(|p| (p[0], p[1], p[2])).collect::<std::collections::HashSet<_>>().len();
            eprintln!("RESUME restored frame hash {:016x}, {colours} colours", hash(&f));
            assert!(colours >= 8, "a restored game must draw its picture, not a black frame");
        }
        _ => eprintln!("set PARLOR_DS_PHASE=save|load"),
    }
}
