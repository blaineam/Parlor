// SPDX-License-Identifier: AGPL-3.0-or-later
//! The netcode session. See crate docs. Design notes:
//!
//! * Every peer simulates all slots. Local input for frame `f + delay` is recorded on frame `f`.
//! * Remote slots are predicted by repeating their last confirmed input; a late real input that
//!   differs from what was simulated schedules a rollback to that frame (load snapshot, resim).
//! * `confirmed` = lowest frame for which some slot still lacks real input; the simulation may run
//!   at most `max_prediction` frames past it (0 = lockstep).
//! * Every `hash_interval` frames the hash of the (final) state is broadcast and compared.
//!   The host is authoritative: a non-host that disagrees with the host asks for a snapshot.
use crate::{fnv1a64, wire::{self, Msg}, Sim};
use std::collections::{BTreeMap, VecDeque};

pub const MAX_SLOTS: usize = 4;
const IN_RING: usize = 512;
const SEND_WINDOW: u32 = 64;
const CHUNK: usize = 9000;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Role { Player, Spectator }

#[derive(Clone, Debug)]
pub struct Config {
    pub num_slots: u8,
    /// Slots driven from this device (several for couch play). Empty for spectators.
    pub local_slots: Vec<u8>,
    /// The slot whose owner is the authoritative host.
    pub host_slot: u8,
    pub role: Role,
    /// Frames of local input delay (0..=8). Higher = fewer rollbacks, more latency.
    pub input_delay: u8,
    /// Max frames simulated past the confirmed frame. 0 = pure lockstep.
    pub max_prediction: u8,
    /// Frames between state hash checks (0 = never).
    pub hash_interval: u32,
    pub min_send_ms: u64,
    pub heartbeat_ms: u64,
    pub frame_ms: f64,
    /// Non-host asks the host for a snapshot when its hash disagrees with the host's.
    pub auto_resync: bool,
    /// Start unsynced and fetch the state from the host (rejoin, late spectator).
    pub join_in_progress: bool,
}

impl Config {
    pub fn player(num_slots: u8, local_slots: Vec<u8>) -> Config {
        Config { num_slots, local_slots, host_slot: 0, role: Role::Player, input_delay: 2, max_prediction: 12,
            hash_interval: 30, min_send_ms: 50, heartbeat_ms: 100, frame_ms: 1000.0 / 60.0, auto_resync: true, join_in_progress: false }
    }
    pub fn spectator(num_slots: u8) -> Config {
        Config { role: Role::Spectator, join_in_progress: true, max_prediction: 0, input_delay: 0, ..Config::player(num_slots, vec![]) }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub enum NetplayError {
    BadConfig(String),
    /// The core cannot serialize, so rollback and resync are impossible.
    NoSerialization,
    /// Serialized size changed between frames (libretro CORE_VARIABLE_SIZE quirk).
    VariableStateSize { was: usize, now: usize },
    LoadFailed,
    MissingSnapshot(u32),
}

impl std::fmt::Display for NetplayError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::BadConfig(m) => write!(f, "Invalid netplay setup: {m}"),
            Self::NoSerialization => write!(f, "This core can't save its state, so it can't be used for remote play."),
            Self::VariableStateSize { was, now } => write!(f, "This core's save-state size changed during play ({was} to {now} bytes), so it can't be rolled back."),
            Self::LoadFailed => write!(f, "The core refused to load a state during remote play."),
            Self::MissingSnapshot(n) => write!(f, "Lost the snapshot for frame {n}; resyncing with the host."),
        }
    }
}
impl std::error::Error for NetplayError {}

#[derive(Clone, Debug, PartialEq)]
pub enum Event {
    /// A confirmed-frame hash differed from `seat`'s. `seat` is that peer's first slot (-1 spectator).
    Desync { frame: u32, mine: u64, theirs: u64, seat: i8 },
    /// Snapshot from the host applied; play continues from `frame`.
    Resynced { frame: u32 },
    Error(NetplayError),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Tick {
    /// Simulated one frame (`resim` extra frames were replayed first).
    Advanced { resim: u32 },
    /// Waiting for remote input (prediction window exhausted).
    Stalled,
    /// Not started: waiting for the host's snapshot.
    WaitingForState,
    /// A fatal error occurred (see events); the session no longer advances.
    Failed,
}

#[derive(Clone, Debug, Default)]
pub struct Stats {
    pub frames: u64,
    pub rollbacks: u64,
    pub resim_frames: u64,
    pub max_rollback: u32,
    pub stall_ticks: u64,
    pub msgs_out: u64,
    pub bytes_out: u64,
    pub msgs_in: u64,
    pub bytes_in: u64,
    pub desyncs: u64,
    pub resyncs: u64,
    pub rtt_ms: f64,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Outgoing {
    /// Relay peer id to send to; None = broadcast.
    pub to: Option<u32>,
    pub text: String,
}

struct SlotQ {
    local: bool,
    vals: Vec<u16>,
    tags: Vec<u32>, // frame + 1 when `vals[f % IN_RING]` holds the real input for frame f
    next_needed: u32,
    last_val: u16,
    written: u32, // local only: next frame to write
}

impl SlotQ {
    fn new(local: bool) -> Self { SlotQ { local, vals: vec![0; IN_RING], tags: vec![0; IN_RING], next_needed: 0, last_val: 0, written: 0 } }
    fn real(&self, f: u32) -> Option<u16> { (self.tags[f as usize % IN_RING] == f + 1).then(|| self.vals[f as usize % IN_RING]) }
    fn put(&mut self, f: u32, v: u16) { self.vals[f as usize % IN_RING] = v; self.tags[f as usize % IN_RING] = f + 1; }
    fn advance(&mut self) {
        while let Some(v) = self.real(self.next_needed) { self.last_val = v; self.next_needed += 1; }
    }
}

struct SnapSlot { frame: Option<u32>, data: Vec<u8> }

struct Assembly { frame: u32, hash: u64, raw_len: u32, parts: Vec<Option<Vec<u8>>> }

pub struct Session {
    cfg: Config,
    slots: Vec<SlotQ>,
    frame: u32,
    synced: bool,
    failed: bool,
    used: Vec<[u16; MAX_SLOTS]>,
    used_tag: Vec<u32>,
    snaps: Vec<SnapSlot>,
    state_len: Option<usize>,
    rollback_to: Option<u32>,
    next_hash: u32,
    my_hashes: BTreeMap<u32, u64>,
    peer_hashes: BTreeMap<u32, Vec<(i8, u64)>>,
    hash_log: BTreeMap<u32, u64>,
    reported: Vec<(u32, i8)>,
    events: Vec<Event>,
    out: VecDeque<Outgoing>,
    snap_out: VecDeque<Outgoing>,
    snap_reqs: Vec<u32>,
    asm: Option<Assembly>,
    ready_snap: Option<(u32, Vec<u8>)>,
    want_snapshot: bool,
    last_req_ms: u64,
    last_chunk_ms: u64,
    acks: BTreeMap<i8, [u32; MAX_SLOTS]>,
    remote_frame: BTreeMap<i8, (u32, u64)>,
    last_send_ms: u64,
    last_ping_ms: u64,
    ping_n: u32,
    dirty: bool,
    prev_local: Vec<u16>,
    rtt: BTreeMap<u32, f64>,
    now: u64,
    pub stats: Stats,
}

impl Session {
    pub fn new(cfg: Config) -> Result<Session, NetplayError> {
        let n = cfg.num_slots as usize;
        if n == 0 || n > MAX_SLOTS { return Err(NetplayError::BadConfig(format!("{n} players (1-{MAX_SLOTS} supported)"))); }
        if cfg.input_delay > 8 { return Err(NetplayError::BadConfig("input delay above 8 frames".into())); }
        if cfg.max_prediction > 24 { return Err(NetplayError::BadConfig("prediction window above 24 frames".into())); }
        if cfg.local_slots.iter().any(|&s| s as usize >= n) || cfg.host_slot as usize >= n {
            return Err(NetplayError::BadConfig("slot out of range".into()));
        }
        if cfg.role == Role::Player && cfg.local_slots.is_empty() { return Err(NetplayError::BadConfig("a player needs at least one slot".into())); }
        if cfg.role == Role::Spectator && !cfg.local_slots.is_empty() { return Err(NetplayError::BadConfig("spectators have no slots".into())); }
        let slots = (0..n as u8).map(|s| SlotQ::new(cfg.local_slots.contains(&s))).collect();
        let ring = cfg.max_prediction as usize + cfg.input_delay as usize + 24;
        Ok(Session {
            slots, frame: 0, synced: !cfg.join_in_progress, failed: false,
            used: vec![[0; MAX_SLOTS]; IN_RING], used_tag: vec![0; IN_RING],
            snaps: (0..ring).map(|_| SnapSlot { frame: None, data: Vec::new() }).collect(),
            state_len: None, rollback_to: None, next_hash: 0,
            my_hashes: BTreeMap::new(), peer_hashes: BTreeMap::new(), hash_log: BTreeMap::new(), reported: Vec::new(),
            events: Vec::new(), out: VecDeque::new(), snap_out: VecDeque::new(), snap_reqs: Vec::new(),
            asm: None, ready_snap: None, want_snapshot: cfg.join_in_progress, last_req_ms: 0, last_chunk_ms: 0,
            acks: BTreeMap::new(), remote_frame: BTreeMap::new(), last_send_ms: 0, last_ping_ms: 0, ping_n: 0, dirty: true,
            prev_local: vec![0; cfg.local_slots.len()], rtt: BTreeMap::new(), now: 0, stats: Stats::default(), cfg,
        })
    }

    // ---- queries -------------------------------------------------------------------------
    pub fn frame(&self) -> u32 { self.frame }
    pub fn config(&self) -> &Config { &self.cfg }
    pub fn is_host(&self) -> bool { self.cfg.local_slots.contains(&self.cfg.host_slot) }
    pub fn is_synced(&self) -> bool { self.synced }
    pub fn is_failed(&self) -> bool { self.failed }
    /// Frames below this have real input from every slot.
    pub fn confirmed(&self) -> u32 { self.slots.iter().map(|s| s.next_needed).min().unwrap_or(0) }
    pub fn take_events(&mut self) -> Vec<Event> { std::mem::take(&mut self.events) }
    /// Hash log of final (confirmed) frames, for cross-peer comparison.
    pub fn hash_log(&self) -> &BTreeMap<u32, u64> { &self.hash_log }
    pub fn rtt_ms(&self) -> f64 { self.rtt.values().cloned().fold(0.0, f64::max) }
    /// Suggested input delay for the measured RTT (one-way latency in frames, clamped 1..=6).
    pub fn suggested_delay(&self) -> u8 { ((self.rtt_ms() / 2.0 / self.cfg.frame_ms).ceil() as i64).clamp(1, 6) as u8 }
    /// Estimated frames this peer is ahead of the slowest remote player (negative = behind).
    pub fn frame_advantage(&self) -> f64 {
        let mut worst: Option<f64> = None;
        for (seat, &(f, at)) in &self.remote_frame {
            if *seat < 0 { continue; }
            let elapsed = self.now.saturating_sub(at) as f64;
            let est = f as f64 + (elapsed - self.rtt_ms() / 2.0) / self.cfg.frame_ms;
            let adv = self.frame as f64 - est;
            worst = Some(worst.map_or(adv, |w: f64| w.max(adv)));
        }
        worst.unwrap_or(0.0)
    }
    /// Multiplier for the frame period: slightly >1 when this peer is ahead so the other catches up.
    pub fn time_scale(&self) -> f64 { 1.0 + ((self.frame_advantage() - 1.0).max(0.0) * 0.01).min(0.05) }

    fn fail(&mut self, e: NetplayError) { self.failed = true; self.events.push(Event::Error(e)); }

    // ---- input ---------------------------------------------------------------------------
    fn inputs_for(&self, f: u32) -> [u16; MAX_SLOTS] {
        let mut a = [0u16; MAX_SLOTS];
        for (i, s) in self.slots.iter().enumerate() { a[i] = s.real(f).unwrap_or(s.last_val); }
        a
    }

    fn write_local(&mut self, local: &[u16]) {
        let upto = self.frame + self.cfg.input_delay as u32;
        for (i, &slot) in self.cfg.local_slots.clone().iter().enumerate() {
            let v = local.get(i).copied().unwrap_or(0);
            if v != self.prev_local[i] { self.dirty = true; self.prev_local[i] = v; }
            let s = &mut self.slots[slot as usize];
            while s.written <= upto { let w = s.written; s.put(w, v); s.written += 1; }
            s.next_needed = s.written;
            s.last_val = v;
        }
    }

    // ---- ticking -------------------------------------------------------------------------
    /// Run one network-aware frame: record local input, roll back if needed, step if allowed.
    /// `local[i]` is the joypad mask for `config.local_slots[i]`.
    pub fn tick<S: Sim>(&mut self, sim: &mut S, local: &[u16], now_ms: u64) -> Tick {
        self.now = now_ms;
        if self.failed { return Tick::Failed; }
        if let Some((f, data)) = self.ready_snap.take() { self.apply_snapshot(sim, f, data); }
        if !self.synced { return Tick::WaitingForState; }
        self.write_local(local);
        let mut resim = 0;
        if let Some(r) = self.rollback_to.take() {
            match self.rollback(sim, r) { Ok(n) => resim = n, Err(e) => { self.on_unrecoverable(e); return if self.failed { Tick::Failed } else { Tick::Stalled }; } }
        }
        let c = self.confirmed();
        let limit = if self.cfg.role == Role::Spectator { 0 } else { self.cfg.max_prediction as u32 };
        if self.frame >= c + limit { self.stats.stall_ticks += 1; self.after_frame(sim); return Tick::Stalled; }
        if !self.save_snapshot(sim, self.frame) { return Tick::Failed; }
        let inputs = self.inputs_for(self.frame);
        let n = self.cfg.num_slots as usize;
        sim.step(&inputs[..n], false);
        self.used[self.frame as usize % IN_RING] = inputs;
        self.used_tag[self.frame as usize % IN_RING] = self.frame + 1;
        self.frame += 1;
        self.stats.frames += 1;
        self.after_frame(sim);
        Tick::Advanced { resim }
    }

    fn on_unrecoverable(&mut self, e: NetplayError) {
        if matches!(e, NetplayError::MissingSnapshot(_)) && self.cfg.auto_resync && !self.is_host() {
            self.events.push(Event::Error(e));
            self.synced = false; self.want_snapshot = true;
        } else { self.fail(e); }
    }

    fn save_snapshot<S: Sim>(&mut self, sim: &S, f: u32) -> bool {
        let len = self.snaps.len();
        let slot = &mut self.snaps[f as usize % len];
        slot.data.clear();
        slot.frame = None;
        if !sim.save(&mut slot.data) || slot.data.is_empty() { self.fail(NetplayError::NoSerialization); return false; }
        slot.frame = Some(f);
        let n = slot.data.len();
        match self.state_len {
            None => self.state_len = Some(n),
            Some(was) if was != n => { self.fail(NetplayError::VariableStateSize { was, now: n }); return false; }
            _ => {}
        }
        true
    }

    fn rollback<S: Sim>(&mut self, sim: &mut S, r: u32) -> Result<u32, NetplayError> {
        let len = self.snaps.len();
        if self.snaps[r as usize % len].frame != Some(r) { return Err(NetplayError::MissingSnapshot(r)); }
        let data = std::mem::take(&mut self.snaps[r as usize % len].data);
        let ok = sim.load(&data);
        self.snaps[r as usize % len].data = data;
        if !ok { return Err(NetplayError::LoadFailed); }
        let n = self.cfg.num_slots as usize;
        for f in r..self.frame {
            if f != r && !self.save_snapshot(sim, f) { return Err(NetplayError::NoSerialization); }
            let inputs = self.inputs_for(f);
            sim.step(&inputs[..n], true);
            self.used[f as usize % IN_RING] = inputs;
        }
        let depth = self.frame - r;
        self.stats.rollbacks += 1;
        self.stats.resim_frames += depth as u64;
        self.stats.max_rollback = self.stats.max_rollback.max(depth);
        Ok(depth)
    }

    fn after_frame<S: Sim>(&mut self, sim: &mut S) {
        self.run_hashes(sim);
        self.serve_snapshots();
    }

    fn run_hashes<S: Sim>(&mut self, sim: &S) {
        let iv = self.cfg.hash_interval;
        if iv == 0 || self.frame == 0 { return; }
        let top = self.confirmed().min(self.frame - 1);
        let len = self.snaps.len();
        let mut canon: Vec<u8> = Vec::new();
        while self.next_hash <= top {
            let f = self.next_hash;
            self.next_hash += iv;
            let slot = &self.snaps[f as usize % len];
            if slot.frame != Some(f) { continue; }
            canon.clear();
            sim.canonical(&slot.data, &mut canon);
            let h = fnv1a64(&canon);
            self.my_hashes.insert(f, h);
            self.hash_log.insert(f, h);
            while self.hash_log.len() > 4096 { let k = *self.hash_log.keys().next().unwrap(); self.hash_log.remove(&k); }
            let seat = self.cfg.local_slots.first().map(|&s| s as i8).unwrap_or(-1);
            self.push(Outgoing { to: None, text: wire::encode(&Msg::Hash { seat, frame: f, hash: h }) });
            if let Some(list) = self.peer_hashes.get(&f).cloned() { for (s, th) in list { self.compare(f, h, s, th); } }
            while self.my_hashes.len() > 64 { let k = *self.my_hashes.keys().next().unwrap(); self.my_hashes.remove(&k); self.peer_hashes.remove(&k); }
        }
    }

    fn compare(&mut self, frame: u32, mine: u64, seat: i8, theirs: u64) {
        if mine == theirs || self.reported.contains(&(frame, seat)) { return; }
        self.reported.push((frame, seat));
        if self.reported.len() > 256 { self.reported.remove(0); }
        self.stats.desyncs += 1;
        self.events.push(Event::Desync { frame, mine, theirs, seat });
        if self.cfg.auto_resync && !self.is_host() && seat == self.cfg.host_slot as i8 && self.synced { self.want_snapshot = true; self.last_req_ms = 0; }
    }

    // ---- snapshots (resync / rejoin / spectate) ----------------------------------------------
    fn serve_snapshots(&mut self) {
        if self.snap_reqs.is_empty() || !self.is_host() || self.frame == 0 { return; }
        let f = self.confirmed().min(self.frame - 1);
        let len = self.snaps.len();
        let slot = &self.snaps[f as usize % len];
        if slot.frame != Some(f) { return; }
        let hash = fnv1a64(&slot.data);
        let z = miniz_oxide::deflate::compress_to_vec(&slot.data, 6);
        let n = z.len().div_ceil(CHUNK).max(1) as u16;
        let raw_len = slot.data.len() as u32;
        for to in std::mem::take(&mut self.snap_reqs) {
            for (i, part) in z.chunks(CHUNK).enumerate() {
                let m = Msg::Snap { frame: f, hash, raw_len, idx: i as u16, n, data: part.to_vec() };
                self.snap_out.push_back(Outgoing { to: Some(to), text: wire::encode(&m) });
            }
        }
    }

    fn apply_snapshot<S: Sim>(&mut self, sim: &mut S, f: u32, data: Vec<u8>) {
        if !sim.load(&data) { self.fail(NetplayError::LoadFailed); return; }
        self.frame = f;
        self.rollback_to = None;
        self.synced = true;
        self.want_snapshot = false;
        for s in &mut self.slots {
            if s.local { if s.written < f { s.written = f; } s.next_needed = s.written; }
            else { s.next_needed = f; s.advance(); }
        }
        for t in self.used_tag.iter_mut() { *t = 0; }
        for sl in self.snaps.iter_mut() { sl.frame = None; }
        let len = self.snaps.len();
        self.state_len = Some(data.len());
        self.snaps[f as usize % len] = SnapSlot { frame: Some(f), data };
        self.my_hashes.clear(); self.peer_hashes.clear(); self.reported.clear();
        let iv = self.cfg.hash_interval.max(1);
        self.next_hash = f.div_ceil(iv) * iv;
        self.stats.resyncs += 1;
        self.events.push(Event::Resynced { frame: f });
    }

    // ---- network -------------------------------------------------------------------------
    fn push(&mut self, o: Outgoing) { self.out.push_back(o); }

    /// Messages to send now (call every tick or at least every ~20 ms). Inputs go out on change
    /// (at most every `min_send_ms`) and as a heartbeat every `heartbeat_ms`.
    pub fn drain_out(&mut self, now_ms: u64) -> Vec<Outgoing> {
        self.now = now_ms;
        let mut v: Vec<Outgoing> = self.out.drain(..).collect();
        if self.synced && !self.cfg.local_slots.is_empty() {
            let since = now_ms.saturating_sub(self.last_send_ms);
            if (self.dirty && since >= self.cfg.min_send_ms) || since >= self.cfg.heartbeat_ms {
                v.push(self.build_inputs());
                self.last_send_ms = now_ms;
                self.dirty = false;
            }
        } else if self.synced && now_ms.saturating_sub(self.last_send_ms) >= self.cfg.heartbeat_ms * 5 && self.cfg.role == Role::Spectator {
            // Spectators ack so players stop resending old history.
            v.push(self.build_inputs());
            self.last_send_ms = now_ms;
        }
        if self.want_snapshot && (self.last_req_ms == 0 || now_ms.saturating_sub(self.last_req_ms) >= 1000) {
            self.last_req_ms = now_ms.max(1);
            v.push(Outgoing { to: None, text: wire::encode(&Msg::SnapReq) });
        }
        if now_ms.saturating_sub(self.last_ping_ms) >= 1000 {
            self.last_ping_ms = now_ms;
            self.ping_n += 1;
            v.push(Outgoing { to: None, text: wire::encode(&Msg::Ping { n: self.ping_n, t: now_ms }) });
        }
        if now_ms.saturating_sub(self.last_chunk_ms) >= 80 {
            if let Some(c) = self.snap_out.pop_front() { self.last_chunk_ms = now_ms; v.push(c); }
        }
        for o in &v { self.stats.msgs_out += 1; self.stats.bytes_out += o.text.len() as u64; }
        v
    }

    fn build_inputs(&mut self) -> Outgoing {
        let me: Vec<usize> = self.cfg.local_slots.iter().map(|&s| s as usize).collect();
        let top = me.iter().map(|&s| self.slots[s].written).min().unwrap_or(0);
        let floor = top.saturating_sub(SEND_WINDOW);
        let mut start = top;
        for &s in &me {
            for a in self.acks.values() { start = start.min(a[s].max(floor)); }
        }
        if self.acks.is_empty() { start = floor; }
        let slots = me.iter().map(|&s| {
            let q = &self.slots[s];
            (s as u8, (start..q.written).map(|f| q.real(f).unwrap_or(0)).collect::<Vec<u16>>())
        }).collect();
        let acks = (0..self.cfg.num_slots).map(|s| (s, self.slots[s as usize].next_needed)).collect();
        Outgoing { to: None, text: wire::encode(&Msg::Inputs { from: start, cur: self.frame, slots, acks }) }
    }

    /// Feed one relay message. `from` is the relay peer id (used only to address replies).
    pub fn handle(&mut self, from: u32, text: &str, now_ms: u64) {
        self.now = now_ms;
        let Some(m) = wire::decode(text) else { return };
        self.stats.msgs_in += 1;
        self.stats.bytes_in += text.len() as u64;
        match m {
            Msg::Inputs { from: start, cur, slots, acks } => {
                let seat = slots.iter().map(|(s, _)| *s as i8).min().unwrap_or(-1);
                self.remote_frame.insert(seat, (cur, now_ms));
                let mut a = [0u32; MAX_SLOTS];
                for (s, n) in acks { if (s as usize) < MAX_SLOTS { a[s as usize] = n; } }
                self.acks.insert(seat, a);
                if !self.synced { return; }
                for (slot, vals) in slots {
                    if slot as usize >= self.slots.len() || self.slots[slot as usize].local { continue; }
                    for (i, v) in vals.into_iter().enumerate() {
                        let f = start.saturating_add(i as u32);
                        let (frame, q) = (self.frame, &mut self.slots[slot as usize]);
                        if f < q.next_needed || f >= q.next_needed + IN_RING as u32 / 2 { continue; }
                        q.put(f, v);
                        if f < frame && self.used_tag[f as usize % IN_RING] == f + 1 && self.used[f as usize % IN_RING][slot as usize] != v {
                            self.rollback_to = Some(self.rollback_to.map_or(f, |r| r.min(f)));
                        }
                    }
                    self.slots[slot as usize].advance();
                }
            }
            Msg::Hash { seat, frame, hash } => {
                if let Some(&mine) = self.my_hashes.get(&frame) { self.compare(frame, mine, seat, hash); }
                else {
                    let e = self.peer_hashes.entry(frame).or_default();
                    e.retain(|(s, _)| *s != seat);
                    e.push((seat, hash));
                    while self.peer_hashes.len() > 128 { let k = *self.peer_hashes.keys().next().unwrap(); self.peer_hashes.remove(&k); }
                }
            }
            Msg::Ping { n, t } => self.push(Outgoing { to: Some(from), text: wire::encode(&Msg::Pong { n, t }) }),
            Msg::Pong { t, .. } => {
                let s = now_ms.saturating_sub(t) as f64;
                let e = self.rtt.entry(from).or_insert(s);
                *e = *e * 0.7 + s * 0.3;
                self.stats.rtt_ms = self.rtt_ms();
            }
            Msg::SnapReq => { if self.is_host() && !self.snap_reqs.contains(&from) { self.snap_reqs.push(from); } }
            Msg::Snap { frame, hash, raw_len, idx, n, data } => {
                if !self.want_snapshot || raw_len > 256 << 20 { return; }
                let fresh = !matches!(&self.asm, Some(a) if a.frame == frame && a.hash == hash && a.parts.len() == n as usize);
                if fresh { self.asm = Some(Assembly { frame, hash, raw_len, parts: vec![None; n as usize] }); }
                let a = self.asm.as_mut().unwrap();
                a.parts[idx as usize] = Some(data);
                if a.parts.iter().all(|p| p.is_some()) {
                    let z: Vec<u8> = a.parts.iter().flat_map(|p| p.clone().unwrap()).collect();
                    let (frame, hash, raw_len) = (a.frame, a.hash, a.raw_len);
                    self.asm = None;
                    if let Ok(raw) = miniz_oxide::inflate::decompress_to_vec_with_limit(&z, raw_len as usize) {
                        if raw.len() == raw_len as usize && fnv1a64(&raw) == hash { self.ready_snap = Some((frame, raw)); }
                    }
                }
            }
        }
    }
}
