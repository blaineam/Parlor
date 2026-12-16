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
    /// This player's own netplay-capable games (full records, so the host can start the one chosen).
    my_games: Vec<GameInfo>,
    /// Host only: each guest's `lib`, by token.
    libs: HashMap<String, Vec<LibEntry>>,
    lib_dirty: bool,
    common_dirty: bool,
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
            my_games: vec![],
            libs: HashMap::new(),
            lib_dirty: true,
            common_dirty: false,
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

    /// The library as this room sees it, called every frame with the player's whole library. Only games a desktop can play in a room
    /// (`available`) are kept, and only core id, crc, title and system id ever leave this device (to the host, when it is not us).
    pub fn set_library(&mut self, games: &[GameInfo]) {
        let mine: Vec<GameInfo> = games.iter().filter(|g| !g.core_id.is_empty() && available(&g.core_id, &g.system_id).is_ok()).take(roster::MAX_LIB).cloned().collect();
        if mine == self.my_games {
            return;
        }
        self.my_games = mine;
        self.lib_dirty = true;
        self.common_dirty = true;
    }

    fn my_entries(&self) -> Vec<LibEntry> {
        self.my_games.iter().map(|g| LibEntry { core: g.core_id.clone(), crc: g.crc.clone(), title: g.title.chars().take(roster::MAX_LIB_TITLE).collect(), sys: g.system_id.clone() }).collect()
    }

    /// Host: recompute the common set from the libraries and send it to everyone.
    fn publish_common(&mut self) {
        self.common_dirty = false;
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
        self.send_control(roster::common_msg(&self.common), None);
        // A suggestion that fell out of the common set (someone joined without it) is withdrawn.
        let keep: Vec<roster::Pick> = self.roster.picks.iter().filter(|p| self.common.iter().any(|e| e.core == p.core && (e.crc.is_empty() || p.crc.is_empty() || e.crc.eq_ignore_ascii_case(&p.crc)))).cloned().collect();
        if keep.len() != self.roster.picks.len() {
            self.roster.picks = keep;
            self.publish();
        }
    }

    /// Host: pick `core`/`crc` from the common set. False when it is not there or this player cannot start it.
    pub fn choose(&mut self, core: &str, crc: &str) -> bool {
        if !self.is_host || !self.roster.pre || self.phase != Phase::Lobby {
            return false;
        }
        let want = LibEntry { core: core.into(), crc: crc.into(), title: String::new(), sys: String::new() };
        let Some(entry) = self.common.iter().find(|e| e.same_game(&want)).cloned() else { return false };
        let Some(game) = self.my_games.iter().find(|g| g.core_id == entry.core && (entry.crc.is_empty() || g.crc.is_empty() || g.crc.eq_ignore_ascii_case(&entry.crc))).cloned() else { return false };
        let max = Allowlist::embedded().get(&entry.core).map(|e| e.max_players as u8).unwrap_or(4);
        self.roster.choose(&entry, max);
        self.ready = false;
        self.game = Some(game);
        self.error = None;
        self.publish();
        true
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
        self.is_host && self.phase == Phase::Lobby && !self.roster.pre && self.game.is_some() && self.roster.all_ready() && self.roster.players().iter().any(|m| !m.slots.is_empty())
    }

    pub fn take_notices(&self) -> Vec<&'static str> {
        self.link.as_ref().map(|l| l.shared.take_notices()).unwrap_or_default()
    }

    pub fn status(&self) -> Option<NetStatus> {
        self.link.as_ref().map(|l| l.shared.status())
    }

    pub fn set_ready(&mut self, on: bool) {
        self.ready = on;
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
        self.send_control(roster::hello(&self.token, self.couch, self.spectate, &core, &crc), None);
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
        if self.phase == Phase::Lobby && !self.is_host && self.roster.started && self.link.is_none() && self.error.is_none() && self.my_member().is_some() {
            return self.launch();
        }
        None
    }

    fn on_relay(&mut self, e: Event, find: &dyn Fn(&str, &str, &str) -> Option<GameInfo>) {
        match e {
            Event::Welcome { me, peers, .. } => {
                self.me = Some(me);
                self.lib_dirty = true; // a reconnect sends the library again
                self.peers = peers;
                self.notice = None;
                if self.phase == Phase::Connecting {
                    self.phase = Phase::Lobby;
                }
                if self.is_host {
                    let (token, plat) = (self.token.clone(), roster::platform());
                    self.roster.hello(&token, me as i64, self.couch, false, &plat);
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
                if self.roster.me(&tok).is_none() && !self.roster.pre {
                    if let Some(why) = self.platform_problem(&system, &plat) {
                        self.send_control(roster::refuse(&tok, &why), Some(from));
                        return;
                    }
                }
                self.roster.hello(&tok, from as i64, j["couch"].as_u64().unwrap_or(1) as usize, j["spec"].as_bool().unwrap_or(false), &plat);
                self.publish();
                if self.roster.pre {
                    self.common_dirty = true; // the newcomer gets the common set too (it is re-sent to everyone)
                }
            }
            Some("lib") if self.is_host => {
                // Only a member's own connection may set its library; it is held in memory for the common set and never stored.
                let Some(t) = tok else { return };
                if self.roster.me(&t).map(|m| m.peer == from as i64 && !m.spectator).unwrap_or(false) {
                    self.libs.insert(t, roster::decode_games(j));
                    self.common_dirty = true;
                }
            }
            Some("suggest") if self.is_host => {
                let Some(t) = tok else { return };
                if self.roster.me(&t).map(|m| m.peer == from as i64).unwrap_or(false) {
                    let core: String = j["core"].as_str().unwrap_or("").chars().take(64).collect();
                    let crc: String = j["crc"].as_str().unwrap_or("").chars().take(16).collect();
                    let common = self.common.clone();
                    if self.roster.suggest(&t, &core, &crc, &common) {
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
                // Only the host (the first member) sets the table.
                if self.roster.members.first().map(|m| m.peer == from as i64).unwrap_or(false) {
                    self.common = roster::decode_games(j);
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
                let Some(r) = Roster::decode(j) else { return };
                if self.roster.members.is_empty() && r.started {
                    self.joined_after_start = true;
                }
                if r.pre && !self.roster.pre {
                    self.lib_dirty = true; // back to picking: the host needs our library again
                }
                self.roster = r;
                if let Some(on) = self.my_member().filter(|m| !m.spectator).map(|m| m.ready) {
                    self.ready = on; // the host clears everyone's ready when it picks or goes back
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
        if self.game.as_ref().map(|g| g.core_id != self.roster.core).unwrap_or(true) {
            self.game = find(&self.roster.core, &self.roster.crc, &self.roster.title);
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
                let toks: Vec<String> = self.roster.members.iter().map(|m| m.token.clone()).collect();
                self.libs.retain(|t, _| toks.contains(t));
                if self.common_dirty && self.me.is_some() {
                    self.publish_common();
                }
            } else if self.lib_dirty && self.me.is_some() {
                // A seated player tells the host which games it has (core, crc, title, system id only). Watchers do not send it.
                if let Some(m) = self.my_member() {
                    if !m.spectator && !self.spectate {
                        let entries = self.my_entries();
                        self.send_control(roster::lib(&self.token, &entries), None);
                        self.lib_dirty = false;
                    }
                }
            }
        }
        if !self.is_host && self.phase == Phase::Lobby && self.my_member().is_none() && self.me.is_some() && self.last_hello.elapsed() > Duration::from_millis(1500) {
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

    /// Tests that point `PARLOR_RELAY` at their own local relay must not overlap.
    static RELAY_ENV: Mutex<()> = Mutex::new(());

    fn game() -> GameInfo {
        GameInfo { id: String::new(), core_id: "bumperbash".into(), system_id: String::new(), title: "Bumper Bash".into(), crc: String::new() }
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
        let find = |core: &str, crc: &str, title: &str| Some(GameInfo { id: String::new(), core_id: core.into(), system_id: String::new(), title: title.into(), crc: crc.into() });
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
        let find = |core: &str, crc: &str, title: &str| Some(GameInfo { id: String::new(), core_id: core.into(), system_id: String::new(), title: title.into(), crc: crc.into() });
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
}
