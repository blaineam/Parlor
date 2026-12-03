// SPDX-License-Identifier: AGPL-3.0-or-later
use parlor_netplay::harness::*;
use parlor_netplay::session::*;
use parlor_netplay::synctest::sync_test;
use parlor_netplay::Sim;

fn sc(net: NetModel) -> Scenario { Scenario::two_player(net) }

#[test]
fn two_peers_stay_in_sync_over_a_clean_link() {
    let r = run(&sc(NetModel::lan()));
    assert!(r.peers.iter().all(|p| p.session.frame() >= 1800));
    assert_eq!(r.disagreements(0), 0);
    assert!(r.peers[0].session.hash_log().len() > 50, "hashes were exchanged");
    assert_eq!(r.total_events().filter(|e| matches!(e, Event::Desync { .. })).count(), 0);
}

#[test]
fn rollback_with_latency_jitter_and_loss_converges() {
    // 120 ms one-way, 40 ms jitter, 5 % loss as retransmit stalls: well past the input delay.
    let mut s = sc(NetModel::relay(60.0, 40.0, 0.05));
    s.input_delay = 2;
    s.max_prediction = 12;
    let r = run(&s);
    assert_eq!(r.disagreements(0), 0, "confirmed-frame hashes must agree");
    assert!(r.peers.iter().all(|p| p.session.frame() >= 1800), "frames: {:?}", r.peers.iter().map(|p| p.session.frame()).collect::<Vec<_>>());
    assert!(r.peers.iter().any(|p| p.session.stats.rollbacks > 0), "this link must actually trigger rollbacks");
    assert_eq!(r.total_events().filter(|e| matches!(e, Event::Desync { .. })).count(), 0);
}

#[test]
fn datagram_loss_is_healed_by_redundant_inputs() {
    let mut n = NetModel::relay(30.0, 20.0, 0.25);
    n.ordered = false;
    let r = run(&sc(n));
    assert_eq!(r.disagreements(0), 0);
    assert!(r.peers.iter().all(|p| p.session.frame() >= 1800));
}

#[test]
fn lockstep_mode_never_rolls_back() {
    let mut s = sc(NetModel::relay(25.0, 10.0, 0.0));
    s.max_prediction = 0;
    s.input_delay = 4;
    let r = run(&s);
    assert_eq!(r.disagreements(0), 0);
    assert!(r.peers.iter().all(|p| p.session.stats.rollbacks == 0));
}

#[test]
fn four_players_with_a_clock_drift() {
    let mut s = Scenario::two_player(NetModel::relay(30.0, 15.0, 0.02));
    s.peers = (0..4u8).map(|i| { let mut p = PeerSpec::player(&[i]); p.drift_ppm = (i as i64 - 2) * 400; p }).collect();
    s.num_slots = 4;
    s.goal_frames = 1200;
    let r = run(&s);
    assert_eq!(r.disagreements(0), 0);
    assert!(r.peers.iter().all(|p| p.session.frame() >= 1200));
}

#[test]
fn couch_plus_remote_one_device_owns_two_slots() {
    let mut s = Scenario::two_player(NetModel::relay(30.0, 10.0, 0.0));
    s.peers = vec![PeerSpec::player(&[0, 1]), PeerSpec::player(&[2]), PeerSpec::player(&[3])];
    s.num_slots = 4;
    s.goal_frames = 900;
    let r = run(&s);
    assert_eq!(r.disagreements(0), 0);
    assert!(r.peers.iter().all(|p| p.session.frame() >= 900));
}

#[test]
fn forced_desync_is_detected_and_healed_by_host_snapshot() {
    let mut s = sc(NetModel::relay(20.0, 5.0, 0.0));
    s.state_bytes = 60_000; // forces a multi-chunk snapshot
    s.faults = vec![Fault::Corrupt { peer: 1, at_ms: 8_000 }];
    s.goal_frames = 1500;
    let r = run(&s);
    let desyncs: Vec<_> = r.peers[1].events.iter().filter(|e| matches!(e, Event::Desync { .. })).collect();
    assert!(!desyncs.is_empty(), "guest must notice it diverged from the host");
    let resync = r.peers[1].events.iter().find_map(|e| if let Event::Resynced { frame } = e { Some(*frame) } else { None }).expect("guest resynced");
    assert!(resync > 480, "resync after the corruption at ~frame 480, got {resync}");
    assert_eq!(r.disagreements(resync + 60), 0, "converged after resync");
    assert!(r.peers[0].events.iter().all(|e| !matches!(e, Event::Resynced { .. })), "host never resyncs");
}

#[test]
fn desync_without_auto_resync_stays_reported() {
    let mut s = sc(NetModel::lan());
    s.auto_resync = false;
    s.faults = vec![Fault::Corrupt { peer: 1, at_ms: 5_000 }];
    s.goal_frames = 900;
    let r = run(&s);
    assert!(r.total_events().any(|e| matches!(e, Event::Desync { .. })));
    assert!(r.total_events().all(|e| !matches!(e, Event::Resynced { .. })));
    assert!(r.disagreements(0) > 0);
}

#[test]
fn spectator_joins_late_and_follows() {
    let mut s = sc(NetModel::relay(25.0, 10.0, 0.0));
    s.peers.push(PeerSpec::spectator(6_000));
    s.state_bytes = 30_000;
    s.goal_frames = 1500;
    let r = run(&s);
    let spec = &r.peers[2].session;
    assert!(spec.is_synced(), "spectator got the snapshot");
    assert!(spec.frame() > 600, "spectator advanced (frame {})", spec.frame());
    assert_eq!(r.disagreements(0), 0, "spectator hashes match the players'");
    assert!(r.peers[2].events.iter().any(|e| matches!(e, Event::Resynced { .. })));
}

#[test]
fn a_partition_stalls_then_play_resumes_without_desync() {
    let mut s = sc(NetModel::relay(30.0, 10.0, 0.0));
    s.faults = vec![Fault::Partition { peer: 1, from_ms: 4_000, to_ms: 7_000 }];
    s.goal_frames = 1500;
    let r = run(&s);
    assert!(r.peers[0].session.stats.stall_ticks > 60, "host stalled while peer was away");
    assert_eq!(r.disagreements(0), 0);
    assert!(r.peers.iter().all(|p| p.session.frame() >= 1500));
}

#[test]
fn relay_message_budget_is_respected() {
    let r = run(&sc(NetModel::relay(50.0, 20.0, 0.0)));
    for p in &r.peers { assert_eq!(p.dropped_by_cap, 0); assert!(p.peak_msgs_per_s <= 30, "peak {}", p.peak_msgs_per_s); }
}

#[test]
fn bad_configs_are_rejected_with_clear_errors() {
    assert!(Session::new(Config::player(5, vec![0])).is_err());
    assert!(Session::new(Config::player(2, vec![])).is_err());
    assert!(Session::new(Config::player(2, vec![3])).is_err());
    let e = NetplayError::VariableStateSize { was: 1, now: 2 };
    assert!(e.to_string().contains("can't be rolled back"));
}

struct Leaky { inner: ToySim, calls: u32 }
impl Sim for Leaky {
    fn step(&mut self, i: &[u16], r: bool) { self.calls += 1; self.inner.step(i, r); self.inner.world[0] ^= self.calls as u8; }
    fn save(&self, o: &mut Vec<u8>) -> bool { self.inner.save(o) }
    fn load(&mut self, d: &[u8]) -> bool { self.inner.load(d) }
}
struct NoSave;
impl Sim for NoSave { fn step(&mut self, _: &[u16], _: bool) {} fn save(&self, _: &mut Vec<u8>) -> bool { false } fn load(&mut self, _: &[u8]) -> bool { false } }

#[test]
fn sync_test_passes_deterministic_and_flags_leaky_cores() {
    let ok = sync_test(&mut ToySim::new(1024), 300, |f| vec![(f * 7) as u16, (f * 3) as u16]).expect("toy sim is deterministic");
    assert_eq!(ok.frames, 300);
    let bad = sync_test(&mut Leaky { inner: ToySim::new(64), calls: 0 }, 50, |_| vec![0, 0]).unwrap_err();
    assert!(bad.reason.contains("different result"), "{bad}");
    assert!(sync_test(&mut NoSave, 5, |_| vec![0]).unwrap_err().reason.contains("cannot serialize"));
}

#[test]
fn session_reports_core_without_serialization() {
    let mut s = Session::new(Config::player(1, vec![0])).unwrap();
    assert_eq!(s.tick(&mut NoSave, &[0], 0), Tick::Failed);
    assert!(matches!(s.take_events()[0], Event::Error(NetplayError::NoSerialization)));
}
