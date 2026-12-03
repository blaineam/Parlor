// SPDX-License-Identifier: AGPL-3.0-or-later
//! Evidence generator for crates/parlor-netplay/data/allowlist.json: runs the netcode sync-test
//! (save, step, load, re-step, byte-compare, every frame) on real cores with the freely licensed ROMs
//! in Showcase/. Prints one `EVIDENCE` line per core. Cores are process-global, hence one test.
use parlor_host::netplay::HostSim;
use parlor_host::Host;
use parlor_netplay::synctest::sync_test;
use std::path::PathBuf;
use std::time::Instant;

fn core(name: &str) -> Option<String> {
    let p = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../build/cores/macosx").join(format!("{name}_libretro.dylib"));
    p.exists().then(|| p.to_string_lossy().into_owned())
}

#[test]
fn sync_test_matrix_on_real_cores() {
    let root = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../Showcase/roms");
    let cases: [(&str, Option<&str>, u32); 8] = [
        ("bumperbash", None, 1200),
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
