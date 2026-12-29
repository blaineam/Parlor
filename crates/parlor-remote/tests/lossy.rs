// SPDX-License-Identifier: AGPL-3.0-or-later
//! The stream over a bad link: 45 ms each way (a 90 ms round trip) and 2 % of datagrams lost in both directions, while the
//! guest sends controller input 30 times a second. A second str0m `Rtc` plays the browser and a small model plays its decoder:
//! a frame can be shown only when every frame since the last keyframe arrived whole, and a broken chain asks for a keyframe,
//! which the host grants at most once a second (the app's `RemoteKeyframeLimiter`).
//!
//! What it pins down: with RTX in the guest's offer the host repairs a lost packet by retransmission and the frame rate holds.
//! Without RTX (what the seat page offered until 2026-12-17, because its H.264-only codec preference dropped `video/rtx`)
//! str0m cannot retransmit at all, every lost packet costs the picture until the next keyframe, and the stream collapses as
//! soon as the game moves (more packets per frame, so more frames hit).
use parlor_remote::{Config, Impair, Remote};
use std::net::{SocketAddr, UdpSocket};
use std::time::{Duration, Instant};
use str0m::change::SdpAnswer;
use str0m::media::{Direction, KeyframeRequestKind, MediaKind, Mid};
use str0m::net::{Protocol, Receive};
use str0m::{Candidate, Event, Input, Output, Rtc};

const FPS: u64 = 30;
/// A moving N64 picture at about 1.5 Mbps: five packets a frame. A keyframe is five times that.
const DELTA_BYTES: usize = 6000;
const KEY_BYTES: usize = 30_000;

fn frame(index: u64, key: bool, n: usize) -> Vec<u8> {
    let mut v = Vec::new();
    if key {
        v.extend([0, 0, 0, 1, 0x67, 0x42, 0xC0, 0x1F, 0xDA, 0x01, 0x40, 0x16, 0xE8, 0x06, 0xD0, 0xA1, 0x35]);
        v.extend([0, 0, 0, 1, 0x68, 0xCE, 0x06, 0xE2]);
        v.extend([0, 0, 0, 1, 0x65]);
    } else { v.extend([0, 0, 0, 1, 0x41]); }
    v.extend((0..n).map(|i| (i % 251) as u8 | 1));
    v.extend(format!("{}{:08x}", if key { 'K' } else { 'D' }, index).bytes());   // the tail names the frame
    v
}

fn parse(data: &[u8]) -> Option<(u64, bool)> {
    let t = std::str::from_utf8(data.get(data.len().checked_sub(9)?..)?).ok()?;
    Some((u64::from_str_radix(&t[1..], 16).ok()?, t.starts_with('K')))
}

/// The offer as the seat page made it before the fix: no `video/rtx`.
fn strip_rtx(sdp: &str) -> String {
    let rtx: Vec<String> = sdp.lines().filter_map(|l| l.strip_prefix("a=rtpmap:").filter(|r| r.contains(" rtx/")).map(|r| r.split(' ').next().unwrap().to_string())).collect();
    let mut out = String::new();
    for l in sdp.lines() {
        if rtx.iter().any(|pt| l.starts_with(&format!("a=rtpmap:{pt} ")) || l.starts_with(&format!("a=fmtp:{pt} ")) || l.starts_with(&format!("a=rtcp-fb:{pt} "))) { continue; }
        if l.starts_with("m=video") { out += &l.split(' ').enumerate().filter(|(i, w)| *i < 3 || !rtx.iter().any(|pt| pt == w)).map(|(_, w)| w).collect::<Vec<_>>().join(" "); }
        else { out += l; }
        out += "\r\n";
    }
    out
}

#[derive(Default)]
struct Decoder {
    /// Last frame put on screen, and whether the reference chain is whole.
    last: Option<u64>,
    whole: bool,
    shown: Vec<Instant>,
    keyframes_asked: usize,
    asked_at: Option<Instant>,
}

struct Guest {
    rtc: Rtc,
    sock: UdpSocket,
    addr: SocketAddr,
    vmid: Option<Mid>,
    input: Option<str0m::channel::ChannelId>,
    connected: bool,
    dec: Decoder,
    seq: u64,
    last_input: Instant,
}

impl Guest {
    fn step(&mut self, until: Instant) {
        let mut buf = vec![0u8; 2048];
        while Instant::now() < until {
            let mut next = until.min(Instant::now() + Duration::from_millis(10));
            loop {
                match self.rtc.poll_output().unwrap() {
                    Output::Timeout(t) => { next = next.min(t); break; }
                    Output::Transmit(t) => { let _ = self.sock.send_to(&t.contents, t.destination); }
                    Output::Event(e) => match e {
                        Event::Connected => self.connected = true,
                        Event::ChannelOpen(id, label) if label == "in" => self.input = Some(id),
                        Event::MediaData(d) if !d.params.spec().codec.is_audio() => {
                            let Some((index, key)) = parse(&d.data) else { self.dec.whole = false; continue };
                            let follows = self.dec.last.is_some_and(|l| index == l + 1) && d.contiguous;
                            if key { self.dec.whole = true } else if !follows { self.dec.whole = false }
                            if self.dec.whole { self.dec.last = Some(index); self.dec.shown.push(Instant::now()); }
                        }
                        _ => {}
                    },
                }
            }
            // A decoder that cannot go on, or has had nothing to show for half a second (two resends did not make it), asks for a
            // keyframe (PLI), at most five times a second.
            if self.dec.shown.last().is_some_and(|t| t.elapsed() > Duration::from_millis(500)) { self.dec.whole = false; }
            if self.connected && !self.dec.whole && self.dec.last.is_some() && self.dec.asked_at.is_none_or(|t| t.elapsed() > Duration::from_millis(200)) {
                if let Some(mut w) = self.vmid.and_then(|m| self.rtc.writer(m)) { let _ = w.request_keyframe(None, KeyframeRequestKind::Pli); self.dec.asked_at = Some(Instant::now()); self.dec.keyframes_asked += 1; }
            }
            // Controller input, 30 times a second, on the unordered channel: the guest is playing, not watching.
            if let (Some(id), true) = (self.input, self.last_input.elapsed() >= Duration::from_millis(33)) {
                self.seq += 1; self.last_input = Instant::now();
                if let Some(mut ch) = self.rtc.channel(id) { let _ = ch.write(false, format!(r#"{{"t":"in","q":{},"m":{}}}"#, self.seq, 1 << (self.seq / 8 % 8)).as_bytes()); }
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
    }
}

/// 90 ms round trip, 2 % loss.
const LOSSY: Impair = Impair { delay_ms: 45, loss: 0.02, seed: 0x5EA7, gap_ms: 0, every_ms: 5000 };

struct Outcome { sent: u64, shown: usize, longest_freeze: Duration, keyframes: u64, inputs: usize, input_seq: u64 }

/// `seconds` of a moving picture to one guest over the simulated link.
fn play(rtx: bool, seconds: u64, link: Impair) -> Outcome {
    let host = Remote::new(Config { loopback: true, stun: vec![], impair: Some(link), ..Config::default() }).unwrap();
    let sock = UdpSocket::bind("127.0.0.1:0").unwrap();
    let addr = sock.local_addr().unwrap();
    let mut rtc = Rtc::builder().build(Instant::now());
    rtc.add_local_candidate(Candidate::host(addr, "udp").unwrap());
    let mut api = rtc.sdp_api();
    let vmid = api.add_media(MediaKind::Video, Direction::RecvOnly, None, None, None);
    api.add_media(MediaKind::Audio, Direction::RecvOnly, None, None, None);
    api.add_channel("ctl".into());
    api.add_channel("in".into());
    let (offer, pending) = api.apply().unwrap();
    let offer = if rtx { offer.to_sdp_string() } else { strip_rtx(&offer.to_sdp_string()) };
    assert_eq!(offer.contains(" rtx/"), rtx);
    let answer = host.accept(1, &offer).expect("host accepts the offer");
    assert_eq!(answer.contains(" rtx/"), rtx, "the host answers RTX exactly when it was offered");
    rtc.sdp_api().accept_answer(pending, SdpAnswer::from_sdp_string(&answer).unwrap()).unwrap();
    let mut g = Guest { rtc, sock, addr, vmid: Some(vmid), input: None, connected: false, dec: Decoder::default(), seq: 0, last_input: Instant::now() };
    let deadline = Instant::now() + Duration::from_secs(15);
    while !(g.connected && g.input.is_some()) && Instant::now() < deadline { g.step(Instant::now() + Duration::from_millis(20)); }
    assert!(g.connected && g.input.is_some(), "the guest did not connect over the simulated link");

    let (t0, mut want_key, mut last_key, mut keyframes, mut inputs) = (Instant::now(), true, None::<Instant>, 0u64, 0usize);
    let total = seconds * FPS;
    for f in 0..total {
        // The app's keyframe limiter: a request is granted at most once a second.
        let key = want_key && last_key.is_none_or(|t| t.elapsed() >= Duration::from_secs(1));
        if key { want_key = false; last_key = Some(Instant::now()); keyframes += 1; }
        host.push_video(&frame(f, key, if key { KEY_BYTES } else { DELTA_BYTES }), f * 1_000_000 / FPS);
        g.step(t0 + Duration::from_micros((f + 1) * 1_000_000 / FPS));
        while let Some(e) = host.poll_event() {
            if e.contains(r#""e":"key""#) { want_key = true; }
            if e.contains(r#""e":"data""#) && e.contains(r#""ch":"in""#) { inputs += 1 }
        }
    }
    g.step(Instant::now() + Duration::from_millis(300));
    let mut longest = Duration::ZERO;
    for w in g.dec.shown.windows(2) { longest = longest.max(w[1] - w[0]); }
    Outcome { sent: total, shown: g.dec.shown.len(), longest_freeze: longest, keyframes, inputs, input_seq: g.seq }
}

#[test]
fn frame_rate_holds_over_a_lossy_90ms_link_while_input_flows() {
    let with = play(true, 12, LOSSY);
    let without = play(false, 12, LOSSY);
    let fps = |o: &Outcome| o.shown as f64 / (o.sent as f64 / FPS as f64);
    eprintln!("RTX offered:     {:.1} fps shown of {FPS}, longest freeze {} ms, {} keyframes, {} of {} inputs arrived", fps(&with), with.longest_freeze.as_millis(), with.keyframes, with.inputs, with.input_seq);
    eprintln!("RTX not offered: {:.1} fps shown of {FPS}, longest freeze {} ms, {} keyframes, {} of {} inputs arrived", fps(&without), without.longest_freeze.as_millis(), without.keyframes, without.inputs, without.input_seq);
    // Repaired by retransmission: nearly every frame is shown. (The bounds leave room for a loaded machine and an unoptimised
    // build: the usual result is every frame and a longest gap of about 230 ms, one resend.)
    assert!(with.shown as f64 >= with.sent as f64 * 0.9, "only {} of {} frames shown with RTX", with.shown, with.sent);
    assert!(with.longest_freeze < Duration::from_millis(1500), "a {} ms freeze with RTX", with.longest_freeze.as_millis());
    // Input is not starved by the video, and the video is not starved by input.
    assert!(with.inputs as f64 >= with.input_seq as f64 * 0.9, "{} of {} inputs arrived", with.inputs, with.input_seq);
    // The old offer: no retransmission is possible, so the same link shows a fraction of the frames, in second-long freezes.
    assert!((without.shown as f64) < without.sent as f64 * 0.6, "without RTX {} of {} frames were shown: is str0m retransmitting without RTX now?", without.shown, without.sent);
    // No frame shown at all (the first keyframe was hit) leaves no gap to measure, and is the worst case of the same thing.
    assert!(without.shown < 2 || without.longest_freeze > with.longest_freeze);
}

/// A link that drops out for a quarter of a second now and then and loses a few packets in between. All of it can be resent, but only if
/// the engine keeps resending past str0m's default share (15 % of a second's bytes), which one such dropout already uses up.
/// With that default the same link shows about a fifth of the frames.
#[test]
fn a_short_dropout_is_repaired_and_does_not_stop_the_resending() {
    let o = play(true, 15, Impair { loss: 0.03, gap_ms: 250, every_ms: 1500, ..LOSSY });
    eprintln!("dropouts: {} of {} frames shown, longest freeze {} ms, {} keyframes", o.shown, o.sent, o.longest_freeze.as_millis(), o.keyframes);
    assert!(o.shown as f64 >= o.sent as f64 * 0.75, "only {} of {} frames shown", o.shown, o.sent);
    assert!(o.longest_freeze < Duration::from_millis(1800), "a {} ms freeze", o.longest_freeze.as_millis());
}

#[test]
fn impair_parses_its_settings() {
    assert_eq!(Impair::parse("delay=45,loss=0.02"), Some(Impair { delay_ms: 45, loss: 0.02, seed: 1, gap_ms: 0, every_ms: 5000 }));
    assert_eq!(Impair::parse("loss=0.1,seed=9"), Some(Impair { delay_ms: 0, loss: 0.1, seed: 9, gap_ms: 0, every_ms: 5000 }));
    assert_eq!(Impair::parse("gap=250,every=1500"), Some(Impair { delay_ms: 0, loss: 0.0, seed: 1, gap_ms: 250, every_ms: 1500 }));
    assert_eq!(Impair::parse("speed=9"), None);
}
