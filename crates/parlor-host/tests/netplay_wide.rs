// SPDX-License-Identifier: AGPL-3.0-or-later
//! Wide sync-test matrix: every emulator core we build, on every freely licensed homebrew ROM we have.
//! `PARLOR_MATRIX_ONLY=mgba,stella` limits cores; `PARLOR_MATRIX_FRAMES=n` overrides the frame count;
//! `PARLOR_CORE_DIR=path` points at another core directory (default build/cores/macosx).
//! Prints `EVIDENCE <core> <rom> PASS|FAIL ...` lines. Cores are process-global, so this is one test.
//! Run: cargo test --release -p parlor-host --test netplay_wide -- --ignored --nocapture
use parlor_host::netplay::HostSim;
use parlor_host::Host;
use parlor_netplay::synctest::{sync_test_with, ReloadCheck};
use std::path::PathBuf;
use std::time::Instant;

#[test]
#[ignore = "wide evidence run (slow); see the module comment"]
fn sync_test_wide_matrix() {
    let showcase = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../Showcase/roms");
    let starter = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../Apple/Parlor/Resources/StarterPack");
    let only: Vec<String> = std::env::var("PARLOR_MATRIX_ONLY").map(|s| s.split(',').map(str::to_string).collect()).unwrap_or_default();
    let frames_override: Option<u32> = std::env::var("PARLOR_MATRIX_FRAMES").ok().and_then(|s| s.parse().ok());
    let dir = std::env::var("PARLOR_CORE_DIR").map(PathBuf::from).unwrap_or_else(|_| PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../build/cores/macosx"));
    // (core, rom). `sp:` = Apple/Parlor/Resources/StarterPack, otherwise Showcase/roms.
    let cases: Vec<(&str, &str)> = vec![
        ("mgba", "gb/tobu.gb"), ("mgba", "gb/libbet.gb"), ("mgba", "gb/big2small.gb"), ("mgba", "gb/dawn-will-come.gb"), ("mgba", "gb/royal-game-of-ur.gb"), ("mgba", "gb/tobudx.gb"), ("mgba", "gbc/waternet.gbc"),
        ("mgba", "gbc/geometrix.gbc"), ("mgba", "gbc/ucity.gbc"),
        ("mgba", "gba/the-hat-chooses-the-wizard.gba"), ("mgba", "gba/grimlight.gba"),
        ("fceumm", "nes/rhde.nes"), ("fceumm", "nes/annalog.nes"), ("fceumm", "nes/croom.nes"),
        ("fceumm", "nes/thwaite128.nes"), ("fceumm", "nes/zorchen-runner.nes"), ("fceumm", "nes/robotfindskitten.nes"),
        ("clownmdemu", "genesis/FIREBRAWL.bin"), ("clownmdemu", "genesis/kleleatoms.md"), ("clownmdemu", "genesis/royal-game-of-ur.md"),
        ("genesis_plus_gx", "genesis/FIREBRAWL.bin"), ("genesis_plus_gx", "genesis/kleleatoms.md"), ("genesis_plus_gx", "genesis/royal-game-of-ur.md"),
        ("blastem", "genesis/FIREBRAWL.bin"),
        ("bsnes", "snes/gothicvania.sfc"), ("bsnes", "sp:nebula-orbs.sfc"), ("mesens", "snes/gothicvania.sfc"),
        ("stella", "atari2600/2048.bin"), ("stella", "atari2600/cyloid.a26"), ("stella", "atari2600/pong.a26"),
        ("stella2023", "atari2600/2048.bin"), ("stella2023", "atari2600/cyloid.a26"),
        ("prosystem", "sp:prism-chase.a78"),
        ("gearsystem", "sms/balloon-master.sms"), ("gearsystem", "sms/waternet.sms"), ("gearsystem", "gg/waternet.gg"),
        ("smsplus", "sms/balloon-master.sms"),
        ("pce_fast", "sp:comet-orbs.pce"), ("mednafen_pce_fast", "sp:comet-orbs.pce"),
        ("handy", "sp:lantern-drift.lnx"), ("mednafen_lynx", "sp:lantern-drift.lnx"),
        ("mupen64plus_next", "n64/glimmer-dash.z64"), ("ppsspp", "psp/glimmer-dash.PBP"), ("melonds", "nds/glimmer-dash.nds"),
        ("pcsx_rearmed", "psx/glimmer-dash.iso"),
    ];
    for (name, rom) in cases {
        if !only.is_empty() && !only.iter().any(|o| o == name) { continue; }
        let path = dir.join(format!("{name}_libretro.dylib"));
        if !path.exists() { eprintln!("skip {name}: not built"); continue; }
        let rp = match rom.strip_prefix("sp:") { Some(r) => starter.join(r), None => showcase.join(rom) };
        let Ok(data) = std::fs::read(&rp) else { eprintln!("skip {name}: no {rom}"); continue };
        let scratch = std::env::temp_dir().join(format!("parlor-matrix-{name}"));
        let _ = std::fs::remove_dir_all(&scratch);
        std::fs::create_dir_all(&scratch).unwrap();
        let sd = scratch.to_string_lossy().into_owned();
        let mut h = Host::open(&path.to_string_lossy(), &sd, &sd).expect("open");
        if std::env::var_os("PARLOR_SOLO").is_none() { h.enter_netplay_mode(); }
        apply_env_opts(&h);
        if h.load(&rp.to_string_lossy(), &data).is_err() { println!("EVIDENCE {name} {rom} LOADFAIL"); continue; }
        for _ in 0..120 { h.run_frame(); }
        let frames = frames_override.unwrap_or(600);
        let size = h.serialize_size();
        let t = Instant::now();
        let mut rng = 0x2545F4914F6CDD1Du64;
        let check = if parlor_host::netplay_cores::reload_must_be_exact(&h.name) { ReloadCheck::Exact } else { ReloadCheck::ReplayOnly };
        let res = sync_test_with(&mut HostSim(&mut h), frames, check, |f| {
            rng ^= rng << 13; rng ^= rng >> 7; rng ^= rng << 17;
            vec![if f % 7 < 3 { ((rng >> 8) & 0x0FFF) as u16 } else { 0 }, 0]
        });
        let ms = t.elapsed().as_secs_f64() * 1000.0 / frames as f64;
        match res {
            Ok(r) => println!("EVIDENCE {name} {rom} PASS frames={} state={}B ms_per_synctest_frame={ms:.2}{}", r.frames, r.state_bytes, if r.reload_inexact_frames > 0 { format!(" reload_inexact_frames={} (replay exact)", r.reload_inexact_frames) } else { String::new() }),
            Err(e) => println!("EVIDENCE {name} {rom} FAIL state={size}B {e}"),
        }
    }
}

/// `PARLOR_OPTS="key=value,key=value"`: core options applied before the content loads (what netplay would force).
fn apply_env_opts(h: &Host) {
    if let Ok(o) = std::env::var("PARLOR_OPTS") {
        for kv in o.split(',').filter(|s| !s.is_empty()) {
            if let Some((k, v)) = kv.split_once('=') { h.set_option(k, v); }
        }
    }
}

fn ranges(a: &[u8], b: &[u8]) -> String {
    let mut out = Vec::new();
    let n = a.len().min(b.len());
    let mut i = 0;
    while i < n {
        if a[i] != b[i] {
            let s = i;
            while i < n && (a[i] != b[i] || (i + 1 < n && a[i + 1] != b[i + 1])) { i += 1; }
            out.push(format!("{s}..{i}"));
            if out.len() >= 40 { out.push("...".into()); break; }
        } else { i += 1; }
    }
    if a.len() != b.len() { out.push(format!("len {} vs {}", a.len(), b.len())); }
    out.join(" ")
}

/// Diagnostic: `PARLOR_DIAG=core:rom-path-relative-to-Showcase/roms` prints the differing byte ranges of the
/// two sync-test comparisons (load(save()) and re-run) for a few frames after boot.
#[test]
#[ignore = "diagnostic"]
fn diag_diff_ranges() {
    let Ok(spec) = std::env::var("PARLOR_DIAG") else { return };
    let (name, rom) = spec.split_once(':').unwrap();
    let showcase = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../Showcase/roms");
    let starter = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../Apple/Parlor/Resources/StarterPack");
    let dir = std::env::var("PARLOR_CORE_DIR").map(PathBuf::from).unwrap_or_else(|_| PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../build/cores/macosx"));
    let path = dir.join(format!("{name}_libretro.dylib"));
    let rp = match rom.strip_prefix("sp:") { Some(r) => starter.join(r), None => showcase.join(rom) };
    let data = std::fs::read(&rp).unwrap();
    let scratch = std::env::temp_dir().join(format!("parlor-diag-{name}"));
    let _ = std::fs::remove_dir_all(&scratch);
    std::fs::create_dir_all(&scratch).unwrap();
    let sd = scratch.to_string_lossy().into_owned();
    let mut h = Host::open(&path.to_string_lossy(), &sd, &sd).unwrap();
    if std::env::var_os("PARLOR_SOLO").is_none() { h.enter_netplay_mode(); }
    apply_env_opts(&h);
    h.load(&rp.to_string_lossy(), &data).unwrap();
    let boot: u32 = std::env::var("PARLOR_DIAG_BOOT").ok().and_then(|s| s.parse().ok()).unwrap_or(0);
    for _ in 0..boot { h.run_frame(); }
    let nf: u32 = std::env::var("PARLOR_DIAG_FRAMES").ok().and_then(|s| s.parse().ok()).unwrap_or(6);
    let mut union_load = std::collections::BTreeSet::new();
    let mut union_rerun = std::collections::BTreeSet::new();
    let mut rng = 0x2545F4914F6CDD1Du64;
    for f in 0..nf {
        rng ^= rng << 13; rng ^= rng >> 7; rng ^= rng << 17;
        let mut m = if f % 7 < 3 { ((rng >> 8) & 0x0FFF) as u16 } else { 0 };
        if let Ok(v) = std::env::var("PARLOR_DIAG_INPUT") { m = v.parse().unwrap(); }
        h.set_input(0, m, 0, 0, 0, 0);
        if std::env::var_os("PARLOR_DIAG_P2").is_some() { rng ^= rng << 13; rng ^= rng >> 7; rng ^= rng << 17; h.set_input(1, if f % 5 < 2 { ((rng >> 8) & 0x0FFF) as u16 } else { 0 }, 0, 0, 0, 0); }
        let a = h.serialize().unwrap();
        h.run_frame();
        let b = h.serialize().unwrap();
        assert!(h.unserialize(&a));
        let c = h.serialize().unwrap();
        h.run_frame();
        let d = h.serialize().unwrap();
        for i in 0..a.len().min(c.len()) { if a[i] != c[i] { union_load.insert(i); } }
        for i in 0..b.len().min(d.len()) { if b[i] != d[i] { union_rerun.insert(i); } }
        if let Ok(lo) = std::env::var("PARLOR_DIAG_SHOWFROM") { let lo: usize = lo.parse().unwrap(); if ranges(&b, &d).split(' ').filter_map(|r| r.split("..").next()?.parse::<usize>().ok()).any(|x| x >= lo) { println!("DIAG frame {f}: rerun [{}] input {m:#x}", ranges(&b, &d)); } }
        if std::env::var("PARLOR_DIAG_DUMP").is_ok() {
            let mut shown = 0;
            let mut i = 0;
            while i + 4 <= b.len().min(d.len()) && shown < 24 {
                if b[i..i + 4] != d[i..i + 4] && (std::env::var("PARLOR_DIAG_DUMP").unwrap() == "all" || i < 0x130 || i >= 0x200) {
                    let w = |x: &[u8]| u32::from_le_bytes([x[i], x[i + 1], x[i + 2], x[i + 3]]);
                    println!("DIAG   f{f} @{i:#x}: before-first {:#010x} second {:#010x} (state a {:#010x})", w(&b), w(&d), w(&a));
                    shown += 1;
                    i += 4;
                    // also show the load(save()) comparison
                    if a[i - 4..i] != c[i - 4..i] { let w2 = |x: &[u8]| u32::from_le_bytes([x[i - 4], x[i - 3], x[i - 2], x[i - 1]]); println!("DIAG     load: a {:#010x} c {:#010x}", w2(&a), w2(&c)); }
                } else { i += 4; }
            }
        }
        if let Ok(r) = std::env::var("PARLOR_DIAG_HEX") { let (lo, hi) = r.split_once('-').unwrap(); let (lo, hi) = (usize::from_str_radix(lo, 16).unwrap(), usize::from_str_radix(hi, 16).unwrap()); if f == std::env::var("PARLOR_DIAG_HEXF").ok().and_then(|s| s.parse().ok()).unwrap_or(1) { println!("DIAG hex a {:02x?}", &a[lo..hi]); println!("DIAG hex c {:02x?}", &c[lo..hi]); println!("DIAG hex b {:02x?}", &b[lo..hi]); println!("DIAG hex d {:02x?}", &d[lo..hi]); } }
        if nf <= 8 { println!("DIAG frame {f}: size {} load(save()): [{}]  rerun: [{}]", a.len(), ranges(&a, &c), ranges(&b, &d)); }
    }
    let fmt = |u: &std::collections::BTreeSet<usize>| {
        let mut out: Vec<String> = Vec::new();
        let mut it = u.iter().peekable();
        while let Some(&s) = it.next() {
            let mut e = s;
            while let Some(&&n) = it.peek() { if n <= e + 8 { e = n; it.next(); } else { break; } }
            out.push(if s == e { format!("{s:#x}") } else { format!("{s:#x}-{e:#x}") });
        }
        out.join(" ")
    };
    println!("DIAG UNION over {nf} frames: load(save()) [{}]", fmt(&union_load));
    println!("DIAG UNION over {nf} frames: rerun [{}]", fmt(&union_rerun));
}
