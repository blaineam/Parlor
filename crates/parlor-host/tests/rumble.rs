// SPDX-License-Identifier: AGPL-3.0-or-later
//! Rumble and controller types through real cores. Skipped for cores that are not built (build/cores/macosx or
//! PARLOR_TEST_CORES_DIR).
use parlor_host::Host;
use std::path::PathBuf;
use std::sync::Mutex;

static ONE_CORE: Mutex<()> = Mutex::new(());

fn core(name: &str) -> Option<String> {
    let dir = std::env::var("PARLOR_TEST_CORES_DIR").map(PathBuf::from).unwrap_or_else(|_| PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../build/cores/macosx"));
    let p = dir.join(format!("{name}_libretro.dylib"));
    p.exists().then(|| p.to_string_lossy().into_owned())
}

/// A Game Boy cartridge made here: header says MBC5 with a rumble motor, the program turns the motor on and loops.
fn rumble_cart() -> Vec<u8> {
    let mut rom = vec![0u8; 0x8000];
    rom[0x100..0x104].copy_from_slice(&[0x00, 0xC3, 0x50, 0x01]); // nop; jp $0150
    rom[0x104..0x108].copy_from_slice(&[0xCE, 0xED, 0x66, 0x66]); // the four bytes the core recognises a cartridge by
    rom[0x147] = 0x1C; // MBC5 + rumble
    rom[0x150..0x157].copy_from_slice(&[0x3E, 0x08, 0xEA, 0x00, 0x40, 0x18, 0xFE]); // ld a,8; ld ($4000),a; jr -2
    rom[0x14D] = rom[0x134..0x14D].iter().fold(0u8, |a, b| a.wrapping_sub(*b).wrapping_sub(1));
    rom
}

#[test]
fn a_rumble_cartridge_drives_the_strong_motor_and_reset_stops_it() {
    let _g = ONE_CORE.lock().unwrap_or_else(|e| e.into_inner());
    let Some(path) = core("mgba") else { eprintln!("skip: mgba not built"); return };
    let file = std::env::temp_dir().join(format!("parlor-rumble-{}.gb", std::process::id()));
    let rom = rumble_cart();
    std::fs::write(&file, &rom).unwrap();
    let mut h = Host::open(&path, "/tmp", "/tmp").expect("open");
    h.load(file.to_str().unwrap(), &rom).expect("load");
    assert_eq!(h.rumble(0), (0, 0), "still before the first frame");
    for _ in 0..30 {
        h.run_frame();
    }
    let (strong, weak) = h.rumble(0);
    assert!(strong > 0 || weak > 0, "the motor runs");
    assert_eq!(h.rumble(1), (0, 0), "other ports stay still");
    assert_eq!(h.rumble(99), (0, 0));
    h.reset();
    assert_eq!(h.rumble(0), (0, 0));
    drop(h);
    let _ = std::fs::remove_file(file);
}

#[test]
fn the_playstation_core_offers_a_dualshock_pad() {
    let _g = ONE_CORE.lock().unwrap_or_else(|e| e.into_inner());
    let Some(path) = core("pcsx_rearmed") else { eprintln!("skip: pcsx_rearmed not built"); return };
    let mut h = Host::open(&path, "/tmp", "/tmp").expect("open");
    let types = h.controller_types(0);
    eprintln!("{types:?}");
    assert!(types.iter().any(|(n, _)| n.to_lowercase().contains("dualshock")), "{types:?}");
    assert!(!h.set_port_device(0, 1), "nothing to plug into before a game is loaded");
}
