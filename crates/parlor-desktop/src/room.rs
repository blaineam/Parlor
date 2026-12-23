// SPDX-License-Identifier: AGPL-3.0-or-later
//! One "play with friends" room: the relay lobby, the host-owned roster, ready and start, and the hand-off to the netcode. Port of
//! `Apple/Parlor/Sources/Netplay/NetplayModel.swift`, without any window code so the same logic runs under the headless two-peer
//! test and the live relay check. No accounts: identity is a random per-session token plus a display name. The relay stores and logs
//! nothing; the room is gone when the last peer leaves.
use crate::netcode::{NetShared, NetStatus};
use crate::relay::{self, Event, Peer, Relay};
use crate::roster::{self, LibEntry, Roster};
use parlor_netplay::session::{Config, Outgoing};
use parlor_netplay::Allowlist;
use serde_json::Value;
use std::collections::HashMap;
use std::sync::mpsc::{channel, Receiver, Sender};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

/// The game a room is about: what the host picked, or what a guest found in their own library.
#[derive(Clone, Debug, PartialEq)]
pub struct GameInfo {
    /// The library's id for it (empty for a bare core and file).
    pub id: String,
    pub core_id: String,
    pub system_id: String,
    pub title: String,
    pub crc: String,
    /// One of the free games that come with Parlor: everyone has those, so they do not count as something in common.
    pub starter: bool,
}

#[derive(Clone, Debug, PartialEq)]
pub enum Phase {
    /// Asking the relay for a room, or joining one.
    Connecting,
    Lobby,
    Playing,
    Ended(String),
}

/// What the window must do after a poll.
pub enum Action {
    /// Start the game with this netcode link.
    Start(GameInfo, Arc<NetShared>),
    /// Run this game here and stream it to the rest of the room; the number is how many controllers this computer has at the table.
    Host(GameInfo, usize),
    /// The streamed game this device was in is over (the room is picking again): stop it.
    StopStream,
}

pub struct Room {
    pub phase: Phase,
    pub roster: Roster,
    pub is_host: bool,
    pub code: String,
    pub game: Option<GameInfo>,
    /// Shown under the roster: why a guest cannot play (no copy of the game, a core that is not proven identical).
    pub error: Option<String>,
    /// A short line for the match HUD ("Reconnecting...").
    pub notice: Option<String>,
    pub name: String,
    pub couch: usize,
    pub spectate: bool,
    pub ready: bool,
    pub peers: Vec<Peer>,
    pub me: Option<u32>,
    pub token: String,
    /// True for a room opened with no game (the pre-game lobby): the host can pick, and go back to picking.
    pub pregame: bool,
    /// The games every seated player has (host: computed here; guest: the host's `common` message).
    pub common: Vec<LibEntry>,
    /// Every seated player's streamable games by token, while the room's shelves are open. Ours is there too.
    pub shelves: HashMap<String, Vec<LibEntry>>,
    /// The seat page of the streamed game this player is in (a friend's device runs it).
    pub seat_url: Option<String>,
    /// All of this player's games that a stream can carry (any core: nothing has to be deterministic).
    my_shelf: Vec<GameInfo>,
    /// Whether this player lets a room use their games at all.
    pub can_stream: bool,
    /// Who already has our shelf, by relay peer id.
    shelf_sent: std::collections::HashSet<u32>,
    /// Lists going out in pages, spaced so the relay's message limit never drops one.
    paged: std::collections::VecDeque<(Option<u32>, Value)>,
    last_page: Instant,
    /// Pages coming in, by (kind, sender).
    pages_in: HashMap<(&'static str, u32), roster::Pages>,
    /// Owner of a streamed game: each member's own secret, and which (member, relay peer) already has it.
    secrets: HashMap<String, String>,
    seat_sent: std::collections::HashSet<(String, i64)>,
    stream_code: String,
    /// Host: since when the streamed game's owner has been away.
    owner_away: Option<Instant>,
    stop_stream: bool,
    /// We told the host our streamed game is over and its answer is still on the way: an older roster must not start it again.
    stream_done: bool,
    /// This player's own netplay-capable games (full records, so the host can start the one chosen).
    my_games: Vec<GameInfo>,
    /// Host only: each guest's `lib`, by token.
    libs: HashMap<String, Vec<LibEntry>>,
    lib_dirty: bool,
    common_dirty: bool,
    /// Host only: when a joiner's `lib` first went missing from the common set (the set is held back for up to [`LIB_WAIT`]).
    common_wait: Option<Instant>,
    /// The relay peer id of the host, from the relay's welcome. A guest takes `roster` and `common` only from it.
    host_peer: Option<u32>,
    /// When the local player last flipped their own ready switch (a roster older than the host's reading of it must not undo it).
    ready_toggled: Option<Instant>,
    #[cfg(test)]
    sent: std::cell::RefCell<Vec<(Option<u32>, Value)>>,
    base: String,
    relay: Option<Relay>,
    pending_code: Option<Receiver<Result<String, String>>>,
    last_hello: Instant,
    last_couch: usize,
    joined_after_start: bool,
    link: Option<Link>,
}

struct Link {
    shared: Arc<NetShared>,
    to_engine: Sender<(u32, String)>,
    from_engine: Receiver<Outgoing>,
}

fn token() -> String {
    // Unguessable for one session, never stored: the standard library's per-process random seeds.
    use std::hash::{BuildHasher, Hasher};
    (0..3).map(|_| format!("{:016x}", std::collections::hash_map::RandomState::new().build_hasher().finish())).collect()
}

/// Remote play is limited on desktop to cores the allow-list marks `verified` (proven identical on every kind of device, browser
/// included): the Windows and Linux builds of the other cores have no golden-vector evidence yet (docs/NETPLAY.md). Err is the
/// plain-language reason.
/// How long the host holds the common list back for a newcomer's library before computing with what it has.
const LIB_WAIT: Duration = Duration::from_secs(3);
/// How long a streamed game waits for its owner to come back (a phone switching apps, a short network drop) before the room picks again.
const OWNER_GRACE: Duration = Duration::from_secs(45);
/// The relay takes 40 messages a second from one peer and drops the rest: pages go out slower than that.
const PAGE_GAP: Duration = Duration::from_millis(40);
/// A roster that arrives this soon after the player's own ready toggle may predate the host reading it.
const READY_GRACE: Duration = Duration::from_millis(1000);

/// The library entry for a room's game: same core and, when either side has no crc, a match on core alone (the host's own entry may
/// be a bare core id). An exact crc wins, then a title match, then the first entry of the core. What the host offered in `common`
/// can therefore always be resolved here.
pub fn find_game(games: &[GameInfo], core: &str, crc: &str, title: &str) -> Option<GameInfo> {
    let same: Vec<&GameInfo> = games.iter().filter(|g| g.core_id == core && (crc.is_empty() || g.crc.is_empty() || g.crc.eq_ignore_ascii_case(crc))).collect();
    same.iter().find(|g| !crc.is_empty() && g.crc.eq_ignore_ascii_case(crc)).or_else(|| same.iter().find(|g| g.title == title || (title.chars().count() == roster::MAX_LIB_TITLE && g.title.starts_with(title)))).or_else(|| same.first()).map(|g| (*g).clone())
}

/// Whether a game's picture and sound can be streamed from here: any libretro core (Flash runs in its own player and has no shared frames).
fn streamable(core_id: &str) -> bool {
    parlor_import::systems::core(core_id).map(|c| !c.is_external()).unwrap_or(true) && (cfg!(test) || crate::app::core_file(core_id).is_some())
}

pub fn available(core_id: &str, system_id: &str) -> Result<(), String> {
    Allowlist::embedded().check_content(core_id, system_id, true).map(|_| ()).map_err(|e| e.to_string())
}

impl Room {
    fn blank(name: &str, is_host: bool) -> Room {
        Room {
            phase: Phase::Connecting,
            roster: Roster::default(),
            is_host,
            code: String::new(),
            game: None,
            error: None,
            notice: None,
            name: name.chars().take(20).collect(),
            couch: 1,
            spectate: false,
            ready: false,
            peers: vec![],
            me: None,
            token: token(),
            pregame: false,
            common: vec![],
            shelves: HashMap::new(),
            seat_url: None,
            my_shelf: vec![],
            can_stream: true,
            shelf_sent: Default::default(),
            paged: Default::default(),
            last_page: Instant::now() - Duration::from_secs(1),
            pages_in: HashMap::new(),
            secrets: HashMap::new(),
            seat_sent: Default::default(),
            stream_code: String::new(),
            owner_away: None,
            stop_stream: false,
            stream_done: false,
            my_games: vec![],
            libs: HashMap::new(),
            lib_dirty: true,
            common_dirty: false,
            common_wait: None,
            host_peer: None,
            ready_toggled: None,
            #[cfg(test)]
            sent: Default::default(),
            base: relay::base(),
            relay: None,
            pending_code: None,
            last_hello: Instant::now() - Duration::from_secs(10),
            last_couch: 1,
            joined_after_start: false,
            link: None,
        }
    }

    /// Hosts a room for `game`. The room code comes from the relay in the background.
    pub fn host(game: GameInfo, name: &str) -> Room {
        let mut r = Room::blank(name, true);
        if let Err(why) = available(&game.core_id, &game.system_id) {
            r.phase = Phase::Ended(why);
            return r;
        }
        r.roster = Roster { core: game.core_id.clone(), title: game.title.clone(), crc: game.crc.clone(), max_players: Allowlist::embedded().get(&game.core_id).map(|e| e.max_players as u8).unwrap_or(4).clamp(1, 4), ..Roster::default() };
        r.game = Some(game);
        r.request_code();
        r
    }

    /// Opens a room with no game chosen yet: everyone picks together (docs/NETPLAY.md, "Pre-game lobby").
    pub fn lobby(name: &str) -> Room {
        let mut r = Room::blank(name, true);
        r.pregame = true;
        r.roster = Roster { pre: true, ..Roster::default() };
        r.request_code();
        r
    }

    fn request_code(&mut self) {
        let (tx, rx) = channel();
        let base = self.base.clone();
        std::thread::spawn(move || {
            let _ = tx.send(relay::new_code(&base));
        });
        self.pending_code = Some(rx);
    }

    /// The library as this room sees it, called when the player's library changes (the window caches it). Only games a desktop can play in a room
    /// (`available`) are kept, and only core id, crc, title and system id ever leave this device (to the host, when it is not us).
    pub fn set_library(&mut self, games: &[GameInfo]) {
        let mine: Vec<GameInfo> = games.iter().filter(|g| !g.core_id.is_empty() && available(&g.core_id, &g.system_id).is_ok()).take(roster::MAX_LIB).cloned().collect();
        let shelf: Vec<GameInfo> = games.iter().filter(|g| self.can_stream && !g.core_id.is_empty() && streamable(&g.core_id)).take(roster::MAX_SHELF).cloned().collect();
        if shelf != self.my_shelf {
            self.my_shelf = shelf;
            self.shelf_sent.clear();
        }
        if mine == self.my_games {
            return;
        }
        self.my_games = mine;
        self.lib_dirty = true;
        self.common_dirty = true;
    }

    fn entries(games: &[GameInfo]) -> Vec<LibEntry> {
        games.iter().map(|g| LibEntry { core: g.core_id.clone(), crc: g.crc.clone(), title: g.title.chars().take(roster::MAX_LIB_TITLE).collect(), sys: g.system_id.clone() }).collect()
    }

    /// Queues a list for the relay, replacing an older version of the same list that is still waiting to go to the same place.
    fn send_pages(&mut self, t: &str, token: Option<&str>, games: &[LibEntry], max: usize, to: Option<u32>) {
        self.paged.retain(|(k, v)| !(*k == to && v["t"] == t));
        for p in roster::pages(t, token, games, max) {
            self.paged.push_back((to, p));
        }
        self.pump_pages();
    }

    fn pump_pages(&mut self) {
        while !self.paged.is_empty() && self.last_page.elapsed() >= PAGE_GAP {
            let (to, v) = self.paged.pop_front().unwrap();
            self.send_control(v, to);
            if !self.paged.is_empty() {
                self.last_page = Instant::now();
            }
        }
    }

    fn my_entries(&self) -> Vec<LibEntry> {
        Room::entries(&self.my_games)
    }

    fn caps(&self) -> Vec<String> {
        roster::my_caps(self.can_stream)
    }

    /// Whether the chosen game runs on one player's device and streams to the rest.
    pub fn streaming(&self) -> bool {
        !self.roster.own.is_empty()
    }
    /// This device runs the streamed game.
    pub fn is_owner(&self) -> bool {
        self.streaming() && self.roster.own == self.token
    }
    pub fn owner_name(&self) -> String {
        self.roster.me(&self.roster.own).map(|m| self.name_of(m)).unwrap_or_default()
    }

    /// Every game the table may pick from someone's library: (owner's token, game), sorted by title. Empty unless the shelves are open.
    /// The free games everyone has are left out: they are listed under the games in common already.
    pub fn shelf(&self) -> Vec<(String, LibEntry)> {
        if !self.roster.pre || self.roster.shelf != roster::SHELF_OPEN {
            return vec![];
        }
        let mut out: Vec<(String, LibEntry)> = vec![];
        for m in self.roster.players().into_iter().filter(|m| m.can(roster::CAP_STREAM)) {
            for g in self.shelves.get(&m.token).into_iter().flatten().filter(|g| !self.common.iter().any(|c| c.same_entry(g))) {
                out.push((m.token.clone(), g.clone()));
            }
        }
        out.sort_by_cached_key(|(_, g)| g.title.to_lowercase());
        out
    }

    /// While the shelves are open each seated player tells everyone what is on theirs: once, and again to whoever comes in later.
    fn share_shelf(&mut self) {
        let open = self.roster.pre && self.roster.shelf == roster::SHELF_OPEN;
        if !open {
            if !self.shelves.is_empty() || !self.shelf_sent.is_empty() {
                self.shelves.clear();
                self.shelf_sent.clear();
                self.paged.retain(|(_, v)| v["t"] != "shelf");
            }
            return;
        }
        let toks: Vec<String> = self.roster.members.iter().map(|m| m.token.clone()).collect();
        self.shelves.retain(|t, _| toks.contains(t));
        let Some(me) = self.my_member().cloned() else { return };
        if me.spectator || !me.can(roster::CAP_STREAM) {
            return;
        }
        let mine = Room::entries(&self.my_shelf);
        self.shelves.insert(self.token.clone(), mine.clone());
        let others: Vec<u32> = self.roster.members.iter().filter(|m| m.token != self.token && m.peer >= 0).map(|m| m.peer as u32).collect();
        let missing: Vec<u32> = others.iter().copied().filter(|p| !self.shelf_sent.contains(p)).collect();
        if missing.is_empty() {
            return;
        }
        let tok = self.token.clone();
        if missing.len() == others.len() && missing.len() > 1 {
            self.send_pages("shelf", Some(&tok), &mine, roster::MAX_SHELF, None);
        } else {
            for p in &missing {
                self.send_pages("shelf", Some(&tok), &mine, roster::MAX_SHELF, Some(*p));
            }
        }
        self.shelf_sent.extend(missing);
    }

    /// Host: recompute the common set from the libraries and send it to everyone.
    fn publish_common(&mut self) {
        self.common_dirty = false;
        self.common_wait = None;
        let mut kinds = self.roster.platforms();
        kinds.sort();
        kinds.dedup();
        let refs: Vec<&str> = kinds.iter().map(|s| s.as_str()).collect();
        let empty: Vec<LibEntry> = vec![];
        let others: Vec<&[LibEntry]> = self.roster.members.iter().filter(|m| !m.spectator && m.token != self.token).map(|m| self.libs.get(&m.token).unwrap_or(&empty).as_slice()).collect();
        let al = Allowlist::embedded();
        let allowed = |e: &LibEntry| available(&e.core, &e.sys).is_ok() && al.check_peers(&e.core, &e.sys, &refs).is_ok();
        let common = roster::common_games(&self.my_entries(), &others, &allowed);
        self.common = common;
        // Nothing in common but the free games everyone has: open every player's library to the table.
        let shared = self.common.iter().filter(|e| !self.my_games.iter().any(|g| g.starter && g.core_id == e.core && g.crc.eq_ignore_ascii_case(&e.crc))).count();
        let shelf = roster::shelf_state(&self.roster.members, shared);
        let changed = self.roster.shelf != shelf;
        self.roster.shelf = shelf.into();
        let out = self.common.clone();
        self.send_pages("common", None, &out, roster::MAX_LIB, None);
        // A suggestion that fell out of the common set (someone joined without it) is withdrawn.
        let open = shelf == roster::SHELF_OPEN;
        let keep: Vec<roster::Pick> = self.roster.picks.iter().filter(|p| if p.own.is_empty() { self.common.iter().any(|e| e.same_game(&LibEntry { core: p.core.clone(), crc: p.crc.clone(), title: String::new(), sys: String::new() })) } else { open }).cloned().collect();
        if changed || keep.len() != self.roster.picks.len() {
            self.roster.picks = keep;
            self.publish();
        }
    }

    /// Host: whether a seated player's `lib` is still on its way (D2: no empty-list flash on every join). After [`LIB_WAIT`] the host
    /// computes with what it has, and recomputes when a late library arrives.
    fn libs_pending(&mut self) -> bool {
        let missing = self.roster.members.iter().any(|m| !m.spectator && m.token != self.token && !self.libs.contains_key(&m.token));
        if !missing {
            self.common_wait = None;
            return false;
        }
        self.common_wait.get_or_insert_with(Instant::now).elapsed() < LIB_WAIT
    }

    /// Host: forget the stored library of anyone no longer at the table.
    fn prune_libs(&mut self) {
        let toks: Vec<&str> = self.roster.members.iter().map(|m| m.token.as_str()).collect();
        self.libs.retain(|t, _| toks.contains(&t.as_str()));
    }

    /// Host: pick `core`/`crc` from the common set. False when it is not there or this player cannot start it.
    pub fn choose(&mut self, core: &str, crc: &str) -> bool {
        if !self.is_host || !self.roster.pre || self.phase != Phase::Lobby {
            return false;
        }
        let want = LibEntry { core: core.into(), crc: crc.into(), title: String::new(), sys: String::new() };
        let Some(entry) = self.common.iter().find(|e| e.same_game(&want)).cloned() else { return false };
        let Some(game) = find_game(&self.my_games, &entry.core, &entry.crc, &entry.title) else { return false };
        let max = Allowlist::embedded().get(&entry.core).map(|e| e.max_players as u8).unwrap_or(4);
        self.roster.choose(&entry, max);
        self.ready = false;
        self.game = Some(game);
        self.error = None;
        self.publish();
        true
    }

    /// Host: the table plays this game from `own`'s library, on their device, streamed to everyone else.
    pub fn choose_from(&mut self, own: &str, want: &LibEntry) -> bool {
        if !self.is_host || !self.roster.pre || self.phase != Phase::Lobby || self.roster.shelf != roster::SHELF_OPEN {
            return false;
        }
        let Some(entry) = self.shelves.get(own).and_then(|s| s.iter().find(|e| e.same_entry(want))).cloned() else { return false };
        let max = crate::seat_policy::ports_for_system(&entry.sys).clamp(1, 4) as u8;
        if !self.roster.choose_stream(&entry, own, max) {
            return false;
        }
        self.ready = false;
        self.error = None;
        self.game = self.is_owner().then(|| find_game(&self.my_shelf, &entry.core, &entry.crc, &entry.title)).flatten();
        self.publish();
        true
    }

    /// Host: the streamed game is over; everyone is back at "Pick a game".
    fn end_stream(&mut self) {
        if !self.is_host || !self.roster.end_stream() {
            return;
        }
        self.owner_away = None;
        self.ready = false;
        self.game = None;
        self.leave_stream();
        self.publish();
        self.common_dirty = true;
    }

    /// This device is out of the streamed game (it ended, or was never started).
    fn leave_stream(&mut self) {
        self.stop_stream = self.phase == Phase::Playing;
        self.seat_url = None;
        self.secrets.clear();
        self.seat_sent.clear();
        self.stream_code.clear();
        self.phase = Phase::Lobby;
        self.shelf_sent.clear();
        self.lib_dirty = true;
    }

    /// The game this device was running for the room has stopped (its player quit it, or it could not start).
    pub fn stream_over(&mut self) {
        if !self.is_owner() || self.phase != Phase::Playing {
            return;
        }
        if self.is_host {
            self.end_stream();
        } else {
            let t = self.token.clone();
            self.send_control(roster::over(&t), self.host_peer);
            self.leave_stream();
            self.stream_done = true;
        }
        self.stop_stream = false;
    }

    /// Owner: the ways in for everyone else at the table (the stream's guest list).
    pub fn passes(&mut self) -> Vec<crate::seat::Pass> {
        let others: Vec<(String, Option<usize>)> = self.roster.members.iter().filter(|m| m.token != self.token).map(|m| (m.token.clone(), m.slots.first().map(|s| *s as usize))).collect();
        others
            .into_iter()
            .map(|(member, seat)| {
                let secret = self.secrets.entry(member.clone()).or_insert_with(crate::seat_policy::make_secret).clone();
                crate::seat::Pass { member, secret, seat }
            })
            .collect()
    }

    /// Owner: the stream's room code is known, so tell each member how to get in. Safe to call every frame.
    pub fn stream_ready(&mut self, code: &str) {
        if !self.is_owner() || code.is_empty() {
            return;
        }
        self.stream_code = code.into();
        for p in self.passes() {
            let peer = self.roster.me(&p.member).map(|m| m.peer).unwrap_or(-1);
            if peer >= 0 && self.seat_sent.insert((p.member.clone(), peer)) {
                self.send_control(roster::seat(code, &p.secret), Some(peer as u32));
            }
        }
    }

    /// Host: un-choose the game and let the table pick again (before the match starts).
    pub fn back_to_picking(&mut self) {
        if !self.is_host || !self.pregame || self.phase != Phase::Lobby || !self.roster.back_to_picking() {
            return;
        }
        self.ready = false;
        self.game = None;
        self.publish();
        self.publish_common();
    }

    /// Anyone: "let's play this".
    pub fn suggest(&mut self, core: &str, crc: &str) {
        if self.is_host {
            let tok = self.token.clone();
            let common = self.common.clone();
            if self.roster.suggest(&tok, core, crc, &common) {
                self.publish();
            }
        } else {
            self.send_control(roster::suggest(&self.token, core, crc), None);
        }
    }

    /// Anyone: "let's play this one of `own`'s".
    pub fn suggest_from(&mut self, own: &str, want: &LibEntry) {
        if self.is_host {
            let tok = self.token.clone();
            let shelf = self.shelves.get(own).cloned().unwrap_or_default();
            if self.roster.suggest_from(&tok, own, want, &shelf) {
                self.publish();
            }
        } else {
            self.send_control(roster::suggest_from(&self.token, own, want), None);
        }
    }

    pub fn unsuggest(&mut self) {
        if self.is_host {
            let tok = self.token.clone();
            self.roster.unsuggest(&tok);
            self.publish();
        } else {
            self.send_control(roster::unsuggest(&self.token), None);
        }
    }

    /// Joins the room in `invite` (a code, an invite link or a `neonparlor://room` link).
    pub fn join(invite: &str, name: &str) -> Room {
        let mut r = Room::blank(name, false);
        match relay::code_from_invite(invite) {
            Some(code) => r.connect(&code),
            None => r.phase = Phase::Ended("That is not a room code or invite link.".into()),
        }
        r
    }

    fn connect(&mut self, code: &str) {
        self.code = code.to_string();
        self.relay = Some(Relay::connect(&self.base, code, &self.name));
    }

    pub fn invite_url(&self) -> String {
        relay::invite_url(&self.base, &self.code)
    }

    /// The `neonparlor://` form of the invite, which opens this app straight into the room.
    pub fn app_link(&self) -> String {
        format!("{}://room?c={}", crate::link::SCHEME, self.code)
    }

    pub fn my_member(&self) -> Option<&roster::Member> {
        self.roster.me(&self.token)
    }

    pub fn name_of(&self, m: &roster::Member) -> String {
        self.peers.iter().find(|p| p.id as i64 == m.peer).map(|p| p.name.clone()).unwrap_or_else(|| if m.peer < 0 { String::new() } else { "Player".into() })
    }

    pub fn rename(&mut self, n: &str) {
        let n: String = n.trim().chars().take(20).collect();
        if n.is_empty() {
            return;
        }
        self.name = n.clone();
        if let Some(r) = &self.relay {
            r.rename(&n);
        }
    }

    pub fn can_start(&self) -> bool {
        self.is_host && self.phase == Phase::Lobby && !self.roster.pre && (self.game.is_some() || (self.streaming() && !self.is_owner())) && self.roster.all_ready() && self.roster.players().iter().any(|m| !m.slots.is_empty())
    }

    pub fn take_notices(&self) -> Vec<&'static str> {
        self.link.as_ref().map(|l| l.shared.take_notices()).unwrap_or_default()
    }

    pub fn status(&self) -> Option<NetStatus> {
        self.link.as_ref().map(|l| l.shared.status())
    }

    pub fn set_ready(&mut self, on: bool) {
        self.ready = on;
        self.ready_toggled = Some(Instant::now());
        if self.is_host {
            self.roster.set_ready(&self.token, on);
            self.publish();
        } else {
            self.send_control(roster::ready(&self.token, on), None);
        }
    }

    pub fn leave(&mut self) {
        self.relay = None;
        self.link = None;
        self.phase = Phase::Ended(String::new());
    }

    fn send_control(&self, v: Value, to: Option<u32>) {
        #[cfg(test)]
        self.sent.borrow_mut().push((to, v.clone()));
        if let Some(r) = &self.relay {
            r.send(to, &v.to_string());
        }
    }

    fn publish(&self) {
        if self.is_host {
            self.send_control(self.roster.encode(), None);
        }
    }

    fn send_hello(&mut self) {
        if self.me.is_none() {
            return;
        }
        self.last_hello = Instant::now();
        let (core, crc) = (self.roster.core.clone(), self.roster.crc.clone());
        self.send_control(roster::hello(&self.token, self.couch, self.spectate, &core, &crc, &self.caps()), None);
    }

    /// A reason the table cannot be played when `adding` joins, else None (the allow-list's mixed-device rule).
    fn platform_problem(&self, system: &str, adding: &str) -> Option<String> {
        let mut kinds: Vec<String> = self.roster.platforms();
        kinds.push(adding.to_string());
        let refs: Vec<&str> = kinds.iter().map(|s| s.as_str()).collect();
        Allowlist::embedded().check_peers(&self.roster.core, system, &refs).err().map(|e| e.to_string())
    }

    /// Call every frame (or every 50 ms headless). `find` looks the room's game up in this player's library.
    pub fn poll(&mut self, find: &dyn Fn(&str, &str, &str) -> Option<GameInfo>) -> Option<Action> {
        if let Some(rx) = &self.pending_code {
            let got = match rx.try_recv() {
                Ok(res) => Some(res),
                Err(std::sync::mpsc::TryRecvError::Disconnected) => Some(Err("the request failed".to_string())),
                Err(_) => None,
            };
            if let Some(res) = got {
                self.pending_code = None;
                match res {
                    Ok(code) => self.connect(&code),
                    Err(e) => self.phase = Phase::Ended(format!("Couldn't reach the lobby: {e}")),
                }
            }
        }
        let mut events = vec![];
        if let Some(r) = &self.relay {
            while let Ok(e) = r.rx.try_recv() {
                events.push(e);
            }
        }
        for e in events {
            self.on_relay(e, find);
        }
        self.pump_engine();
        self.housekeeping();
        self.pump_pages();
        if std::mem::take(&mut self.stop_stream) {
            return Some(Action::StopStream);
        }
        if self.phase == Phase::Lobby && !self.is_host && self.roster.started && self.link.is_none() && self.error.is_none() && self.my_member().is_some() {
            return self.launch();
        }
        None
    }

    fn on_relay(&mut self, e: Event, find: &dyn Fn(&str, &str, &str) -> Option<GameInfo>) {
        match e {
            Event::Welcome { me, host, peers } => {
                self.me = Some(me);
                self.host_peer = Some(host);
                self.lib_dirty = true; // a reconnect sends the library again
                self.peers = peers;
                self.notice = None;
                if self.phase == Phase::Connecting {
                    self.phase = Phase::Lobby;
                }
                if self.is_host {
                    let (token, plat) = (self.token.clone(), roster::platform());
                    self.roster.hello(&token, me as i64, self.couch, false, &plat);
                    let caps = self.caps();
                    self.roster.set_caps(&token, Some(caps));
                    self.shelf_sent.clear();
                    self.publish();
                    if self.roster.pre {
                        self.common_dirty = true;
                    }
                } else {
                    self.send_hello();
                }
            }
            Event::Join(p) => {
                self.peers.retain(|x| x.id != p.id);
                self.peers.push(p);
                if self.is_host {
                    self.publish(); // a late joiner gets the roster at once, before its hello
                }
            }
            Event::Rename { id, name } => {
                if let Some(p) = self.peers.iter_mut().find(|p| p.id == id) {
                    p.name = name;
                }
            }
            Event::Leave { id, .. } => {
                self.peers.retain(|p| p.id != id);
                if self.is_host {
                    self.roster.disconnected(id);
                    self.roster.prune_picks();
                    self.prune_libs();
                    self.publish();
                    self.common_dirty = self.roster.pre;
                } else if self.roster.members.first().map(|m| m.peer == id as i64).unwrap_or(false) && matches!(self.phase, Phase::Lobby | Phase::Playing) {
                    self.phase = Phase::Ended("The host left the game.".into());
                }
            }
            Event::Msg { from, data } => {
                let Ok(v) = serde_json::from_str::<Value>(&data) else { return };
                match v["k"].as_str() {
                    Some("np") => {
                        if let Some(l) = &self.link {
                            let _ = l.to_engine.send((from, data));
                        }
                    }
                    Some("pl") => self.control(from, &v, find),
                    _ => {}
                }
            }
            Event::Reconnecting(_) => self.notice = Some("Reconnecting\u{2026}".into()),
            Event::Failed(why) => {
                self.phase = Phase::Ended(if why == "full" { "That room is full.".into() } else { why });
            }
        }
    }

    fn control(&mut self, from: u32, j: &Value, find: &dyn Fn(&str, &str, &str) -> Option<GameInfo>) {
        let tok = j["tok"].as_str().filter(|t| t.len() <= 64).map(str::to_string);
        match j["t"].as_str() {
            Some("hello") if self.is_host => {
                let Some(tok) = tok else { return };
                let plat: String = j["plat"].as_str().unwrap_or("").chars().take(24).collect();
                let system = self.game.as_ref().map(|g| g.system_id.clone()).unwrap_or_default();
                if self.roster.me(&tok).is_none() && !self.roster.pre && !self.streaming() {
                    if let Some(why) = self.platform_problem(&system, &plat) {
                        self.send_control(roster::refuse(&tok, &why), Some(from));
                        return;
                    }
                }
                self.roster.hello(&tok, from as i64, j["couch"].as_u64().unwrap_or(1) as usize, j["spec"].as_bool().unwrap_or(false), &plat);
                self.roster.set_caps(&tok, roster::decode_caps(&j["cap"]));
                self.publish();
                if self.roster.pre {
                    self.common_dirty = true; // the newcomer gets the common set too (it is re-sent to everyone)
                }
            }
            Some("lib") if self.is_host => {
                // Only a member's own connection may set its library; it is held in memory for the common set and never stored.
                let Some(t) = tok else { return };
                // Only while the room is picking (D1), and never from a spectator.
                if self.roster.pre && self.roster.me(&t).map(|m| m.peer == from as i64 && !m.spectator).unwrap_or(false) {
                    if let Some(games) = self.pages_in.entry(("lib", from)).or_default().add(j, roster::MAX_LIB) {
                        self.libs.insert(t, games);
                        self.common_dirty = true;
                    }
                }
            }
            Some("shelf") => {
                // A player's library, from the connection that owns the seat, only while the table is open to it.
                let Some(t) = tok else { return };
                let theirs = self.roster.me(&t).map(|m| m.peer == from as i64 && !m.spectator && m.can(roster::CAP_STREAM)).unwrap_or(false);
                if theirs && self.roster.pre && self.roster.shelf == roster::SHELF_OPEN {
                    if let Some(games) = self.pages_in.entry(("shelf", from)).or_default().add(j, roster::MAX_SHELF) {
                        self.shelves.insert(t, games);
                    }
                }
            }
            Some("seat") => {
                // Our way into the streamed game, only from the player the host's roster names as its owner. The page is always the relay's.
                let from_owner = !self.is_owner() && self.streaming() && self.roster.me(&self.roster.own).map(|m| m.peer == from as i64).unwrap_or(false);
                if from_owner {
                    let link = format!("{}://seat?c={}&s={}", crate::link::SCHEME, j["c"].as_str().unwrap_or(""), j["s"].as_str().unwrap_or(""));
                    if let Some(url) = crate::link::seat_url(&link, &self.base) {
                        self.seat_url = Some(url);
                    }
                }
            }
            Some("over") if self.is_host => {
                let Some(t) = tok else { return };
                if self.streaming() && self.roster.own == t && self.roster.me(&t).map(|m| m.peer == from as i64).unwrap_or(false) {
                    self.end_stream();
                }
            }
            Some("suggest") if self.is_host => {
                let Some(t) = tok else { return };
                if self.roster.me(&t).map(|m| m.peer == from as i64).unwrap_or(false) {
                    let core: String = j["core"].as_str().unwrap_or("").chars().take(64).collect();
                    let crc: String = j["crc"].as_str().unwrap_or("").chars().take(16).collect();
                    let took = match j["own"].as_str() {
                        Some(own) => {
                            let shelf = self.shelves.get(own).cloned().unwrap_or_default();
                            LibEntry::from_json(j).is_some_and(|want| self.roster.suggest_from(&t, own, &want, &shelf))
                        }
                        None => {
                            let common = self.common.clone();
                            self.roster.suggest(&t, &core, &crc, &common)
                        }
                    };
                    if took {
                        self.publish();
                    }
                }
            }
            Some("unsuggest") if self.is_host => {
                let Some(t) = tok else { return };
                if self.roster.me(&t).map(|m| m.peer == from as i64).unwrap_or(false) {
                    self.roster.unsuggest(&t);
                    self.publish();
                }
            }
            Some("common") if !self.is_host => {
                // Only the host's own relay connection sets the table.
                if self.host_peer == Some(from) {
                    if let Some(games) = self.pages_in.entry(("common", from)).or_default().add(j, roster::MAX_LIB) {
                        self.common = games;
                    }
                }
            }
            Some("refuse") if !self.is_host => {
                if tok.as_deref() == Some(self.token.as_str()) {
                    self.phase = Phase::Ended(j["why"].as_str().unwrap_or("The host couldn't seat you.").chars().take(300).collect());
                }
            }
            Some("ready") if self.is_host => {
                if let Some(t) = tok {
                    self.roster.set_ready(&t, j["on"].as_bool().unwrap_or(false));
                    self.publish();
                }
            }
            Some("couch") if self.is_host => {
                if let Some(t) = tok {
                    self.roster.set_couch(&t, j["n"].as_u64().unwrap_or(1) as usize);
                    self.publish();
                }
            }
            Some("roster") if !self.is_host => {
                // Only the host's own messages can set the table.
                if self.host_peer != Some(from) {
                    return;
                }
                let Some(r) = Roster::decode(j) else { return };
                if self.roster.members.is_empty() && r.started {
                    self.joined_after_start = true;
                }
                if r.pre && !self.roster.pre {
                    self.lib_dirty = true; // back to picking: the host needs our library again
                }
                // The host clears everyone's ready when it picks or goes back, and that must reach us; but a roster that was sent before
                // the host read our own toggle must not flip the button back.
                let game_changed = (r.pre, r.started, &r.core, &r.crc, &r.own) != (self.roster.pre, self.roster.started, &self.roster.core, &self.roster.crc, &self.roster.own);
                // The streamed game we were in is over: back to the room.
                if self.streaming() && r.own.is_empty() && self.phase == Phase::Playing {
                    self.leave_stream();
                }
                if r.own.is_empty() {
                    self.stream_done = false;
                }
                let fresh_toggle = self.ready_toggled.map(|t| t.elapsed() < READY_GRACE).unwrap_or(false);
                self.roster = r;
                if let Some(on) = self.my_member().filter(|m| !m.spectator).map(|m| m.ready) {
                    if game_changed || !fresh_toggle {
                        self.ready = on;
                    }
                }
                self.guest_resolve_game(find);
            }
            _ => {}
        }
    }

    fn guest_resolve_game(&mut self, find: &dyn Fn(&str, &str, &str) -> Option<GameInfo>) {
        if self.roster.pre || self.roster.core.is_empty() {
            // Nothing chosen yet: nothing to resolve, and no "you need X" message.
            self.game = None;
            self.error = None;
            self.ready = false;
            return;
        }
        if self.streaming() {
            // One player's copy is enough. Only the owner looks theirs up.
            self.error = None;
            if !self.is_owner() {
                self.game = None;
            } else if self.game.as_ref().map(|g| g.core_id != self.roster.core).unwrap_or(true) {
                self.game = find_game(&self.my_shelf, &self.roster.core, &self.roster.crc, &self.roster.title);
            }
            return;
        }
        if self.game.as_ref().map(|g| g.core_id != self.roster.core).unwrap_or(true) {
            self.game = find(&self.roster.core, &self.roster.crc, &self.roster.title);
            self.ready_toggled = None;
            self.error = None;
            let mut kinds = self.roster.platforms();
            kinds.push(roster::platform());
            let refs: Vec<&str> = kinds.iter().map(|s| s.as_str()).collect();
            match self.game.clone() {
                None => self.error = Some(crate::i18n::fill("You need {title} in your library to join. Add the same game file and rejoin.", &[("title", &self.roster.title)])),
                Some(g) => {
                    if let Err(why) = available(&self.roster.core, &g.system_id) {
                        self.error = Some(why);
                        self.game = None;
                    } else if let Err(e) = Allowlist::embedded().check_peers(&self.roster.core, &g.system_id, &refs) {
                        self.error = Some(e.to_string());
                        self.game = None;
                    }
                }
            }
        }
    }

    fn housekeeping(&mut self) {
        if self.phase == Phase::Lobby && self.roster.pre {
            if self.is_host {
                self.prune_libs();
                if self.common_dirty && self.me.is_some() && !self.libs_pending() {
                    self.publish_common();
                }
            } else if self.lib_dirty && self.me.is_some() {
                // A seated player tells the host which games it has (core, crc, title, system id only), to the host alone and only
                // once the host has seated us. Watchers do not send it.
                if let (Some(m), Some(host)) = (self.my_member(), self.host_peer) {
                    if !m.spectator && !self.spectate {
                        let entries = self.my_entries();
                        let tok = self.token.clone();
                        self.send_pages("lib", Some(&tok), &entries, roster::MAX_LIB, Some(host));
                        self.lib_dirty = false;
                    }
                }
            }
        }
        self.share_shelf();
        if self.is_host && self.streaming() && self.roster.started && !self.is_owner() {
            // The owner's device is gone: give it a while to come back, then let the table pick again.
            if self.roster.me(&self.roster.own).map(|m| m.peer >= 0).unwrap_or(false) {
                self.owner_away = None;
            } else if self.owner_away.get_or_insert_with(Instant::now).elapsed() > OWNER_GRACE {
                self.end_stream();
            }
        } else if self.is_host && self.streaming() && self.roster.me(&self.roster.own).is_none() {
            self.end_stream(); // left before the start: their game went with them
        }
        if !self.is_host && matches!(self.phase, Phase::Lobby | Phase::Playing) && self.my_member().is_none() && self.me.is_some() && self.last_hello.elapsed() > Duration::from_millis(1500) {
            self.send_hello();
        }
        if self.is_host && self.last_couch != self.couch && self.phase == Phase::Lobby {
            self.last_couch = self.couch;
            let (t, n) = (self.token.clone(), self.couch);
            self.roster.set_couch(&t, n);
            self.publish();
        } else if !self.is_host && self.last_couch != self.couch && self.phase == Phase::Lobby {
            self.last_couch = self.couch;
            self.send_control(roster::couch(&self.token, self.couch), None);
        }
        if self.is_host {
            // Drop members whose relay connection is gone (the relay's leave message is the usual path; this is the safety net).
            let alive: Vec<u32> = self.peers.iter().map(|p| p.id).collect();
            let gone: Vec<u32> = self.roster.members.iter().filter(|m| m.peer >= 0 && m.token != self.token && !alive.contains(&(m.peer as u32))).map(|m| m.peer as u32).collect();
            if !gone.is_empty() && self.me.is_some() {
                for g in gone {
                    self.roster.disconnected(g);
                }
                self.roster.prune_picks();
                self.prune_libs();
                self.common_dirty = self.roster.pre;
                self.publish();
            }
        }
        if let Some(st) = self.status() {
            if let Some(e) = st.failed {
                self.phase = Phase::Ended(e);
            }
        }
    }

    /// The engine's outgoing messages go to the relay.
    fn pump_engine(&mut self) {
        let mut out = vec![];
        if let Some(l) = &self.link {
            while let Ok(o) = l.from_engine.try_recv() {
                out.push(o);
            }
        }
        if let Some(r) = &self.relay {
            for o in out {
                r.send(o.to, &o.text);
            }
        }
    }

    /// The host presses Start: seats are compacted, the roster says started, and the host's own match begins.
    pub fn start(&mut self) -> Option<Action> {
        if !self.can_start() {
            return None;
        }
        self.roster.compact();
        self.roster.started = true;
        self.publish();
        self.launch()
    }

    fn launch(&mut self) -> Option<Action> {
        let me = self.my_member()?.clone();
        if self.streaming() {
            if self.phase == Phase::Playing || self.stream_done {
                return None;
            }
            self.phase = Phase::Playing;
            if !self.is_owner() {
                return None; // the owner's `seat` message brings the way in
            }
            let Some(game) = self.game.clone() else {
                self.stream_over(); // the game went missing since it was picked
                return None;
            };
            return Some(Action::Host(game, me.slots.len().max(1)));
        }
        let game = self.game.clone()?;
        if self.link.is_some() {
            return None;
        }
        let mut cfg = if me.spectator { Config::spectator(self.roster.num_slots() as u8) } else { Config::player(self.roster.num_slots() as u8, me.slots.clone()) };
        if !me.spectator {
            cfg.input_delay = self.roster.delay;
            cfg.max_prediction = self.roster.max_prediction;
        }
        cfg.join_in_progress = cfg.join_in_progress || (self.joined_after_start && !me.spectator);
        let (in_tx, in_rx) = channel();
        let (out_tx, out_rx) = channel();
        let shared = Arc::new(NetShared { cfg, inbox: Mutex::new(Some(in_rx)), outbox: out_tx, status: Mutex::new(NetStatus::default()) });
        self.link = Some(Link { shared: shared.clone(), to_engine: in_tx, from_engine: out_rx });
        self.phase = Phase::Playing;
        Some(Action::Start(game, shared))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::netcode::Net;
    use parlor_netplay::Sim;

    /// A game with no core: state is one number that every input stirs, so any lost or reordered input shows in the hashes.
    struct Toy(u64);
    impl Sim for Toy {
        fn step(&mut self, inputs: &[u16], _resim: bool) {
            for i in inputs {
                self.0 = self.0.wrapping_mul(6364136223846793005).wrapping_add(*i as u64 + 1442695040888963407);
            }
        }
        fn save(&self, out: &mut Vec<u8>) -> bool {
            out.extend_from_slice(&self.0.to_le_bytes());
            true
        }
        fn load(&mut self, d: &[u8]) -> bool {
            self.0 = u64::from_le_bytes(d[..8].try_into().unwrap());
            true
        }
    }

    use crate::testrelay::ENV as RELAY_ENV;

    fn game() -> GameInfo {
        GameInfo { id: String::new(), core_id: "bumperbash".into(), system_id: String::new(), title: "Bumper Bash".into(), crc: String::new(), starter: true }
    }

    struct Peer {
        room: Room,
        net: Option<Net>,
        sim: Toy,
        played: u32,
    }

    fn pump(p: &mut Peer, find: &dyn Fn(&str, &str, &str) -> Option<GameInfo>) {
        if let Some(Action::Start(_, shared)) = p.room.poll(find) {
            p.net = Some(Net::new(shared).unwrap());
        }
    }

    /// Host and guest through a real WebSocket relay: lobby, seats, ready, start, 300 frames with rollbacks, and the confirmed-frame
    /// hashes of the two peers agree. The same code runs against the deployed relay in `netplay_live_relay` and in CI with a core.
    #[test]
    fn two_peers_play_a_match_through_the_relay_protocol() {
        let _env = RELAY_ENV.lock().unwrap_or_else(|e| e.into_inner());
        std::env::set_var("PARLOR_RELAY", crate::testrelay::start());
        let find = |core: &str, crc: &str, title: &str| Some(GameInfo { id: String::new(), core_id: core.into(), system_id: String::new(), title: title.into(), crc: crc.into(), starter: false });
        let mut host = Peer { room: Room::host(game(), "Hosty"), net: None, sim: Toy(1), played: 0 };
        let t0 = Instant::now();
        // The host's room code arrives from the relay; the guest joins with it.
        while host.room.code.is_empty() {
            pump(&mut host, &find);
            assert!(t0.elapsed() < Duration::from_secs(10), "no room code");
            std::thread::sleep(Duration::from_millis(5));
        }
        let mut guest = Peer { room: Room::join(&format!("neonparlor://room?c={}", host.room.code), "Guesty"), net: None, sim: Toy(1), played: 0 };
        let mut started = false;
        while host.net.is_none() || guest.net.is_none() {
            assert!(t0.elapsed() < Duration::from_secs(10), "lobby never filled: {:?} {:?}", host.room.phase, guest.room.phase);
            pump(&mut host, &find);
            pump(&mut guest, &find);
            if guest.room.phase == Phase::Lobby && guest.room.my_member().is_some() && !guest.room.ready {
                guest.room.set_ready(true);
            }
            if host.room.roster.players().len() == 2 && !host.room.ready {
                host.room.set_ready(true);
            }
            if !started && host.room.can_start() {
                started = true;
                if let Some(Action::Start(_, shared)) = host.room.start() {
                    host.net = Some(Net::new(shared).unwrap());
                }
            }
            std::thread::sleep(Duration::from_millis(5));
        }
        assert_eq!(host.room.my_member().unwrap().slots, vec![0]);
        assert_eq!(guest.room.my_member().unwrap().slots, vec![1]);
        assert_eq!(guest.room.roster.title, "Bumper Bash");
        let mut stage = 0u32;
        while host.played < 300 || guest.played < 300 {
            assert!(t0.elapsed() < Duration::from_secs(40), "stuck at {} / {}", host.played, guest.played);
            for (i, p) in [&mut host, &mut guest].into_iter().enumerate() {
                pump(p, &find);
                // A peer that is already past 300 keeps playing: stopping would leave its last inputs unsent and stall the other.
                let inputs = parlor_netplay::golden_inputs(p.played, 2);
                let t = p.net.as_mut().unwrap().tick_sim(&mut p.sim, &[inputs[i]]);
                if matches!(t, parlor_netplay::Tick::Advanced { .. }) {
                    p.played += 1;
                }
            }
            stage += 1;
            std::thread::sleep(Duration::from_millis(if stage % 3 == 0 { 3 } else { 1 }));
        }
        // Let the last inputs and hashes cross.
        for _ in 0..100 {
            for p in [&mut host, &mut guest] {
                pump(p, &find);
                let _ = p.net.as_mut().unwrap().tick_sim(&mut p.sim, &[0]);
            }
            std::thread::sleep(Duration::from_millis(5));
        }
        let (a, b) = (host.room.status().unwrap(), guest.room.status().unwrap());
        assert_eq!((a.desyncs, b.desyncs), (0, 0), "{a:?} {b:?}");
        assert!(a.hashes.len() >= 5, "hashes were compared: {}", a.hashes.len());
        for (f, h) in &a.hashes {
            if let Some((_, g)) = b.hashes.iter().find(|(gf, _)| gf == f) {
                assert_eq!(h, g, "frame {f}");
            }
        }
    }

    #[test]
    fn a_refused_core_and_a_bad_invite_end_the_room_with_a_reason() {
        let mut g = game();
        g.core_id = "gearsystem".into();
        assert!(matches!(Room::host(g, "x").phase, Phase::Ended(_)));
        assert!(matches!(Room::join("not a code", "x").phase, Phase::Ended(_)));
        assert!(available("bumperbash", "").is_ok());
        assert!(available("fceumm", "nes").is_err(), "only verified cores play on desktop until Windows and Linux evidence exists");
    }

    /// A lobby with no game: both players share the library, the guest suggests, the host picks, then the game is set for both.
    #[test]
    fn a_pregame_lobby_picks_a_common_game_through_the_relay() {
        let _env = RELAY_ENV.lock().unwrap_or_else(|e| e.into_inner());
        std::env::set_var("PARLOR_RELAY", crate::testrelay::start());
        let find = |core: &str, crc: &str, title: &str| Some(GameInfo { id: String::new(), core_id: core.into(), system_id: String::new(), title: title.into(), crc: crc.into(), starter: false });
        let mut host = Room::lobby("Hosty");
        host.set_library(&[game()]);
        let t0 = Instant::now();
        while host.code.is_empty() {
            host.poll(&find);
            assert!(t0.elapsed() < Duration::from_secs(10), "no room code");
            std::thread::sleep(Duration::from_millis(5));
        }
        let mut guest = Room::join(&host.code, "Guesty");
        guest.set_library(&[game()]);
        let mut suggested = false;
        let mut chose = false;
        loop {
            assert!(t0.elapsed() < Duration::from_secs(10), "never got through: host {:?} guest {:?} common {:?}", host.roster, guest.roster, host.common);
            host.poll(&find);
            guest.poll(&find);
            if !suggested && guest.my_member().is_some() && guest.common.len() == 1 {
                guest.suggest("bumperbash", "");
                suggested = true;
            }
            if suggested && !chose && host.roster.picks.len() == 1 && guest.roster.picks.len() == 1 {
                assert_eq!(host.roster.picks[0].core, "bumperbash");
                assert!(!host.can_start(), "no Start while picking");
                chose = host.choose("bumperbash", "");
            }
            if chose && !guest.roster.pre && guest.game.is_some() {
                break;
            }
            std::thread::sleep(Duration::from_millis(5));
        }
        assert!(host.roster.picks.is_empty() && guest.roster.picks.is_empty() && guest.error.is_none());
        assert_eq!((guest.roster.core.as_str(), host.roster.max_players), ("bumperbash", guest.roster.max_players));
        host.back_to_picking();
        let t1 = Instant::now();
        while !guest.roster.pre {
            guest.poll(&find);
            host.poll(&find);
            assert!(t1.elapsed() < Duration::from_secs(5), "guest never went back to picking");
            std::thread::sleep(Duration::from_millis(5));
        }
        assert!(guest.game.is_none() && guest.error.is_none());
    }

    // ---- Lobby logic without a network: the host and a guest are driven by hand and what they send is read back. ----

    fn nofind(_: &str, _: &str, _: &str) -> Option<GameInfo> {
        None
    }

    fn gi(core: &str, crc: &str, title: &str) -> GameInfo {
        GameInfo { id: String::new(), core_id: core.into(), system_id: String::new(), title: title.into(), crc: crc.into(), starter: false }
    }

    fn le(core: &str, crc: &str, title: &str) -> LibEntry {
        LibEntry { core: core.into(), crc: crc.into(), title: title.into(), sys: String::new() }
    }

    fn msg(v: Value) -> Value {
        v
    }

    fn host_room() -> Room {
        let mut r = Room::blank("Hosty", true);
        r.phase = Phase::Lobby;
        r.me = Some(0);
        r.pregame = true;
        r.roster = Roster { pre: true, ..Roster::default() };
        r.roster.hello("host", 0, 1, false, "windows-x64");
        r.token = "host".into();
        r
    }

    fn guest_room(host_peer: u32) -> Room {
        let mut r = Room::blank("Guesty", false);
        r.phase = Phase::Lobby;
        r.me = Some(3);
        r.host_peer = Some(host_peer);
        r.token = "gtok".into();
        r
    }

    fn hello_from(room: &mut Room, from: u32, tok: &str, spec: bool) {
        room.peers.push(relay::Peer { id: from, name: tok.into() });
        room.control(from, &msg(roster::hello(tok, 1, spec, "", "", &roster::my_caps(true))), &nofind);
    }

    fn lib_json(tok: &str, games: &[(&str, &str, &str)]) -> Value {
        roster::lib(tok, &games.iter().map(|(c, k, t)| LibEntry { core: (*c).into(), crc: (*k).into(), title: (*t).into(), sys: String::new() }).collect::<Vec<_>>())
    }

    #[test]
    fn the_host_holds_common_back_until_the_joiners_lib_arrives_then_gives_up_after_three_seconds() {
        let mut h = host_room();
        h.set_library(&[gi("bumperbash", "", "Bumper Bash")]);
        h.housekeeping();
        assert_eq!(h.common.len(), 1, "alone, the host's own games are the common set");
        h.sent.borrow_mut().clear();
        hello_from(&mut h, 5, "g1", false);
        h.housekeeping();
        assert!(h.common_dirty, "waiting for g1's lib");
        assert!(!h.sent.borrow().iter().any(|(_, v)| v["t"] == "common"), "no common while a lib is missing");
        assert_eq!(h.common.len(), 1, "the previous list is kept, not flashed empty");
        h.control(5, &lib_json("g1", &[("bumperbash", "", "Bumper Bash")]), &nofind);
        h.housekeeping();
        assert!(!h.common_dirty);
        assert_eq!(h.sent.borrow().iter().filter(|(_, v)| v["t"] == "common").count(), 1);
        // A second joiner that never sends its lib: after 3 s the host computes with what it has, then again when it arrives late.
        hello_from(&mut h, 6, "g2", false);
        h.housekeeping();
        assert!(h.common_dirty && h.common_wait.is_some());
        h.common_wait = Some(Instant::now() - Duration::from_secs(4));
        h.housekeeping();
        assert!(!h.common_dirty);
        assert!(h.common.is_empty(), "no lib from g2 means nothing is known to be in common");
        h.control(6, &lib_json("g2", &[("bumperbash", "", "Bumper Bash")]), &nofind);
        h.housekeeping();
        assert_eq!(h.common.len(), 1, "recomputed when the late lib arrives");
    }

    #[test]
    fn a_spectator_never_holds_common_back_and_may_suggest() {
        let mut h = host_room();
        h.set_library(&[gi("bumperbash", "", "Bumper Bash")]);
        hello_from(&mut h, 5, "w", true);
        h.housekeeping();
        assert_eq!(h.common.len(), 1, "a watcher's lib is not waited for and not counted");
        h.control(5, &lib_json("w", &[]), &nofind);
        assert!(!h.libs.contains_key("w"), "a spectator's lib is ignored");
        h.control(5, &msg(roster::suggest("w", "bumperbash", "")), &nofind);
        assert_eq!(h.roster.picks.len(), 1, "any member may suggest, watchers included");
    }

    #[test]
    fn the_host_ignores_hostile_libs_suggestions_and_libs_after_a_choice() {
        let mut h = host_room();
        h.set_library(&[gi("bumperbash", "", "Bumper Bash")]);
        hello_from(&mut h, 5, "g1", false);
        hello_from(&mut h, 6, "g2", false);
        // Peer 6 claims g1's token: not its own connection.
        h.control(6, &lib_json("g1", &[("bumperbash", "", "x")]), &nofind);
        assert!(!h.libs.contains_key("g1"));
        // Unknown token.
        h.control(7, &lib_json("nobody", &[("bumperbash", "", "x")]), &nofind);
        assert!(h.libs.is_empty());
        h.control(5, &lib_json("g1", &[("bumperbash", "", "Bumper Bash")]), &nofind);
        h.control(6, &lib_json("g2", &[("bumperbash", "", "Bumper Bash")]), &nofind);
        h.housekeeping();
        // A suggestion and an unsuggest signed with someone else's token do nothing.
        h.control(6, &msg(roster::suggest("g1", "bumperbash", "")), &nofind);
        assert!(h.roster.picks.is_empty());
        h.control(5, &msg(roster::suggest("g1", "bumperbash", "")), &nofind);
        assert_eq!(h.roster.picks.len(), 1);
        h.control(6, &msg(roster::unsuggest("g1")), &nofind);
        assert_eq!(h.roster.picks.len(), 1, "g2 cannot withdraw g1's pick");
        // After the choice a lib is not taken (no more libraries once a game is chosen).
        assert!(h.choose("bumperbash", ""));
        h.control(5, &lib_json("g1", &[("other", "", "Other")]), &nofind);
        assert_eq!(h.libs["g1"][0].core, "bumperbash", "the stored library did not change after the choice");
    }

    #[test]
    fn a_leaving_members_library_is_pruned() {
        let mut h = host_room();
        hello_from(&mut h, 5, "g1", false);
        h.control(5, &lib_json("g1", &[("bumperbash", "", "x")]), &nofind);
        assert!(h.libs.contains_key("g1"));
        h.on_relay(Event::Leave { id: 5, host: None }, &nofind);
        assert!(h.libs.is_empty());
    }

    #[test]
    fn a_guest_takes_common_and_roster_only_from_the_host_peer() {
        let mut g = guest_room(0);
        let evil = roster::common_msg(&[LibEntry { core: "evil".into(), crc: String::new(), title: "Evil".into(), sys: String::new() }]);
        g.control(4, &evil, &nofind);
        assert!(g.common.is_empty(), "common from a non-host is dropped");
        g.control(0, &evil, &nofind);
        assert_eq!(g.common.len(), 1);
        let mut forged = Roster { core: "evil".into(), title: "Evil".into(), ..Roster::default() };
        forged.hello("gtok", 3, 1, false, "");
        g.control(4, &forged.encode(), &nofind);
        assert!(g.roster.members.is_empty() && g.roster.core.is_empty(), "a roster from a non-host is dropped");
        g.control(0, &forged.encode(), &nofind);
        assert_eq!(g.roster.core, "evil");
    }

    #[test]
    fn a_guest_sends_its_library_to_the_host_only_once_seated_and_again_after_a_reconnect() {
        let mut g = guest_room(0);
        g.roster = Roster { pre: true, ..Roster::default() };
        g.set_library(&[gi("bumperbash", "", "Bumper Bash")]);
        g.housekeeping();
        let libs = |g: &Room| g.sent.borrow().iter().filter(|(_, v)| v["t"] == "lib").map(|(to, _)| *to).collect::<Vec<_>>();
        assert!(libs(&g).is_empty(), "not seated yet, no lib");
        let mut r = Roster { pre: true, ..Roster::default() };
        r.hello("host", 0, 1, false, "");
        r.hello("gtok", 3, 1, false, "");
        g.control(0, &r.encode(), &nofind);
        g.housekeeping();
        assert_eq!(libs(&g), vec![Some(0)], "addressed to the host's relay peer id, never broadcast");
        for _ in 0..3 {
            g.last_hello = Instant::now() - Duration::from_secs(5);
            g.housekeeping();
        }
        assert_eq!(libs(&g).len(), 1, "a hello retry or a later frame does not resend it");
        // A reconnect: the relay hands out a new id, the guest says hello again and sends the library again, still to the host.
        g.on_relay(Event::Welcome { me: 8, host: 0, peers: vec![] }, &nofind);
        g.housekeeping();
        let kinds: Vec<String> = g.sent.borrow().iter().map(|(_, v)| v["t"].as_str().unwrap_or("").to_string()).collect();
        let hello_at = kinds.iter().rposition(|k| k == "hello").unwrap();
        let lib_at = kinds.iter().rposition(|k| k == "lib").unwrap();
        assert!(hello_at < lib_at, "hello first so the host owns the new peer id before the lib");
        assert_eq!(libs(&g), vec![Some(0), Some(0)]);
        // The library changing while picking sends it again; once a game is chosen nothing is sent.
        g.set_library(&[gi("bumperbash", "", "Bumper Bash"), gi("bumperbash", "AABB", "Other")]);
        g.housekeeping();
        assert_eq!(libs(&g).len(), 3);
        let mut chosen = r.clone();
        chosen.choose(&LibEntry { core: "bumperbash".into(), crc: String::new(), title: "Bumper Bash".into(), sys: String::new() }, 4);
        g.control(0, &chosen.encode(), &nofind);
        g.set_library(&[gi("bumperbash", "", "Bumper Bash")]);
        g.housekeeping();
        assert_eq!(libs(&g).len(), 3, "never after a game is chosen");
    }

    #[test]
    fn a_guest_joining_after_the_choice_sends_no_lib_and_resolves_or_reports_the_game() {
        let mut g = guest_room(0);
        g.set_library(&[gi("bumperbash", "", "Bumper Bash")]);
        let mut r = Roster::default();
        r.choose(&LibEntry { core: "bumperbash".into(), crc: "AABBCCDD".into(), title: "Bumper Bash".into(), sys: String::new() }, 4);
        r.hello("host", 0, 1, false, "");
        r.hello("gtok", 3, 1, false, "");
        let mine = vec![gi("bumperbash", "", "Bumper Bash")];
        let find = |c: &str, k: &str, t: &str| find_game(&mine, c, k, t);
        g.control(0, &r.encode(), &find);
        g.housekeeping();
        assert!(g.sent.borrow().iter().all(|(_, v)| v["t"] != "lib"));
        assert!(g.game.is_some() && g.error.is_none(), "an entry with no crc of its own resolves what the host offered");
        let mut g2 = guest_room(0);
        g2.control(0, &r.encode(), &nofind);
        assert!(g2.game.is_none() && g2.error.as_deref().unwrap_or("").contains("Bumper Bash"), "a player without it gets the plain message");
    }

    #[test]
    fn find_game_treats_an_empty_crc_as_unknown() {
        let games = vec![gi("c", "1111", "One"), gi("c", "", "Bare"), gi("d", "2222", "Other")];
        assert_eq!(find_game(&games, "c", "1111", "x").unwrap().title, "One", "an exact crc wins");
        assert_eq!(find_game(&games, "c", "", "One").unwrap().title, "One", "no crc offered: title among the core's games");
        assert_eq!(find_game(&games, "c", "9999", "x").unwrap().title, "Bare", "a library entry with no crc matches any");
        assert!(find_game(&games, "d", "3333", "x").is_none(), "a known, different crc is a different game");
        assert_eq!(find_game(&games, "d", "", "x").unwrap().core_id, "d");
        assert!(find_game(&games, "e", "", "x").is_none());
    }

    #[test]
    fn the_hosts_choose_reseats_to_the_cores_table() {
        let mut h = host_room();
        h.set_library(&[gi("bumperbash", "", "Bumper Bash")]);
        h.couch = 2;
        h.roster.set_couch("host", 2);
        hello_from(&mut h, 5, "g1", false);
        h.control(5, &lib_json("g1", &[("bumperbash", "", "Bumper Bash")]), &nofind);
        h.housekeeping();
        assert_eq!(h.common.len(), 1);
        assert_eq!(h.roster.members[1].slots, vec![2], "seated after the host's two");
        let max = Allowlist::embedded().get("bumperbash").map(|e| e.max_players as u8).unwrap_or(4);
        assert!(h.choose("bumperbash", ""));
        assert!(h.roster.members.iter().all(|m| m.slots.iter().all(|s| *s < max)), "no slot at or above the core's max");
        assert!(h.roster.members.iter().all(|m| m.spectator || !m.slots.is_empty()));
    }

    #[test]
    fn a_roster_that_beats_the_hosts_reading_of_my_ready_does_not_flip_it_back() {
        let mut g = guest_room(0);
        let mut r = Roster::default();
        r.choose(&LibEntry { core: "bumperbash".into(), crc: String::new(), title: "Bumper Bash".into(), sys: String::new() }, 4);
        r.hello("host", 0, 1, false, "");
        r.hello("gtok", 3, 1, false, "");
        let mine = vec![gi("bumperbash", "", "Bumper Bash")];
        let find = |c: &str, k: &str, t: &str| find_game(&mine, c, k, t);
        g.control(0, &r.encode(), &find);
        g.set_ready(true);
        g.control(0, &r.encode(), &find); // an older roster: gtok not ready yet
        assert!(g.ready, "the toggle survives a roster sent before the host saw it");
        g.ready_toggled = Some(Instant::now() - Duration::from_secs(2));
        g.control(0, &r.encode(), &find);
        assert!(!g.ready, "after the grace the host's roster is the truth again");
        // A pick or back-to-picking from the host clears ready at once, whatever the grace.
        g.set_ready(true);
        let mut pre = r.clone();
        pre.back_to_picking();
        g.control(0, &pre.encode(), &find);
        assert!(!g.ready);
    }

    // ---- Nothing in common: one player's game for the whole table. ----

    /// A host and a guest (peer 5) with nothing in common; the guest can stream unless told otherwise.
    fn apart(caps: Option<Vec<String>>) -> Room {
        let mut h = host_room();
        h.roster.set_caps("host", Some(roster::my_caps(true)));
        h.set_library(&[gi("fceumm", "11111111", "Mine")]);
        h.peers.push(relay::Peer { id: 5, name: "g1".into() });
        let mut hi = roster::hello("g1", 2, false, "", "", &caps.clone().unwrap_or_default());
        if caps.is_none() {
            hi.as_object_mut().unwrap().remove("cap"); // an older build
        }
        h.control(5, &hi, &nofind);
        h.control(5, &lib_json("g1", &[]), &nofind);
        h.housekeeping();
        h
    }
    fn shelf_json(tok: &str, games: &[(&str, &str, &str)]) -> Value {
        let mut v = lib_json(tok, games);
        v["t"] = "shelf".into();
        v
    }

    #[test]
    fn the_shelves_open_only_when_nothing_is_in_common_and_say_why_when_they_cannot() {
        let h = apart(Some(roster::my_caps(true)));
        assert_eq!(h.roster.shelf, roster::SHELF_OPEN);
        assert_eq!(apart(None).roster.shelf, roster::SHELF_OLD, "an older build at the table");
        assert_eq!(apart(Some(vec![])).roster.shelf, roster::SHELF_TV, "a device that cannot take a streamed seat");
        assert_eq!(apart(Some(roster::my_caps(false))).roster.shelf, roster::SHELF_OPEN, "the host's own library still counts");
        // One shared game that is not a free Parlor one: the table picks from the games in common, as before.
        let mut h = apart(Some(roster::my_caps(true)));
        let free = GameInfo { starter: true, ..gi("bumperbash", "1111", "Bumper Bash") };
        h.set_library(&[free.clone(), gi("bumperbash", "AABB", "Shared")]);
        h.control(5, &lib_json("g1", &[("bumperbash", "1111", "Bumper Bash"), ("bumperbash", "AABB", "Shared")]), &nofind);
        h.housekeeping();
        assert_eq!((h.common.len(), h.roster.shelf.as_str()), (2, ""));
        h.set_library(&[free]);
        h.housekeeping();
        assert_eq!((h.common.len(), h.roster.shelf.as_str()), (1, "open"), "only the free game everyone has: that does not count");
        // Alone in the room there is nobody to stream to.
        h.on_relay(Event::Leave { id: 5, host: None }, &nofind);
        h.housekeeping();
        assert_eq!(h.roster.shelf, "");
        assert!(h.shelf().is_empty());
    }

    #[test]
    fn only_a_seated_players_own_connection_can_fill_their_shelf_and_only_a_listed_game_can_be_picked() {
        let mut h = apart(Some(roster::my_caps(true)));
        h.control(6, &shelf_json("g1", &[("bsnes", "22222222", "Forged")]), &nofind);
        assert!(!h.shelves.contains_key("g1"), "another connection cannot speak for g1");
        h.control(5, &shelf_json("g1", &[("bsnes", "22222222", "Theirs")]), &nofind);
        assert_eq!(h.shelf().iter().map(|(o, g)| (o.as_str(), g.title.as_str())).collect::<Vec<_>>(), vec![("host", "Mine"), ("g1", "Theirs")]);
        assert!(!h.choose_from("g1", &le("bsnes", "33333333", "Theirs")) && !h.choose_from("host", &le("bsnes", "22222222", "Mine")) && !h.choose_from("nobody", &le("bsnes", "22222222", "Theirs")));
        h.control(5, &roster::suggest_from("g1", "host", &le("fceumm", "11111111", "Mine")), &nofind);
        assert_eq!(h.roster.picks[0].own, "host");
        h.control(5, &roster::suggest_from("g1", "g1", &le("fceumm", "11111111", "Mine")), &nofind);
        assert_eq!(h.roster.picks[0].own, "host", "g1 does not have that one");
        assert!(h.choose_from("g1", &le("bsnes", "22222222", "Theirs")));
        assert_eq!((h.roster.own.as_str(), h.roster.max_players), ("g1", 2));
        assert_eq!((h.roster.me("g1").unwrap().slots.clone(), h.roster.me("host").unwrap().slots.clone()), (vec![0, 1], vec![]), "the owner's couch of two fills a two-player game");
        assert!(h.game.is_none() && h.error.is_none() && h.roster.me("host").unwrap().spectator);
        h.back_to_picking();
        assert!(h.roster.own.is_empty() && h.roster.pre);
    }

    /// Disc games have no crc: the one that was picked is the one that starts, not the first of its system.
    #[test]
    fn games_without_a_crc_are_told_apart_by_title() {
        let mut h = apart(Some(roster::my_caps(true)));
        h.set_library(&[gi("pcsx_rearmed", "", "Disc one"), gi("pcsx_rearmed", "", "Disc two")]);
        h.housekeeping();
        h.suggest_from("host", &le("pcsx_rearmed", "", "Disc two"));
        assert_eq!(h.roster.picks[0].title, "Disc two");
        assert!(h.choose_from("host", &le("pcsx_rearmed", "", "Disc two")));
        assert_eq!((h.roster.title.as_str(), h.game.as_ref().unwrap().title.as_str()), ("Disc two", "Disc two"));
    }

    #[test]
    fn an_owner_who_drops_out_gets_time_to_return_and_then_the_table_picks_again() {
        let mut h = apart(Some(roster::my_caps(true)));
        h.control(5, &shelf_json("g1", &[("mupen64plus_next", "22222222", "Theirs")]), &nofind);
        assert!(h.choose_from("g1", &le("mupen64plus_next", "22222222", "Theirs")) || h.roster.max_players > 0);
        h.roster.set_ready("host", true);
        h.roster.set_ready("g1", true);
        assert!(h.can_start(), "no copy needed here");
        assert!(h.start().is_none() && h.phase == Phase::Playing);
        // Only the owner may say it is over, and only the owner's connection may send the way in.
        h.control(6, &roster::over("g1"), &nofind);
        h.control(6, &roster::seat("ABCDE", "SECRET"), &nofind);
        assert!(h.roster.started && h.seat_url.is_none());
        h.control(5, &roster::seat("ABCDE", "SECRET9"), &nofind);
        assert!(h.seat_url.as_deref().unwrap().ends_with("/seat/?c=ABCDE#s=SECRET9"));
        h.on_relay(Event::Leave { id: 5, host: None }, &nofind);
        h.housekeeping();
        assert!(h.roster.started && h.owner_away.is_some(), "a short drop does not end the game");
        h.control(7, &roster::hello("g1", 1, false, "", "", &roster::my_caps(true)), &nofind);
        h.peers.push(relay::Peer { id: 7, name: "g1".into() });
        h.housekeeping();
        assert!(h.roster.started && h.owner_away.is_none(), "back in time");
        h.on_relay(Event::Leave { id: 7, host: None }, &nofind);
        h.housekeeping();
        h.owner_away = Some(Instant::now() - OWNER_GRACE - Duration::from_secs(1));
        h.housekeeping();
        assert!(h.roster.pre && h.phase == Phase::Lobby && h.seat_url.is_none() && h.roster.me("g1").is_none());
        assert!(h.stop_stream, "the window is told to leave the game");
    }

    #[test]
    fn an_owner_tells_each_member_their_own_way_in_once_and_again_after_a_reconnect() {
        let mut g = guest_room(0);
        g.set_library(&[gi("bsnes", "22222222", "Mine")]);
        let mut r = Roster { pre: true, ..Roster::default() };
        r.hello("host", 0, 1, false, "");
        r.hello("gtok", 3, 1, false, "");
        r.hello("late", 4, 1, false, "");
        r.set_caps("gtok", Some(roster::my_caps(true)));
        assert!(r.choose_stream(&LibEntry { core: "bsnes".into(), crc: "22222222".into(), title: "Mine".into(), sys: "snes".into() }, "gtok", 2));
        g.control(0, &r.encode(), &nofind);
        assert_eq!(g.game.as_ref().map(|x| x.title.as_str()), Some("Mine"));
        let seats = |g: &Room| g.sent.borrow().iter().filter(|(_, v)| v["t"] == "seat").map(|(to, v)| (to.unwrap(), v["s"].as_str().unwrap().to_string())).collect::<Vec<_>>();
        g.stream_ready("");
        assert!(seats(&g).is_empty(), "no room code yet");
        g.stream_ready("ABCDE");
        g.stream_ready("ABCDE");
        let first = seats(&g);
        assert_eq!(first.iter().map(|(p, _)| *p).collect::<Vec<_>>(), vec![0, 4]);
        assert_ne!(first[0].1, first[1].1, "each member has their own secret");
        assert_eq!(g.passes().iter().map(|p| p.seat).collect::<Vec<_>>(), vec![Some(1), None], "a two-player game: the third watches");
        r.hello("late", 9, 1, false, "");
        g.control(0, &r.encode(), &nofind);
        g.stream_ready("ABCDE");
        assert_eq!(seats(&g)[2], (9, first[1].1.clone()), "the same secret again on the new connection");
        // After "it is over", an older roster still on the way must not start the game again.
        r.started = true;
        g.control(0, &r.encode(), &nofind);
        assert!(matches!(g.launch(), Some(Action::Host(_, 1))));
        g.stream_over();
        assert!(g.sent.borrow().iter().any(|(to, v)| *to == Some(0) && v["t"] == "over"));
        g.control(0, &r.encode(), &nofind);
        assert!(g.launch().is_none() && g.phase == Phase::Lobby);
    }
}
