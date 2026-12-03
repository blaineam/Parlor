// SPDX-License-Identifier: AGPL-3.0-or-later
//! Deterministic virtual-time network simulator: N peers, each a [`Session`] over a [`ToySim`]
//! (or any `Sim` factory), joined by a lossy/jittery link that can model either UDP-like
//! datagrams or an ordered stream (WebSocket/TCP: loss becomes a retransmit delay).
//! Used by the test-suite and by `examples/harness.rs` to produce the numbers in docs/NETPLAY.md.
use crate::{session::*, Sim};
use std::cmp::Reverse;
use std::collections::BinaryHeap;

/// Small deterministic RNG (splitmix64).
#[derive(Clone)]
pub struct Rng(pub u64);
impl Rng {
    pub fn next(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9E37_79B9_7F4A_7C15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
        z ^ (z >> 31)
    }
    pub fn unit(&mut self) -> f64 { (self.next() >> 11) as f64 / (1u64 << 53) as f64 }
}

/// Deterministic toy game with a configurable amount of state, for netcode tests.
#[derive(Clone)]
pub struct ToySim { pub acc: [u64; 4], pub frame: u32, pub world: Vec<u8> }
impl ToySim {
    pub fn new(state_bytes: usize) -> ToySim { ToySim { acc: [1, 2, 3, 4], frame: 0, world: vec![0; state_bytes.max(8)] } }
    /// Test hook: damage the state as a nondeterministic core would.
    pub fn corrupt(&mut self) { self.world[3] ^= 0x5A; self.acc[0] ^= 1; }
}
impl Sim for ToySim {
    fn step(&mut self, inputs: &[u16], _resim: bool) {
        for (s, &i) in inputs.iter().enumerate() {
            self.acc[s] = self.acc[s].wrapping_mul(6364136223846793005).wrapping_add(i as u64 ^ 1442695040888963407 ^ self.frame as u64);
            let n = self.world.len();
            self.world[(self.acc[s] % n as u64) as usize] ^= (self.acc[s] >> 32) as u8;
        }
        self.frame += 1;
    }
    fn save(&self, out: &mut Vec<u8>) -> bool {
        for a in self.acc { out.extend_from_slice(&a.to_le_bytes()); }
        out.extend_from_slice(&self.frame.to_le_bytes());
        out.extend_from_slice(&self.world);
        true
    }
    fn load(&mut self, d: &[u8]) -> bool {
        if d.len() != 36 + self.world.len() { return false; }
        for i in 0..4 { self.acc[i] = u64::from_le_bytes(d[i * 8..i * 8 + 8].try_into().unwrap()); }
        self.frame = u32::from_le_bytes(d[32..36].try_into().unwrap());
        self.world.copy_from_slice(&d[36..]);
        true
    }
}

#[derive(Clone, Debug)]
pub struct NetModel {
    pub latency_ms: f64,
    pub jitter_ms: f64,
    pub loss: f64,
    /// true = ordered stream (loss costs `rto_ms`, order preserved); false = datagrams (loss drops).
    pub ordered: bool,
    pub rto_ms: f64,
    /// Relay rule: a sender over this many msgs in any 1 s window has the excess dropped.
    pub msg_cap_per_s: Option<u32>,
}
impl NetModel {
    pub fn lan() -> Self { NetModel { latency_ms: 2.0, jitter_ms: 1.0, loss: 0.0, ordered: true, rto_ms: 200.0, msg_cap_per_s: Some(40) } }
    pub fn relay(one_way_ms: f64, jitter_ms: f64, loss: f64) -> Self { NetModel { latency_ms: one_way_ms, jitter_ms, loss, ordered: true, rto_ms: 3.0 * one_way_ms + 50.0, msg_cap_per_s: Some(40) } }
}

#[derive(Clone, Debug)]
pub struct PeerSpec {
    pub slots: Vec<u8>,
    pub spectator: bool,
    /// Virtual ms at which this peer connects and starts (spectators / rejoiners).
    pub join_at_ms: u64,
    /// Clock speed error, parts per million.
    pub drift_ppm: i64,
}
impl PeerSpec {
    pub fn player(slots: &[u8]) -> Self { PeerSpec { slots: slots.to_vec(), spectator: false, join_at_ms: 0, drift_ppm: 0 } }
    pub fn spectator(join_at_ms: u64) -> Self { PeerSpec { slots: vec![], spectator: true, join_at_ms, drift_ppm: 0 } }
}

#[derive(Clone, Debug)]
pub enum Fault {
    /// Corrupt this peer's simulation state at this virtual time.
    Corrupt { peer: usize, at_ms: u64 },
    /// Peer is unreachable (both directions) during the window.
    Partition { peer: usize, from_ms: u64, to_ms: u64 },
}

#[derive(Clone)]
pub struct Scenario {
    pub net: NetModel,
    pub peers: Vec<PeerSpec>,
    pub num_slots: u8,
    pub goal_frames: u32,
    pub input_delay: u8,
    pub max_prediction: u8,
    pub hash_interval: u32,
    pub state_bytes: usize,
    pub seed: u64,
    pub faults: Vec<Fault>,
    pub auto_resync: bool,
    /// (min_send_ms, heartbeat_ms)
    pub send: (u64, u64),
}
impl Scenario {
    pub fn two_player(net: NetModel) -> Self {
        Scenario { net, peers: vec![PeerSpec::player(&[0]), PeerSpec::player(&[1])], num_slots: 2, goal_frames: 1800, input_delay: 2,
            max_prediction: 12, hash_interval: 30, state_bytes: 4096, seed: 7, faults: vec![], auto_resync: true, send: (50, 100) }
    }
}

pub struct PeerReport { pub session: Session, pub sim: ToySim, pub events: Vec<Event>, pub peak_msgs_per_s: u32, pub dropped_by_cap: u64 }
pub struct Report { pub peers: Vec<PeerReport>, pub virtual_ms: u64 }

impl Report {
    /// Number of (frame) hash disagreements between any two peers at or after `from_frame`.
    pub fn disagreements(&self, from_frame: u32) -> usize {
        let mut n = 0;
        for (i, a) in self.peers.iter().enumerate() {
            for b in &self.peers[i + 1..] {
                for (f, h) in a.session.hash_log().range(from_frame..) { if b.session.hash_log().get(f).is_some_and(|x| x != h) { n += 1; } }
            }
        }
        n
    }
    pub fn total_events(&self) -> impl Iterator<Item = &Event> { self.peers.iter().flat_map(|p| p.events.iter()) }
    pub fn avg_msgs_per_s(&self, p: usize) -> f64 { self.peers[p].session.stats.msgs_out as f64 * 1000.0 / self.virtual_ms.max(1) as f64 }
    pub fn avg_bytes_per_s(&self, p: usize) -> f64 { self.peers[p].session.stats.bytes_out as f64 * 1000.0 / self.virtual_ms.max(1) as f64 }
}

struct InFlight { at: u64, seq: u64, from: usize, to: usize, text: String }
impl PartialEq for InFlight { fn eq(&self, o: &Self) -> bool { (self.at, self.seq) == (o.at, o.seq) } }
impl Eq for InFlight {}
impl PartialOrd for InFlight { fn partial_cmp(&self, o: &Self) -> Option<std::cmp::Ordering> { Some(self.cmp(o)) } }
impl Ord for InFlight { fn cmp(&self, o: &Self) -> std::cmp::Ordering { (self.at, self.seq).cmp(&(o.at, o.seq)) } }

pub fn run(sc: &Scenario) -> Report {
    let n = sc.peers.len();
    let mut rng = Rng(sc.seed);
    let mut sessions: Vec<Session> = Vec::new();
    let mut sims: Vec<ToySim> = (0..n).map(|_| ToySim::new(sc.state_bytes)).collect();
    for p in &sc.peers {
        let mut cfg = if p.spectator { Config::spectator(sc.num_slots) } else { Config::player(sc.num_slots, p.slots.clone()) };
        cfg.max_prediction = if p.spectator { 0 } else { sc.max_prediction };
        cfg.input_delay = if p.spectator { 0 } else { sc.input_delay };
        cfg.hash_interval = sc.hash_interval;
        cfg.auto_resync = sc.auto_resync;
        cfg.min_send_ms = sc.send.0;
        cfg.heartbeat_ms = sc.send.1;
        if p.join_at_ms > 0 && !p.spectator { cfg.join_in_progress = true; }
        sessions.push(Session::new(cfg).unwrap());
    }
    let mut heap: BinaryHeap<Reverse<InFlight>> = BinaryHeap::new();
    let mut seq = 0u64;
    let mut last_deliver = vec![vec![0u64; n]; n];
    let mut next_tick: Vec<f64> = sc.peers.iter().map(|p| p.join_at_ms as f64).collect();
    let mut cur_in: Vec<Vec<u16>> = sc.peers.iter().map(|p| vec![0; p.slots.len()]).collect();
    let mut in_rng: Vec<Rng> = (0..n).map(|i| Rng(sc.seed ^ (i as u64 + 1) * 0x1234_5678_9abc)).collect();
    let mut sent_window: Vec<Vec<u64>> = vec![Vec::new(); n];
    let mut peak = vec![0u32; n];
    let mut dropped = vec![0u64; n];
    let mut events: Vec<Vec<Event>> = vec![Vec::new(); n];
    let limit = sc.goal_frames as u64 * 40 + 20_000;
    let mut now = 0u64;
    let cut = |faults: &[Fault], peer: usize, t: u64| faults.iter().any(|f| matches!(f, Fault::Partition { peer: p, from_ms, to_ms } if *p == peer && t >= *from_ms && t < *to_ms));
    while now < limit {
        // deliveries
        while heap.peek().is_some_and(|Reverse(m)| m.at <= now) {
            let Reverse(m) = heap.pop().unwrap();
            if sc.peers[m.to].join_at_ms > now || cut(&sc.faults, m.to, now) || cut(&sc.faults, m.from, now) { continue; }
            sessions[m.to].handle(m.from as u32, &m.text, now);
        }
        for f in &sc.faults { if let Fault::Corrupt { peer, at_ms } = f { if *at_ms == now { sims[*peer].corrupt(); } } }
        for i in 0..n {
            let spec = &sc.peers[i];
            if (now as f64) < next_tick[i] || now < spec.join_at_ms { continue; }
            let period = 1000.0 / 60.0 * (1.0 + spec.drift_ppm as f64 / 1e6);
            // Stalled spectators / catch-up: spectators run up to 4 frames per tick when behind.
            let reps = if spec.spectator { 3 } else { 1 };
            for _ in 0..reps {
                for v in cur_in[i].iter_mut() { if in_rng[i].unit() < 1.0 / 12.0 { *v = (in_rng[i].next() & 0x0FF0) as u16; } }
                let scale = if spec.spectator { 1.0 } else { sessions[i].time_scale() };
                let t = sessions[i].tick(&mut sims[i], &cur_in[i], now);
                next_tick[i] += period * scale / if spec.spectator { reps as f64 } else { 1.0 };
                if !matches!(t, Tick::Advanced { .. }) && spec.spectator { break; }
                if spec.spectator && next_tick[i] > now as f64 { }
            }
            events[i].extend(sessions[i].take_events());
        }
        for i in 0..n {
            if now < sc.peers[i].join_at_ms { continue; }
            for o in sessions[i].drain_out(now) {
                let targets: Vec<usize> = match o.to { Some(t) => vec![t as usize], None => (0..n).filter(|&j| j != i).collect() };
                // relay cap applies once per sent frame, however many peers receive the fan-out
                sent_window[i].retain(|&t| now - t < 1000);
                if let Some(cap) = sc.net.msg_cap_per_s { if sent_window[i].len() as u32 >= cap { dropped[i] += 1; continue; } }
                sent_window[i].push(now);
                peak[i] = peak[i].max(sent_window[i].len() as u32);
                for j in targets {
                    let mut d = sc.net.latency_ms + sc.net.jitter_ms * rng.unit();
                    if rng.unit() < sc.net.loss {
                        if sc.net.ordered { d += sc.net.rto_ms; } else { continue; }
                    }
                    let mut at = now + d.round() as u64;
                    if sc.net.ordered { at = at.max(last_deliver[i][j]); last_deliver[i][j] = at; }
                    seq += 1;
                    heap.push(Reverse(InFlight { at, seq, from: i, to: j, text: o.text.clone() }));
                }
            }
        }
        if (0..n).all(|i| sc.peers[i].spectator || sessions[i].frame() >= sc.goal_frames) { break; }
        now += 1;
    }
    for i in 0..n { events[i].extend(sessions[i].take_events()); }
    Report {
        virtual_ms: now,
        peers: sessions.into_iter().zip(sims).zip(events).enumerate().map(|(i, ((session, sim), events))| PeerReport { session, sim, events, peak_msgs_per_s: peak[i], dropped_by_cap: dropped[i] }).collect(),
    }
}
