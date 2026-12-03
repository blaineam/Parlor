// SPDX-License-Identifier: AGPL-3.0-or-later
//! Native golden hash vectors for the emulator cores that pass the remote-play checks (`same_build` in
//! crates/parlor-netplay/data/allowlist.json). Each vector is the FNV-1a hash of the canonical state
//! (`netplay_cores::canonical`) after every 60th frame of 3600 frames of scripted two-player input, run in the
//! remote-play configuration. It pins determinism across builds: a core update, a patch change or a host change that
//! alters emulation shows up here before it can cause desyncs between two players on different app versions.
//! The cores and ROMs are not in the repository; a missing core or ROM skips its case. Regenerate with
//! PARLOR_WRITE_GOLDEN=1 cargo test --release -p parlor-host --test netplay_golden
use parlor_host::netplay::HostSim;
use parlor_host::Host;
use parlor_netplay::{fnv1a64, Sim};
use std::path::PathBuf;

/// (core, ROM relative to Showcase/roms, or `sp:` StarterPack file, golden file stem)
const CASES: &[(&str, &str, &str)] = &[
    ("fceumm", "nes/rhde.nes", "fceumm-rhde"),
    ("fceumm", "nes/croom.nes", "fceumm-croom"),
    ("clownmdemu", "genesis/FIREBRAWL.bin", "clownmdemu-firebrawl"),
    ("clownmdemu", "genesis/kleleatoms.md", "clownmdemu-kleleatoms"),
    ("stella", "atari2600/2048.bin", "stella-2048"),
    ("stella", "atari2600/cyloid.a26", "stella-cyloid"),
    ("prosystem", "sp:prism-chase.a78", "prosystem-prism-chase"),
    ("gearsystem", "sms/balloon-master.sms", "gearsystem-balloon-master"),
    ("gearsystem", "gg/waternet.gg", "gearsystem-waternet-gg"),
    ("pce_fast", "sp:comet-orbs.pce", "pce_fast-comet-orbs"),
];

#[test]
fn emulator_cores_match_their_native_golden_vectors() {
    let root = PathBuf::from(env!("CARGO_MANIFEST_DIR"));
    let dir = std::env::var("PARLOR_CORE_DIR").map(PathBuf::from).unwrap_or_else(|_| root.join("../../build/cores/macosx"));
    let write = std::env::var_os("PARLOR_WRITE_GOLDEN").is_some();
    for (core, rom, stem) in CASES {
        let path = dir.join(format!("{core}_libretro.dylib"));
        let rp = match rom.strip_prefix("sp:") {
            Some(r) => root.join("../../Apple/Parlor/Resources/StarterPack").join(r),
            None => root.join("../../Showcase/roms").join(rom),
        };
        let Ok(data) = std::fs::read(&rp) else { eprintln!("skip {stem}: no ROM"); continue };
        if !path.exists() { eprintln!("skip {stem}: core not built"); continue; }
        let scratch = std::env::temp_dir().join(format!("parlor-golden-{stem}"));
        let _ = std::fs::remove_dir_all(&scratch);
        std::fs::create_dir_all(&scratch).unwrap();
        let sd = scratch.to_string_lossy().into_owned();
        let mut h = Host::open(&path.to_string_lossy(), &sd, &sd).expect("open");
        h.enter_netplay_mode();
        h.load(&rp.to_string_lossy(), &data).expect("load");
        let mut sim = HostSim(&mut h);
        let (mut got, mut raw, mut canon) = (Vec::new(), Vec::new(), Vec::new());
        for f in 0..3600u32 {
            sim.step(&parlor_netplay::golden_inputs(f, 2), false);
            if f % 60 == 59 {
                raw.clear();
                canon.clear();
                assert!(sim.save(&mut raw));
                sim.canonical(&raw, &mut canon);
                got.push(format!("{:016x}", fnv1a64(&canon)));
            }
        }
        let file = root.join(format!("tests/golden/{stem}.json"));
        if write {
            std::fs::create_dir_all(file.parent().unwrap()).unwrap();
            std::fs::write(&file, serde_json::to_string(&got).unwrap() + "\n").unwrap();
        }
        let want: Vec<String> = serde_json::from_str(&std::fs::read_to_string(&file).unwrap_or_else(|_| panic!("missing golden file {stem}; run with PARLOR_WRITE_GOLDEN=1"))).unwrap();
        assert_eq!(got, want, "{core} on {rom} drifted from its golden vector");
        drop(sim);
        drop(h); // closes the core before the next case (same library may reopen: its state is reset by load)
    }
}
