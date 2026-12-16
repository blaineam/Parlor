// SPDX-License-Identifier: AGPL-3.0-or-later
//! The room's roster and the lobby control messages (`k:"pl"`), ported from `Apple/Parlor/Sources/Netplay` (NetplayWire.swift and
//! RosterLogic.swift) field for field, so an Apple, Android or browser peer reads what this writes. Pure value logic, no I/O.
//! The host owns the roster: seats are slots 0..3 handed out in join order, and a member keeps its seat across reconnects (matched by
//! its random per-session token, not the relay peer id, which can change).
use serde_json::{json, Value};

#[derive(Clone, Debug)]
pub struct Member {
    pub token: String,
    /// Current relay peer id; -1 while disconnected (the seat is kept for rejoin).
    pub peer: i64,
    pub ready: bool,
    pub spectator: bool,
    pub slots: Vec<u8>,
    /// The device kind in the allow-list's vocabulary; empty for an older build that did not say.
    pub platform: String,
    /// How many seats this member asked for (host-side bookkeeping, not on the wire): kept when a smaller table re-seats everyone.
    pub couch: u8,
    /// True when a core with fewer seats turned this player into a watcher; only these are re-seated by the next choose
    /// (host-side bookkeeping, not on the wire).
    pub demoted: bool,
}

/// The wire fields only: `couch` and `demoted` are the host's own bookkeeping.
impl PartialEq for Member {
    fn eq(&self, o: &Member) -> bool {
        self.token == o.token && self.peer == o.peer && self.ready == o.ready && self.spectator == o.spectator && self.slots == o.slots && self.platform == o.platform
    }
}

impl Member {
    fn new(token: &str, peer: i64, platform: &str) -> Member {
        Member { token: token.into(), peer, ready: false, spectator: false, slots: vec![], platform: platform.into(), couch: 1, demoted: false }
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
    /// True while no game is chosen yet (the pre-game lobby): `core`, `title` and `crc` are empty and Start is off.
    pub pre: bool,
    /// Suggestions from the table, at most [`MAX_PICKS`], newest last, one per member.
    pub picks: Vec<Pick>,
}

/// One member's "let's play this" (docs/NETPLAY.md, "Pre-game lobby").
#[derive(Clone, Debug, PartialEq)]
pub struct Pick {
    pub token: String,
    pub core: String,
    pub crc: String,
    pub title: String,
    pub sys: String,
}

/// A game in someone's library as the lobby sees it: only the core id, crc, title and system id, never a path or file.
#[derive(Clone, Debug, PartialEq)]
pub struct LibEntry {
    pub core: String,
    pub crc: String,
    pub title: String,
    pub sys: String,
}

pub const MAX_PICKS: usize = 8;
pub const MAX_LIB: usize = 300;
pub const MAX_LIB_TITLE: usize = 60;

impl LibEntry {
    /// Same core and, when both sides know a crc, the same crc.
    pub fn same_game(&self, other: &LibEntry) -> bool {
        self.core == other.core && (self.crc.is_empty() || other.crc.is_empty() || self.crc.eq_ignore_ascii_case(&other.crc))
    }
    fn to_json(&self) -> Value {
        json!({"core": self.core, "crc": self.crc, "title": self.title, "sys": self.sys})
    }
    fn from_json(v: &Value) -> Option<LibEntry> {
        let core: String = v["core"].as_str()?.chars().take(64).collect();
        if core.is_empty() {
            return None;
        }
        Some(LibEntry {
            core,
            crc: v["crc"].as_str().unwrap_or("").chars().take(16).collect(),
            title: v["title"].as_str().unwrap_or("").chars().take(MAX_LIB_TITLE).collect(),
            sys: v["sys"].as_str().unwrap_or("").chars().take(32).collect(),
        })
    }
}

impl Default for Roster {
    fn default() -> Roster {
        Roster { core: String::new(), title: String::new(), crc: String::new(), max_players: 4, started: false, delay: 2, max_prediction: 12, members: vec![], pre: false, picks: vec![] }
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
            m.couch = want as u8;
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
        self.members[i].couch = n.clamp(1, 4) as u8;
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

    /// Records `tok`'s suggestion when it names a game in `common` (the host's own computed set) and `tok` is in the room. It replaces
    /// that member's previous one; at most [`MAX_PICKS`] are kept, newest last. Returns whether it was accepted.
    pub fn suggest(&mut self, tok: &str, core: &str, crc: &str, common: &[LibEntry]) -> bool {
        if !self.pre || self.me(tok).is_none() {
            return false;
        }
        let want = LibEntry { core: core.into(), crc: crc.into(), title: String::new(), sys: String::new() };
        let Some(e) = common.iter().find(|e| e.same_game(&want)) else { return false };
        self.picks.retain(|p| p.token != tok);
        self.picks.push(Pick { token: tok.into(), core: e.core.clone(), crc: e.crc.clone(), title: e.title.clone(), sys: e.sys.clone() });
        while self.picks.len() > MAX_PICKS {
            self.picks.remove(0);
        }
        true
    }

    pub fn unsuggest(&mut self, tok: &str) {
        self.picks.retain(|p| p.token != tok);
    }

    /// The host chooses `game`: the game is set, `pre`, the suggestions and every ready are cleared.
    pub fn choose(&mut self, game: &LibEntry, max_players: u8) {
        self.core = game.core.clone();
        self.title = game.title.clone();
        self.crc = game.crc.clone();
        self.max_players = max_players.clamp(1, 4);
        self.pre = false;
        self.picks.clear();
        self.reseat();
        self.clear_ready();
    }

    /// Re-seats in join order after a choose, keeping each player's couch count: players who no longer fit become watchers (marked
    /// `demoted`), and players demoted by an earlier, smaller table get a seat again when this core has room. A member who joined as
    /// a watcher is never promoted.
    fn reseat(&mut self) {
        let max = self.max_players;
        let mut next = 0u8;
        for m in self.members.iter_mut().filter(|m| !m.spectator || m.demoted) {
            let n = m.couch.clamp(1, 4).min(max - next.min(max));
            if n == 0 {
                m.spectator = true;
                m.demoted = true;
                m.ready = true;
                m.slots.clear();
            } else {
                m.spectator = false;
                m.demoted = false;
                m.slots = (next..next + n).collect();
                next += n;
            }
        }
    }

    /// The host goes back to picking (only before the match has started). Returns whether it did.
    pub fn back_to_picking(&mut self) -> bool {
        if self.started || self.pre {
            return false;
        }
        self.core.clear();
        self.title.clear();
        self.crc.clear();
        self.max_players = 4;
        self.pre = true;
        self.picks.clear();
        self.clear_ready();
        true
    }

    fn clear_ready(&mut self) {
        for m in self.members.iter_mut().filter(|m| !m.spectator) {
            m.ready = false;
        }
    }

    /// Drops suggestions from members no longer in the room.
    pub fn prune_picks(&mut self) {
        let toks: Vec<String> = self.members.iter().map(|m| m.token.clone()).collect();
        self.picks.retain(|p| toks.contains(&p.token));
    }

    pub fn num_slots(&self) -> usize {
        self.used_slots().max(1)
    }

    pub fn encode(&self) -> Value {
        json!({"k": "pl", "t": "roster",
            "game": {"core": self.core, "title": self.title, "crc": self.crc, "max": self.max_players},
            "started": self.started, "delay": self.delay, "pred": self.max_prediction, "pre": self.pre,
            "picks": self.picks.iter().map(|p| json!({"tok": p.token, "core": p.core, "crc": p.crc, "title": p.title, "sys": p.sys})).collect::<Vec<_>>(),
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
            pre: j["pre"].as_bool().unwrap_or(false),
            picks: vec![],
        };
        if let Some(ps) = j["picks"].as_array() {
            for p in ps.iter().take(MAX_PICKS) {
                let (Some(tok), Some(e)) = (p["tok"].as_str().filter(|t| !t.is_empty() && t.len() <= 64), LibEntry::from_json(p)) else { continue };
                r.picks.push(Pick { token: tok.into(), core: e.core, crc: e.crc, title: e.title, sys: e.sys });
            }
        }
        for m in ms.iter().take(16) {
            let Some(tok) = m["tok"].as_str().filter(|t| t.len() <= 64) else { continue };
            let mut mem = Member::new(tok, m["peer"].as_i64().unwrap_or(-1), &m["plat"].as_str().unwrap_or("").chars().take(24).collect::<String>());
            mem.ready = m["ready"].as_bool().unwrap_or(false);
            mem.spectator = m["spec"].as_bool().unwrap_or(false);
            mem.slots = m["slots"].as_array().map(|a| a.iter().filter_map(|x| x.as_u64()).filter(|s| *s < 4).map(|s| s as u8).collect()).unwrap_or_default();
            mem.couch = (mem.slots.len() as u8).max(1);
            r.members.push(mem);
        }
        Some(r)
    }
}

/// `{"k":"pl","t":"lib"}`: this player's netplay-capable games, to the host only. Title at most 60 chars, at most 300 entries.
pub fn lib(token: &str, games: &[LibEntry]) -> Value {
    json!({"k": "pl", "t": "lib", "tok": token, "games": games.iter().take(MAX_LIB).map(LibEntry::to_json).collect::<Vec<_>>()})
}
/// Reads a `lib` or `common` message's `games` from an untrusted peer.
pub fn decode_games(j: &Value) -> Vec<LibEntry> {
    j["games"].as_array().map(|a| a.iter().take(MAX_LIB).filter_map(LibEntry::from_json).collect()).unwrap_or_default()
}
/// `{"k":"pl","t":"common"}`: host to everyone.
pub fn common_msg(games: &[LibEntry]) -> Value {
    json!({"k": "pl", "t": "common", "games": games.iter().take(MAX_LIB).map(LibEntry::to_json).collect::<Vec<_>>()})
}
pub fn suggest(token: &str, core: &str, crc: &str) -> Value {
    json!({"k": "pl", "t": "suggest", "tok": token, "core": core, "crc": crc})
}
pub fn unsuggest(token: &str) -> Value {
    json!({"k": "pl", "t": "unsuggest", "tok": token})
}

/// The games every seated player has: the host's own entries that `allowed` accepts and that each of `others` also holds (same core
/// and, when both know a crc, same crc). One entry per game, sorted by title, at most [`MAX_LIB`].
pub fn common_games(host: &[LibEntry], others: &[&[LibEntry]], allowed: &dyn Fn(&LibEntry) -> bool) -> Vec<LibEntry> {
    let mut out: Vec<LibEntry> = vec![];
    for e in host {
        if !allowed(e) || out.iter().any(|o| o.same_game(e)) || !others.iter().all(|lib| lib.iter().any(|g| g.same_game(e))) {
            continue;
        }
        out.push(e.clone());
    }
    out.sort_by(|a, b| a.title.to_lowercase().cmp(&b.title.to_lowercase()).then_with(|| a.core.cmp(&b.core)));
    out.truncate(MAX_LIB);
    out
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

    fn e(core: &str, crc: &str, title: &str) -> LibEntry {
        LibEntry { core: core.into(), crc: crc.into(), title: title.into(), sys: "nes".into() }
    }

    fn lobby() -> Roster {
        let mut r = Roster { pre: true, ..Roster::default() };
        r.hello("a", 0, 1, false, "windows-x64");
        r.hello("b", 1, 1, false, "linux-x64");
        r
    }

    #[test]
    fn a_pregame_roster_round_trips_with_pre_and_picks() {
        let mut r = lobby();
        let common = vec![e("fceumm", "AABBCCDD", "Rhde"), e("bumperbash", "", "Bumper Bash")];
        assert!(r.suggest("b", "fceumm", "aabbccdd", &common));
        let wire = r.encode();
        assert_eq!(wire["pre"], true);
        assert_eq!(wire["game"]["core"], "");
        assert_eq!(wire["picks"][0]["tok"], "b");
        assert_eq!(wire["picks"][0]["sys"], "nes");
        let back = Roster::decode(&wire).unwrap();
        assert_eq!(back, r);
        assert!(back.pre && !back.started);
        // A roster from an older peer has neither field.
        let old = Roster::decode(&json!({"game": {"core": "bumperbash"}, "members": []})).unwrap();
        assert!(!old.pre && old.picks.is_empty());
    }

    #[test]
    fn decoding_caps_picks_and_drops_bad_entries() {
        let picks: Vec<Value> = (0..20).map(|i| json!({"tok": format!("t{i}"), "core": "fceumm", "crc": "0123456789abcdef0123", "title": "x".repeat(200), "sys": "nes"})).collect();
        let mut all = picks.clone();
        all.insert(0, json!({"tok": "z", "core": ""}));
        all.insert(0, json!({"core": "fceumm"}));
        let r = Roster::decode(&json!({"game": {}, "members": [], "pre": true, "picks": all})).unwrap();
        assert_eq!(r.picks.len(), 6, "the first {} are read, the two bad ones among them are dropped", MAX_PICKS);
        let r = Roster::decode(&json!({"game": {}, "members": [], "pre": true, "picks": picks})).unwrap();
        assert_eq!(r.picks.len(), MAX_PICKS);
        assert_eq!(r.picks[0].crc.len(), 16);
        assert_eq!(r.picks[0].title.chars().count(), MAX_LIB_TITLE);
    }

    #[test]
    fn lib_and_common_messages_encode_and_decode_with_limits() {
        let games: Vec<LibEntry> = (0..400).map(|i| e("fceumm", &format!("{i:08x}"), &"t".repeat(100))).collect();
        let m = lib("tok", &games);
        assert_eq!((m["k"].as_str(), m["t"].as_str(), m["tok"].as_str()), (Some("pl"), Some("lib"), Some("tok")));
        let back = decode_games(&m);
        assert_eq!(back.len(), MAX_LIB);
        assert!(back.iter().all(|g| g.title.chars().count() <= MAX_LIB_TITLE));
        assert_eq!(m["games"][0].as_object().unwrap().len(), 4, "core, crc, title, sys and nothing else");
        let c = common_msg(&back[..2]);
        assert_eq!(c["t"], "common");
        assert_eq!(decode_games(&c).len(), 2);
        assert!(decode_games(&json!({"t": "lib"})).is_empty());
        assert_eq!(decode_games(&json!({"games": [{"core": ""}, {"nope": 1}, {"core": "a"}]})).len(), 1);
    }

    #[test]
    fn common_is_the_games_everyone_has_sorted_by_title() {
        let host = vec![e("fceumm", "11111111", "Zed"), e("mgba", "22222222", "alpha"), e("fceumm", "33333333", "Mid"), e("clown", "", "Blank crc"), e("fceumm", "11111111", "Zed")];
        let guest = vec![e("mgba", "22222222", "alpha"), e("fceumm", "11111111", "Zed"), e("fceumm", "99999999", "Mid"), e("clown", "5555", "Blank crc")];
        let c = common_games(&host, &[&guest], &|_| true);
        let titles: Vec<&str> = c.iter().map(|g| g.title.as_str()).collect();
        assert_eq!(titles, vec!["alpha", "Blank crc", "Zed"], "a different crc of the same core is a different game; an unknown crc matches; no duplicates");
        let none = common_games(&host, &[&guest, &[]], &|_| true);
        assert!(none.is_empty(), "a player who has nothing leaves nothing in common");
        let alone = common_games(&host, &[], &|g| g.core == "mgba");
        assert_eq!(alone.len(), 1, "the allow-list filter applies");
        let many: Vec<LibEntry> = (0..500).map(|i| e("c", &format!("{i:08x}"), "t")).collect();
        assert_eq!(common_games(&many, &[], &|_| true).len(), MAX_LIB);
    }

    #[test]
    fn suggest_is_validated_replaced_capped_and_withdrawn() {
        let mut r = lobby();
        let common = vec![e("fceumm", "11111111", "One"), e("mgba", "", "Two")];
        assert!(!r.suggest("a", "fceumm", "22222222", &common), "not in common (wrong crc)");
        assert!(!r.suggest("a", "snes9x", "", &common), "not in common");
        assert!(!r.suggest("ghost", "fceumm", "11111111", &common), "not in the room");
        assert!(r.picks.is_empty());
        assert!(r.suggest("a", "fceumm", "11111111", &common));
        assert!(r.suggest("b", "mgba", "ffff", &common), "an unknown crc on the common side matches");
        assert_eq!(r.picks[1].crc, "", "the host's own entry is recorded, not the caller's");
        assert!(r.suggest("a", "mgba", "", &common));
        assert_eq!(r.picks.iter().map(|p| p.token.as_str()).collect::<Vec<_>>(), vec!["b", "a"], "a new suggestion replaces the old and goes last");
        r.unsuggest("b");
        assert_eq!(r.picks.len(), 1);
        for i in 0..12 {
            r.hello(&format!("m{i}"), 10 + i, 1, true, "");
            assert!(r.suggest(&format!("m{i}"), "mgba", "", &common));
        }
        assert_eq!(r.picks.len(), MAX_PICKS);
        assert_eq!(r.picks.last().unwrap().token, "m11", "newest last");
        r.started = false;
        r.pre = false;
        assert!(!r.suggest("a", "mgba", "", &common), "no suggestions once a game is chosen");
    }

    #[test]
    fn choosing_and_going_back_clear_picks_and_ready() {
        let mut r = lobby();
        r.members[0].ready = true;
        r.hello("w", 2, 1, true, "");
        let common = vec![e("mgba", "22222222", "Two")];
        assert!(r.suggest("b", "mgba", "22222222", &common));
        r.choose(&common[0], 2);
        assert!(!r.pre && r.picks.is_empty());
        assert_eq!((r.core.as_str(), r.title.as_str(), r.crc.as_str(), r.max_players), ("mgba", "Two", "22222222", 2));
        assert!(r.members.iter().filter(|m| !m.spectator).all(|m| !m.ready));
        assert!(r.members[2].ready, "a watcher is always ready");
        r.members[1].ready = true;
        assert!(r.back_to_picking());
        assert!(r.pre && r.core.is_empty() && r.title.is_empty() && r.crc.is_empty() && !r.members[1].ready);
        assert!(!r.back_to_picking(), "already picking");
        r.choose(&common[0], 4);
        r.started = true;
        assert!(!r.back_to_picking(), "not once the match has started");
    }

    #[test]
    fn picks_of_members_who_left_are_pruned() {
        let mut r = lobby();
        let common = vec![e("mgba", "", "Two")];
        assert!(r.suggest("b", "mgba", "", &common));
        r.disconnected(1);
        r.prune_picks();
        assert!(r.picks.is_empty());
    }

    fn lobby_of(couches: &[usize]) -> Roster {
        let mut r = Roster { pre: true, ..Roster::default() };
        for (i, c) in couches.iter().enumerate() {
            r.hello(&format!("p{i}"), i as i64, *c, false, "");
        }
        r
    }

    #[test]
    fn a_smaller_table_reseats_in_join_order_keeping_couch_counts_and_demotes_the_rest() {
        let mut r = lobby_of(&[1, 2, 1]);
        r.hello("w", 9, 1, true, ""); // a real watcher
        assert_eq!(r.me("p2").unwrap().slots, vec![3]);
        r.choose(&e("bumperbash", "", "Two player"), 2);
        assert_eq!(r.me("p0").unwrap().slots, vec![0]);
        assert_eq!(r.me("p1").unwrap().slots, vec![1], "p1 wanted two seats but one is all that is left");
        let p2 = r.me("p2").unwrap();
        assert!(p2.spectator && p2.demoted && p2.slots.is_empty() && p2.ready);
        assert!(r.members.iter().all(|m| m.slots.iter().all(|s| *s < 2)), "no seat above max");
        // Back to picking keeps the watcher a watcher.
        assert!(r.back_to_picking());
        assert!(r.me("p2").unwrap().spectator);
        // A bigger core seats the demoted player again, in join order; the real watcher is never promoted.
        r.choose(&e("mgba", "", "Four player"), 4);
        assert_eq!(r.me("p0").unwrap().slots, vec![0]);
        assert_eq!(r.me("p1").unwrap().slots, vec![1, 2], "p1 gets the two seats it asked for again");
        assert_eq!(r.me("p2").unwrap().slots, vec![3], "the demoted player is seated again");
        assert!(r.me("w").unwrap().spectator);
    }

    #[test]
    fn reseating_never_promotes_a_real_watcher_and_restores_couch_counts() {
        let mut r = lobby_of(&[2, 1, 1]);
        r.hello("w", 9, 1, true, "");
        r.choose(&e("a", "", "A"), 2);
        assert_eq!(r.me("p0").unwrap().slots, vec![0, 1]);
        assert!(r.me("p1").unwrap().demoted && r.me("p2").unwrap().demoted);
        r.back_to_picking();
        r.choose(&e("b", "", "B"), 3);
        assert_eq!(r.me("p0").unwrap().slots, vec![0, 1]);
        assert_eq!(r.me("p1").unwrap().slots, vec![2]);
        assert!(r.me("p2").unwrap().spectator && r.me("p2").unwrap().demoted, "no seat left for the third");
        let w = r.me("w").unwrap();
        assert!(w.spectator && !w.demoted && w.slots.is_empty(), "a real watcher stays a watcher");
        assert!(r.members.iter().filter(|m| !m.spectator).all(|m| !m.ready), "choosing clears ready");
        assert!(r.me("p2").unwrap().ready, "watchers read as ready");
    }

    #[test]
    fn an_empty_crc_is_unknown_and_matches_either_way() {
        assert!(e("c", "", "x").same_game(&e("c", "ABCD", "y")));
        assert!(e("c", "ABCD", "x").same_game(&e("c", "", "y")));
        assert!(e("c", "ABCD", "x").same_game(&e("c", "abcd", "y")));
        assert!(!e("c", "ABCD", "x").same_game(&e("c", "ABCE", "y")));
        assert!(!e("c", "", "x").same_game(&e("d", "", "x")));
        let common = common_games(&[e("c", "", "A")], &[&[e("c", "1234", "A")]], &|_| true);
        assert_eq!(common.len(), 1);
    }
}
