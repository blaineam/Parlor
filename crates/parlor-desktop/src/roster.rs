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
    /// What this member's device can do in a game that runs on one player's device and streams to the rest ([`CAP_SEAT`], [`CAP_STREAM`]).
    /// None for an older build that did not say.
    pub caps: Option<Vec<String>>,
}

/// This device can play a game that streams from another player's device.
pub const CAP_SEAT: &str = "seat";
/// This device can run its own games for the whole room and stream them.
pub const CAP_STREAM: &str = "stream";

/// The wire fields only: `couch` and `demoted` are the host's own bookkeeping.
impl PartialEq for Member {
    fn eq(&self, o: &Member) -> bool {
        self.token == o.token && self.peer == o.peer && self.ready == o.ready && self.spectator == o.spectator && self.slots == o.slots && self.platform == o.platform && self.caps == o.caps
    }
}

impl Member {
    fn new(token: &str, peer: i64, platform: &str) -> Member {
        Member { token: token.into(), peer, ready: false, spectator: false, slots: vec![], platform: platform.into(), couch: 1, demoted: false, caps: None }
    }
    pub fn can(&self, cap: &str) -> bool {
        self.caps.as_ref().is_some_and(|c| c.iter().any(|x| x == cap))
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
    /// Token of the player whose device runs the chosen game and streams it to the others; empty when everyone runs their own copy.
    pub own: String,
    /// Whether the table may pick from anyone's library ([`SHELF_OPEN`]) or why not; empty while there are games in common.
    pub shelf: String,
}

/// Nothing in common: every player's library is open to the table.
pub const SHELF_OPEN: &str = "open";
/// Someone at the table has a Parlor from before this feature.
pub const SHELF_OLD: &str = "old";
/// Someone's device cannot play a streamed game (Apple TV).
pub const SHELF_TV: &str = "tv";
/// Nobody at the table can stream a game.
pub const SHELF_OFF: &str = "off";

/// One member's "let's play this" (docs/NETPLAY.md, "Pre-game lobby").
#[derive(Clone, Debug, PartialEq)]
pub struct Pick {
    pub token: String,
    pub core: String,
    pub crc: String,
    pub title: String,
    pub sys: String,
    /// Whose library the game is from, when it is not a game in common.
    pub own: String,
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
/// The most games one player offers the table from their own library.
pub const MAX_SHELF: usize = 1000;
/// The relay drops a message over 16 KB without a word, so a longer list goes out in pages of at most this many bytes of games.
pub const PAGE_BYTES: usize = 12_000;

impl LibEntry {
    /// Same core and, when both sides know a crc, the same crc.
    pub fn same_game(&self, other: &LibEntry) -> bool {
        self.core == other.core && (self.crc.is_empty() || other.crc.is_empty() || self.crc.eq_ignore_ascii_case(&other.crc))
    }
    /// The very entry of a player's library: many games there have no crc (discs, for one), so the title decides between them.
    pub fn same_entry(&self, other: &LibEntry) -> bool {
        self.core == other.core && self.crc.eq_ignore_ascii_case(&other.crc) && self.title == other.title
    }
    fn to_json(&self) -> Value {
        json!({"core": self.core, "crc": self.crc, "title": self.title, "sys": self.sys})
    }
    pub fn from_json(v: &Value) -> Option<LibEntry> {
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
        Roster { core: String::new(), title: String::new(), crc: String::new(), max_players: 4, started: false, delay: 2, max_prediction: 12, members: vec![], pre: false, picks: vec![], own: String::new(), shelf: String::new() }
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
    pub fn set_caps(&mut self, token: &str, caps: Option<Vec<String>>) {
        if let Some(m) = self.members.iter_mut().find(|m| m.token == token) {
            m.caps = caps;
        }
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
            // A streamed game goes back to picking when it ends: whoever came to play gets a seat then.
            m.demoted = !spectate && !self.own.is_empty();
            m.couch = couch.clamp(1, 4) as u8;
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
        let n = if self.own.is_empty() || self.own == token { n } else { 1 }; // a streamed seat is one controller per device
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
        let own = self.own.clone();
        let mut order: Vec<&mut Member> = self.members.iter_mut().filter(|m| !m.spectator).collect();
        order.sort_by_key(|m| !own.is_empty() && m.token != own); // a streamed game's owner sits first
        for m in order {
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
        self.picks.push(Pick { token: tok.into(), core: e.core.clone(), crc: e.crc.clone(), title: e.title.clone(), sys: e.sys.clone(), own: String::new() });
        while self.picks.len() > MAX_PICKS {
            self.picks.remove(0);
        }
        true
    }

    /// `suggest` for a game in `own`'s library (`shelf` is that library).
    pub fn suggest_from(&mut self, tok: &str, own: &str, want: &LibEntry, shelf: &[LibEntry]) -> bool {
        let Some(e) = shelf.iter().find(|e| e.same_entry(want)) else { return false };
        if self.shelf != SHELF_OPEN || !self.me(own).is_some_and(|m| !m.spectator && m.can(CAP_STREAM)) || !self.suggest(tok, &e.core, &e.crc, std::slice::from_ref(e)) {
            return false;
        }
        if let Some(p) = self.picks.last_mut() {
            p.own = own.into();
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
        self.own.clear();
        self.shelf.clear();
        self.picks.clear();
        self.reseat();
        self.clear_ready();
    }

    /// The host chooses a game that runs on `own`'s device and streams to the others. The owner sits first (a stream's own controllers come
    /// before its guests'), keeping their couch; everyone else plays with one controller per device.
    pub fn choose_stream(&mut self, game: &LibEntry, own: &str, max_players: u8) -> bool {
        if !self.pre || self.started || !self.me(own).is_some_and(|m| !m.spectator && m.can(CAP_STREAM)) {
            return false;
        }
        self.choose(game, max_players);
        self.own = own.into();
        self.reseat();
        self.clear_ready();
        true
    }

    /// The streamed game ended (its owner stopped it or is gone): the table picks again. People who dropped out meanwhile lose their seat.
    pub fn end_stream(&mut self) -> bool {
        if self.own.is_empty() {
            return false;
        }
        self.started = false;
        self.members.retain(|m| m.peer >= 0);
        self.back_to_picking()
    }

    /// Re-seats in join order after a choose, keeping each player's couch count: players who no longer fit become watchers (marked
    /// `demoted`), and players demoted by an earlier, smaller table get a seat again when this core has room. A member who joined as
    /// a watcher is never promoted.
    fn reseat(&mut self) {
        let max = self.max_players;
        let mut next = 0u8;
        let own = self.own.clone();
        let mut order: Vec<&mut Member> = self.members.iter_mut().filter(|m| !m.spectator || m.demoted).collect();
        order.sort_by_key(|m| !own.is_empty() && m.token != own); // stable: the owner first, the rest in join order
        for m in order {
            let want = if own.is_empty() || m.token == own { m.couch.clamp(1, 4) } else { 1 };
            let n = want.min(max - next.min(max));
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
        // A streamed game gave everyone but its owner one seat, and a game for fewer players left some watching: hand everyone their seats
        // back, so the table is whole again for the next pick (a lone player left seated would close the shelves).
        if !self.own.is_empty() {
            self.own.clear();
            let mut next = 0u8;
            let mut left = self.members.iter().filter(|m| !m.spectator || m.demoted).count().min(4) as u8;
            for m in self.members.iter_mut().filter(|m| !m.spectator || m.demoted) {
                if next >= 4 {
                    break; // a demoted member the table has no room for keeps watching
                }
                left = left.saturating_sub(1);
                let n = m.couch.clamp(1, 4).min((4 - next).saturating_sub(left)).max(1);
                m.spectator = false;
                m.demoted = false;
                m.slots = (next..next + n).collect();
                next += n;
            }
        }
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
        self.picks.retain(|p| toks.contains(&p.token) && (p.own.is_empty() || toks.contains(&p.own)));
    }

    pub fn num_slots(&self) -> usize {
        self.used_slots().max(1)
    }

    pub fn encode(&self) -> Value {
        let picks: Vec<Value> = self
            .picks
            .iter()
            .map(|p| {
                let mut v = json!({"tok": p.token, "core": p.core, "crc": p.crc, "title": p.title, "sys": p.sys});
                if !p.own.is_empty() {
                    v["own"] = json!(p.own);
                }
                v
            })
            .collect();
        let members: Vec<Value> = self
            .members
            .iter()
            .map(|m| {
                let mut v = json!({"tok": m.token, "peer": m.peer, "ready": m.ready, "spec": m.spectator, "plat": m.platform, "slots": m.slots});
                if let Some(c) = &m.caps {
                    v["cap"] = json!(c);
                }
                v
            })
            .collect();
        let mut out = json!({"k": "pl", "t": "roster",
            "game": {"core": self.core, "title": self.title, "crc": self.crc, "max": self.max_players},
            "started": self.started, "delay": self.delay, "pred": self.max_prediction, "pre": self.pre, "picks": picks, "members": members});
        if !self.own.is_empty() {
            out["game"]["own"] = json!(self.own);
        }
        if !self.shelf.is_empty() {
            out["shelf"] = json!(self.shelf);
        }
        out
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
            own: token_of(&g["own"]),
            shelf: j["shelf"].as_str().unwrap_or("").chars().take(8).collect(),
        };
        if let Some(ps) = j["picks"].as_array() {
            for p in ps.iter().take(MAX_PICKS) {
                let (Some(tok), Some(e)) = (p["tok"].as_str().filter(|t| !t.is_empty() && t.len() <= 64), LibEntry::from_json(p)) else { continue };
                r.picks.push(Pick { token: tok.into(), core: e.core, crc: e.crc, title: e.title, sys: e.sys, own: token_of(&p["own"]) });
            }
        }
        for m in ms.iter().take(16) {
            let Some(tok) = m["tok"].as_str().filter(|t| t.len() <= 64) else { continue };
            let mut mem = Member::new(tok, m["peer"].as_i64().unwrap_or(-1), &m["plat"].as_str().unwrap_or("").chars().take(24).collect::<String>());
            mem.ready = m["ready"].as_bool().unwrap_or(false);
            mem.spectator = m["spec"].as_bool().unwrap_or(false);
            mem.slots = m["slots"].as_array().map(|a| a.iter().filter_map(|x| x.as_u64()).filter(|s| *s < 4).map(|s| s as u8).collect()).unwrap_or_default();
            mem.couch = (mem.slots.len() as u8).max(1);
            mem.caps = decode_caps(&m["cap"]);
            r.members.push(mem);
        }
        Some(r)
    }
}

fn token_of(v: &Value) -> String {
    v.as_str().filter(|t| t.len() <= 64).unwrap_or("").to_string()
}

/// A hello's or roster member's `cap` list; None when the field is missing (an older build).
pub fn decode_caps(v: &Value) -> Option<Vec<String>> {
    v.as_array().map(|a| a.iter().take(8).filter_map(|c| c.as_str()).map(|c| c.chars().take(16).collect()).collect())
}

/// What a desktop can do in a streamed game: take a seat (in the browser), and run its own games for the room unless `stream` is off.
pub fn my_caps(stream: bool) -> Vec<String> {
    let mut c = vec![CAP_SEAT.to_string()];
    if stream {
        c.push(CAP_STREAM.into());
    }
    c
}

/// A list of games as relay messages, each under the relay's size limit. One page looks exactly like the message older builds know; more
/// pages carry `o` (index of the first game) and `n` (how many games in all).
pub fn pages(t: &str, token: Option<&str>, games: &[LibEntry], max: usize) -> Vec<Value> {
    let all: Vec<Value> = games.iter().take(max).map(LibEntry::to_json).collect();
    let mut cuts: Vec<Vec<Value>> = vec![vec![]];
    let mut size = 0;
    for g in all.iter() {
        let n = g.to_string().len() + 1;
        if size + n > PAGE_BYTES {
            cuts.push(vec![]);
            size = 0;
        }
        size += n;
        cuts.last_mut().unwrap().push(g.clone());
    }
    let many = cuts.len() > 1;
    let mut at = 0;
    cuts.into_iter()
        .map(|c| {
            let len = c.len();
            let mut m = json!({"k": "pl", "t": t, "games": c});
            if let Some(tok) = token {
                m["tok"] = json!(tok);
            }
            if many {
                m["o"] = json!(at);
                m["n"] = json!(all.len());
            }
            at += len;
            m
        })
        .collect()
}

/// Puts the pages of one sender's list back together. The relay keeps a sender's order, so a page out of place means a new list began.
#[derive(Clone, Debug, Default)]
pub struct Pages {
    got: Vec<LibEntry>,
}

impl Pages {
    /// The whole list once the last page is in, else None.
    pub fn add(&mut self, j: &Value, max: usize) -> Option<Vec<LibEntry>> {
        let games = decode_list(j, max);
        let Some(n) = j["n"].as_u64() else {
            self.got.clear();
            return Some(games);
        };
        let o = j["o"].as_u64().unwrap_or(0) as usize;
        if o == 0 {
            self.got.clear();
        }
        // `o` counts games as sent; an entry this side refused still counts, so the test is "not behind".
        if o < self.got.len() || (o > 0 && self.got.is_empty()) {
            self.got.clear();
            return None;
        }
        let sent = j["games"].as_array().map(|a| a.len()).unwrap_or(0);
        self.got.extend(games);
        self.got.truncate(max);
        (o + sent >= n as usize).then(|| std::mem::take(&mut self.got))
    }
}

/// `{"k":"pl","t":"lib"}`: this player's netplay-capable games, to the host only. Title at most 60 chars, at most 300 entries.
#[cfg(test)]
pub fn lib(token: &str, games: &[LibEntry]) -> Value {
    json!({"k": "pl", "t": "lib", "tok": token, "games": games.iter().take(MAX_LIB).map(LibEntry::to_json).collect::<Vec<_>>()})
}
fn decode_list(j: &Value, max: usize) -> Vec<LibEntry> {
    j["games"].as_array().map(|a| a.iter().take(max).filter_map(LibEntry::from_json).collect()).unwrap_or_default()
}
/// Reads a `lib` or `common` message's `games` from an untrusted peer.
#[cfg(test)]
pub fn decode_games(j: &Value) -> Vec<LibEntry> {
    decode_list(j, MAX_LIB)
}
/// `{"k":"pl","t":"common"}`: host to everyone.
#[cfg(test)]
pub fn common_msg(games: &[LibEntry]) -> Value {
    json!({"k": "pl", "t": "common", "games": games.iter().take(MAX_LIB).map(LibEntry::to_json).collect::<Vec<_>>()})
}
/// The owner of a streamed game to one member: their own way in (`c` room code of the stream, `s` a secret only they have).
pub fn seat(code: &str, secret: &str) -> Value {
    json!({"k": "pl", "t": "seat", "c": code, "s": secret})
}
/// The owner of a streamed game to the host: it is over, pick again.
pub fn over(token: &str) -> Value {
    json!({"k": "pl", "t": "over", "tok": token})
}

/// Whether the table may pick from anyone's library: only when two or more are seated and nothing is in common besides the free games that
/// come with Parlor (`shared` = the common games that do not). Everyone seated must be able to play a streamed game and someone must be
/// able to stream one; otherwise the answer says why not.
pub fn shelf_state(members: &[Member], shared: usize) -> &'static str {
    let seated: Vec<&Member> = members.iter().filter(|m| !m.spectator).collect();
    if seated.len() < 2 || shared > 0 {
        ""
    } else if seated.iter().any(|m| m.caps.is_none()) {
        SHELF_OLD
    } else if seated.iter().any(|m| !m.can(CAP_SEAT)) {
        SHELF_TV
    } else if !seated.iter().any(|m| m.can(CAP_STREAM)) {
        SHELF_OFF
    } else {
        SHELF_OPEN
    }
}
pub fn suggest(token: &str, core: &str, crc: &str) -> Value {
    json!({"k": "pl", "t": "suggest", "tok": token, "core": core, "crc": crc})
}
/// `suggest` for a game in `own`'s library.
pub fn suggest_from(token: &str, own: &str, g: &LibEntry) -> Value {
    json!({"k": "pl", "t": "suggest", "tok": token, "core": g.core, "crc": g.crc, "title": g.title, "own": own})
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

pub fn hello(token: &str, couch: usize, spectate: bool, core: &str, crc: &str, caps: &[String]) -> Value {
    json!({"k": "pl", "t": "hello", "tok": token, "couch": couch, "spec": spectate, "core": core, "crc": crc, "plat": platform(), "cap": caps})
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
        let h = hello("tok", 2, false, "bumperbash", "ABCD1234", &my_caps(true));
        for k in ["k", "t", "tok", "couch", "spec", "core", "crc", "plat", "cap"] {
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

    #[test]
    fn a_long_list_goes_out_in_pages_under_the_relays_limit_and_comes_back_whole() {
        let games: Vec<LibEntry> = (0..900).map(|i| e("mednafen_supergrafx", &format!("{i:08x}"), &format!("{i:04} {}", "\u{30b2}".repeat(50)))).collect();
        let pages = pages("shelf", Some("tok"), &games, MAX_SHELF);
        assert!(pages.len() > 5);
        // The relay counts the whole frame, envelope included.
        assert!(pages.iter().all(|p| json!({"t": "msg", "to": 3, "data": p}).to_string().len() < 16 * 1024));
        let mut rx = Pages::default();
        let mut whole = None;
        for (i, p) in pages.iter().enumerate() {
            whole = rx.add(p, MAX_SHELF);
            assert_eq!(whole.is_some(), i == pages.len() - 1);
        }
        assert_eq!(whole.unwrap(), games);
        // A list that is replaced half way starts over; a tail without its head is not a list.
        assert!(rx.add(&pages[0], MAX_SHELF).is_none());
        assert!(rx.add(&pages[1], MAX_SHELF).is_none());
        let short = super::pages("shelf", Some("tok"), &games[..2], MAX_SHELF);
        assert!(short.len() == 1 && short[0].get("n").is_none(), "one page is the message older builds know");
        assert_eq!(rx.add(&short[0], MAX_SHELF).unwrap().len(), 2);
        assert!(rx.add(pages.last().unwrap(), MAX_SHELF).is_none());
        assert_eq!(super::pages("lib", None, &[], MAX_LIB).len(), 1, "an empty list is still told");
        // A stranger's page cannot grow past the cap.
        let mut big = Pages::default();
        let g: Vec<Value> = games.iter().map(LibEntry::to_json).collect();
        for k in 0..4 {
            big.add(&json!({"games": g, "o": k * 900, "n": 9999}), MAX_SHELF);
        }
        assert!(big.got.len() <= MAX_SHELF);
    }

    #[test]
    fn a_streamed_game_seats_its_owner_first_one_controller_per_other_device_and_gives_the_couches_back() {
        let mut r = lobby_of(&[2, 1, 1]);
        for t in ["p0", "p1", "p2"] {
            r.set_caps(t, Some(my_caps(t != "p1")));
        }
        let four = e("mupen64plus_next", "1", "Four player");
        assert!(!r.choose_stream(&four, "p1", 4), "p1's device cannot stream");
        assert!(!r.choose_stream(&four, "ghost", 4));
        assert!(r.choose_stream(&four, "p2", 4));
        assert_eq!([r.me("p2").unwrap().slots.clone(), r.me("p0").unwrap().slots.clone(), r.me("p1").unwrap().slots.clone()], [vec![0], vec![1], vec![2]]);
        r.set_couch("p2", 2);
        r.set_couch("p0", 2);
        assert_eq!(r.me("p0").unwrap().slots.len(), 1, "a streamed seat is one controller");
        r.compact();
        assert_eq!([r.me("p2").unwrap().slots.clone(), r.me("p0").unwrap().slots.clone(), r.me("p1").unwrap().slots.clone()], [vec![0, 1], vec![2], vec![3]], "the owner's own controllers come first");
        let back = Roster::decode(&r.encode()).unwrap();
        assert_eq!(back, r, "owner and abilities survive the wire");
        r.started = true;
        r.disconnected(1);
        assert!(r.end_stream());
        assert!(r.pre && !r.started && r.own.is_empty() && r.me("p1").is_none(), "someone who dropped out is not held a seat");
        assert_eq!(r.me("p0").unwrap().slots.len(), 2, "p0's couch of two is back");
        assert!(!r.end_stream(), "nothing to end");

        // A one-player game leaves the rest watching; afterwards they are players again, or the table would have nothing to pick from.
        r.shelf = SHELF_OPEN.into();
        let own = r.members[0].token.clone();
        assert!(r.choose_stream(&e("mgba", "9", "Solo"), &own, 1));
        assert_eq!(r.players().len(), 1);
        r.started = true;
        r.hello("late", 7, 1, false, "");
        r.hello("fan", 8, 1, true, "");
        for t in ["late", "fan"] {
            r.set_caps(t, Some(my_caps(false)));
        }
        assert!(r.me("late").unwrap().spectator, "mid-game newcomers watch");
        assert!(r.end_stream());
        assert!(!r.me("late").unwrap().spectator && r.me("fan").unwrap().spectator, "and play the next one, unless they came to watch");
        r.members.retain(|m| m.token != "late" && m.token != "fan");
        assert_eq!(r.players().len(), r.members.len());
        assert!(r.members.iter().all(|m| !m.slots.is_empty()));
        assert_eq!(shelf_state(&r.members, 0), SHELF_OPEN);
        // One player at a time: everyone but the owner watches.
        assert!(r.choose_stream(&e("mgba", "2", "Solo"), "p2", 1));
        assert_eq!(r.members.iter().map(|m| (m.token.as_str(), m.spectator)).collect::<Vec<_>>(), vec![("p0", true), ("p2", false)]);
        // A roster from before this feature has none of it.
        let old = Roster::decode(&json!({"game": {"core": "x"}, "members": [{"tok": "a"}]})).unwrap();
        assert!(old.own.is_empty() && old.shelf.is_empty() && old.members[0].caps.is_none());
    }
}
