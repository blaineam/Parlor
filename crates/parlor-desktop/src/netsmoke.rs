// SPDX-License-Identifier: AGPL-3.0-or-later
//! `parlor --net-selftest host|join --core <core> --core-id <id> [--code CODE] [--frames N] [--out FILE]`: one peer of a remote-play
//! match without a window, through the real room, relay and netcode. Run two (host, then join with the host's code) against the
//! deployed Tether relay or a local one (`PARLOR_RELAY`); each writes the confirmed-frame hashes it computed, and the two files must
//! agree. libretro cores are process-global, so a peer is a process (docs/NETPLAY.md). Exit 0 only when the match ran to the end with
//! no desync and at least one hash was compared.
//!
//! `--net-selftest share --core <core> [--frames N]`: a room with nothing in common (docs/NETPLAY.md, "Anyone's library"). This peer opens
//! a lobby with a game only it has, waits for the other player to suggest it, runs it and streams it to them through the remote seat.
//! Exit 0 only when the other player was let in, stayed for N frames, pressed a button that arrived here, and was still in the room after.
use crate::emu::Session;
use crate::pad::{PadState, PORTS};
use crate::room::{Action, GameInfo, Phase, Room};
use parlor_host::Frame;
use std::time::{Duration, Instant};

pub fn run(a: &[String]) -> i32 {
    let arg = |k: &str| a.iter().position(|x| x == k).and_then(|i| a.get(i + 1)).cloned();
    let role = a.iter().position(|x| x == "--net-selftest").and_then(|i| a.get(i + 1)).cloned().unwrap_or_default();
    let (core, core_id) = (arg("--core").unwrap_or_default(), arg("--core-id").unwrap_or_else(|| "bumperbash".into()));
    if role == "share" {
        return share(&core, arg("--frames").and_then(|n| n.parse().ok()).unwrap_or(900));
    }
    let frames: u32 = arg("--frames").and_then(|n| n.parse().ok()).unwrap_or(600);
    let game = GameInfo { id: String::new(), core_id: core_id.clone(), system_id: String::new(), title: "Bumper Bash".into(), crc: String::new(), starter: false };
    let find = |core: &str, crc: &str, title: &str| Some(GameInfo { id: String::new(), core_id: core.into(), system_id: String::new(), title: title.into(), crc: crc.into(), starter: false });
    let mut room = match role.as_str() {
        "host" => Room::host(game, "Host"),
        "join" => Room::join(&arg("--code").unwrap_or_default(), "Guest"),
        _ => {
            eprintln!("--net-selftest host|join");
            return 2;
        }
    };
    let deadline = Instant::now() + Duration::from_secs(60);
    let mut said = false;
    let mut shared = None;
    while shared.is_none() {
        if Instant::now() > deadline {
            eprintln!("FAIL timed out in the lobby ({:?})", room.phase);
            return 1;
        }
        if let Some(Action::Start(_, s)) = room.poll(&find) {
            shared = Some(s);
        }
        match room.phase.clone() {
            Phase::Ended(why) => {
                eprintln!("FAIL the room ended: {why}");
                return 1;
            }
            Phase::Lobby => {
                if room.is_host && !said && !room.code.is_empty() {
                    said = true;
                    println!("ROOM {}", room.code);
                }
                if !room.ready && room.my_member().is_some() && (!room.is_host || room.roster.players().len() >= 2) {
                    room.set_ready(true);
                }
                if room.is_host && room.can_start() {
                    if let Some(Action::Start(_, s)) = room.start() {
                        shared = Some(s);
                    }
                }
            }
            _ => {}
        }
        std::thread::sleep(Duration::from_millis(20));
    }
    let shared = shared.unwrap();
    let d = std::env::temp_dir().join(format!("parlor-net-{}-{}", role, std::process::id()));
    let _ = std::fs::create_dir_all(&d);
    let d = d.to_string_lossy().into_owned();
    let mut s = match Session::open(&core, "", &d, &d, true) {
        Ok(s) => s,
        Err(e) => {
            eprintln!("FAIL {e}");
            return 1;
        }
    };
    let mut net = match crate::netcode::Net::new(shared.clone()) {
        Ok(n) => n,
        Err(e) => {
            eprintln!("FAIL {e}");
            return 1;
        }
    };
    let local = shared.cfg.local_slots.clone();
    let period = Duration::from_micros(16_667);
    let (mut next, mut played, mut frame) = (Instant::now(), 0u32, Frame::default());
    let mut pads = [PadState::default(); PORTS];
    let mut finished_at: Option<Instant> = None;
    let started = Instant::now();
    loop {
        room.poll(&find);
        if let Phase::Ended(why) = &room.phase {
            if finished_at.is_some() {
                break; // the other peer finished first and left: this one already played every frame
            }
            eprintln!("FAIL the match ended: {why}");
            return 1;
        }
        if started.elapsed() > Duration::from_secs(120) {
            eprintln!("FAIL timed out after {played} frames");
            return 1;
        }
        if Instant::now() < next {
            std::thread::sleep(Duration::from_millis(1));
            continue;
        }
        next += period;
        if let Some(t) = finished_at {
            if t.elapsed() > Duration::from_secs(3) {
                break;
            }
            continue; // keep the relay serving the other peer while it catches up
        }
        let inputs = parlor_netplay::golden_inputs(played, 4);
        for (i, slot) in local.iter().enumerate() {
            pads[i].mask = inputs[*slot as usize];
        }
        let (advanced, _) = s.step_net(&mut net, &pads, &mut frame, None);
        if advanced {
            played += 1;
            if played >= frames {
                finished_at = Some(Instant::now());
            }
        }
    }
    let st = shared.status();
    let hashes: Vec<String> = st.hashes.iter().map(|(f, h)| format!("{f}:{h:016x}")).collect();
    let line = format!("RESULT role={role} frames={played} desyncs={} resyncs={} rollbacks={} hashes={}", st.desyncs, st.resyncs, st.rollbacks, hashes.len());
    println!("{line}");
    if let Some(out) = arg("--out") {
        let _ = std::fs::write(out, hashes.join("\n"));
    }
    if st.desyncs > 0 || hashes.is_empty() || played < frames {
        eprintln!("FAIL {line}");
        return 1;
    }
    0
}

/// What the peer's own game is called; the other side looks for it on its screen.
const SHARED_TITLE: &str = "Only the stand-in has this";

fn share(core: &str, frames: u32) -> i32 {
    use crate::seat::{GameCfg, SeatHost, State, Status, Tap};
    let gi = |core: &str, sys: &str, crc: &str, title: &str, starter: bool| GameInfo { id: crc.into(), core_id: core.into(), system_id: sys.into(), title: title.into(), crc: crc.into(), starter };
    let own = gi("fceumm", "nes", "5e1f0e57", SHARED_TITLE, false);
    let find = |c: &str, _: &str, t: &str| (c == own.core_id && t == own.title).then(|| own.clone());
    let mut room = Room::lobby("Stand-in");
    room.can_stream = crate::encode::video_available();
    if !room.can_stream {
        eprintln!("FAIL no H.264 encoder here (PARLOR_OPENH264)");
        return 1;
    }
    room.set_library(&[gi("bumperbash", "bumperbash", "", "Bumper Bash", true), own.clone()]);
    let started = Instant::now();
    let (mut said, mut opened, mut game) = (false, false, None);
    while game.is_none() {
        if started.elapsed() > Duration::from_secs(180) {
            eprintln!("FAIL timed out in the lobby: {:?} {:?}", room.phase, room.roster);
            return 1;
        }
        if let Some(Action::Host(g, _)) = room.poll(&find) {
            game = Some(g);
        }
        if let Phase::Ended(why) = &room.phase {
            eprintln!("FAIL the room ended: {why}");
            return 1;
        }
        if !said && !room.code.is_empty() {
            said = true;
            println!("ROOM {}", room.code);
        }
        if !opened && room.roster.shelf == crate::roster::SHELF_OPEN {
            opened = true;
            println!("SHARE the shelves are open, {} in common", room.common.len());
        }
        if let Some(p) = room.roster.picks.iter().find(|p| !p.own.is_empty()).cloned() {
            println!("SHARE suggested: {}", p.title);
            let want = crate::roster::LibEntry { core: p.core, crc: p.crc, title: p.title, sys: p.sys };
            if !room.choose_from(&p.own, &want) {
                eprintln!("FAIL could not choose the suggestion");
                return 1;
            }
            room.set_ready(true);
        }
        if room.can_start() && room.roster.players().len() >= 2 {
            println!("SHARE starting");
            if let Some(Action::Host(g, _)) = room.start() {
                game = Some(g);
            }
        }
        std::thread::sleep(Duration::from_millis(20));
    }
    let d = std::env::temp_dir().join(format!("parlor-share-{}", std::process::id()));
    let _ = std::fs::create_dir_all(&d);
    let d = d.to_string_lossy().into_owned();
    let mut s = match Session::open(core, "", &d, &d, true) {
        Ok(s) => s,
        Err(e) => {
            eprintln!("FAIL {e}");
            return 1;
        }
    };
    let tap = Tap::new();
    s.tap = Some(tap.clone());
    let mut stream = SeatHost::start(tap.clone(), &crate::relay::base(), GameCfg { title: SHARED_TITLE.into(), layout: "nes".into(), sys: "nes".into(), core_ports: 2 }, false);
    let period = Duration::from_micros(16_667);
    let (mut next, mut frame, mut sent_to, mut together, mut buttons) = (Instant::now(), Frame::default(), false, 0u32, 0u16);
    let start = Instant::now();
    while together < frames || buttons == 0 {
        room.poll(&find);
        stream.table.set_passes(room.passes());
        stream.poll();
        for n in stream.take_notices() {
            println!("SHARE notice: {n}");
        }
        if stream.status == Status::Ready {
            if !sent_to {
                sent_to = true;
                println!("SHARE streaming");
            }
            room.stream_ready(&stream.code);
        }
        if start.elapsed() > Duration::from_secs(150) {
            eprintln!("FAIL after {together} frames together, buttons {buttons:#x}, guests {:?}", stream.table.guests().iter().map(|g| (g.name.clone(), g.state, g.seat)).collect::<Vec<_>>());
            return 1;
        }
        if s.step(&mut frame, None) {
            tap.video(&frame);
        }
        if stream.table.guests().iter().any(|g| g.state == State::Live) {
            if together == 0 {
                println!("SHARE the guest is in seat {:?}", stream.table.guests().iter().map(|g| g.seat).collect::<Vec<_>>());
            }
            together += 1;
        }
        let mut pads = [PadState::default(); PORTS];
        tap.apply(&mut pads);
        if pads[1].mask != 0 && buttons == 0 {
            println!("SHARE the guest pressed {:#x}", pads[1].mask);
        }
        buttons |= pads[1].mask;
        next += period;
        std::thread::sleep(next.saturating_duration_since(Instant::now()));
    }
    // The owner quits: the room picks again and the other player is still there.
    room.stream_over();
    stream.stop();
    let t = Instant::now();
    while t.elapsed() < Duration::from_secs(12) {
        room.poll(&find);
        std::thread::sleep(Duration::from_millis(20));
    }
    if !room.roster.pre || room.roster.players().len() < 2 || room.roster.shelf != crate::roster::SHELF_OPEN {
        eprintln!("FAIL the room did not go back to picking: {:?}", room.roster);
        return 1;
    }
    println!("RESULT role=share frames={together} buttons={buttons:#x}");
    0
}
