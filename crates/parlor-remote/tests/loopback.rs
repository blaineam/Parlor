// SPDX-License-Identifier: AGPL-3.0-or-later
//! End-to-end over loopback with no browser: a second str0m `Rtc` plays the browser (recvonly video + audio, two data
//! channels), the real `Remote` engine is the host. Proves signalling-by-SDP, ICE, DTLS, H.264/Opus RTP out, data-channel in.
use parlor_remote::{Config, Remote};
use std::net::{SocketAddr, UdpSocket};
use std::time::{Duration, Instant};
use str0m::change::SdpAnswer;
use str0m::media::{Direction, MediaKind};
use str0m::net::{Protocol, Receive};
use str0m::{Candidate, Event, Input, Output, Rtc};

struct Browser {
    rtc: Rtc,
    sock: UdpSocket,
    addr: SocketAddr,
    video_frames: usize,
    audio_frames: usize,
    channels: Vec<(str0m::channel::ChannelId, String)>,
    got_text: Vec<String>,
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
        let sdp = offer.to_sdp_string();
        (Browser { rtc, sock, addr, video_frames: 0, audio_frames: 0, channels: vec![], got_text: vec![], connected: false }, sdp, pending)
    }

    /// Runs the browser side until `until` returns true or the deadline passes.
    fn run(&mut self, secs: u64, mut until: impl FnMut(&mut Browser) -> bool) {
        let end = Instant::now() + Duration::from_secs(secs);
        let mut buf = vec![0u8; 2048];
        while Instant::now() < end && !until(self) {
            let mut next = Instant::now() + Duration::from_millis(20);
            loop {
                match self.rtc.poll_output().unwrap() {
                    Output::Timeout(t) => { next = next.min(t); break; }
                    Output::Transmit(t) => { let _ = self.sock.send_to(&t.contents, t.destination); }
                    Output::Event(e) => match e {
                        Event::Connected => self.connected = true,
                        Event::MediaData(d) => { if d.data.is_empty() { continue; } if d.params.spec().codec.is_audio() { self.audio_frames += 1 } else { self.video_frames += 1 } }
                        Event::ChannelOpen(id, label) => self.channels.push((id, label)),
                        Event::ChannelData(d) => { if let Ok(s) = std::str::from_utf8(&d.data) { self.got_text.push(s.to_string()) } }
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
    }

    fn send_on(&mut self, label: &str, text: &str) {
        let id = self.channels.iter().find(|(_, l)| l == label).map(|(i, _)| *i).expect("channel open");
        let _ = self.rtc.channel(id).unwrap().write(false, text.as_bytes());
    }
}

fn fake_h264(key: bool, n: usize) -> Vec<u8> {
    let mut v = Vec::new();
    if key {
        v.extend([0, 0, 0, 1, 0x67, 0x42, 0xC0, 0x1F, 0xDA, 0x01, 0x40, 0x16, 0xE8, 0x06, 0xD0, 0xA1, 0x35]);
        v.extend([0, 0, 0, 1, 0x68, 0xCE, 0x06, 0xE2]);
        v.extend([0, 0, 0, 1, 0x65]);
    } else { v.extend([0, 0, 0, 1, 0x41]); }
    v.extend((0..n).map(|i| (i % 251) as u8 | 1));
    v
}

fn events(r: &Remote) -> Vec<String> { std::iter::from_fn(|| r.poll_event()).collect() }

#[test]
fn guest_connects_receives_media_and_sends_input() {
    let host = Remote::new(Config { loopback: true, stun: vec![], ..Config::default() }).unwrap();
    let (mut b, offer, pending) = Browser::new();
    let answer = host.accept(7, &offer).expect("host accepts the offer");
    b.rtc.sdp_api().accept_answer(pending, SdpAnswer::from_sdp_string(&answer).unwrap()).unwrap();

    b.run(10, |b| b.connected && b.channels.len() == 2);
    assert!(b.connected, "ICE + DTLS did not complete");
    assert_eq!(b.channels.len(), 2, "both data channels should open");

    // Host pushes ~1 s of 30 fps video (one big keyframe that needs FU-A fragmentation) and 20 ms Opus-sized audio packets.
    let t0 = Instant::now();
    let mut sent_audio = 0u64;
    for f in 0..30u64 {
        host.push_video(&fake_h264(f == 0, if f == 0 { 9000 } else { 1200 }), f * 33_333);
        for _ in 0..2 { host.push_audio(&[0xFC, 0xFF, 0xFE, 0x10, 0x20, 0x30, 0x40, 0x50, 0x60, 0x70], sent_audio * 20_000); sent_audio += 1; }
        b.run(1, |_| t0.elapsed() >= Duration::from_millis(33 * (f + 1)));
    }
    b.run(2, |b| b.video_frames >= 25 && b.audio_frames >= 40);
    assert!(b.video_frames >= 25, "browser got {} video frames of 30", b.video_frames);
    assert!(b.audio_frames >= 40, "browser got {} audio packets of 60", b.audio_frames);

    // Controller input from the browser reaches the app as an event tagged with the guest and channel.
    b.send_on("in", r#"{"t":"in","q":1,"m":16}"#);
    b.send_on("ctl", r#"{"t":"ping","ts":1}"#);
    b.run(2, |_| false);
    let evs = events(&host).join("\n");
    assert!(evs.contains(r#""e":"data","g":7,"ch":"in""#), "input event missing:\n{evs}");
    assert!(evs.contains(r#""ch":"ctl""#), "ctl event missing");
    assert!(evs.contains(r#""e":"state","g":7,"s":"connected""#));

    // Host text reaches the browser on the right channel.
    host.send_text(Some(7), "ctl", r#"{"t":"seat","seat":1}"#);
    b.run(2, |b| b.got_text.iter().any(|t| t.contains("seat")));
    assert!(b.got_text.iter().any(|t| t.contains(r#""seat":1"#)));
}

#[test]
fn refuses_garbage_and_enforces_the_table_limit() {
    let host = Remote::new(Config { loopback: true, stun: vec![], ..Config::default() }).unwrap();
    assert!(host.accept(1, "not an sdp").is_err());
    for id in 0..parlor_remote::MAX_GUESTS as u32 {
        let (_b, offer, _p) = Browser::new();
        assert!(host.accept(100 + id, &offer).is_ok(), "guest {id} should fit");
    }
    let (_b, offer, _p) = Browser::new();
    assert_eq!(host.accept(999, &offer).unwrap_err(), "table full");
}
