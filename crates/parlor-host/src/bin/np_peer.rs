// SPDX-License-Identifier: AGPL-3.0-or-later
//! One netplay peer in its own process (libretro cores are process-global, so two peers need two
//! processes). Speaks line protocol on stdio so a router (the test, or tools/relay-bridge.mjs
//! for the live relay) can sit in the middle:
//!   stdin : `<from>\t<json>`            stdout: `OUT\t<to|*>\t<json>` ... then `REPORT\t<json>`
//! usage: np_peer --core PATH --slots N --local 0,1 [--frames 900] [--delay 2] [--maxpred 12]
//!        [--spectator] [--join] [--corrupt-at FRAME] [--seed S] [--fast]
use parlor_host::netplay::HostSim;
use parlor_host::Host;
use parlor_netplay::session::{Config, Event, Role, Session, Tick};
use std::io::{BufRead, Write};
use std::sync::mpsc;
use std::time::{Duration, Instant};

fn arg(a: &[String], k: &str) -> Option<String> {
    a.iter().position(|x| x == k).and_then(|i| a.get(i + 1)).cloned()
}

/// Test double for a nondeterministic core: when the game's own frame counter passes `at`, damage one
/// bot position, in live AND resim steps alike (so rollbacks cannot heal it); only a resync does.
struct Flaky<'a> {
    inner: HostSim<'a>,
    at: Option<u32>,
}
impl parlor_netplay::Sim for Flaky<'_> {
    fn step(&mut self, inputs: &[u16], resim: bool) {
        self.inner.step(inputs, resim);
        if let Some(at) = self.at {
            let mut st = Vec::new();
            self.inner.save(&mut st);
            let game_frame = i32::from_le_bytes(st[12..16].try_into().unwrap());
            if game_frame as u32 == at.wrapping_add(1) {
                st[144] ^= 0x15; // bot[0].x
                st[145] ^= 0x01;
                self.inner.load(&st);
            }
        }
    }
    fn save(&self, out: &mut Vec<u8>) -> bool {
        self.inner.save(out)
    }
    fn load(&mut self, data: &[u8]) -> bool {
        self.inner.load(data)
    }
    fn canonical(&self, state: &[u8], out: &mut Vec<u8>) {
        self.inner.canonical(state, out)
    }
}

fn main() {
    let a: Vec<String> = std::env::args().collect();
    let core = arg(&a, "--core").expect("--core");
    let slots: u8 = arg(&a, "--slots").unwrap_or("2".into()).parse().unwrap();
    let local: Vec<u8> = arg(&a, "--local").map(|s| s.split(',').filter(|x| !x.is_empty()).map(|x| x.parse().unwrap()).collect()).unwrap_or_default();
    let frames: u32 = arg(&a, "--frames").unwrap_or("900".into()).parse().unwrap();
    let spectator = a.iter().any(|x| x == "--spectator");
    let seed: u64 = arg(&a, "--seed").unwrap_or("1".into()).parse().unwrap();
    let corrupt_at: Option<u32> = arg(&a, "--corrupt-at").map(|x| x.parse().unwrap());
    let fast = a.iter().any(|x| x == "--fast");

    let mut cfg = if spectator { Config::spectator(slots) } else { Config::player(slots, local.clone()) };
    if cfg.role == Role::Player {
        cfg.input_delay = arg(&a, "--delay").unwrap_or("2".into()).parse().unwrap();
        cfg.max_prediction = arg(&a, "--maxpred").unwrap_or("12".into()).parse().unwrap();
    }
    cfg.join_in_progress |= a.iter().any(|x| x == "--join");
    let save_dir = arg(&a, "--save-dir").unwrap_or("/tmp".into());
    let mut host = Host::open(&core, &save_dir, &save_dir).expect("open core");
    host.enter_netplay_mode();
    match arg(&a, "--rom") {
        Some(rom) => { let data = std::fs::read(&rom).expect("read rom"); host.load(&rom, &data).expect("load rom"); }
        None => host.load("", &[]).expect("load"),
    }
    let mut sess = Session::new(cfg).expect("session");

    let (tx, rx) = mpsc::channel::<(u32, String)>();
    let eof = std::sync::Arc::new(std::sync::atomic::AtomicBool::new(false));
    let eof2 = eof.clone();
    std::thread::spawn(move || {
        for line in std::io::stdin().lock().lines().map_while(Result::ok) {
            if let Some((f, j)) = line.split_once('\t') {
                if let Ok(f) = f.parse() {
                    let _ = tx.send((f, j.to_string()));
                }
            }
        }
        eof2.store(true, std::sync::atomic::Ordering::Relaxed); // router went away: do not linger
    });
    let t0 = Instant::now();
    let now = || t0.elapsed().as_millis() as u64;
    let out = std::io::stdout();
    let mut next = Instant::now();
    let mut rng = seed.wrapping_mul(0x9E37_79B9_7F4A_7C15) | 1;
    let mut masks = vec![0u16; local.len()];
    let mut events: Vec<Event> = Vec::new();
    let mut done_at: Option<Instant> = None;
    let verbose = std::env::var_os("NP_VERBOSE").is_some();
    let mut last_log = 0u64;
    loop {
        while let Ok((from, text)) = rx.try_recv() {
            sess.handle(from, &text, now());
        }
        if Instant::now() >= next {
            for m in masks.iter_mut() {
                rng ^= rng << 13;
                rng ^= rng >> 7;
                rng ^= rng << 17;
                if rng % 10 == 0 {
                    *m = ((rng >> 8) & 0x0FF0) as u16; // D-pad + face buttons, no Start/Select spam
                }
            }
            if sess.frame() < frames || spectator {
                let t = sess.tick(&mut Flaky { inner: HostSim(&mut host), at: corrupt_at }, &masks, now());
                if matches!(t, Tick::Failed) {
                    break;
                }
            }
            let period = if fast { 1.0 } else { 1000.0 / 60.0 * sess.time_scale() };
            next += Duration::from_secs_f64(period / 1000.0);
            if next < Instant::now() {
                next = Instant::now();
            }
        }
        for o in sess.drain_out(now()) {
            let to = o.to.map(|t| t.to_string()).unwrap_or("*".into());
            let _ = writeln!(out.lock(), "OUT\t{to}\t{}", o.text);
        }
        let fresh = sess.take_events();
        if verbose {
            for e in &fresh {
                eprintln!("[{}] {e:?}", local.first().copied().unwrap_or(9));
            }
            if now() / 1000 > last_log {
                last_log = now() / 1000;
                eprintln!("[{}] t={}s frame={} confirmed={} synced={} rollbacks={} stalls={}", local.first().copied().unwrap_or(9), last_log, sess.frame(), sess.confirmed(), sess.is_synced(), sess.stats.rollbacks, sess.stats.stall_ticks);
            }
        }
        events.extend(fresh);
        if (sess.frame() >= frames && !spectator) || (spectator && sess.frame() >= frames) {
            let d = *done_at.get_or_insert_with(Instant::now);
            if d.elapsed() > Duration::from_millis(1500) {
                break;
            }
        }
        if eof.load(std::sync::atomic::Ordering::Relaxed) {
            break;
        }
        std::thread::sleep(Duration::from_micros(500));
    }
    let st = &sess.stats;
    let ev: Vec<String> = events.iter().map(|e| format!("{e:?}")).collect();
    let report = serde_json::json!({
        "frame": sess.frame(), "synced": sess.is_synced(), "failed": sess.is_failed(),
        "hashes": sess.hash_log().iter().map(|(f, h)| (f.to_string(), format!("{h:016x}"))).collect::<std::collections::BTreeMap<_, _>>(),
        "rollbacks": st.rollbacks, "resim_frames": st.resim_frames, "max_rollback": st.max_rollback, "stall_ticks": st.stall_ticks,
        "msgs_out": st.msgs_out, "bytes_out": st.bytes_out, "desyncs": st.desyncs, "resyncs": st.resyncs, "events": ev,
        "state_bytes": host.serialize_size(),
    });
    let _ = writeln!(out.lock(), "REPORT\t{report}");
}
