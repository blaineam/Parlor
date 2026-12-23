// SPDX-License-Identifier: AGPL-3.0-or-later
//! Remote seats, host side: a friend with a phone, a browser or the Apple app takes a controller seat in a game running here. Port of
//! `Apple/Parlor/Sources/RemoteSeat/RemoteSeatHost.swift` (docs/REMOTE-SEAT.md has the protocol and the security rules).
//!
//! * signalling rides the Tether relay lobby (`msg` frames tagged `{"k":"rs",...}`): `join` (the page's offer, the invite secret, a
//!   random guest id) answered by `answer`, `deny`, `full` or `kick`; the guest then leaves the lobby;
//! * media goes peer to peer over WebRTC (`parlor-remote`, str0m): one H.264 encode and one Opus encode (`encode.rs`) shared by every
//!   guest; controller masks come back on the `in` data channel and take over the guest's seat in the game loop (`Tap::apply`);
//! * the host approves every guest, can move or remove them, and rotates the secret with New link.
//!
//! `Table` is the pure state machine (every rule is testable without a socket); `SeatHost` wires it to the relay, the engine and the
//! encoder; `Tap` is the few shared bytes between the emulation thread and the rest.
use crate::encode::{self, EncCtl, Media};
use crate::pad::{PadState, PORTS};
use crate::relay::{self, Relay};
use crate::seat_policy as policy;
use parlor_remote::{Config as RemoteConfig, Remote};
use serde_json::{json, Value};
use std::collections::{BTreeMap, HashMap, HashSet};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{channel, sync_channel, Receiver, SyncSender};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

/// A guest stops holding buttons when their phone goes quiet for this long (a sleeping phone must not leave a button stuck).
pub const MASK_TTL: Duration = Duration::from_millis(600);
pub const MAX_OFFER_BYTES: usize = 14_000;
pub const MAX_PENDING: usize = 4;

// ------------------------------------------------------------------------------------------------------------- the tap

struct SeatIn {
    mask: u16,
    analog: [i16; 4],
    at: Instant,
}

/// What the emulation thread shares with the seat host: whether guests are watching (so pictures are worth copying), the queue to the
/// encoder, and the controller each seated guest is holding.
pub struct Tap {
    live: AtomicBool,
    media: Mutex<Option<SyncSender<Media>>>,
    seats: Mutex<[Option<SeatIn>; PORTS]>,
}

impl Tap {
    pub fn new() -> Arc<Tap> {
        Arc::new(Tap { live: AtomicBool::new(false), media: Mutex::new(None), seats: Mutex::new(Default::default()) })
    }
    pub fn live(&self) -> bool {
        self.live.load(Ordering::Relaxed)
    }
    fn attach(&self, tx: Option<SyncSender<Media>>) {
        *self.media.lock().unwrap_or_else(|e| e.into_inner()) = tx;
    }
    /// The emulation thread offers a finished picture. A full queue drops it: the game never waits for the encoder.
    pub fn video(&self, f: &parlor_host::Frame) {
        if !self.live() || f.width == 0 || f.height == 0 {
            return;
        }
        if let Some(tx) = self.media.lock().unwrap_or_else(|e| e.into_inner()).as_ref() {
            let _ = tx.try_send(Media::Video { w: f.width, h: f.height, bgra: f.bgra.clone() });
        }
    }
    /// The core's sound for this frame (16-bit stereo at `rate`).
    pub fn audio(&self, rate: f64, pcm: &[i16]) {
        if !self.live() || pcm.is_empty() {
            return;
        }
        if let Some(tx) = self.media.lock().unwrap_or_else(|e| e.into_inner()).as_ref() {
            let _ = tx.try_send(Media::Audio { rate, pcm: pcm.to_vec() });
        }
    }
    /// Seated guests' controllers replace the local ones for their ports; a quiet guest holds nothing.
    pub fn apply(&self, pads: &mut [PadState; PORTS]) {
        let g = self.seats.lock().unwrap_or_else(|e| e.into_inner());
        for (i, s) in g.iter().enumerate() {
            if let Some(s) = s {
                let fresh = s.at.elapsed() < MASK_TTL;
                pads[i] = if fresh { PadState { mask: s.mask, lx: s.analog[0], ly: s.analog[1], rx: s.analog[2], ry: s.analog[3] } } else { PadState::default() };
            }
        }
    }
    fn seat(&self, seat: usize, seated: bool) {
        if seat < PORTS {
            self.seats.lock().unwrap_or_else(|e| e.into_inner())[seat] = if seated { Some(SeatIn { mask: 0, analog: [0; 4], at: Instant::now() }) } else { None };
        }
    }
    fn input(&self, seat: usize, mask: u16, analog: [i16; 4]) {
        if let Some(Some(s)) = self.seats.lock().unwrap_or_else(|e| e.into_inner()).get_mut(seat) {
            *s = SeatIn { mask, analog, at: Instant::now() };
        }
    }
    #[cfg(test)]
    pub fn is_seated(&self, seat: usize) -> bool {
        self.seats.lock().unwrap_or_else(|e| e.into_inner()).get(seat).map(|s| s.is_some()).unwrap_or(false)
    }
}

// ----------------------------------------------------------------------------------------------------------- the table

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum State {
    Pending,
    Connecting,
    Live,
    Gone,
}

#[derive(Clone, Debug)]
pub struct Guest {
    pub id: u32,
    pub relay_peer: u32,
    /// Random per page load; relay peer ids are reused, this is the guest's identity for de-duplication and kicks.
    pub gid: String,
    pub name: String,
    pub state: State,
    /// Player index the guest controls (0 = first player); None = watching only.
    pub seat: Option<usize>,
    pub watch_only: bool,
    pub rtt_ms: i64,
    pub loss_percent: f64,
    pub tx_kbps: i64,
    pub joined: Instant,
    /// Its first keyframe request after joining is granted at once (see `KeyLimiter::request_first`).
    pub first_key_done: bool,
    /// The room member this guest is (see [`Pass`]); empty for a guest who came with the invite link.
    pub member: String,
}

/// A way in for one member of a netplay room whose game runs here: their own secret, let in without asking, into their own seat. The room
/// already knows them, so nobody has to approve them again; a page that is reloaded takes its old place back.
#[derive(Clone, Debug, PartialEq)]
pub struct Pass {
    pub member: String,
    pub secret: String,
    /// Player index, None = watching.
    pub seat: Option<usize>,
}

#[derive(Clone, Debug)]
pub struct TableConfig {
    pub secret: String,
    pub title: String,
    pub layout: String,
    /// The running system's id; the page draws that system's own controller. Empty when unknown.
    pub sys: String,
    pub core_ports: usize,
    pub host_players: usize,
    pub max_guests: usize,
    pub auto_approve: bool,
    pub accept_joins: bool,
    pub join_blocked_reason: String,
    pub passes: Vec<Pass>,
}

impl TableConfig {
    pub fn new(title: &str, layout: &str, sys: &str, core_ports: usize) -> TableConfig {
        TableConfig {
            secret: policy::make_secret(),
            title: title.into(),
            layout: layout.into(),
            sys: sys.into(),
            core_ports,
            host_players: 1,
            max_guests: policy::Device::Desktop.max_guests(),
            auto_approve: false,
            accept_joins: true,
            join_blocked_reason: "The host isn't taking guests right now.".into(),
            passes: vec![],
        }
    }
}

/// What the table wants done in the world.
#[derive(Debug, PartialEq)]
pub enum Fx {
    /// A relay message to a peer (None = everyone in the lobby).
    Signal(Option<u32>, Value),
    /// Give the engine this guest's offer; the answer goes back to `peer`.
    Accept { id: u32, peer: u32, sdp: String },
    /// Text on the guest's reliable channel (None = every live guest).
    Ctl(Option<u32>, Value),
    /// Close the guest's peer connection, after `after_ms` (so a last message can leave first).
    Remove(u32, u64),
    /// The roster changed.
    Changed,
    /// The encoder should emit a keyframe now.
    Keyframe,
}

pub struct Table {
    pub cfg: TableConfig,
    guests: BTreeMap<u32, Guest>,
    offers: HashMap<u32, String>,
    kicked: HashSet<String>,
    revoked: HashSet<String>,
    next_id: u32,
    tap: Arc<Tap>,
    keys: policy::KeyLimiter,
    epoch: Instant,
    paused: Option<String>,
}

fn rs(t: &str, why: Option<&str>) -> Value {
    json!({"k": "rs", "t": t, "why": why.unwrap_or("")})
}

impl Table {
    pub fn new(cfg: TableConfig, tap: Arc<Tap>) -> Table {
        Table { cfg, guests: BTreeMap::new(), offers: HashMap::new(), kicked: HashSet::new(), revoked: HashSet::new(), next_id: 1, tap, keys: policy::KeyLimiter::default(), epoch: Instant::now(), paused: None }
    }

    pub fn guests(&self) -> Vec<Guest> {
        let mut v: Vec<Guest> = self.guests.values().cloned().collect();
        v.sort_by_key(|g| g.joined);
        v
    }
    #[cfg(test)]
    pub fn guest(&self, id: u32) -> Option<&Guest> {
        self.guests.get(&id)
    }
    pub fn live_count(&self) -> usize {
        self.guests.values().filter(|g| g.state == State::Live).count()
    }
    /// Seats in use, plus the ones held for room members who are not in yet.
    fn taken(&self) -> Vec<usize> {
        self.guests.values().filter_map(|g| g.seat).chain(self.cfg.passes.iter().filter_map(|p| p.seat)).collect()
    }

    /// A relay message (`d` is the JSON body). Anything that is not a seat message is ignored.
    pub fn incoming(&mut self, from: u32, d: &Value, running: bool) -> Vec<Fx> {
        if d["k"].as_str() != Some("rs") {
            return vec![];
        }
        match d["t"].as_str() {
            Some("join") => self.join(from, d, running),
            Some("bye") => match self.guests.values().find(|g| g.relay_peer == from).map(|g| g.id) {
                Some(id) => self.drop_guest(id, false, 0),
                None => vec![],
            },
            _ => vec![],
        }
    }

    /// The relay says a peer left its lobby. A guest still waiting for approval is dropped; one connecting or connected carries on
    /// (it closes the relay socket on purpose once the media path is up).
    pub fn relay_peer_left(&mut self, peer: u32) -> Vec<Fx> {
        match self.guests.values().find(|g| g.relay_peer == peer && g.state == State::Pending).map(|g| g.id) {
            Some(id) => self.drop_guest(id, true, 0),
            None => vec![],
        }
    }

    fn join(&mut self, from: u32, d: &Value, running: bool) -> Vec<Fx> {
        let deny = |why: &str| vec![Fx::Signal(Some(from), rs("deny", Some(why)))];
        let gid: String = d["gid"].as_str().unwrap_or("").chars().take(32).collect();
        let dup = if gid.is_empty() { self.guests.values().any(|g| g.relay_peer == from) } else { self.guests.values().any(|g| g.gid == gid) };
        let pending = self.guests.values().filter(|g| g.state == State::Pending).count();
        let live = self.guests.values().filter(|g| g.state != State::Gone).count();
        if !running {
            return deny("The host isn't taking guests right now.");
        }
        if !gid.is_empty() && self.kicked.contains(&gid) {
            return deny("You were removed from this game.");
        }
        if !self.cfg.accept_joins {
            let why = self.cfg.join_blocked_reason.clone();
            return deny(&why);
        }
        let sdp = d["sdp"].as_str().filter(|s| s.len() <= MAX_OFFER_BYTES);
        let (Some(sdp), Some(1)) = (sdp, d["v"].as_i64()) else { return deny("That page is out of date. Reload and try again.") };
        let given = d["s"].as_str().unwrap_or("");
        let pass = self.cfg.passes.iter().find(|p| policy::secret_matches(given, &p.secret)).cloned();
        if pass.is_none() && !policy::secret_matches(given, &self.cfg.secret) {
            return deny("That invite link isn't valid any more. Ask for a new one.");
        }
        if dup {
            return vec![]; // a second join while one is open is ignored, not queued
        }
        let mut fx = vec![];
        let mut live = live;
        if let Some(p) = &pass {
            // The same member again (a reloaded page, a dropped connection): the new page replaces the old one.
            if let Some(old) = self.guests.values().find(|g| g.member == p.member).map(|g| g.id) {
                fx.extend(self.drop_guest(old, false, 0));
                live = live.saturating_sub(1);
            }
        } else if pending >= MAX_PENDING {
            return deny("Too many people are asking at once. Try again in a moment.");
        }
        if live >= self.cfg.max_guests {
            fx.push(Fx::Signal(Some(from), rs("full", None)));
            return fx;
        }
        let name: String = d["n"].as_str().unwrap_or("Guest").chars().filter(|c| *c != '\n' && *c != '\r').take(20).collect();
        let id = self.next_id;
        self.next_id += 1;
        self.guests.insert(id, Guest { id, relay_peer: from, gid, name: if name.is_empty() { "Guest".into() } else { name }, state: State::Pending, seat: None, watch_only: false, rtt_ms: -1, loss_percent: 0.0, tx_kbps: 0, joined: Instant::now(), first_key_done: false, member: pass.as_ref().map(|p| p.member.clone()).unwrap_or_default() });
        self.offers.insert(id, sdp.to_string());
        fx.push(Fx::Changed);
        if let Some(p) = pass {
            fx.extend(self.approve(id, p.seat, p.seat.is_none()));
        } else if self.cfg.auto_approve {
            fx.extend(self.approve(id, None, false));
        }
        fx
    }

    /// Lets the guest in. `seat` None = first free player seat, or watching if none; `watch` forces spectating.
    pub fn approve(&mut self, id: u32, seat: Option<usize>, watch: bool) -> Vec<Fx> {
        let taken = self.taken();
        let (hp, cp) = (self.cfg.host_players, self.cfg.core_ports);
        // A named seat is given only if it exists and nobody is in it.
        let watch = watch || seat.is_some_and(|s| s < hp || s >= cp || self.guests.values().any(|g| g.id != id && g.seat == Some(s)));
        let Some(g) = self.guests.get_mut(&id) else { return vec![] };
        if g.state != State::Pending {
            return vec![];
        }
        let Some(sdp) = self.offers.remove(&id) else { return vec![] };
        let want = if watch { None } else { seat.or_else(|| policy::next_seat(&taken, hp, cp)) };
        g.seat = want;
        g.state = State::Connecting;
        g.watch_only = watch;
        vec![Fx::Accept { id, peer: g.relay_peer, sdp }, Fx::Changed]
    }

    /// The room's members and their seats. A member no longer listed loses their way in, not a game they are already in.
    pub fn set_passes(&mut self, passes: Vec<Pass>) {
        let revoked = &self.revoked;
        self.cfg.passes = passes.into_iter().filter(|p| !revoked.contains(&p.member)).collect();
    }

    pub fn deny(&mut self, id: u32) -> Vec<Fx> {
        let mut fx = vec![];
        if let Some(g) = self.guests.get(&id) {
            fx.push(Fx::Signal(Some(g.relay_peer), rs("deny", Some("Your friend said no this time."))));
        }
        fx.extend(self.drop_guest(id, false, 0));
        fx
    }

    pub fn kick(&mut self, id: u32) -> Vec<Fx> {
        let mut fx = vec![];
        if let Some(g) = self.guests.get(&id) {
            if !g.gid.is_empty() {
                self.kicked.insert(g.gid.clone());
            }
            let member = g.member.clone();
            if !member.is_empty() {
                self.cfg.passes.retain(|p| p.member != member); // a removed member's own link stops working too
                self.revoked.insert(member);
            }
            fx.push(Fx::Ctl(Some(id), json!({"t": "kick"})));
            fx.push(Fx::Signal(Some(g.relay_peer), rs("kick", None)));
        }
        fx.extend(self.drop_guest(id, true, 400));
        fx
    }

    /// Move a guest to another seat (None = make them a watcher). Refuses a seat someone already holds.
    pub fn assign(&mut self, id: u32, seat: Option<usize>) -> Vec<Fx> {
        if !self.guests.contains_key(&id) {
            return vec![];
        }
        if let Some(s) = seat {
            if self.guests.values().any(|g| g.id != id && g.seat == Some(s)) || s < self.cfg.host_players || s >= self.cfg.core_ports {
                return vec![];
            }
        }
        let live = {
            let g = self.guests.get_mut(&id).unwrap();
            if let Some(old) = g.seat {
                self.tap.seat(old, false);
            }
            g.seat = seat;
            g.watch_only = seat.is_none();
            g.state == State::Live
        };
        if live {
            if let Some(s) = seat {
                self.tap.seat(s, true);
            }
        }
        let mut fx = vec![self.seat_message(id), Fx::Changed];
        fx.retain(|f| !matches!(f, Fx::Ctl(_, v) if v.is_null()));
        fx
    }

    fn seat_message(&self, id: u32) -> Fx {
        let seat = self.guests.get(&id).and_then(|g| g.seat).map(|s| s as i64).unwrap_or(-1);
        // `pad` (the system's own buttons) and `lib` (the host's game list) are additive: the page falls back to the layout name and
        // hides browsing. The desktop shares no game list (docs/DESKTOP.md), so `lib` is false.
        let mut m = json!({"t": "seat", "seat": seat, "layout": self.cfg.layout, "title": self.cfg.title, "lib": false});
        if !self.cfg.sys.is_empty() {
            m["sys"] = json!(self.cfg.sys);
        }
        Fx::Ctl(Some(id), m)
    }

    fn drop_guest(&mut self, id: u32, notify: bool, after_ms: u64) -> Vec<Fx> {
        let g = self.guests.remove(&id);
        self.offers.remove(&id);
        if let Some(s) = g.as_ref().and_then(|g| g.seat) {
            self.tap.seat(s, false);
        }
        let mut fx = vec![Fx::Remove(id, after_ms)];
        if notify || g.is_some() {
            fx.push(Fx::Changed);
        }
        fx
    }

    /// The engine's view of a guest: connected, disconnected, a data channel opened, a keyframe wanted, a gone.
    pub fn engine_event(&mut self, e: &Value) -> Vec<Fx> {
        let Some(g) = e["g"].as_u64().map(|g| g as u32) else { return vec![] };
        match e["e"].as_str() {
            Some("state") => {
                let s = e["s"].as_str().unwrap_or("");
                let mut seat_up = None;
                if let Some(gu) = self.guests.get_mut(&g) {
                    if s == "connected" {
                        gu.state = State::Live;
                        seat_up = gu.seat;
                    } else if gu.state == State::Live && s == "disconnected" {
                        gu.state = State::Gone;
                    }
                }
                if let Some(s) = seat_up {
                    self.tap.seat(s, true);
                }
                if self.guests.get(&g).map(|x| x.state) == Some(State::Gone) {
                    return self.drop_guest(g, true, 0);
                }
                vec![Fx::Changed]
            }
            Some("channel") => {
                if e["label"].as_str() == Some("ctl") && self.guests.contains_key(&g) {
                    let mut fx = vec![self.seat_message(g)];
                    if let Some(p) = &self.paused {
                        fx.push(Fx::Ctl(Some(g), pause_msg(p)));
                    }
                    return fx;
                }
                vec![]
            }
            Some("key") => self.key_request(Some(g)),
            Some("data") => self.data(g, e["d"].as_str().unwrap_or("")),
            Some("stats") => {
                if let Some(gu) = self.guests.get_mut(&g) {
                    gu.rtt_ms = e["rtt_ms"].as_i64().unwrap_or(gu.rtt_ms);
                    gu.loss_percent = e["loss"].as_f64().unwrap_or(0.0) * 100.0;
                    gu.tx_kbps = e["tx_kbps"].as_i64().unwrap_or(0);
                }
                vec![Fx::Changed]
            }
            Some("gone") => self.drop_guest(g, true, 0),
            _ => vec![],
        }
    }

    /// A guest lost a frame or its page stalled: at most one keyframe a second reaches the encoder (see `policy::KeyLimiter`). A request
    /// inside the gap is merged into one that `sweep` releases when the gap is over, not dropped.
    fn key_request(&mut self, guest: Option<u32>) -> Vec<Fx> {
        let now = self.epoch.elapsed().as_secs_f64();
        if let Some(gu) = guest.and_then(|g| self.guests.get_mut(&g)) {
            if !gu.first_key_done {
                gu.first_key_done = true;
                self.keys.request_first(now);
                return vec![Fx::Keyframe];
            }
        }
        match self.keys.request(now) {
            Some(w) if w <= 0.0 => vec![Fx::Keyframe],
            _ => vec![],
        }
    }

    fn data(&mut self, g: u32, text: &str) -> Vec<Fx> {
        let Ok(m) = serde_json::from_str::<Value>(text) else { return vec![] };
        match m["t"].as_str() {
            Some("in") => {
                let Some(gu) = self.guests.get(&g) else { return vec![] };
                let (State::Live, Some(seat)) = (gu.state, gu.seat) else { return vec![] };
                let mask = (m["m"].as_i64().unwrap_or(0) & 0xffff) as u16;
                let raw: Vec<i16> = m["a"].as_array().map(|a| a.iter().take(4).map(|x| x.as_i64().unwrap_or(0).clamp(-32768, 32767) as i16).collect()).unwrap_or_default();
                let analog = if raw.len() == 4 { [raw[0], raw[1], raw[2], raw[3]] } else { [0; 4] };
                self.tap.input(seat, mask, analog);
                vec![]
            }
            // The page's stall watchdog: it has shown no picture for a while and wants a fresh keyframe.
            Some("key") => self.key_request(Some(g)),
            Some("ping") => match m.get("ts") {
                Some(ts) => vec![Fx::Ctl(Some(g), json!({"t": "pong", "ts": ts}))],
                None => vec![],
            },
            // Guests browsing the host's games is not shared on the desktop: the page is told (`lib:false`) and never asks. An old or
            // hostile page that asks anyway gets an empty answer, not silence.
            Some("lib") => vec![Fx::Ctl(Some(g), json!({"t": "lib", "o": 0, "total": 0, "g": []}))],
            Some("cover") => match m["i"].as_i64() {
                Some(i) => vec![Fx::Ctl(Some(g), json!({"t": "cover", "i": i, "d": ""}))],
                None => vec![],
            },
            Some("bye") => self.drop_guest(g, true, 0), // the guest closed the tab: free the seat now instead of after the timeout
            _ => vec![],
        }
    }

    /// Guests that never finish connecting (a blocked network, a closed tab) must not hold a seat; a request nobody answers expires.
    pub fn sweep(&mut self) -> Vec<Fx> {
        let stale: Vec<u32> = self.guests.values().filter(|g| (g.state == State::Connecting && g.joined.elapsed() > Duration::from_secs(30)) || (g.state == State::Pending && g.joined.elapsed() > Duration::from_secs(120))).map(|g| g.id).collect();
        let mut fx = vec![];
        for id in stale {
            fx.extend(self.drop_guest(id, true, 0));
        }
        if self.keys.due_at().is_some_and(|t| self.epoch.elapsed().as_secs_f64() >= t) {
            self.keys.fired();
            fx.push(Fx::Keyframe);
        }
        fx
    }

    /// The game stopped (`Some(reason)`) or carries on (`None`): guests keep the connection and see the message over the frozen picture.
    pub fn set_paused(&mut self, reason: Option<&str>) -> Vec<Fx> {
        if self.paused.as_deref() == reason {
            return vec![];
        }
        self.paused = reason.map(String::from);
        let mut fx = vec![Fx::Ctl(None, match reason { Some(r) => pause_msg(r), None => json!({"t": "resumed"}) })];
        if reason.is_none() {
            fx.extend(self.key_request(None)); // the picture on the guests' side is stale: a clean frame, through the same limiter
        }
        fx
    }

    pub fn bye_all(&self) -> Vec<Fx> {
        vec![Fx::Signal(None, json!({"k": "rs", "t": "bye", "why": "The host ended the session."})), Fx::Ctl(None, json!({"t": "bye", "why": "The host ended the session."}))]
    }
}

fn pause_msg(reason: &str) -> Value {
    json!({"t": "paused", "why": reason, "text": policy::pause_text(reason)})
}

// ------------------------------------------------------------------------------------------------------------ the host

#[derive(Clone, Debug, PartialEq)]
pub enum Status {
    Connecting,
    Ready,
    Failed(String),
}

struct RemoteSink(Arc<Remote>);

impl encode::Sink for RemoteSink {
    fn video(&self, annexb: &[u8], pts_us: u64) {
        self.0.push_video(annexb, pts_us);
    }
    fn audio(&self, opus: &[u8], pts_us: u64) {
        self.0.push_audio(opus, pts_us);
    }
}

pub struct SeatHost {
    pub table: Table,
    pub code: String,
    pub status: Status,
    pub quality: policy::Quality,
    pub plan: policy::Plan,
    pub notices: Vec<String>,
    base: String,
    relay: Option<Relay>,
    pending_code: Option<Receiver<Result<String, String>>>,
    remote: Option<Arc<Remote>>,
    tap: Arc<Tap>,
    ctl: Arc<EncCtl>,
    stop: Arc<AtomicBool>,
    enc: Option<std::thread::JoinHandle<()>>,
    link: policy::Link,
    fps_gov: policy::FpsGovernor,
    best_rtt: HashMap<u32, i64>,
    last_health: Instant,
    removals: Vec<(Instant, u32)>,
    pub changed: bool,
}

pub struct GameCfg {
    pub title: String,
    pub layout: String,
    pub sys: String,
    pub core_ports: usize,
}

impl SeatHost {
    /// Starts hosting: the room code comes from the relay in the background; the engine and the encoder start at once.
    pub fn start(tap: Arc<Tap>, base: &str, game: GameCfg, loopback: bool) -> SeatHost {
        let cfg = TableConfig::new(&game.title, &game.layout, &game.sys, game.core_ports);
        let plan = policy::plan(policy::Quality::Auto, 0, None, 0.0, 0, false, policy::Device::Desktop, policy::Network::Wired, None);
        let ctl = EncCtl::new(plan.kbps, plan.height, plan.fps);
        let stop = Arc::new(AtomicBool::new(false));
        let mut h = SeatHost {
            table: Table::new(cfg, tap.clone()),
            code: String::new(),
            status: Status::Connecting,
            quality: policy::Quality::Auto,
            link: policy::Link::new(plan.kbps),
            fps_gov: policy::FpsGovernor::default(),
            plan,
            notices: vec![],
            base: base.to_string(),
            relay: None,
            pending_code: None,
            remote: None,
            tap: tap.clone(),
            ctl: ctl.clone(),
            stop: stop.clone(),
            enc: None,
            best_rtt: HashMap::new(),
            last_health: Instant::now(),
            removals: vec![],
            changed: true,
        };
        match Remote::new(RemoteConfig { loopback, ..RemoteConfig::default() }) {
            Ok(r) => {
                let r = Arc::new(r);
                let (tx, rx) = sync_channel(3);
                tap.attach(Some(tx));
                let sink = RemoteSink(r.clone());
                h.enc = std::thread::Builder::new().name("parlor-seat-encode".into()).spawn(move || encode::run(rx, sink, ctl, stop)).ok();
                h.remote = Some(r);
            }
            Err(e) => h.status = Status::Failed(format!("Could not open a network port for guests ({e}).")),
        }
        if h.remote.is_some() {
            let (tx, rx) = channel();
            let b = base.to_string();
            std::thread::spawn(move || {
                let _ = tx.send(relay::new_code(&b));
            });
            h.pending_code = Some(rx);
        }
        h
    }

    pub fn invite_url(&self) -> String {
        policy::invite_url(&self.base, &self.code, &self.table.cfg.secret)
    }
    pub fn app_link(&self) -> String {
        policy::app_link(&self.code, &self.table.cfg.secret)
    }

    pub fn take_notices(&mut self) -> Vec<String> {
        std::mem::take(&mut self.notices)
    }

    /// Once a frame (or a few times a second): relay messages, engine events, expiry, link health.
    pub fn poll(&mut self) {
        if let Some(m) = self.ctl.take_error() {
            self.notices.push(m);
            self.changed = true;
        }
        if let Some(rx) = &self.pending_code {
            match rx.try_recv() {
                Ok(Ok(code)) => {
                    self.relay = Some(Relay::connect(&self.base, &code, "Parlor"));
                    self.code = code;
                    self.pending_code = None;
                    self.status = Status::Ready;
                    self.changed = true;
                }
                Ok(Err(e)) => {
                    self.status = Status::Failed(format!("Couldn't reach the lobby ({e})."));
                    self.pending_code = None;
                }
                Err(_) => {}
            }
        }
        let mut fx: Vec<Fx> = vec![];
        if let Some(r) = &self.relay {
            while let Ok(ev) = r.rx.try_recv() {
                match ev {
                    relay::Event::Msg { from, data } => {
                        if let Ok(v) = serde_json::from_str::<Value>(&data) {
                            fx.extend(self.table.incoming(from, &v, self.remote.is_some()));
                        }
                    }
                    relay::Event::Leave { id, .. } => fx.extend(self.table.relay_peer_left(id)),
                    relay::Event::Failed(why) => self.status = Status::Failed(why),
                    _ => {}
                }
            }
        }
        if let Some(r) = &self.remote {
            let mut budget = 400;
            while budget > 0 {
                let Some(e) = r.poll_event() else { break };
                budget -= 1;
                if let Ok(v) = serde_json::from_str::<Value>(&e) {
                    if v["e"] == "stats" {
                        self.changed = true;
                    }
                    fx.extend(self.table.engine_event(&v));
                }
            }
        }
        fx.extend(self.table.sweep());
        let now = Instant::now();
        let due: Vec<u32> = self.removals.iter().filter(|(t, _)| *t <= now).map(|(_, id)| *id).collect();
        self.removals.retain(|(t, _)| *t > now);
        for id in due {
            if let Some(r) = &self.remote {
                r.remove(id);
            }
        }
        self.run(fx);
        self.health();
        self.tap.live.store(self.table.live_count() > 0, Ordering::Relaxed);
    }

    fn run(&mut self, fx: Vec<Fx>) {
        for f in fx {
            match f {
                Fx::Signal(to, v) => {
                    if let Some(r) = &self.relay {
                        r.send(to, &v.to_string());
                    }
                }
                Fx::Accept { id, peer, sdp } => {
                    let res = self.remote.as_ref().map(|r| r.accept(id, &sdp)).unwrap_or_else(|| Err("not running".into()));
                    match res {
                        Ok(answer) => {
                            if let Some(r) = &self.relay {
                                r.send(Some(peer), &json!({"k": "rs", "t": "answer", "sdp": answer}).to_string());
                            }
                        }
                        Err(e) => {
                            if let Some(r) = &self.relay {
                                r.send(Some(peer), &rs("deny", Some(&format!("Couldn't set up the connection ({e})."))).to_string());
                            }
                            let more = self.table.deny_silent(id);
                            self.run(more);
                        }
                    }
                }
                Fx::Ctl(to, v) => {
                    if let Some(r) = &self.remote {
                        r.send_text(to, "ctl", &v.to_string());
                    }
                }
                Fx::Remove(id, after_ms) => {
                    if after_ms == 0 {
                        if let Some(r) = &self.remote {
                            r.remove(id);
                        }
                    } else {
                        self.removals.push((Instant::now() + Duration::from_millis(after_ms), id));
                    }
                }
                Fx::Changed => self.changed = true,
                Fx::Keyframe => self.ctl.key.store(true, Ordering::Relaxed),
            }
        }
    }

    /// About once a second: the worst guest's loss and extra delay steer the shared bitrate (`Link`), the plan sets the picture size.
    fn health(&mut self) {
        if self.last_health.elapsed() < Duration::from_millis(950) {
            return;
        }
        let (mut loss, mut queue, mut sent, mut any) = (0.0f64, 0i64, 0i64, false);
        for g in self.table.guests().iter().filter(|g| g.state == State::Live && g.rtt_ms >= 0) {
            let best = g.rtt_ms.min(self.best_rtt.get(&g.id).map(|b| b + 1).unwrap_or(g.rtt_ms));
            self.best_rtt.insert(g.id, best);
            if !any || g.tx_kbps < sent {
                sent = g.tx_kbps;
            }
            loss = loss.max(g.loss_percent);
            queue = queue.max(g.rtt_ms - best);
            any = true;
        }
        if !any {
            return;
        }
        self.last_health = Instant::now();
        let guests = self.table.live_count().max(1) as i64;
        let ceiling = policy::link_ceiling(self.quality).min(policy::UPLINK_BUDGET_KBPS / guests).max(policy::FLOOR_KBPS);
        let kbps = self.link.step(loss, queue, sent, ceiling);
        let drop = {
            let seen = self.ctl.seen.swap(0, Ordering::Relaxed).max(1);
            self.ctl.dropped.swap(0, Ordering::Relaxed) as f64 / seen as f64
        };
        let capped = self.fps_gov.step(drop, loss);
        let plan = policy::plan_with(self.quality, self.table.live_count(), Some(kbps), drop, 0, false, policy::Device::Desktop, policy::Network::Wired, Some(&self.plan), Some(capped));
        self.ctl.kbps.store(plan.kbps, Ordering::Relaxed);
        self.ctl.height.store(plan.height, Ordering::Relaxed);
        self.ctl.fps.store(plan.fps, Ordering::Relaxed);
        self.plan = plan;
        self.changed = true;
    }

    // ---- host actions (the window calls these)

    pub fn approve(&mut self, id: u32, watch: bool) {
        let fx = self.table.approve(id, None, watch);
        self.run(fx);
    }
    pub fn deny(&mut self, id: u32) {
        let fx = self.table.deny(id);
        self.run(fx);
    }
    pub fn kick(&mut self, id: u32) {
        let fx = self.table.kick(id);
        self.run(fx);
    }
    pub fn assign(&mut self, id: u32, seat: Option<usize>) {
        let fx = self.table.assign(id, seat);
        self.run(fx);
    }
    pub fn set_auto_approve(&mut self, on: bool) {
        self.table.cfg.auto_approve = on;
    }
    /// Rotates the secret: the old link stops working for new guests; people already at the table stay.
    pub fn new_link(&mut self) {
        self.table.cfg.secret = policy::make_secret();
        self.changed = true;
    }
    pub fn set_quality(&mut self, q: policy::Quality) {
        self.quality = q;
        let (_, kbps) = q.start();
        self.link = policy::Link::new(kbps);
        self.fps_gov = policy::FpsGovernor::default();
        let plan = policy::plan(q, self.table.live_count(), None, 0.0, 0, false, policy::Device::Desktop, policy::Network::Wired, None);
        self.ctl.kbps.store(plan.kbps, Ordering::Relaxed);
        self.ctl.height.store(plan.height, Ordering::Relaxed);
        self.ctl.fps.store(plan.fps, Ordering::Relaxed);
        self.plan = plan;
    }
    pub fn set_paused(&mut self, reason: Option<&str>) {
        let fx = self.table.set_paused(reason);
        self.run(fx);
    }

    pub fn stop(&mut self) {
        let fx = if self.table.guests().is_empty() { vec![] } else { self.table.bye_all() };
        let had = !fx.is_empty();
        self.run(fx);
        if had {
            std::thread::sleep(Duration::from_millis(150)); // let the goodbye leave before the connections close
        }
        self.stop.store(true, Ordering::Relaxed);
        self.tap.attach(None);
        self.tap.live.store(false, Ordering::Relaxed);
        for g in self.table.guests() {
            if let Some(s) = g.seat {
                self.tap.seat(s, false);
            }
        }
        self.relay = None;
        self.remote = None; // closes the engine
        if let Some(j) = self.enc.take() {
            let _ = j.join();
        }
    }
}

impl Drop for SeatHost {
    fn drop(&mut self) {
        self.stop();
    }
}

impl Table {
    /// Drops a guest the engine refused, with no message (the caller already sent the refusal).
    fn deny_silent(&mut self, id: u32) -> Vec<Fx> {
        self.drop_guest(id, false, 0)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::net::{SocketAddr, UdpSocket};
    use str0m::change::SdpAnswer;
    use str0m::media::{Direction, MediaKind};
    use str0m::net::{Protocol, Receive};
    use str0m::{Candidate, Event, Input, Output, Rtc};

    fn table() -> Table {
        let mut c = TableConfig::new("Game", "nes", "nes", 2);
        c.secret = "SECRETSECRET1234".into();
        Table::new(c, Tap::new())
    }
    fn join(gid: &str, secret: &str, v: i64, sdp: &str) -> Value {
        json!({"k": "rs", "t": "join", "v": v, "gid": gid, "n": "Pat", "s": secret, "sdp": sdp})
    }
    fn deny_reason(fx: &[Fx]) -> Option<String> {
        fx.iter().find_map(|f| match f {
            Fx::Signal(_, v) if v["t"] == "deny" => v["why"].as_str().map(String::from),
            _ => None,
        })
    }

    #[test]
    fn a_good_join_waits_for_approval_and_the_secret_is_checked() {
        let mut t = table();
        assert!(deny_reason(&t.incoming(5, &join("g1", "WRONGWRONGWRONG1", 1, "v=0"), true)).unwrap().contains("isn't valid"));
        assert!(t.guests().is_empty());
        let fx = t.incoming(5, &join("g1", "SECRETSECRET1234", 1, "v=0"), true);
        assert!(fx.contains(&Fx::Changed));
        assert_eq!(t.guests().len(), 1);
        assert_eq!(t.guests()[0].state, State::Pending);
        // Nothing is given to the engine until the host says yes.
        assert!(!fx.iter().any(|f| matches!(f, Fx::Accept { .. })));
        let fx = t.approve(1, None, false);
        assert!(fx.iter().any(|f| matches!(f, Fx::Accept { id: 1, peer: 5, .. })));
        assert_eq!(t.guest(1).unwrap().seat, Some(1), "the first guest takes the seat after the host's");
    }

    #[test]
    fn bad_pages_banned_guests_and_crowds_are_refused_with_apples_words() {
        let mut t = table();
        assert!(deny_reason(&t.incoming(1, &join("a", "SECRETSECRET1234", 2, "v=0"), true)).unwrap().contains("out of date"));
        assert!(deny_reason(&t.incoming(1, &join("a", "SECRETSECRET1234", 1, &"x".repeat(MAX_OFFER_BYTES + 1)), true)).unwrap().contains("out of date"));
        assert!(deny_reason(&t.incoming(1, &join("a", "SECRETSECRET1234", 1, "v=0"), false)).unwrap().contains("isn't taking guests"));
        t.cfg.accept_joins = false;
        assert!(deny_reason(&t.incoming(1, &join("a", "SECRETSECRET1234", 1, "v=0"), true)).is_some());
        t.cfg.accept_joins = true;
        for i in 0..MAX_PENDING as u32 {
            t.incoming(10 + i, &join(&format!("g{i}"), "SECRETSECRET1234", 1, "v=0"), true);
        }
        assert!(deny_reason(&t.incoming(99, &join("late", "SECRETSECRET1234", 1, "v=0"), true)).unwrap().contains("Too many"));
        // A second join from the same guest id is ignored, not queued.
        assert!(t.incoming(10, &join("g0", "SECRETSECRET1234", 1, "v=0"), true).is_empty());
        // A kicked guest id is refused for good; the message and the secret rotation are the host's real controls.
        t.kick(1);
        assert!(deny_reason(&t.incoming(7, &join("g0", "SECRETSECRET1234", 1, "v=0"), true)).unwrap().contains("removed"));
    }

    #[test]
    fn a_room_members_pass_lets_them_into_their_own_seat_without_asking() {
        let mut t = table();
        t.cfg.core_ports = 4;
        t.set_passes(vec![Pass { member: "ann".into(), secret: "ANNSECRET1234567".into(), seat: Some(2) }, Pass { member: "bob".into(), secret: "BOBSECRET1234567".into(), seat: Some(1) }, Pass { member: "wes".into(), secret: "WESSECRET1234567".into(), seat: None }]);
        // Someone with the plain invite link still has to ask, and never gets a seat that is held for a member.
        t.incoming(9, &join("link", "SECRETSECRET1234", 1, "v=0"), true);
        assert_eq!(t.guests()[0].state, State::Pending);
        t.approve(1, None, false);
        assert_eq!(t.guest(1).unwrap().seat, Some(3), "seats 1 and 2 are held");
        let fx = t.incoming(5, &join("a", "ANNSECRET1234567", 1, "v=0"), true);
        assert!(fx.iter().any(|f| matches!(f, Fx::Accept { id: 2, peer: 5, .. })), "let in at once");
        assert_eq!((t.guest(2).unwrap().seat, t.guest(2).unwrap().member.as_str()), (Some(2), "ann"), "her own seat, whoever came first");
        t.incoming(6, &join("w", "WESSECRET1234567", 1, "v=0"), true);
        assert!(t.guest(3).unwrap().watch_only && t.guest(3).unwrap().seat.is_none());
        // A reloaded page has a new guest id: it takes the member's place back instead of finding the seat taken.
        let fx = t.incoming(7, &join("a2", "ANNSECRET1234567", 1, "v=0"), true);
        assert!(fx.contains(&Fx::Remove(2, 0)));
        assert_eq!(t.guests().iter().filter(|g| g.member == "ann").map(|g| (g.id, g.seat)).collect::<Vec<_>>(), vec![(4, Some(2))]);
        // Removed from the game: neither the page nor the pass gets them back in, even when the room sends its list again.
        t.kick(4);
        t.set_passes(vec![Pass { member: "ann".into(), secret: "ANNSECRET1234567".into(), seat: Some(2) }]);
        assert!(deny_reason(&t.incoming(8, &join("a3", "ANNSECRET1234567", 1, "v=0"), true)).is_some());
    }

    #[test]
    fn a_full_table_says_full_and_names_are_trimmed() {
        let mut t = table();
        t.cfg.max_guests = 1;
        let mut j = join("a", "SECRETSECRET1234", 1, "v=0");
        j["n"] = json!("Line\nBreak and a very long name that keeps going");
        t.incoming(1, &j, true);
        assert_eq!(t.guests()[0].name.chars().count(), 20);
        assert!(!t.guests()[0].name.contains('\n'));
        let fx = t.incoming(2, &join("b", "SECRETSECRET1234", 1, "v=0"), true);
        assert!(fx.iter().any(|f| matches!(f, Fx::Signal(Some(2), v) if v["t"] == "full")));
    }

    #[test]
    fn seats_follow_the_core_and_watchers_stay_watchers() {
        let mut t = table(); // two ports, the host holds one
        t.incoming(1, &join("a", "SECRETSECRET1234", 1, "v=0"), true);
        t.incoming(2, &join("b", "SECRETSECRET1234", 1, "v=0"), true);
        t.approve(1, None, false);
        t.approve(2, None, false);
        assert_eq!(t.guest(1).unwrap().seat, Some(1));
        assert_eq!(t.guest(2).unwrap().seat, None, "a two-player game has one seat for guests: the second watches");
        t.incoming(3, &join("c", "SECRETSECRET1234", 1, "v=0"), true);
        t.approve(3, None, true);
        assert!(t.guest(3).unwrap().watch_only);
        // Moving: an occupied or host seat is refused; a free seat works; a watcher can be given one once it is free.
        assert!(t.assign(2, Some(1)).is_empty());
        assert!(t.assign(2, Some(0)).is_empty());
        assert!(!t.assign(1, None).is_empty());
        assert!(!t.assign(2, Some(1)).is_empty());
        assert_eq!(t.guest(2).unwrap().seat, Some(1));
    }

    #[test]
    fn a_connected_guest_drives_its_seat_and_a_quiet_one_lets_go() {
        let mut t = table();
        let tap = t.tap.clone();
        t.incoming(1, &join("a", "SECRETSECRET1234", 1, "v=0"), true);
        t.approve(1, None, false);
        let mut pads = [PadState::default(); PORTS];
        pads[1].mask = 0x5555;
        tap.apply(&mut pads);
        assert_eq!(pads[1].mask, 0x5555, "not seated until the connection is up: the host's own controller still works");
        t.engine_event(&json!({"e": "state", "g": 1, "s": "connected"}));
        assert!(tap.is_seated(1));
        t.engine_event(&json!({"e": "data", "g": 1, "ch": "in", "d": r#"{"t":"in","q":3,"m":16,"a":[100,-200,0,32767]}"#}));
        let mut pads = [PadState::default(); PORTS];
        pads[1].mask = 0x5555;
        pads[0].mask = 0x8;
        tap.apply(&mut pads);
        assert_eq!((pads[1].mask, pads[1].lx, pads[1].ly, pads[1].ry), (16, 100, -200, 32767));
        assert_eq!(pads[0].mask, 0x8, "the host's own seat is untouched");
        std::thread::sleep(MASK_TTL + Duration::from_millis(50));
        let mut pads = [PadState::default(); PORTS];
        pads[1].mask = 0x5555;
        tap.apply(&mut pads);
        assert_eq!(pads[1], PadState::default(), "a guest who went quiet holds nothing (no stuck buttons)");
        // Input for a watcher, from an unknown guest or in a bad shape changes nothing.
        t.engine_event(&json!({"e": "data", "g": 9, "ch": "in", "d": r#"{"t":"in","m":1}"#}));
        t.engine_event(&json!({"e": "data", "g": 1, "ch": "in", "d": "not json"}));
        // A kick frees the seat at once.
        let fx = t.kick(1);
        assert!(!tap.is_seated(1));
        assert!(fx.iter().any(|f| matches!(f, Fx::Remove(1, 400))));
    }

    #[test]
    fn resume_keyframe_goes_through_the_limiter_and_a_joiners_first_key_does_not_wait() {
        let mut t = table();
        t.incoming(1, &join("a", "SECRETSECRET1234", 1, "v=0"), true);
        t.approve(1, None, false);
        t.set_paused(Some("menu"));
        assert!(t.set_paused(None).contains(&Fx::Keyframe), "the first one goes at once");
        t.set_paused(Some("menu"));
        assert!(!t.set_paused(None).contains(&Fx::Keyframe), "a quick second resume is held back by the limiter");
        // A guest who joins now still gets its first keyframe immediately, then is rate limited.
        t.incoming(2, &join("b", "SECRETSECRET1234", 1, "v=0"), true);
        t.approve(2, None, true);
        assert_eq!(t.engine_event(&json!({"e": "key", "g": 2})), vec![Fx::Keyframe]);
        assert!(t.engine_event(&json!({"e": "key", "g": 2})).is_empty());
    }

    #[test]
    fn engine_events_pings_pauses_and_keyframes() {
        let mut t = table();
        t.incoming(1, &join("a", "SECRETSECRET1234", 1, "v=0"), true);
        t.approve(1, None, false);
        let fx = t.engine_event(&json!({"e": "data", "g": 1, "ch": "ctl", "d": r#"{"t":"ping","ts":123.5}"#}));
        assert_eq!(fx, vec![Fx::Ctl(Some(1), json!({"t": "pong", "ts": 123.5}))]);
        // The ctl channel opening is the cue to send the seat (and the pause bar, if the game is paused).
        t.set_paused(Some("menu"));
        let fx = t.engine_event(&json!({"e": "channel", "g": 1, "label": "ctl"}));
        assert_eq!(fx.len(), 2);
        assert!(matches!(&fx[0], Fx::Ctl(Some(1), v) if v["t"] == "seat" && v["seat"] == 1 && v["layout"] == "nes" && v["title"] == "Game"));
        assert!(matches!(&fx[1], Fx::Ctl(Some(1), v) if v["t"] == "paused" && v["text"].as_str().unwrap().starts_with("Host paused")));
        assert!(t.set_paused(Some("menu")).is_empty(), "idempotent");
        let fx = t.set_paused(None);
        assert!(fx.contains(&Fx::Keyframe) && fx.iter().any(|f| matches!(f, Fx::Ctl(None, v) if v["t"] == "resumed")));
        // Keyframe requests are rate limited to one per second.
        assert_eq!(t.engine_event(&json!({"e": "key", "g": 1})), vec![Fx::Keyframe], "guest 1's first request");
        assert!(t.engine_event(&json!({"e": "key", "g": 1})).is_empty());
        // A guest that disconnects after being live is dropped; one that leaves with "bye" frees the seat at once.
        t.engine_event(&json!({"e": "state", "g": 1, "s": "connected"}));
        let fx = t.engine_event(&json!({"e": "data", "g": 1, "ch": "ctl", "d": r#"{"t":"bye"}"#}));
        assert!(fx.contains(&Fx::Remove(1, 0)));
        assert!(t.guests().is_empty());
    }

    #[test]
    fn a_waiting_guest_who_leaves_the_lobby_is_dropped_but_a_connecting_one_is_not() {
        let mut t = table();
        t.incoming(4, &join("a", "SECRETSECRET1234", 1, "v=0"), true);
        t.incoming(5, &join("b", "SECRETSECRET1234", 1, "v=0"), true);
        t.approve(2, None, false);
        t.relay_peer_left(4);
        t.relay_peer_left(5);
        assert_eq!(t.guests().len(), 1);
        assert_eq!(t.guests()[0].id, 2, "browser guests leave the relay on purpose once the media path is up");
    }

    #[test]
    fn library_requests_get_an_honest_empty_answer() {
        let mut t = table();
        t.incoming(1, &join("a", "SECRETSECRET1234", 1, "v=0"), true);
        let fx = t.engine_event(&json!({"e": "data", "g": 1, "ch": "ctl", "d": r#"{"t":"lib"}"#}));
        assert!(matches!(&fx[0], Fx::Ctl(Some(1), v) if v["total"] == 0));
        let fx = t.engine_event(&json!({"e": "data", "g": 1, "ch": "ctl", "d": r#"{"t":"cover","i":4}"#}));
        assert!(matches!(&fx[0], Fx::Ctl(Some(1), v) if v["i"] == 4 && v["d"] == ""));
    }

    // ---------------------------------------------------------------------------- wire vectors (Apple's messages)

    /// Messages exactly as `RemoteSeatHost.swift` and the seat page (`crates/parlor-remote/web/index.html`) put them on the wire, kept in
    /// `testdata/seat-wire.json`. The desktop must read every guest message and write every host message with the same fields.
    #[test]
    fn the_wire_matches_the_apple_host_and_the_seat_page() {
        let v: Value = serde_json::from_str(include_str!("../testdata/seat-wire.json")).unwrap();
        // Host to guest, relay: the shapes Apple's host sends (keys compared as sets, not order: Swift's JSONSerialization does not order).
        let keys = |x: &Value| -> Vec<String> { let mut k: Vec<String> = x.as_object().unwrap().keys().cloned().collect(); k.sort(); k };
        assert_eq!(keys(&rs("deny", Some("x"))), keys(&v["relay"]["deny"]));
        assert_eq!(keys(&json!({"k": "rs", "t": "answer", "sdp": "v=0"})), keys(&v["relay"]["answer"]));
        assert_eq!(keys(&rs("full", None)), keys(&v["relay"]["full"]));
        // The guest's join, as the page sends it, is accepted by the desktop host and nothing else about it is needed.
        let mut t = table();
        let mut j = v["relay"]["join"].clone();
        j["s"] = json!("SECRETSECRET1234");
        let fx = t.incoming(3, &j, true);
        assert!(fx.contains(&Fx::Changed), "the page's join is a valid join");
        assert_eq!(t.guests()[0].gid, j["gid"].as_str().unwrap());
        // Control channel: the seat message and the paused/resumed/kick/bye/pong shapes.
        t.approve(1, None, false);
        let seat = t.engine_event(&json!({"e": "channel", "g": 1, "label": "ctl"}));
        let Fx::Ctl(_, m) = &seat[0] else { panic!() };
        for k in v["ctl"]["seat"].as_object().unwrap().keys().filter(|k| *k != "pad") {
            assert!(m.get(k).is_some(), "seat message lacks `{k}`");
        }
        assert_eq!(m["seat"], v["ctl"]["seat"]["seat"]);
        let paused = pause_msg("background");
        assert_eq!(keys(&paused), keys(&v["ctl"]["paused"]));
        assert_eq!(paused["text"], v["ctl"]["paused"]["text"], "the sentence Apple sends, which the page keys its bar on");
        for (n, fx) in [("kick", t.kick(1)), ("bye", t.bye_all())] {
            let m = fx.iter().find_map(|f| if let Fx::Ctl(_, m) = f { Some(m.clone()) } else { None });
            if n == "kick" {
                assert_eq!(m.unwrap(), v["ctl"]["kick"]);
            } else {
                assert_eq!(keys(&m.unwrap()), keys(&v["ctl"]["bye"]));
            }
        }
        // Guest to host on the `in` channel: mask and sticks, and a ping.
        let mut t = table();
        t.incoming(1, &join("a", "SECRETSECRET1234", 1, "v=0"), true);
        t.approve(1, None, false);
        t.engine_event(&json!({"e": "state", "g": 1, "s": "connected"}));
        t.engine_event(&json!({"e": "data", "g": 1, "ch": "in", "d": v["in"]["stick"].to_string()}));
        let mut pads = [PadState::default(); PORTS];
        t.tap.apply(&mut pads);
        assert_eq!((pads[1].mask, pads[1].lx), (v["in"]["stick"]["m"].as_u64().unwrap() as u16, v["in"]["stick"]["a"][0].as_i64().unwrap() as i16));
        let pong = t.engine_event(&json!({"e": "data", "g": 1, "ch": "ctl", "d": v["in"]["ping"].to_string()}));
        assert_eq!(pong, vec![Fx::Ctl(Some(1), json!({"t": "pong", "ts": v["in"]["ping"]["ts"]}))]);
    }

    // ------------------------------------------------------------------------------ the whole path, with a stand-in browser

    struct Browser {
        rtc: Rtc,
        sock: UdpSocket,
        addr: SocketAddr,
        video: Vec<Vec<u8>>,
        audio: usize,
        channels: Vec<(str0m::channel::ChannelId, String)>,
        text: Vec<String>,
        connected: bool,
    }

    impl Browser {
        fn new() -> (Browser, String, str0m::change::SdpPendingOffer) {
            let sock = UdpSocket::bind("127.0.0.1:0").unwrap();
            let addr = sock.local_addr().unwrap();
            let mut rtc = Rtc::builder().build(Instant::now());
            rtc.add_local_candidate(Candidate::host(addr, "udp").unwrap());
            let mut api = rtc.sdp_api();
            api.add_media(MediaKind::Video, Direction::RecvOnly, None, None, None);
            api.add_media(MediaKind::Audio, Direction::RecvOnly, None, None, None);
            api.add_channel("ctl".into());
            api.add_channel("in".into());
            let (offer, pending) = api.apply().unwrap();
            (Browser { rtc, sock, addr, video: vec![], audio: 0, channels: vec![], text: vec![], connected: false }, offer.to_sdp_string(), pending)
        }
        fn step(&mut self) {
            let mut buf = vec![0u8; 2048];
            let mut next = Instant::now() + Duration::from_millis(5);
            loop {
                match self.rtc.poll_output().unwrap() {
                    Output::Timeout(t) => {
                        next = next.min(t);
                        break;
                    }
                    Output::Transmit(t) => {
                        let _ = self.sock.send_to(&t.contents, t.destination);
                    }
                    Output::Event(e) => match e {
                        Event::Connected => self.connected = true,
                        Event::MediaData(d) => {
                            if d.params.spec().codec.is_audio() {
                                self.audio += 1
                            } else {
                                self.video.push(d.data.to_vec())
                            }
                        }
                        Event::ChannelOpen(id, label) => self.channels.push((id, label)),
                        Event::ChannelData(d) => {
                            if let Ok(s) = std::str::from_utf8(&d.data) {
                                self.text.push(s.to_string())
                            }
                        }
                        _ => {}
                    },
                }
            }
            let wait = next.saturating_duration_since(Instant::now()).max(Duration::from_millis(1));
            self.sock.set_read_timeout(Some(wait)).unwrap();
            if let Ok((n, src)) = self.sock.recv_from(&mut buf) {
                if let Ok(contents) = (&buf[..n]).try_into() {
                    let _ = self.rtc.handle_input(Input::Receive(Instant::now(), Receive { proto: Protocol::Udp, source: src, destination: self.addr, contents }));
                }
            }
            let _ = self.rtc.handle_input(Input::Timeout(Instant::now()));
        }
        fn send(&mut self, label: &str, text: &str) {
            let id = self.channels.iter().find(|(_, l)| l == label).map(|(i, _)| *i).expect("channel open");
            let _ = self.rtc.channel(id).unwrap().write(false, text.as_bytes());
        }
    }

    fn picture(n: usize) -> parlor_host::Frame {
        let (w, h) = (256usize, 240usize);
        let mut bgra = vec![255u8; w * h * 4];
        for y in 0..h {
            for x in 0..w {
                let o = (y * w + x) * 4;
                bgra[o] = ((x + n * 4) & 255) as u8;
                bgra[o + 1] = y as u8;
                bgra[o + 2] = 90;
            }
        }
        parlor_host::Frame { width: w as u32, height: h as u32, bgra, seq: n as u64 }
    }

    /// The guest's side of a whole seat, as the page does it, until its button has reached player 2 and it has seen and heard the game. With
    /// `ask` the host must let them in; without it their secret alone must do.
    fn guest_plays(host: &mut SeatHost, tap: &Arc<Tap>, base: &str, secret: &str, ask: bool) -> Browser {
        // The guest, as the page does it.
        let guest = Relay::connect(base, &host.code, "Pat");
        let (mut b, offer, pending) = Browser::new();
        let mut pending = Some(pending);
        let mut host_peer = None;
        let (mut answered, mut approved) = (false, !ask);
        let mut sent_join = false;
        let mut pushed = 0usize;
        let mut got_input = false;
        let mut got_seat_text = false;
        let deadline = Instant::now() + Duration::from_secs(40);
        while Instant::now() < deadline {
            host.poll();
            while let Ok(ev) = guest.rx.try_recv() {
                eprintln!("guest relay event: {}", format!("{ev:?}").chars().take(160).collect::<String>());
                match ev {
                    relay::Event::Welcome { host: h, .. } => host_peer = Some(h),
                    relay::Event::Msg { data, .. } => {
                        let v: Value = serde_json::from_str(&data).unwrap();
                        if v["t"] == "answer" && !answered {
                            answered = true;
                            b.rtc.sdp_api().accept_answer(pending.take().unwrap(), SdpAnswer::from_sdp_string(v["sdp"].as_str().unwrap()).unwrap()).unwrap();
                        }
                    }
                    _ => {}
                }
            }
            if let (Some(hp), false) = (host_peer, sent_join) {
                guest.send(Some(hp), &json!({"k": "rs", "t": "join", "v": 1, "gid": "browser-1", "n": "Pat", "s": secret, "sdp": offer}).to_string());
                sent_join = true;
            }
            if !approved {
                if let Some(g) = host.table.guests().first() {
                    assert_eq!(g.state, State::Pending);
                    assert_eq!(g.name, "Pat");
                    approved = true;
                    host.approve(g.id, false);
                }
            }
            b.step();
            if b.connected && b.channels.len() == 2 {
                if !got_input && b.text.iter().any(|t| t.contains(r#""t":"seat""#)) {
                    got_seat_text = true;
                    b.send("in", r#"{"t":"in","q":1,"m":128}"#);
                }
                if host.table.live_count() == 1 && pushed < 90 {
                    tap.video(&picture(pushed));
                    tap.audio(32768.0, &vec![1000i16; 546 * 2]);
                    pushed += 1;
                }
                let mut pads = [PadState::default(); PORTS];
                tap.apply(&mut pads);
                if pads[1].mask == 128 {
                    got_input = true;
                }
            }
            if got_input && (b.video.len() >= 10 || !crate::encode::video_available()) && b.audio >= 10 {
                break;
            }
            std::thread::sleep(Duration::from_millis(8));
        }
        eprintln!("host guests: {:?}", host.table.guests().iter().map(|g| (g.id, g.state)).collect::<Vec<_>>());
        assert!(answered, "the host answered the offer through the relay");
        assert!(b.connected, "ICE and DTLS completed");
        assert!(got_seat_text, "the guest was told its seat: {:?}", b.text);
        assert!(b.text.iter().any(|t| t.contains(r#""t":"seat""#) && t.contains(r#""seat":1"#)));
        assert!(got_input, "the guest's button reached player 2 in the game loop");
        if crate::encode::video_available() {
            assert!(b.video.len() >= 10, "the guest got {} pictures", b.video.len());
            assert!(b.video.iter().any(|f| f.windows(5).any(|w| w[..4] == [0, 0, 0, 1] && w[4] & 0x1f == 7)), "a keyframe with its SPS reached the guest");
        } else {
            // No H.264 encoder on this machine (Linux without Cisco's library): the seat still works without a picture, and the host was told.
            eprintln!("no H.264 encoder here: the picture assertions are skipped, the input path is what this run proves");
        }
        assert!(b.audio >= 10, "the guest heard {} audio packets", b.audio);
        b
    }

    /// A stand-in browser does exactly what the seat page does: opens the lobby, sends one `join` with its offer and the secret, waits to
    /// be let in, connects over WebRTC and plays. Through the real host, the real relay client (against the local relay stand-in), the real
    /// engine and the real encoders. This is the desktop half of the cross-play check; the Apple host and the page speak the same messages
    /// (`the_wire_matches_the_apple_host_and_the_seat_page`).
    #[test]
    fn a_guest_joins_is_let_in_sees_the_game_and_plays() {
        // PARLOR_SEAT_TEST_RELAY points the same test at the deployed Tether relay (the desktop CI does, to prove the Worker passes seat messages).
        let base = std::env::var("PARLOR_SEAT_TEST_RELAY").ok().filter(|s| s.starts_with("http")).unwrap_or_else(crate::testrelay::start);
        relay::install_tls(); // an https relay needs the provider main() installs
        let tap = Tap::new();
        let mut host = SeatHost::start(tap.clone(), &base, GameCfg { title: "Test Game".into(), layout: "nes".into(), sys: "nes".into(), core_ports: 2 }, true);
        let t0 = Instant::now();
        while host.status == Status::Connecting && t0.elapsed() < Duration::from_secs(10) {
            host.poll();
            std::thread::sleep(Duration::from_millis(20));
        }
        assert_eq!(host.status, Status::Ready, "the host should have a room");
        host.set_auto_approve(false);
        let secret = host.table.cfg.secret.clone();
        let mut b = guest_plays(&mut host, &tap, &base, &secret, true);
        // The host's pause bar and goodbye reach the guest too.
        host.set_paused(Some("menu"));
        let t1 = Instant::now();
        while Instant::now() - t1 < Duration::from_secs(3) && !b.text.iter().any(|t| t.contains("Host paused")) {
            host.poll();
            b.step();
        }
        assert!(b.text.iter().any(|t| t.contains(r#""t":"paused""#) && t.contains("Host paused")));
        host.stop();
        assert!(!tap.is_seated(1));
    }

    /// Two players with no game in common, through the real room code, the relay's own limits, the real seat host and engine: the guest's
    /// library opens to the table, the host of the room picks a game only the guest has, the guest's computer runs it, and the host plays
    /// player 2 in it with no copy and no approval. Then the guest quits the game and both are back at picking.
    #[test]
    fn a_room_with_nothing_in_common_plays_one_players_game() {
        use crate::room::{Action, GameInfo, Phase, Room};
        let _env = crate::testrelay::ENV.lock().unwrap_or_else(|e| e.into_inner());
        relay::install_tls();
        let base = crate::testrelay::start();
        std::env::set_var("PARLOR_RELAY", &base);
        let gi = |core: &str, sys: &str, crc: &str, title: &str, starter: bool| GameInfo { id: crc.into(), core_id: core.into(), system_id: sys.into(), title: title.into(), crc: crc.into(), starter };
        let nofind = |_: &str, _: &str, _: &str| None;
        let free = gi("bumperbash", "", "", "Bumper Bash", true);
        // The owner has a big library: its list takes several relay messages.
        let mut owned: Vec<GameInfo> = (0..600).map(|i| gi("bsnes", "snes", &format!("{i:08x}"), &format!("Cartridge number {i:03} with a long title"), false)).collect();
        owned.push(free.clone());
        let mut host = Room::lobby("Hosty");
        host.set_library(&[free, gi("fceumm", "nes", "aaaaaaaa", "Only the host has this", false)]);
        let t0 = Instant::now();
        while host.code.is_empty() {
            host.poll(&nofind);
            assert!(t0.elapsed() < Duration::from_secs(10), "no room code");
            std::thread::sleep(Duration::from_millis(5));
        }
        let mut guest = Room::join(&host.code, "Guesty");
        guest.set_library(&owned);
        let step = |h: &mut Room, g: &mut Room| {
            let a = (h.poll(&nofind), g.poll(&nofind));
            assert!(t0.elapsed() < Duration::from_secs(50), "stuck: host {:?} {:?} guest {:?} {:?}", h.phase, h.roster, g.phase, g.roster);
            std::thread::sleep(Duration::from_millis(5));
            a
        };
        while host.shelf().len() < 601 || guest.shelf().len() < 601 {
            step(&mut host, &mut guest);
        }
        assert_eq!(host.common.len(), 1, "only the free game is in common");
        assert!(host.shelf().iter().chain(&guest.shelf()).all(|(_, g)| g.title != "Bumper Bash"), "and it is not listed again as someone's own");
        let (h_tok, g_tok) = (host.token.clone(), guest.token.clone());
        assert!(host.shelf().iter().any(|(own, g)| *own == h_tok && g.title == "Only the host has this"));
        assert!(!host.choose("bsnes", "00000010"), "not a game in common");
        let pick = crate::roster::LibEntry { core: "bsnes".into(), crc: "00000010".into(), title: "Cartridge number 016 with a long title".into(), sys: "snes".into() };
        guest.suggest_from(&g_tok, &pick);
        while host.roster.picks.is_empty() {
            step(&mut host, &mut guest);
        }
        assert_eq!(host.roster.picks[0].own, g_tok);
        assert!(host.choose_from(&g_tok, &pick));
        while guest.game.is_none() {
            step(&mut host, &mut guest);
        }
        assert!(host.error.is_none() && guest.error.is_none() && host.game.is_none(), "the host needs no copy");
        assert_eq!((guest.my_member().unwrap().slots.clone(), host.my_member().unwrap().slots.clone()), (vec![0], vec![1]), "the owner sits first");
        host.set_ready(true);
        guest.set_ready(true);
        while !host.can_start() {
            step(&mut host, &mut guest);
        }
        assert!(host.start().is_none(), "nothing runs on the host's computer");
        let (game, couch) = loop {
            if let (_, Some(Action::Host(g, n))) = step(&mut host, &mut guest) {
                break (g, n);
            }
        };
        assert_eq!((game.title.as_str(), couch), ("Cartridge number 016 with a long title", 1));
        let tap = Tap::new();
        let mut stream = SeatHost::start(tap.clone(), &base, GameCfg { title: game.title.clone(), layout: "snes".into(), sys: "snes".into(), core_ports: 2 }, true);
        while host.seat_url.is_none() {
            stream.poll();
            stream.table.set_passes(guest.passes());
            if stream.status == Status::Ready {
                guest.stream_ready(&stream.code);
            }
            step(&mut host, &mut guest);
        }
        let url = host.seat_url.clone().unwrap();
        assert!(url.starts_with(&format!("{base}/seat/?c={}#s=", stream.code)), "{url}");
        assert!(!url.contains(&stream.table.cfg.secret), "the member's own secret, not the invite's");
        let secret = url.split("#s=").nth(1).unwrap().to_string();
        drop(guest_plays(&mut stream, &tap, &base, &secret, false));
        // The owner quits the game: the room is still there, picking again, with everyone's library open.
        guest.stream_over();
        stream.stop();
        let mut told = false;
        while host.shelf().len() < 601 || !guest.roster.pre {
            told |= matches!(step(&mut host, &mut guest).0, Some(Action::StopStream));
        }
        assert!(told, "the host's window is told the game is over");
        assert!(host.phase == Phase::Lobby && guest.phase == Phase::Lobby && host.seat_url.is_none() && host.roster.members.len() == 2);
    }
}
