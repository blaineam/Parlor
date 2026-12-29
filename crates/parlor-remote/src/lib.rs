// SPDX-License-Identifier: AGPL-3.0-or-later
//! Remote seat host: one WebRTC engine (str0m, sans-IO, one UDP socket) that fans a single
//! pre-encoded H.264 stream and a single Opus stream out to N browser guests and hands their
//! controller input (data channel text) back to the app.
//!
//! The app encodes ONCE (VideoToolbox, shared with the capture pipeline); this crate only
//! packetises, encrypts (DTLS-SRTP) and paces. Nothing here touches the Tether relay: the app does
//! the SDP exchange over the relay lobby and calls [`Remote::accept`].
//!
//! Threading: one engine thread owns every `Rtc`. Everything public is a command into it plus a
//! drain of the event queue, so Swift/Kotlin can call from any thread.

pub mod ffi;

use std::collections::VecDeque;
use std::io;
use std::net::{IpAddr, Ipv4Addr, SocketAddr, ToSocketAddrs, UdpSocket};
use std::sync::mpsc::{sync_channel, SyncSender};
use std::sync::{Arc, Mutex};
use std::thread::JoinHandle;
use std::time::{Duration, Instant};

use str0m::bwe::BweKind;
use str0m::change::{SdpAnswer, SdpOffer};
use str0m::channel::ChannelId;
use str0m::format::Codec;
use str0m::media::{Frequency, MediaKind, MediaTime, Mid};
use str0m::net::{Protocol, Receive};
use str0m::{Candidate, Event, IceConnectionState, Input, Output, Rtc};

/// Hard cap on simultaneous browser guests (the Tether lobby holds 8 peers including the host).
pub const MAX_GUESTS: usize = 7;
/// Largest controller message accepted from a guest (text on the data channel).
pub const MAX_INPUT_BYTES: usize = 512;

#[derive(Clone, Debug)]
pub struct Config {
    /// UDP port to bind (0 = any).
    pub port: u16,
    /// STUN servers (`host:port`) used once to learn the public address for a server-reflexive candidate.
    pub stun: Vec<String>,
    /// Advertise 127.0.0.1 (same-machine tests only).
    pub loopback: bool,
    /// Unused (there is no estimator any more); kept so callers' configuration still parses.
    pub start_kbps: u64,
    /// Test rig only: a simulated bad link (see [`Impair`]). `None` in the app; the `PARLOR_REMOTE_IMPAIR` environment
    /// variable (`delay=45,loss=0.02`) sets it for a developer run against real browsers.
    pub impair: Option<Impair>,
}

/// A simulated link for tests and measurements: every datagram in either direction is held for `delay_ms` (one way) and
/// dropped with probability `loss`. With `gap_ms`, the link also goes dead for that long every `every_ms` (Wi-Fi scanning, a phone
/// changing cells). Deterministic for a given `seed`, apart from when the gaps fall. STUN lookups and ICE over it behave like a real path.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Impair {
    pub delay_ms: u64,
    pub loss: f64,
    pub seed: u64,
    pub gap_ms: u64,
    pub every_ms: u64,
}

/// How much of what goes to a guest in a second may be resends before the engine drops the rest. str0m's own default is 15 %: past it
/// every queued resend is thrown away for the rest of that second. A quarter-second dropout, or most of one keyframe, is already more, so
/// resending stopped just when it was needed and the picture stood still until the next keyframe. Half still bounds what a link that is
/// simply too slow has to carry on top of the video (the app lowers the bitrate for that one).
const RESEND_SHARE: f32 = 0.5;
/// How far back a lost packet can still be resent (str0m's defaults).
const RESEND_PACKETS: usize = 2000;
const RESEND_AGE: Duration = Duration::from_secs(3);

impl Impair {
    /// `delay=45,loss=0.02,seed=7,gap=250,every=6000` (any subset).
    pub fn parse(s: &str) -> Option<Impair> {
        let mut i = Impair { delay_ms: 0, loss: 0.0, seed: 1, gap_ms: 0, every_ms: 5000 };
        for kv in s.split(',').filter(|x| !x.trim().is_empty()) {
            let (k, v) = kv.split_once('=')?;
            match k.trim() { "delay" => i.delay_ms = v.trim().parse().ok()?, "loss" => i.loss = v.trim().parse().ok()?, "seed" => i.seed = v.trim().parse().ok()?, "gap" => i.gap_ms = v.trim().parse().ok()?, "every" => i.every_ms = v.trim().parse().ok()?, _ => return None }
        }
        Some(i)
    }
}

/// The two delay lines of a simulated link.
struct Link {
    cfg: Impair,
    rng: u64,
    since: Instant,
    out: VecDeque<(Instant, Vec<u8>, SocketAddr)>,
    inb: VecDeque<(Instant, Vec<u8>, SocketAddr)>,
}

impl Link {
    fn new(cfg: Impair) -> Link { Link { cfg, rng: cfg.seed | 1, since: Instant::now(), out: VecDeque::new(), inb: VecDeque::new() } }
    /// True when this datagram is lost (xorshift64*, so a seed replays the same losses).
    fn lost(&mut self) -> bool {
        // The first gap comes after a full period, so a guest can connect.
        let t = self.since.elapsed().as_millis() as u64;
        if self.cfg.gap_ms > 0 && t >= self.cfg.every_ms && t % self.cfg.every_ms.max(1) < self.cfg.gap_ms { return true; }
        self.rng ^= self.rng >> 12; self.rng ^= self.rng << 25; self.rng ^= self.rng >> 27;
        let r = (self.rng.wrapping_mul(0x2545_F491_4F6C_DD1D) >> 11) as f64 / (1u64 << 53) as f64;
        r < self.cfg.loss
    }
    fn due(&self) -> Instant { Instant::now() + Duration::from_millis(self.cfg.delay_ms) }
    fn next(&self) -> Option<Instant> { [self.out.front(), self.inb.front()].into_iter().flatten().map(|x| x.0).min() }
}

/// Sends now, or through the simulated link when there is one.
fn transmit(sock: &UdpSocket, link: &mut Option<Link>, data: &[u8], to: SocketAddr) {
    match link {
        None => { let _ = sock.send_to(data, to); }
        Some(l) => { if !l.lost() { let due = l.due(); l.out.push_back((due, data.to_vec(), to)); } }
    }
}

impl Default for Config {
    fn default() -> Self {
        Config { port: 0, stun: vec!["stun.l.google.com:19302".into(), "stun.cloudflare.com:3478".into()], loopback: false, start_kbps: 2000, impair: None }
    }
}

enum Cmd {
    Accept { id: u32, offer: String, reply: SyncSender<Result<String, String>> },
    Remove(u32),
    Video { data: Arc<[u8]>, pts_us: u64 },
    Audio { data: Arc<[u8]>, pts_us: u64 },
    Text { to: Option<u32>, chan: String, text: String },
    Stop,
}

struct Shared {
    cmds: Mutex<VecDeque<Cmd>>,
    events: Mutex<VecDeque<String>>,
    waker: UdpSocket,
    wake_to: SocketAddr,
}

impl Shared {
    fn push(&self, c: Cmd) {
        self.cmds.lock().unwrap().push_back(c);
        let _ = self.waker.send_to(&[0], self.wake_to);
    }
}

pub struct Remote {
    shared: Arc<Shared>,
    join: Option<JoinHandle<()>>,
    pub port: u16,
    pub candidates: Arc<Mutex<Vec<String>>>,
}

impl Remote {
    pub fn new(mut cfg: Config) -> io::Result<Remote> {
        if cfg.impair.is_none() { cfg.impair = std::env::var("PARLOR_REMOTE_IMPAIR").ok().and_then(|s| Impair::parse(&s)); }
        let sock = UdpSocket::bind(SocketAddr::new(IpAddr::V4(Ipv4Addr::UNSPECIFIED), cfg.port))?;
        let port = sock.local_addr()?.port();
        let waker = UdpSocket::bind("127.0.0.1:0")?;
        let shared = Arc::new(Shared { cmds: Mutex::new(VecDeque::new()), events: Mutex::new(VecDeque::new()), waker, wake_to: SocketAddr::new(Ipv4Addr::LOCALHOST.into(), port) });
        let cands = Arc::new(Mutex::new(Vec::new()));
        let (sh, cd) = (shared.clone(), cands.clone());
        let join = std::thread::Builder::new().name("parlor-remote".into()).spawn(move || Engine::new(sock, cfg, sh, cd).run()).map_err(io::Error::other)?;
        Ok(Remote { shared, join: Some(join), port, candidates: cands })
    }

    /// Takes a browser's SDP offer, returns the SDP answer. Blocks (milliseconds) on the engine thread.
    pub fn accept(&self, id: u32, offer_sdp: &str) -> Result<String, String> {
        let (tx, rx) = sync_channel(1);
        self.shared.push(Cmd::Accept { id, offer: offer_sdp.to_string(), reply: tx });
        rx.recv_timeout(Duration::from_secs(3)).map_err(|_| "engine busy".to_string())?
    }
    pub fn remove(&self, id: u32) { self.shared.push(Cmd::Remove(id)); }
    /// One Annex-B access unit (SPS/PPS inline on keyframes) to every connected guest.
    pub fn push_video(&self, annexb: &[u8], pts_us: u64) { self.shared.push(Cmd::Video { data: annexb.into(), pts_us }); }
    /// One Opus packet (20 ms) to every connected guest.
    pub fn push_audio(&self, opus: &[u8], pts_us: u64) { self.shared.push(Cmd::Audio { data: opus.into(), pts_us }); }
    /// Text on the data channel to one guest (`Some`) or all connected guests.
    /// `chan` is the data channel label: "ctl" (reliable, ordered) or "in" (unordered, no retransmit).
    pub fn send_text(&self, to: Option<u32>, chan: &str, text: &str) { self.shared.push(Cmd::Text { to, chan: chan.to_string(), text: text.to_string() }); }
    /// One JSON event: `state`, `data`, `key`, `stats`, `gone`. None when empty.
    pub fn poll_event(&self) -> Option<String> { self.shared.events.lock().unwrap().pop_front() }
}

impl Drop for Remote {
    fn drop(&mut self) {
        self.shared.push(Cmd::Stop);
        if let Some(j) = self.join.take() { let _ = j.join(); }
    }
}

struct Client {
    id: u32,
    rtc: Rtc,
    vmid: Option<Mid>,
    amid: Option<Mid>,
    chans: Vec<(ChannelId, String)>,
    connected: bool,
    vpt: Option<str0m::media::Pt>,
    apt: Option<str0m::media::Pt>,
    last_tx: u64,
    dropped_video: u64,
}

struct Engine {
    sock: UdpSocket,
    cfg: Config,
    shared: Arc<Shared>,
    cand_log: Arc<Mutex<Vec<String>>>,
    clients: Vec<Client>,
    local: Vec<Candidate>,
    stun_addrs: Vec<SocketAddr>,
    stun_txn: [u8; 12],
    last_stun: Instant,
    reflexive: Option<SocketAddr>,
    buf: Vec<u8>,
    port: u16,
    link: Option<Link>,
}

impl Engine {
    fn new(sock: UdpSocket, cfg: Config, shared: Arc<Shared>, cand_log: Arc<Mutex<Vec<String>>>) -> Engine {
        let port = sock.local_addr().map(|a| a.port()).unwrap_or(0);
        let mut e = Engine { sock, cfg, shared, cand_log, clients: vec![], local: vec![], stun_addrs: vec![], stun_txn: [0; 12], last_stun: Instant::now() - Duration::from_secs(3600), reflexive: None, buf: vec![0; 2048], port, link: None };
        e.link = e.cfg.impair.map(Link::new);
        for ip in local_ipv4(e.cfg.loopback) {
            if let Ok(c) = Candidate::host(SocketAddr::new(IpAddr::V4(ip), port), "udp") { e.local.push(c); }
        }
        for s in e.cfg.stun.clone() { if let Ok(mut it) = s.to_socket_addrs() { if let Some(a) = it.find(|a| a.is_ipv4()) { e.stun_addrs.push(a); } } }
        e.stun_txn = stun_transaction_id();
        e.log_candidates();
        e
    }

    fn log_candidates(&self) {
        *self.cand_log.lock().unwrap() = self.local.iter().map(|c| c.addr().to_string()).collect();
    }

    fn event(&self, s: String) {
        let mut q = self.shared.events.lock().unwrap();
        if q.len() < 4096 { q.push_back(s); }
    }

    fn run(mut self) {
        loop {
            // 1. commands
            let cmds: Vec<Cmd> = self.shared.cmds.lock().unwrap().drain(..).collect();
            for c in cmds {
                match c {
                    Cmd::Stop => return,
                    Cmd::Accept { id, offer, reply } => { let _ = reply.send(self.accept(id, &offer)); }
                    Cmd::Remove(id) => self.remove(id),
                    Cmd::Video { data, pts_us } => self.write_video(data, pts_us),
                    Cmd::Audio { data, pts_us } => self.write_audio(data, pts_us),
                    Cmd::Text { to, chan, text } => self.write_text(to, &chan, &text),
                }
            }
            // 2. STUN refresh (public address for NAT traversal)
            if self.last_stun.elapsed() > Duration::from_secs(if self.reflexive.is_some() { 120 } else { 3 }) {
                self.last_stun = Instant::now();
                let mut req = vec![0u8, 1, 0, 0, 0x21, 0x12, 0xA4, 0x42];
                req.extend_from_slice(&self.stun_txn);
                for a in &self.stun_addrs { let _ = self.sock.send_to(&req, a); }
            }
            // 3. drive every client until it wants to sleep
            let mut next = Instant::now() + Duration::from_millis(50);
            for i in 0..self.clients.len() {
                let t = self.drive(i);
                next = next.min(t);
            }
            self.clients.retain(|c| {
                let keep = c.rtc.is_alive();
                if !keep { self.shared.events.lock().unwrap().push_back(format!(r#"{{"e":"gone","g":{}}}"#, c.id)); }
                keep
            });
            // 4. one socket read (also woken by commands)
            if let Some(t) = self.link.as_ref().and_then(Link::next) { next = next.min(t); }
            let wait = next.saturating_duration_since(Instant::now()).max(Duration::from_millis(1));
            let _ = self.sock.set_read_timeout(Some(wait));
            self.buf.resize(2048, 0);
            match self.sock.recv_from(&mut self.buf) {
                Ok((n, src)) => {
                    let pkt = self.buf[..n].to_vec();
                    self.input(&pkt, src, false);
                }
                Err(_) => {}
            }
            self.flush_link();
            let now = Instant::now();
            for c in &mut self.clients { if c.rtc.is_alive() { let _ = c.rtc.handle_input(Input::Timeout(now)); } }
        }
    }

    /// Releases what the simulated link has held long enough, in both directions.
    fn flush_link(&mut self) {
        let now = Instant::now();
        let mut arrived = Vec::new();
        if let Some(l) = self.link.as_mut() {
            while l.out.front().is_some_and(|x| x.0 <= now) { let (_, d, to) = l.out.pop_front().unwrap(); let _ = self.sock.send_to(&d, to); }
            while l.inb.front().is_some_and(|x| x.0 <= now) { let (_, d, from) = l.inb.pop_front().unwrap(); arrived.push((d, from)); }
        }
        for (d, from) in arrived { self.input(&d, from, true); }
    }

    /// `delayed`: the datagram already went through the simulated link.
    fn input(&mut self, pkt: &[u8], src: SocketAddr, delayed: bool) {
        if self.stun_addrs.contains(&src) {
            if let Some(a) = parse_xor_mapped(pkt, &self.stun_txn) {
                if self.reflexive != Some(a) {
                    self.reflexive = Some(a);
                    if let Ok(c) = Candidate::server_reflexive(a, SocketAddr::new(local_ipv4(false).first().copied().map(IpAddr::V4).unwrap_or(IpAddr::V4(Ipv4Addr::UNSPECIFIED)), self.port), "udp") {
                        self.local.retain(|x| x.addr() != c.addr());
                        self.local.push(c);
                        self.log_candidates();
                    }
                }
            }
            return;
        }
        if src.ip().is_loopback() && pkt.len() == 1 { return; } // waker
        if !delayed {
            if let Some(l) = self.link.as_mut() {
                if !l.lost() { let due = l.due(); l.inb.push_back((due, pkt.to_vec(), src)); }
                return;
            }
        }
        if std::env::var_os("PARLOR_REMOTE_DEBUG").is_some() { eprintln!("rx {} bytes from {} first={:02x}", pkt.len(), src, pkt.first().copied().unwrap_or(0)); }
        let Ok(probe): Result<str0m::net::DatagramRecv, _> = pkt.try_into() else { return };
        drop(probe);
        // The socket is bound to 0.0.0.0 and we have no packet-info, so name the local address the packet most likely
        // arrived on: same IP (loopback / self), else the host candidate sharing its /24, else the first host candidate.
        let dest = self.dest_for(src);
        for c in self.clients.iter_mut() {
            if !c.rtc.is_alive() { continue; }
            let i = Input::Receive(Instant::now(), Receive { proto: Protocol::Udp, source: src, destination: dest, contents: pkt.try_into().unwrap() });
            if c.rtc.accepts(&i) {
                if let Err(e) = c.rtc.handle_input(i) {
                    if std::env::var_os("PARLOR_REMOTE_DEBUG").is_some() { eprintln!("handle_input error: {e:?}"); }
                    c.rtc.disconnect();
                }
                return;
            }
        }
        if std::env::var_os("PARLOR_REMOTE_DEBUG").is_some() { eprintln!("no client accepts packet from {src}"); }
    }

    fn dest_for(&self, src: SocketAddr) -> SocketAddr {
        let hosts: Vec<SocketAddr> = self.local.iter().map(|c| c.addr()).filter(|a| a.port() == self.port).collect();
        let IpAddr::V4(s) = src.ip() else { return hosts.first().copied().unwrap_or(SocketAddr::new(Ipv4Addr::UNSPECIFIED.into(), self.port)) };
        let same = |a: &SocketAddr, n: usize| matches!(a.ip(), IpAddr::V4(l) if l.octets()[..n] == s.octets()[..n]);
        hosts.iter().find(|a| a.ip() == IpAddr::V4(s)).or_else(|| hosts.iter().find(|a| same(a, 3))).or_else(|| hosts.iter().find(|a| same(a, 2))).or(hosts.first()).copied()
            .unwrap_or(SocketAddr::new(Ipv4Addr::UNSPECIFIED.into(), self.port))
    }

    fn accept(&mut self, id: u32, offer: &str) -> Result<String, String> {
        if self.clients.iter().filter(|c| c.rtc.is_alive()).count() >= MAX_GUESTS { return Err("table full".into()); }
        self.remove(id);
        let offer = SdpOffer::from_sdp_string(offer).map_err(|e| format!("bad offer: {e}"))?;
        let mut rtc = Rtc::builder()
            .clear_codecs()
            .enable_h264(true)
            .enable_opus(true, false)
            // No str0m bandwidth estimator: it also paces sending to its own guess, which sits far below a fast link and
            // backs frames up as soon as the game moves. The app steers the bitrate from the loss and delay in `stats`.
            .set_stats_interval(Some(Duration::from_secs(1)))
            .build(Instant::now());
        for c in &self.local { rtc.add_local_candidate(c.clone()); }
        let answer: SdpAnswer = rtc.sdp_api().accept_offer(offer).map_err(|e| format!("offer rejected: {e}"))?;
        self.clients.push(Client { id, rtc, vmid: None, amid: None, chans: Vec::new(), connected: false, vpt: None, apt: None, last_tx: 0, dropped_video: 0 });
        Ok(answer.to_sdp_string())
    }

    fn remove(&mut self, id: u32) {
        for c in &mut self.clients { if c.id == id { c.rtc.disconnect(); } }
    }

    fn write_video(&mut self, data: Arc<[u8]>, pts_us: u64) {
        let t = MediaTime::new(pts_us * 9 / 100, Frequency::NINETY_KHZ);
        let now = Instant::now();
        for c in &mut self.clients {
            if !c.connected || !c.rtc.is_alive() { continue; }
            let Some(mid) = c.vmid else { continue };
            let Some(w) = c.rtc.writer(mid) else { continue };
            if c.vpt.is_none() { c.vpt = w.payload_params().find(|p| p.spec().codec == Codec::H264).map(|p| p.pt()); }
            let Some(pt) = c.vpt else { continue };
            if w.write(pt, now, t, data.clone()).is_err() { c.dropped_video += 1; }
        }
    }

    fn write_audio(&mut self, data: Arc<[u8]>, pts_us: u64) {
        let t = MediaTime::new(pts_us * 48 / 1000, Frequency::FORTY_EIGHT_KHZ);
        let now = Instant::now();
        for c in &mut self.clients {
            if !c.connected || !c.rtc.is_alive() { continue; }
            let Some(mid) = c.amid else { continue };
            let Some(w) = c.rtc.writer(mid) else { continue };
            if c.apt.is_none() { c.apt = w.payload_params().find(|p| p.spec().codec == Codec::Opus).map(|p| p.pt()); }
            let Some(pt) = c.apt else { continue };
            let _ = w.write(pt, now, t, data.clone());
        }
    }

    fn write_text(&mut self, to: Option<u32>, chan: &str, text: &str) {
        for c in &mut self.clients {
            if to.is_some_and(|t| t != c.id) { continue; }
            let Some(cid) = c.chans.iter().find(|(_, l)| l == chan).map(|(i, _)| *i) else { continue };
            if let Some(mut ch) = c.rtc.channel(cid) { let _ = ch.write(false, text.as_bytes()); }
        }
    }

    /// Polls one client dry; returns when it next needs attention.
    fn drive(&mut self, i: usize) -> Instant {
        let mut timeout = Instant::now() + Duration::from_millis(50);
        let mut events: Vec<String> = Vec::new();
        {
            let c = &mut self.clients[i];
            while c.rtc.is_alive() {
                match c.rtc.poll_output() {
                    Ok(Output::Timeout(t)) => { timeout = t; break; }
                    Ok(Output::Transmit(t)) => transmit(&self.sock, &mut self.link, &t.contents, t.destination),
                    Ok(Output::Event(ev)) => { if std::env::var_os("PARLOR_REMOTE_DEBUG").is_some() { let d = format!("{ev:?}"); eprintln!("ev {}", &d[..d.len().min(160)]); } match ev {
                        Event::IceConnectionStateChange(s) => {
                            if std::env::var_os("PARLOR_REMOTE_DEBUG").is_some() { eprintln!("ice state {s:?}"); }
                            let name = match s { IceConnectionState::New => "new", IceConnectionState::Checking => "checking", IceConnectionState::Connected => "connected", IceConnectionState::Completed => "connected", IceConnectionState::Disconnected => "disconnected" };
                            if matches!(s, IceConnectionState::Connected | IceConnectionState::Completed) && !c.connected { c.connected = true; events.push(format!(r#"{{"e":"key","g":{}}}"#, c.id)); }
                            if s == IceConnectionState::Disconnected { c.rtc.disconnect(); }
                            events.push(format!(r#"{{"e":"state","g":{},"s":"{}"}}"#, c.id, name));
                        }
                        Event::MediaAdded(m) => match m.kind { MediaKind::Video => { c.vmid = Some(m.mid); if let Some(s) = c.rtc.direct_api().stream_tx_by_mid(m.mid, None) { s.set_rtx_cache(RESEND_PACKETS, RESEND_AGE, Some(RESEND_SHARE)); } }, MediaKind::Audio => c.amid = Some(m.mid) },
                        Event::ChannelOpen(cid, label) => { c.chans.push((cid, label.clone())); events.push(format!(r#"{{"e":"channel","g":{},"label":{}}}"#, c.id, json_str(&label))); }
                        Event::ChannelData(d) => {
                            if !d.binary && d.data.len() <= MAX_INPUT_BYTES {
                                let label = c.chans.iter().find(|(i, _)| *i == d.id).map(|(_, l)| l.as_str()).unwrap_or("");
                                if let Ok(s) = std::str::from_utf8(&d.data) { events.push(format!(r#"{{"e":"data","g":{},"ch":{},"d":{}}}"#, c.id, json_str(label), json_str(s))); }
                            }
                        }
                        Event::KeyframeRequest(_) => events.push(format!(r#"{{"e":"key","g":{}}}"#, c.id)),
                        Event::PeerStats(s) => {
                            let tx = s.peer_bytes_tx;
                            let kbps = (tx.saturating_sub(c.last_tx)) * 8 / 1000;
                            c.last_tx = tx;
                            events.push(format!(r#"{{"e":"stats","g":{},"rtt_ms":{},"loss":{:.3},"bwe_kbps":{},"tx_kbps":{}}}"#, c.id,
                                s.rtt.map(|r| r.as_millis() as i64).unwrap_or(-1), s.egress_loss_fraction.unwrap_or(0.0),
                                s.bwe_tx.map(|b| (b.as_u64() / 1000) as i64).unwrap_or(-1), kbps));
                        }
                        Event::EgressBitrateEstimate(BweKind::Twcc { estimate, .. }) => events.push(format!(r#"{{"e":"bwe","g":{},"kbps":{}}}"#, c.id, estimate.as_u64() / 1000)),
                        _ => {}
                    } },
                    Err(e) => { if std::env::var_os("PARLOR_REMOTE_DEBUG").is_some() { eprintln!("poll_output error: {e:?}"); } c.rtc.disconnect(); }
                }
            }
        }
        for e in events { self.event(e); }
        timeout
    }
}

/// A STUN transaction id nobody off the path can guess: the reply that sets the advertised public
/// address is accepted only when it echoes this. Keys come from the OS (std's `RandomState`).
fn stun_transaction_id() -> [u8; 12] {
    use std::hash::{BuildHasher, Hasher};
    let mut id = [0u8; 12];
    for chunk in id.chunks_mut(8) {
        let mut h = std::collections::hash_map::RandomState::new().build_hasher();
        h.write_u8(0);
        chunk.copy_from_slice(&h.finish().to_le_bytes()[..chunk.len()]);
    }
    id
}

fn json_str(s: &str) -> String { serde_json::to_string(s).unwrap_or_else(|_| "\"\"".into()) }

fn parse_xor_mapped(p: &[u8], txn: &[u8; 12]) -> Option<SocketAddr> {
    if p.len() < 20 || p[0] != 0x01 || p[1] != 0x01 || &p[8..20] != txn { return None; }
    let mut i = 20;
    while i + 4 <= p.len() {
        let t = u16::from_be_bytes([p[i], p[i + 1]]);
        let l = u16::from_be_bytes([p[i + 2], p[i + 3]]) as usize;
        if i + 4 + l > p.len() { return None; }
        if (t == 0x0020 || t == 0x0001) && l >= 8 && p[i + 5] == 1 {
            let v = &p[i + 4..i + 4 + l];
            let (port, ip) = if t == 0x0020 {
                (u16::from_be_bytes([v[2], v[3]]) ^ 0x2112, [v[4] ^ 0x21, v[5] ^ 0x12, v[6] ^ 0xA4, v[7] ^ 0x42])
            } else { (u16::from_be_bytes([v[2], v[3]]), [v[4], v[5], v[6], v[7]]) };
            return Some(SocketAddr::new(IpAddr::V4(Ipv4Addr::from(ip)), port));
        }
        i += 4 + ((l + 3) & !3);
    }
    None
}

/// Up, non-link-local IPv4 interface addresses (loopback only when asked).
#[cfg(unix)]
pub fn local_ipv4(loopback: bool) -> Vec<Ipv4Addr> {
    let mut out = Vec::new();
    unsafe {
        let mut ifap: *mut libc::ifaddrs = std::ptr::null_mut();
        if libc::getifaddrs(&mut ifap) != 0 { return out; }
        let mut p = ifap;
        while !p.is_null() {
            let a = &*p;
            if !a.ifa_addr.is_null() && (*a.ifa_addr).sa_family as i32 == libc::AF_INET && (a.ifa_flags & libc::IFF_UP as u32) != 0 {
                let sin = &*(a.ifa_addr as *const libc::sockaddr_in);
                let ip = Ipv4Addr::from(u32::from_be(sin.sin_addr.s_addr));
                let ok = if ip.is_loopback() { loopback } else { !ip.is_link_local() && !ip.is_unspecified() };
                if ok && !out.contains(&ip) { out.push(ip); }
            }
            p = a.ifa_next;
        }
        libc::freeifaddrs(ifap);
    }
    out
}

/// Windows has no `getifaddrs`: ask the routing table which address would leave for a public one (a UDP "connect" sends nothing),
/// and add loopback when asked. One address, the one that reaches the network, is what the host needs.
#[cfg(not(unix))]
pub fn local_ipv4(loopback: bool) -> Vec<Ipv4Addr> {
    let mut out = Vec::new();
    if let Ok(sock) = std::net::UdpSocket::bind((Ipv4Addr::UNSPECIFIED, 0)) {
        if sock.connect((Ipv4Addr::new(192, 0, 2, 1), 9)).is_ok() {
            if let Ok(SocketAddr::V4(a)) = sock.local_addr() {
                let ip = *a.ip();
                if !ip.is_loopback() && !ip.is_link_local() && !ip.is_unspecified() { out.push(ip); }
            }
        }
    }
    if loopback { out.push(Ipv4Addr::LOCALHOST); }
    out
}

#[cfg(test)]
mod tests {
    #[test]
    fn stun_transaction_ids_are_not_repeated() {
        let (a, b) = (super::stun_transaction_id(), super::stun_transaction_id());
        assert_ne!(a, b);
        assert_ne!(a, [0u8; 12]);
    }
}
