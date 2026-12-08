// SPDX-License-Identifier: AGPL-3.0-or-later
//! The emulation thread's half of remote play: a `parlor-netplay` session stepping the libretro core. The room (room.rs) runs on the
//! UI thread and owns the relay; the two meet in a `NetShared`: relay messages go in through `inbox`, the engine's outgoing messages
//! come out through `outbox`, and a status block carries what the window shows (ping, waiting, desync notices).
use parlor_host::netplay::HostSim;
use parlor_host::Host;
use parlor_netplay::session::{Config, Event, Outgoing, Session, Tick};
use parlor_netplay::Sim;
use std::sync::mpsc::{Receiver, Sender};
use std::sync::{Arc, Mutex};
use std::time::Instant;

#[derive(Clone, Debug, Default)]
pub struct NetStatus {
    pub frame: u32,
    pub rtt_ms: f64,
    pub stalled: bool,
    pub waiting_for_state: bool,
    pub desyncs: u64,
    pub resyncs: u64,
    pub rollbacks: u64,
    pub failed: Option<String>,
    /// Plain-language notices ("Out of sync. Fixing...") the window shows once, newest last.
    pub notices: Vec<&'static str>,
    /// The confirmed-frame hashes this peer computed (frame, FNV-1a); the headless runner compares them between peers.
    pub hashes: Vec<(u32, u64)>,
}

/// Everything one match needs, shared between the room (UI thread) and the emulation thread.
pub struct NetShared {
    pub cfg: Config,
    pub inbox: Mutex<Option<Receiver<(u32, String)>>>,
    pub outbox: Sender<Outgoing>,
    pub status: Mutex<NetStatus>,
}

impl NetShared {
    pub fn status(&self) -> NetStatus {
        self.status.lock().unwrap_or_else(|e| e.into_inner()).clone()
    }
    /// The notices not yet shown, oldest first.
    pub fn take_notices(&self) -> Vec<&'static str> {
        std::mem::take(&mut self.status.lock().unwrap_or_else(|e| e.into_inner()).notices)
    }
}

pub struct Net {
    sess: Session,
    shared: Arc<NetShared>,
    inbox: Receiver<(u32, String)>,
    origin: Instant,
    hashes_sent: usize,
}

impl Net {
    pub fn new(shared: Arc<NetShared>) -> Result<Net, String> {
        let inbox = shared.inbox.lock().unwrap_or_else(|e| e.into_inner()).take().ok_or("the match was already started")?;
        let sess = Session::new(shared.cfg.clone()).map_err(|e| e.to_string())?;
        Ok(Net { sess, shared, inbox, origin: Instant::now(), hashes_sent: 0 })
    }

    /// How many local controllers the match reads (one per slot this device owns).
    pub fn local_count(&self) -> usize {
        self.shared.cfg.local_slots.len()
    }

    /// The pace multiplier (>= 1) that eases a peer that runs ahead.
    pub fn time_scale(&self) -> f64 {
        self.sess.time_scale()
    }

    fn now(&self) -> u64 {
        self.origin.elapsed().as_millis() as u64
    }

    /// One network frame: feed the relay's messages in, step (or stall, or roll back), send what the engine produced.
    pub fn tick(&mut self, host: &mut Host, local: &[u16]) -> Tick {
        host.enter_netplay_mode();
        self.tick_sim(&mut HostSim(host), local)
    }

    /// `tick` over any `Sim` (the headless test steps a toy game through the same relay, room and session).
    pub fn tick_sim<S: Sim>(&mut self, sim: &mut S, local: &[u16]) -> Tick {
        let now = self.now();
        while let Ok((from, text)) = self.inbox.try_recv() {
            self.sess.handle(from, &text, now);
        }
        let t = self.sess.tick(sim, local, now);
        for o in self.sess.drain_out(now) {
            let _ = self.shared.outbox.send(o);
        }
        let events = self.sess.take_events();
        let mut st = self.shared.status.lock().unwrap_or_else(|e| e.into_inner());
        st.frame = self.sess.frame();
        st.rtt_ms = self.sess.rtt_ms();
        st.stalled = t == Tick::Stalled;
        st.waiting_for_state = t == Tick::WaitingForState;
        st.desyncs = self.sess.stats.desyncs;
        st.resyncs = self.sess.stats.resyncs;
        st.rollbacks = self.sess.stats.rollbacks;
        for e in events {
            match e {
                Event::Desync { .. } => st.notices.push("Out of sync. Fixing\u{2026}"),
                Event::Resynced { .. } => st.notices.push("Back in sync"),
                Event::Error(e) => st.failed = Some(e.to_string()),
            }
        }
        if t == Tick::Failed && st.failed.is_none() {
            st.failed = Some("Remote play stopped.".into());
        }
        let log = self.sess.hash_log();
        if log.len() > self.hashes_sent {
            st.hashes = log.iter().map(|(f, h)| (*f, *h)).collect();
            self.hashes_sent = log.len();
        }
        t
    }
}
