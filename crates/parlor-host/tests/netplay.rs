// SPDX-License-Identifier: AGPL-3.0-or-later
//! Real two-process netplay on the real Bumper Bash core. libretro cores are process-global, so each
//! peer is its own `np_peer` process; this test is the relay: it routes their messages with injected
//! latency, jitter and loss (ordered stream like a WebSocket: loss costs a retransmit delay).
//! Skipped if the core has not been built (Cores/bumperbash/build.sh macosx).
use std::collections::{BTreeMap, BinaryHeap};
use std::io::{BufRead, BufReader, Write};
use std::path::PathBuf;
use std::process::{Child, ChildStdin, Command, Stdio};
use std::sync::mpsc;
use std::time::{Duration, Instant};

fn core_named(name: &str) -> Option<String> {
    let p = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../build/cores/macosx").join(format!("{name}_libretro.dylib"));
    p.exists().then(|| p.to_string_lossy().into_owned())
}
fn core() -> Option<String> {
    let p = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../build/cores/macosx/bumperbash_libretro.dylib");
    p.exists().then(|| p.to_string_lossy().into_owned())
}

struct Peer { args: Vec<String>, spawn_ms: u64 }
struct Model { latency_ms: f64, jitter_ms: f64, loss: f64, rto_ms: f64 }

struct Rng(u64);
impl Rng {
    fn unit(&mut self) -> f64 {
        self.0 ^= self.0 << 13; self.0 ^= self.0 >> 7; self.0 ^= self.0 << 17;
        (self.0 >> 11) as f64 / (1u64 << 53) as f64
    }
}

#[derive(PartialEq, Eq, PartialOrd, Ord)]
struct Pending { at: std::cmp::Reverse<u64>, seq: u64, to: usize, from: usize, text: String }

fn run(peers: Vec<Peer>, m: Model, seed: u64) -> Vec<serde_json::Value> {
    run_core("bumperbash", peers, m, seed)
}

fn run_core(name: &str, peers: Vec<Peer>, m: Model, seed: u64) -> Vec<serde_json::Value> {
    let core = core_named(name).unwrap();
    let t0 = Instant::now();
    let ms = || t0.elapsed().as_millis() as u64;
    let (tx, rx) = mpsc::channel::<(usize, String)>();
    let mut children: Vec<Option<(Child, ChildStdin)>> = peers.iter().map(|_| None).collect();
    let mut reports: Vec<Option<serde_json::Value>> = peers.iter().map(|_| None).collect();
    let mut heap: BinaryHeap<Pending> = BinaryHeap::new();
    let mut last: BTreeMap<(usize, usize), u64> = BTreeMap::new();
    let (mut rng, mut seq) = (Rng(seed | 1), 0u64);
    while reports.iter().any(|r| r.is_none()) {
        assert!(ms() < 90_000, "netplay scenario timed out");
        for (i, p) in peers.iter().enumerate() {
            if children[i].is_none() && ms() >= p.spawn_ms {
                let mut c = Command::new(env!("CARGO_BIN_EXE_np_peer")).args(["--core", &core]).args(&p.args)
                    .stdin(Stdio::piped()).stdout(Stdio::piped()).stderr(Stdio::inherit()).spawn().unwrap();
                let stdin = c.stdin.take().unwrap();
                let out = c.stdout.take().unwrap();
                let tx = tx.clone();
                std::thread::spawn(move || { for l in BufReader::new(out).lines().map_while(Result::ok) { let _ = tx.send((i, l)); } });
                children[i] = Some((c, stdin));
            }
        }
        if let Ok((from, line)) = rx.recv_timeout(Duration::from_millis(1)) {
            let parts: Vec<&str> = line.splitn(3, '\t').collect();
            match parts[0] {
                "REPORT" => reports[from] = Some(serde_json::from_str(parts[1]).unwrap()),
                "OUT" => {
                    let targets: Vec<usize> = if parts[1] == "*" { (0..peers.len()).filter(|&j| j != from).collect() } else { vec![parts[1].parse().unwrap()] };
                    for to in targets {
                        let mut d = m.latency_ms + m.jitter_ms * rng.unit();
                        if rng.unit() < m.loss { d += m.rto_ms; }
                        let mut at = ms() + d as u64;
                        at = at.max(*last.get(&(from, to)).unwrap_or(&0));
                        last.insert((from, to), at);
                        seq += 1;
                        heap.push(Pending { at: std::cmp::Reverse(at), seq: u64::MAX - seq, to, from, text: parts[2].to_string() });
                    }
                }
                _ => {}
            }
        }
        while heap.peek().is_some_and(|p| p.at.0 <= ms()) {
            let p = heap.pop().unwrap();
            if let Some(Some((_, stdin))) = children.get_mut(p.to) { let _ = writeln!(stdin, "{}\t{}", p.from, p.text); let _ = stdin.flush(); }
        }
    }
    for c in children.iter_mut().flatten() { let _ = c.0.wait(); }
    reports.into_iter().map(|r| r.unwrap()).collect()
}

fn hashes(r: &serde_json::Value) -> BTreeMap<u32, String> {
    r["hashes"].as_object().unwrap().iter().map(|(k, v)| (k.parse().unwrap(), v.as_str().unwrap().to_string())).collect()
}
fn disagreements(a: &serde_json::Value, b: &serde_json::Value, from: u32) -> (usize, usize) {
    let (ha, hb) = (hashes(a), hashes(b));
    let common: Vec<_> = ha.keys().filter(|k| **k >= from && hb.contains_key(k)).collect();
    (common.iter().filter(|k| ha[k] != hb[k]).count(), common.len())
}
fn args(v: &[&str]) -> Vec<String> { v.iter().map(|s| s.to_string()).collect() }

#[test]
fn bumperbash_two_processes_rollback_with_latency_jitter_and_loss() {
    if core().is_none() { eprintln!("skip: bumperbash not built"); return; }
    let reps = run(
        vec![Peer { args: args(&["--slots", "2", "--local", "0", "--frames", "900", "--seed", "11"]), spawn_ms: 0 },
             Peer { args: args(&["--slots", "2", "--local", "1", "--frames", "900", "--seed", "22"]), spawn_ms: 0 }],
        Model { latency_ms: 45.0, jitter_ms: 30.0, loss: 0.04, rto_ms: 200.0 }, 5);
    for r in &reps { assert!(r["frame"].as_u64().unwrap() >= 900 && !r["failed"].as_bool().unwrap(), "{r}"); }
    let (bad, n) = disagreements(&reps[0], &reps[1], 0);
    assert!(n >= 20, "compared {n} hashes");
    assert_eq!(bad, 0, "state hashes diverged: {} / {}", reps[0]["events"], reps[1]["events"]);
    assert!(reps[0]["rollbacks"].as_u64().unwrap() + reps[1]["rollbacks"].as_u64().unwrap() > 0, "link should force rollbacks");
    assert_eq!(reps[0]["desyncs"].as_u64().unwrap() + reps[1]["desyncs"].as_u64().unwrap(), 0);
    eprintln!("bumperbash 2p: rollbacks {}/{} max depth {} stalls {} state {} B, {} msgs/{} B out",
        reps[0]["rollbacks"], reps[1]["rollbacks"], reps[0]["max_rollback"], reps[0]["stall_ticks"], reps[0]["state_bytes"], reps[0]["msgs_out"], reps[0]["bytes_out"]);
}

#[test]
fn bumperbash_forced_desync_is_detected_and_resynced() {
    if core().is_none() { eprintln!("skip: bumperbash not built"); return; }
    let reps = run(
        vec![Peer { args: args(&["--slots", "2", "--local", "0", "--frames", "1000", "--seed", "3"]), spawn_ms: 0 },
             Peer { args: args(&["--slots", "2", "--local", "1", "--frames", "1000", "--seed", "4", "--corrupt-at", "300"]), spawn_ms: 0 }],
        Model { latency_ms: 20.0, jitter_ms: 8.0, loss: 0.0, rto_ms: 100.0 }, 9);
    let ev1 = reps[1]["events"].to_string();
    assert!(ev1.contains("Desync"), "guest must detect divergence: {ev1}");
    assert!(ev1.contains("Resynced"), "guest must resync from the host: {ev1}");
    assert_eq!(reps[1]["resyncs"].as_u64().unwrap(), 1);
    let (bad, n) = disagreements(&reps[0], &reps[1], 600);
    assert!(n >= 5 && bad == 0, "after resync hashes agree ({bad} bad of {n})");
}

#[test]
fn bumperbash_spectator_joins_mid_match_via_snapshot() {
    if core().is_none() { eprintln!("skip: bumperbash not built"); return; }
    let reps = run(
        vec![Peer { args: args(&["--slots", "2", "--local", "0", "--frames", "1100", "--seed", "5"]), spawn_ms: 0 },
             Peer { args: args(&["--slots", "2", "--local", "1", "--frames", "1100", "--seed", "6"]), spawn_ms: 0 },
             Peer { args: args(&["--slots", "2", "--spectator", "--frames", "700"]), spawn_ms: 5_000 }],
        Model { latency_ms: 20.0, jitter_ms: 8.0, loss: 0.0, rto_ms: 100.0 }, 13);
    assert!(reps[2]["synced"].as_bool().unwrap(), "spectator got host state: {}", reps[2]["events"]);
    assert!(reps[2]["resyncs"].as_u64().unwrap() >= 1);
    let (bad, n) = disagreements(&reps[0], &reps[2], 0);
    assert!(n >= 5 && bad == 0, "spectator hashes match ({bad} bad of {n})");
}

/// The Parlor Arcade originals (Cores/kit): same two-process soak with 45 ms + 30 ms jitter and 4 % loss.
#[test]
fn parlor_arcade_cores_survive_two_process_rollback_soak() {
    for name in ["sliceshowdown", "pizzapuck", "toppingpanic"] {
        if core_named(name).is_none() { eprintln!("skip: {name} not built"); continue; }
        let reps = run_core(name,
            vec![Peer { args: args(&["--slots", "2", "--local", "0", "--frames", "900", "--seed", "11"]), spawn_ms: 0 },
                 Peer { args: args(&["--slots", "2", "--local", "1", "--frames", "900", "--seed", "22"]), spawn_ms: 0 }],
            Model { latency_ms: 45.0, jitter_ms: 30.0, loss: 0.04, rto_ms: 200.0 }, 5);
        for r in &reps { assert!(r["frame"].as_u64().unwrap() >= 900 && !r["failed"].as_bool().unwrap(), "{name}: {r}"); }
        let (bad, n) = disagreements(&reps[0], &reps[1], 0);
        assert!(n >= 20, "{name}: compared {n} hashes");
        assert_eq!(bad, 0, "{name}: state hashes diverged: {} / {}", reps[0]["events"], reps[1]["events"]);
        assert_eq!(reps[0]["desyncs"].as_u64().unwrap() + reps[1]["desyncs"].as_u64().unwrap(), 0, "{name}");
        eprintln!("EVIDENCE {name} soak 900f 45ms+30ms jitter 4% loss: rollbacks {}/{} max depth {} state {} B, 0 disagreements of {n}",
            reps[0]["rollbacks"], reps[1]["rollbacks"], reps[0]["max_rollback"], reps[0]["state_bytes"]);
    }
}

/// Real emulator cores on the freely licensed homebrew ROMs: two processes, 45 ms + 30 ms jitter, 4 % loss,
/// forced rollbacks. `PARLOR_SOAK_ONLY=mgba,stella` limits the cores, `PARLOR_SOAK_FRAMES` sets the length.
/// Prints `EVIDENCE soak ...` lines; asserts 0 hash disagreements. Run:
/// cargo test --release -p parlor-host --test netplay -- --ignored --nocapture real_cores
#[test]
#[ignore = "evidence run (slow)"]
fn real_cores_two_process_rollback_soak() {
    let showcase = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../Showcase/roms");
    let starter = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../Apple/Parlor/Resources/StarterPack");
    let only: Vec<String> = std::env::var("PARLOR_SOAK_ONLY").map(|s| s.split(',').map(str::to_string).collect()).unwrap_or_default();
    let frames: u32 = std::env::var("PARLOR_SOAK_FRAMES").ok().and_then(|s| s.parse().ok()).unwrap_or(900);
    let cases: Vec<(&str, &str)> = vec![
        ("mgba", "gb/tobu.gb"), ("mgba", "gbc/geometrix.gbc"), ("mgba", "gba/the-hat-chooses-the-wizard.gba"),
        ("fceumm", "nes/rhde.nes"), ("fceumm", "nes/croom.nes"),
        ("clownmdemu", "genesis/FIREBRAWL.bin"), ("clownmdemu", "genesis/kleleatoms.md"),
        ("genesis_plus_gx", "genesis/FIREBRAWL.bin"),
        ("bsnes", "snes/gothicvania.sfc"), ("mesens", "snes/gothicvania.sfc"),
        ("stella", "atari2600/2048.bin"), ("stella", "atari2600/cyloid.a26"),
        ("prosystem", "sp:prism-chase.a78"), ("gearsystem", "sms/balloon-master.sms"), ("gearsystem", "gg/waternet.gg"),
        ("pce_fast", "sp:meteor-parade.pce"), ("handy", "sp:lantern-drift.lnx"), ("mednafen_lynx", "sp:lantern-drift.lnx"),
    ];
    let mut fails = Vec::new();
    for (name, rom) in cases {
        if !only.is_empty() && !only.iter().any(|o| o == name) { continue; }
        if core_named(name).is_none() { eprintln!("skip: {name} not built"); continue; }
        let rp = match rom.strip_prefix("sp:") { Some(r) => starter.join(r), None => showcase.join(rom) };
        if !rp.exists() { eprintln!("skip: no {rom}"); continue; }
        let rps = rp.to_string_lossy().into_owned();
        let tmp = std::env::temp_dir();
        let (d0, d1) = (tmp.join(format!("parlor-soak-{name}-0")), tmp.join(format!("parlor-soak-{name}-1")));
        for d in [&d0, &d1] { let _ = std::fs::remove_dir_all(d); std::fs::create_dir_all(d).unwrap(); }
        let f = frames.to_string();
        let mk = |slot: &str, seed: &str, dir: &PathBuf| Peer { args: args(&["--slots", "2", "--local", slot, "--frames", &f, "--seed", seed, "--rom", &rps, "--save-dir", &dir.to_string_lossy()]), spawn_ms: 0 };
        let reps = run_core(name, vec![mk("0", "11", &d0), mk("1", "22", &d1)], Model { latency_ms: 45.0, jitter_ms: 30.0, loss: 0.04, rto_ms: 200.0 }, 5);
        let (bad, n) = disagreements(&reps[0], &reps[1], 0);
        if bad > 0 {
            let (ha, hb) = (hashes(&reps[0]), hashes(&reps[1]));
            let frames: Vec<u32> = ha.iter().filter(|(k, v)| hb.get(k).is_some_and(|w| w != *v)).map(|(k, _)| *k).collect();
            eprintln!("EVIDENCE soak {name} {rom}: hashes differ at frames {frames:?}");
        }
        let done = reps.iter().all(|r| r["frame"].as_u64().unwrap() >= frames as u64 && !r["failed"].as_bool().unwrap());
        let desyncs = reps[0]["desyncs"].as_u64().unwrap() + reps[1]["desyncs"].as_u64().unwrap();
        let ok = done && bad == 0 && desyncs == 0 && n >= (frames / 30 - 2) as usize;
        eprintln!("EVIDENCE soak {name} {rom} {} frames={frames} rollbacks {}/{} max depth {} state {} B: {bad} disagreements of {n} hashes, desync events {desyncs}",
            if ok { "PASS" } else { "FAIL" }, reps[0]["rollbacks"], reps[1]["rollbacks"], reps[0]["max_rollback"], reps[0]["state_bytes"]);
        if !ok { fails.push(format!("{name} {rom}")); }
    }
    assert!(fails.is_empty(), "soak failures: {fails:?}");
}
