// SPDX-License-Identifier: AGPL-3.0-or-later
//! Evidence generator for crates/parlor-netplay/data/allowlist.json: runs the netcode sync-test
//! (save, step, load, re-step, byte-compare, every frame) on real cores with the freely licensed ROMs
//! in Showcase/. Prints one `EVIDENCE` line per core. Cores are process-global, hence one test.
use parlor_host::netplay::HostSim;
use parlor_host::Host;
use parlor_netplay::synctest::sync_test;
use std::path::PathBuf;
use std::time::Instant;

/// Cores are process-global: serialize the tests in this file.
static CORE_LOCK: std::sync::Mutex<()> = std::sync::Mutex::new(());

fn core(name: &str) -> Option<String> {
    // PARLOR_CORE_DIR points the same tests at another platform's cores (build/cores/iphonesimulator, run inside the simulator).
    let dir = std::env::var("PARLOR_CORE_DIR").map(PathBuf::from).unwrap_or_else(|_| PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../build/cores/macosx"));
    // The desktop CI points PARLOR_CORE_DIR at the Windows and Linux builds: the same vectors then check those builds against the Apple ones.
    let ext = if cfg!(windows) { "dll" } else if cfg!(target_os = "macos") { "dylib" } else { "so" };
    let p = dir.join(format!("{name}_libretro.{ext}"));
    p.exists().then(|| p.to_string_lossy().into_owned())
}

#[test]
fn sync_test_matrix_on_real_cores() {
    let _g = CORE_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let root = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../Showcase/roms");
    let cases: [(&str, Option<&str>, u32); 11] = [
        ("bumperbash", None, 1200),
        ("sliceshowdown", None, 1200),
        ("pizzapuck", None, 1200),
        ("toppingpanic", None, 1200),
        ("fceumm", Some("nes/rhde.nes"), 600),
        ("mgba", Some("gb/tobu.gb"), 600),
        ("mgba", Some("gba/the-hat-chooses-the-wizard.gba"), 600),
        ("stella", Some("atari2600/2048.bin"), 600),
        ("genesis_plus_gx", Some("genesis/FIREBRAWL.bin"), 600),
        ("bsnes", Some("snes/none.sfc"), 300),
        ("pcsx_rearmed", None, 0),
    ];
    let mut ran = 0;
    for (name, rom, frames) in cases {
        let Some(path) = core(name) else { eprintln!("skip {name}: not built"); continue };
        let data = match rom { Some(r) => match std::fs::read(root.join(r)) { Ok(d) => d, Err(_) => { eprintln!("skip {name}: no {r}"); continue } }, None => vec![] };
        if frames == 0 { continue; }
        let mut h = Host::open(&path, "/tmp", "/tmp").expect("open");
        let rom_path = rom.map(|r| root.join(r).to_string_lossy().into_owned()).unwrap_or_default();
        if h.load(&rom_path, &data).is_err() { eprintln!("skip {name}: load failed"); continue; }
        for _ in 0..30 { h.run_frame(); } // past boot
        let size = h.serialize_size();
        let t = Instant::now();
        let mut rng = 0x2545F4914F6CDD1Du64;
        let res = sync_test(&mut HostSim(&mut h), frames, |f| {
            rng ^= rng << 13; rng ^= rng >> 7; rng ^= rng << 17;
            vec![if f % 7 < 3 { ((rng >> 8) & 0x0FFF) as u16 } else { 0 }, 0]
        });
        let ms = t.elapsed().as_secs_f64() * 1000.0 / frames as f64;
        match res {
            Ok(r) => println!("EVIDENCE {name} {} PASS frames={} state={}B ms_per_synctest_frame={ms:.2}", rom.unwrap_or("(no content)"), r.frames, r.state_bytes),
            Err(e) => println!("EVIDENCE {name} {} FAIL state={size}B {e}", rom.unwrap_or("(no content)")),
        }
        ran += 1;
    }
    assert!(ran > 0 || core("bumperbash").is_none());
}

/// Golden-vector parity: the native macOS build of Bumper Bash must hash exactly like the WASM build
/// (crates/parlor-netplay-web, checked by web/parity.mjs against the same file). Regenerate with
/// PARLOR_WRITE_GOLDEN=1. This is the cross-architecture evidence behind the allow-list's `verified` status.
#[test]
fn bumperbash_native_matches_golden_vector() {
    let _g = CORE_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let Some(path) = core("bumperbash") else {
        // The desktop CI sets PARLOR_REQUIRE: a missing core there is a failure, not a pass by skipping.
        assert!(std::env::var_os("PARLOR_REQUIRE").is_none(), "bumperbash was not built");
        eprintln!("skip: bumperbash not built");
        return;
    };
    let tmp = std::env::temp_dir().to_string_lossy().into_owned();
    let mut h = Host::open(&path, &tmp, &tmp).expect("open");
    h.load("", &[]).expect("load");
    let mut sim = HostSim(&mut h);
    let mut got = Vec::new();
    let mut buf = Vec::new();
    for f in 0..3600u32 {
        parlor_netplay::Sim::step(&mut sim, &parlor_netplay::golden_inputs(f, 4), false);
        if f % 60 == 59 {
            buf.clear();
            parlor_netplay::Sim::save(&sim, &mut buf);
            got.push(format!("{:016x}", parlor_netplay::fnv1a64(&buf)));
        }
    }
    let file = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../parlor-netplay-web/golden/bumperbash.json");
    if std::env::var_os("PARLOR_WRITE_GOLDEN").is_some() {
        std::fs::write(&file, serde_json::to_string(&got).unwrap() + "\n").unwrap();
    }
    let want: Vec<String> = serde_json::from_str(&std::fs::read_to_string(&file).expect("golden file")).unwrap();
    assert_eq!(got, want, "native Bumper Bash drifted from the golden vector");
    println!("PARITY bumperbash {} hashes of 3600 frames x 4 players match the Apple and WASM vector", got.len());
}

/// Golden hash vectors for the Parlor Arcade originals (3600 frames x 4 players, one hash per second of
/// play). Guards native determinism across builds and is the file a future WASM parity run must match.
/// Regenerate with PARLOR_WRITE_GOLDEN=1.
#[test]
fn parlor_arcade_native_matches_golden_vectors() {
    let _g = CORE_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    for name in ["sliceshowdown", "pizzapuck", "toppingpanic"] {
        let Some(path) = core(name) else {
            assert!(std::env::var_os("PARLOR_REQUIRE").is_none(), "{name} was not built");
            eprintln!("skip: {name} not built");
            continue;
        };
        let tmp = std::env::temp_dir().to_string_lossy().into_owned();
        let mut h = Host::open(&path, &tmp, &tmp).expect("open");
        h.load("", &[]).expect("load");
        let mut sim = HostSim(&mut h);
        let mut got = Vec::new();
        let mut buf = Vec::new();
        for f in 0..3600u32 {
            parlor_netplay::Sim::step(&mut sim, &parlor_netplay::golden_inputs(f, 4), false);
            if f % 60 == 59 {
                buf.clear();
                parlor_netplay::Sim::save(&sim, &mut buf);
                got.push(format!("{:016x}", parlor_netplay::fnv1a64(&buf)));
            }
        }
        let file = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join(format!("tests/golden/{name}.json"));
        if std::env::var_os("PARLOR_WRITE_GOLDEN").is_some() {
            std::fs::create_dir_all(file.parent().unwrap()).unwrap();
            std::fs::write(&file, serde_json::to_string(&got).unwrap() + "\n").unwrap();
        }
        let want: Vec<String> = serde_json::from_str(&std::fs::read_to_string(&file).expect("golden file")).unwrap();
        assert_eq!(got, want, "native {name} drifted from its golden vector");
    }
}
