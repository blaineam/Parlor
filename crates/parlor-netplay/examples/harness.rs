// SPDX-License-Identifier: AGPL-3.0-or-later
//! Latency/bandwidth harness for docs/NETPLAY.md: `cargo run -p parlor-netplay --release --example harness`
//! Two headless peers over the simulated relay link (ordered stream, 40 msg/s cap, 16 KB limit).
use parlor_netplay::harness::*;

fn row(label: &str, mut s: Scenario) {
    s.goal_frames = 3600; // one minute
    let r = run(&s);
    let st = &r.peers[0].session.stats;
    let st1 = &r.peers[1].session.stats;
    let secs = r.virtual_ms as f64 / 1000.0;
    let stall = 100.0 * st.stall_ticks.max(st1.stall_ticks) as f64 / (st.frames + st.stall_ticks).max(1) as f64;
    println!("| {label} | {:.1} | {:.0} | {:.1} | {:.1} | {:.1}% | {} | {:.1} | {} | {} |",
        r.avg_msgs_per_s(0), r.avg_bytes_per_s(0), (st.rollbacks + st1.rollbacks) as f64 / 2.0 / secs * 60.0, (st.resim_frames + st1.resim_frames) as f64 / 2.0 / secs,
        stall, st.max_rollback.max(st1.max_rollback), st.rtt_ms.max(st1.rtt_ms), r.peers[0].dropped_by_cap + r.peers[1].dropped_by_cap, r.disagreements(0));
}

fn main() {
    println!("| scenario | msgs/s/peer | bytes/s/peer | rollbacks/min | resim frames/s | stalled | max rollback (f) | RTT ms | dropped by relay cap | hash disagreements |");
    println!("|---|---|---|---|---|---|---|---|---|---|");
    for (rtt, jit, loss) in [(20.0, 5.0, 0.0), (60.0, 15.0, 0.0), (100.0, 30.0, 0.01), (160.0, 40.0, 0.02), (250.0, 60.0, 0.05)] {
        let mut s = Scenario::two_player(NetModel::relay(rtt / 2.0, jit, loss));
        s.input_delay = ((rtt / 2.0 / 16.7_f64).ceil() as u8).clamp(1, 6);
        row(&format!("ws relay, RTT {rtt:.0} ms, jitter {jit:.0}, loss {:.0}%, delay {}f", loss * 100.0, s.input_delay), s);
    }
    // Naive per-frame sending: 60 msgs/s exceeds the relay's 40 msg/s/peer cap.
    let mut s = Scenario::two_player(NetModel::relay(30.0, 10.0, 0.0));
    s.send = (16, 16);
    row("naive 60 Hz packets (rejected by cap), RTT 60", s);
    let mut s = Scenario::two_player(NetModel::relay(30.0, 10.0, 0.0));
    s.send = (100, 200);
    row("10 Hz batches, heartbeat 200 ms, RTT 60", s);
    let mut s = Scenario::two_player(NetModel::relay(30.0, 10.0, 0.0));
    s.peers = (0..4u8).map(|i| PeerSpec::player(&[i])).collect();
    s.num_slots = 4;
    row("4 players, RTT 60 (peer 0 shown)", s);
    let mut s = Scenario::two_player(NetModel::relay(30.0, 10.0, 0.0));
    s.max_prediction = 0;
    s.input_delay = 4;
    row("pure lockstep, delay 4f, RTT 60", s);
}
