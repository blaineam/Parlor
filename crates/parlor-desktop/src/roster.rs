// SPDX-License-Identifier: AGPL-3.0-or-later
//! The room's roster and the lobby control messages (`k:"pl"`), ported from `Apple/Parlor/Sources/Netplay` (NetplayWire.swift and
//! RosterLogic.swift) field for field, so an Apple, Android or browser peer reads what this writes. Pure value logic, no I/O.
//! The host owns the roster: seats are slots 0..3 handed out in join order, and a member keeps its seat across reconnects (matched by
//! its random per-session token, not the relay peer id, which can change).
use serde_json::{json, Value};

#[derive(Clone, Debug, PartialEq)]
pub struct Member {
    pub token: String,
    /// Current relay peer id; -1 while disconnected (the seat is kept for rejoin).
    pub peer: i64,
    pub ready: bool,
    pub spectator: bool,
    pub slots: Vec<u8>,
    /// The device kind in the allow-list's vocabulary; empty for an older build that did not say.
    pub platform: String,
}

impl Member {
    fn new(token: &str, peer: i64, platform: &str) -> Member {
        Member { token: token.into(), peer, ready: false, spectator: false, slots: vec![], platform: platform.into() }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Roster {
    pub core: String,
    pub title: String,
    pub crc: String,
    pub max_players: u8,
    pub started: bool,
    pub delay: u8,
    pub max_prediction: u8,
    pub members: Vec<Member>,
}

impl Default for Roster {
    fn default() -> Roster {
        Roster { core: String::new(), title: String::new(), crc: String::new(), max_players: 4, started: false, delay: 2, max_prediction: 12, members: vec![] }
    }
}

/// Which kind of device this build runs on, in the allow-list's vocabulary (docs/NETPLAY.md, "Cross-platform parity").
pub fn platform() -> String {
    let os = if cfg!(windows) { "windows" } else { "linux" };
    let arch = if cfg!(target_arch = "aarch64") { "arm64" } else { "x64" };
    format!("{os}-{arch}")
}

impl Roster {
    pub fn free_slots(&self) -> Vec<u8> {
        (0..self.max_players).filter(|s| !self.members.iter().any(|m| m.slots.contains(s))).collect()
    }
    pub fn used_slots(&self) -> usize {
        self.members.iter().map(|m| m.slots.len()).sum()
    }
    pub fn players(&self) -> Vec<&Member> {
        self.members.iter().filter(|m| !m.spectator).collect()
    }
    pub fn me(&self, token: &str) -> Option<&Member> {
        self.members.iter().find(|m| m.token == token)
    }
    /// Every member's device kind (spectators run the core too, so they count).
    pub fn platforms(&self) -> Vec<String> {
        self.members.iter().map(|m| m.platform.clone()).filter(|p| !p.is_empty()).collect()
    }
    pub fn all_ready(&self) -> bool {
        let p = self.players();
        !p.is_empty() && p.iter().all(|m| m.ready)
    }

    pub fn hello(&mut self, token: &str, peer: i64, couch: usize, spectate: bool, platform: &str) {
        if let Some(m) = self.members.iter_mut().find(|m| m.token == token) {
            m.peer = peer; // rejoin: same seat, new connection
            if !platform.is_empty() {
                m.platform = platform.into();
            }
            return;
        }
        if self.started {
            // mid-match newcomers can only watch
            let mut m = Member::new(token, peer, platform);
            m.spectator = true;
            m.ready = true;
            self.members.push(m);
            return;
        }
        let mut m = Member::new(token, peer, platform);
        if spectate {
            m.spectator = true;
            m.ready = true;
        } else {
            let want = couch.clamp(1, self.max_players as usize);
            let free = self.free_slots();
            if free.is_empty() {
                m.spectator = true; // the table is full: spectate
                m.ready = true;
            } else {
                m.slots = free.into_iter().take(want).collect();
            }
        }
        self.members.push(m);
    }

    pub fn set_couch(&mut self, token: &str, n: usize) {
        if self.started {
            return;
        }
        let Some(i) = self.members.iter().position(|m| m.token == token && !m.spectator) else { return };
        self.members[i].slots.clear();
        let free = self.free_slots();
        self.members[i].slots = free.into_iter().take(n.clamp(1, self.max_players as usize)).collect();
        if self.members[i].slots.is_empty() {
            self.members[i].spectator = true;
            self.members[i].ready = true;
        }
    }

    pub fn set_ready(&mut self, token: &str, on: bool) {
        if let Some(m) = self.members.iter_mut().find(|m| m.token == token && !m.spectator) {
            m.ready = on;
        }
    }

    /// A connection dropped. Before the match the member is removed (the seat is freed); during it the seat is kept.
    pub fn disconnected(&mut self, peer: u32) {
        let Some(i) = self.members.iter().position(|m| m.peer == peer as i64) else { return };
        if self.started {
            self.members[i].peer = -1;
        } else {
            self.members.remove(i);
        }
    }

    /// Seats compacted so slot numbers are contiguous from 0 (an unowned slot would never confirm).
    pub fn compact(&mut self) {
        let mut next = 0u8;
        for m in self.members.iter_mut().filter(|m| !m.spectator) {
            let n = m.slots.len() as u8;
            m.slots = (next..next + n).collect();
            next += n;
        }
    }

    pub fn num_slots(&self) -> usize {
        self.used_slots().max(1)
    }

    pub fn encode(&self) -> Value {
        json!({"k": "pl", "t": "roster",
            "game": {"core": self.core, "title": self.title, "crc": self.crc, "max": self.max_players},
            "started": self.started, "delay": self.delay, "pred": self.max_prediction,
            "members": self.members.iter().map(|m| json!({"tok": m.token, "peer": m.peer, "ready": m.ready, "spec": m.spectator, "plat": m.platform, "slots": m.slots})).collect::<Vec<_>>()})
    }

    /// Reads a roster from an untrusted peer: the same caps the Apple decoder applies.
    pub fn decode(j: &Value) -> Option<Roster> {
        let g = j.get("game")?;
        let ms = j.get("members")?.as_array()?;
        let mut r = Roster {
            core: g["core"].as_str().unwrap_or("").chars().take(64).collect(),
            title: g["title"].as_str().unwrap_or("").chars().take(120).collect(),
            crc: g["crc"].as_str().unwrap_or("").chars().take(16).collect(),
            max_players: g["max"].as_i64().unwrap_or(4).clamp(1, 4) as u8,
            started: j["started"].as_bool().unwrap_or(false),
            delay: j["delay"].as_i64().unwrap_or(2).clamp(0, 8) as u8,
            max_prediction: j["pred"].as_i64().unwrap_or(12).clamp(0, 24) as u8,
            members: vec![],
        };
        for m in ms.iter().take(16) {
            let Some(tok) = m["tok"].as_str().filter(|t| t.len() <= 64) else { continue };
            let mut mem = Member::new(tok, m["peer"].as_i64().unwrap_or(-1), &m["plat"].as_str().unwrap_or("").chars().take(24).collect::<String>());
            mem.ready = m["ready"].as_bool().unwrap_or(false);
            mem.spectator = m["spec"].as_bool().unwrap_or(false);
            mem.slots = m["slots"].as_array().map(|a| a.iter().filter_map(|x| x.as_u64()).filter(|s| *s < 4).map(|s| s as u8).collect()).unwrap_or_default();
            r.members.push(mem);
        }
        Some(r)
    }
}

pub fn hello(token: &str, couch: usize, spectate: bool, core: &str, crc: &str) -> Value {
    json!({"k": "pl", "t": "hello", "tok": token, "couch": couch, "spec": spectate, "core": core, "crc": crc, "plat": platform()})
}
pub fn refuse(token: &str, why: &str) -> Value {
    json!({"k": "pl", "t": "refuse", "tok": token, "why": why})
}
pub fn ready(token: &str, on: bool) -> Value {
    json!({"k": "pl", "t": "ready", "tok": token, "on": on})
}
pub fn couch(token: &str, n: usize) -> Value {
    json!({"k": "pl", "t": "couch", "tok": token, "n": n})
}

#[cfg(test)]
mod tests {
    use super::*;

    fn table() -> Roster {
        Roster { core: "bumperbash".into(), title: "Bumper Bash".into(), crc: "00000000".into(), ..Roster::default() }
    }

    #[test]
    fn seats_go_out_in_join_order_and_a_full_table_watches() {
        let mut r = table();
        r.hello("a", 0, 1, false, "windows-x64");
        r.hello("b", 1, 2, false, "linux-x64");
        r.hello("c", 2, 2, false, "");
        r.hello("d", 3, 1, false, "");
        assert_eq!(r.members[0].slots, vec![0]);
        assert_eq!(r.members[1].slots, vec![1, 2]);
        assert_eq!(r.members[2].slots, vec![3], "the last free seat, not the two asked for");
        assert!(r.members[3].spectator && r.members[3].ready);
    }

    #[test]
    fn a_rejoin_keeps_the_seat_and_a_latecomer_only_watches() {
        let mut r = table();
        r.hello("a", 0, 1, false, "");
        r.hello("b", 1, 1, false, "");
        r.started = true;
        r.disconnected(1);
        assert_eq!(r.members[1].peer, -1);
        assert_eq!(r.members[1].slots, vec![1], "the seat survives a drop mid-match");
        r.hello("b", 5, 1, false, "");
        assert_eq!((r.members[1].peer, r.members[1].slots.clone()), (5, vec![1]));
        r.hello("z", 6, 1, false, "");
        assert!(r.members[2].spectator);
    }

    #[test]
    fn before_the_start_a_drop_frees_the_seat() {
        let mut r = table();
        r.hello("a", 0, 1, false, "");
        r.hello("b", 1, 1, false, "");
        r.disconnected(0);
        assert_eq!(r.members.len(), 1);
        r.hello("c", 2, 1, false, "");
        assert_eq!(r.me("c").unwrap().slots, vec![0]);
    }

    #[test]
    fn ready_and_start_rules() {
        let mut r = table();
        r.hello("a", 0, 1, false, "");
        r.hello("w", 1, 1, true, "");
        assert!(!r.all_ready());
        r.set_ready("a", true);
        r.set_ready("w", false); // a watcher is always ready and has no switch
        assert!(r.all_ready());
        r.set_couch("a", 3);
        assert_eq!(r.me("a").unwrap().slots, vec![0, 1, 2]);
        r.members[0].slots = vec![2, 3];
        r.compact();
        assert_eq!(r.members[0].slots, vec![0, 1]);
    }

    #[test]
    fn the_wire_form_round_trips_and_untrusted_input_is_capped() {
        let mut r = table();
        r.hello("a", 0, 2, false, "windows-x64");
        r.hello("b", 1, 1, true, "linux-arm64");
        r.set_ready("a", true);
        let back = Roster::decode(&r.encode()).unwrap();
        assert_eq!(back, r);
        let evil = json!({"game": {"core": "x", "max": 99}, "delay": 99, "pred": -4, "members": (0..40).map(|i| json!({"tok": format!("t{i}"), "slots": [0, 9, 3]})).collect::<Vec<_>>()});
        let r2 = Roster::decode(&evil).unwrap();
        assert_eq!((r2.max_players, r2.delay, r2.max_prediction, r2.members.len()), (4, 8, 0, 16));
        assert_eq!(r2.members[0].slots, vec![0, 3]);
        assert!(Roster::decode(&json!({"nope": 1})).is_none());
    }

    #[test]
    fn the_hello_matches_what_apple_sends() {
        let h = hello("tok", 2, false, "bumperbash", "ABCD1234");
        for k in ["k", "t", "tok", "couch", "spec", "core", "crc", "plat"] {
            assert!(h.get(k).is_some(), "{k}");
        }
        assert_eq!(h["k"], "pl");
        assert_eq!(h["t"], "hello");
    }
}
