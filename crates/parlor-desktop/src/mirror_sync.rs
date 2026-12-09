// SPDX-License-Identifier: AGPL-3.0-or-later
//! "Sync across platforms": mirrors battery saves, save states and the library list into a folder the player chooses (for example one
//! in Enter Space storage) so Parlor on Apple, Android, Windows or Linux can pick them up. The format and the crypto are the shared
//! `parlor-mirror` crate (docs/MIRROR.md); this file is the desktop side of Apple's `MirrorService`: what is local, what changed
//! since the last agreement, and who wins. Parlor never uploads anything anywhere but the chosen folder, and game files are never
//! mirrored. With a passphrase everything but a small header is encrypted on this computer first.
use parlor_import::library::{now_ms, write_atomic, Paths};
use parlor_mirror::{mirror::Config, FsStorage, Mirror, Op, Outcome, Policy, Put};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::sync::Arc;

const SERVICE: &str = "Parlor mirror passphrase";

#[derive(Clone, Serialize, Deserialize, Debug, PartialEq)]
#[serde(default)]
pub struct MirrorPrefs {
    pub enabled: bool,
    pub folder: String,
    pub sram: bool,
    pub states: bool,
    pub library: bool,
    /// A short id for this computer inside the folder.
    pub device: String,
}

impl Default for MirrorPrefs {
    fn default() -> Self {
        MirrorPrefs { enabled: false, folder: String::new(), sram: true, states: true, library: true, device: String::new() }
    }
}

impl MirrorPrefs {
    pub fn policy(&self) -> Policy {
        Policy {
            include_library: self.library,
            include_sram: self.sram,
            include_settings: false,
            include_skins: false,
            include_auto_state: self.states,
            max_state_slots: if self.states { 3 } else { 0 },
            ..Policy::default()
        }
    }
}

/// A game as the mirror sees it.
#[derive(Clone, Debug)]
pub struct Row {
    pub id: String,
    pub title: String,
    pub system_id: String,
    pub file_name: String,
}

#[derive(Default, Debug, Clone, PartialEq)]
pub struct Report {
    pub pushed: usize,
    pub pulled: usize,
    pub conflicts: usize,
    pub skipped: usize,
    pub items: usize,
    pub known_elsewhere: usize,
    pub devices: Vec<(String, String, i64)>,
    pub encrypted: bool,
    pub error: Option<String>,
}

pub fn save_passphrase(p: &str) -> Result<(), String> {
    keyring::Entry::new(SERVICE, "passphrase").and_then(|e| e.set_password(p)).map_err(|e| e.to_string())
}
pub fn load_passphrase() -> Option<String> {
    keyring::Entry::new(SERVICE, "passphrase").ok()?.get_password().ok().filter(|p| !p.is_empty())
}
pub fn clear_passphrase() {
    if let Ok(e) = keyring::Entry::new(SERVICE, "passphrase") {
        let _ = e.delete_credential();
    }
}

pub fn new_device_id() -> String {
    parlor_import::library::new_uuid().replace('-', "").to_lowercase()[..16].to_string()
}

/// `(item id, local file)` for everything of a game the mirror can carry, in Apple's item grammar.
fn local_items(paths: &Paths, id: &str) -> Vec<(String, PathBuf)> {
    let mut v = vec![(format!("{id}.sram"), paths.srm(id))];
    for n in 1..=3u8 {
        v.push((format!("{id}.slot.{n}"), paths.slot(id, n)));
    }
    v.push((format!("{id}.auto"), paths.auto_state(id)));
    v
}

fn sha256(d: &[u8]) -> String {
    parlor_mirror::mirror::sha256_hex(d)
}

fn mtime_ms(p: &Path) -> i64 {
    std::fs::metadata(p).and_then(|m| m.modified()).ok().and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok()).map(|d| d.as_millis() as i64).unwrap_or(0)
}

#[derive(Default, Serialize, Deserialize)]
struct Ledger {
    /// item id -> hash both sides agreed on at the last sync
    base: BTreeMap<String, String>,
    /// library rows from other platforms (id -> row json), for "games known from other platforms"
    remote_rows: BTreeMap<String, String>,
}

fn ledger_path(paths: &Paths) -> PathBuf {
    paths.dir("Sync").join("mirror-ledger.json")
}

fn load_ledger(paths: &Paths) -> Ledger {
    std::fs::read(ledger_path(paths)).ok().and_then(|b| serde_json::from_slice(&b).ok()).unwrap_or_default()
}

fn row_json(r: &Row) -> Vec<u8> {
    serde_json::to_vec(&serde_json::json!({ "fileName": r.file_name, "id": r.id, "systemID": r.system_id, "title": r.title })).unwrap_or_default()
}

/// What to do with one item, from the three hashes (pure, so it is tested without a folder).
#[derive(Debug, PartialEq, Clone, Copy)]
pub enum Plan {
    Nothing,
    Push,
    Pull,
    /// Both changed since the last agreement: the newer one wins, the loser is kept as a backup.
    Conflict,
}

pub fn plan(local: Option<&str>, remote: Option<&str>, base: Option<&str>) -> Plan {
    match (local, remote) {
        (None, None) => Plan::Nothing,
        (Some(l), None) => if Some(l) == base { Plan::Nothing } else { Plan::Push },
        (None, Some(_)) => Plan::Pull,
        (Some(l), Some(r)) => {
            if l == r {
                Plan::Nothing
            } else if Some(l) == base {
                Plan::Pull
            } else if Some(r) == base {
                Plan::Push
            } else {
                Plan::Conflict
            }
        }
    }
}

/// One sync pass. `busy`: the game being played right now (its files are left alone). Never panics; failures come back in the report.
pub fn sync_pass(paths: &Paths, prefs: &MirrorPrefs, passphrase: Option<String>, rows: &[Row], busy: Option<&str>) -> Report {
    let mut rep = Report::default();
    if prefs.folder.is_empty() {
        rep.error = Some("no folder".into());
        return rep;
    }
    let mut cfg = Config::new(&prefs.device, &device_name(), std::env::consts::OS);
    cfg.passphrase = passphrase.filter(|p| !p.is_empty());
    cfg.policy = prefs.policy();
    let mut m = match Mirror::open(Arc::new(FsStorage::new(&prefs.folder)), cfg) {
        Ok(m) => m,
        Err(e) => {
            rep.error = Some(e.to_string());
            return rep;
        }
    };
    if let Err(e) = m.refresh() {
        rep.error = Some(e.to_string());
        return rep;
    }
    rep.encrypted = m.is_encrypted();
    let mut ledger = load_ledger(paths);
    let known: std::collections::HashSet<&str> = rows.iter().map(|r| r.id.as_str()).collect();
    let pol = prefs.policy();

    // Library rows: published for other platforms; rows from other platforms are only counted.
    if prefs.library {
        for r in rows {
            let item = format!("library.{}", r.id);
            let data = row_json(r);
            let mut p = Put::new(&item, data.clone(), now_ms());
            p.game_title = r.title.clone();
            p.system_id = r.system_id.clone();
            if ledger.base.get(&item).map(|h| h != &sha256(&data)).unwrap_or(true) {
                match m.put_one(p) {
                    Ok(o) => {
                        ledger.base.insert(item, sha256(&data));
                        if matches!(o, Outcome::Written(_)) {
                            rep.pushed += 1;
                        }
                    }
                    Err(e) => rep.error = Some(e.to_string()),
                }
            }
        }
        for h in m.live_heads() {
            if let Some(id) = h.item.strip_prefix("library.") {
                if !known.contains(id) {
                    if let Ok(b) = m.read_blob(h) {
                        ledger.remote_rows.insert(id.to_string(), String::from_utf8_lossy(&b).into_owned());
                    }
                }
            }
        }
        ledger.remote_rows.retain(|id, _| !known.contains(id.as_str()));
        rep.known_elsewhere = ledger.remote_rows.len();
    }

    // Saves and states.
    let mut items: Vec<(String, PathBuf, String)> = vec![]; // (item, local file, game id)
    for r in rows {
        for (item, path) in local_items(paths, &r.id) {
            items.push((item, path, r.id.clone()));
        }
    }
    // Items another platform has for a game we also have, but no local file yet.
    let have: std::collections::HashSet<String> = items.iter().map(|(i, _, _)| i.clone()).collect();
    for h in m.live_heads() {
        if have.contains(&h.item) || h.item.starts_with("library.") || h.item.starts_with("settings.") || h.item.starts_with("skin.") {
            continue;
        }
        let gid = h.item.split('.').next().unwrap_or("");
        if known.contains(gid) {
            let path = local_items(paths, gid).into_iter().find(|(i, _)| i == &h.item).map(|(_, p)| p);
            if let Some(p) = path {
                items.push((h.item.clone(), p, gid.to_string()));
            }
        }
    }
    for (item, path, gid) in items {
        if Some(gid.as_str()) == busy {
            rep.skipped += 1;
            continue;
        }
        if matches!(pol.decide(&item, 0), parlor_mirror::Decision::Deny(_)) {
            rep.skipped += 1;
            continue;
        }
        let local = std::fs::read(&path).ok();
        let local_hash = local.as_ref().map(|d| sha256(d));
        let head = m.head(&item).filter(|h| h.op == Op::Put).cloned();
        let remote_hash = head.as_ref().map(|h| h.hash.clone());
        let base = ledger.base.get(&item).cloned();
        let mut act = plan(local_hash.as_deref(), remote_hash.as_deref(), base.as_deref());
        if act == Plan::Conflict {
            rep.conflicts += 1;
            let remote_newer = head.as_ref().map(|h| h.modified_ms > mtime_ms(&path)).unwrap_or(false);
            if remote_newer {
                // The local file is kept beside the other platform's, never silently lost.
                if let Some(d) = &local {
                    let _ = write_atomic(&paths.dir("Backups").join(format!("mirror-{}-{}", now_ms(), item)), d);
                }
                act = Plan::Pull;
            } else {
                act = Plan::Push;
            }
        }
        match act {
            Plan::Nothing => {
                if let Some(h) = local_hash.or(remote_hash) {
                    ledger.base.insert(item, h);
                }
            }
            Plan::Push => {
                let Some(d) = local else { continue };
                let mut p = Put::new(&item, d.clone(), mtime_ms(&path));
                if let Some(r) = rows.iter().find(|r| r.id == gid) {
                    p.game_title = r.title.clone();
                    p.system_id = r.system_id.clone();
                }
                match m.put_one(p) {
                    Ok(o) => {
                        ledger.base.insert(item, sha256(&d));
                        if matches!(o, Outcome::Written(_)) {
                            rep.pushed += 1;
                        }
                    }
                    Err(e) => rep.error = Some(e.to_string()),
                }
            }
            Plan::Pull => {
                let Some(h) = head else { continue };
                match m.read_blob(&h) {
                    Ok(bytes) => {
                        if let Some(d) = &local {
                            let _ = write_atomic(&paths.dir("Backups").join(format!("mirror-{}-{}", now_ms(), item)), d);
                        }
                        if let Some(dir) = path.parent() {
                            let _ = std::fs::create_dir_all(dir);
                        }
                        if write_atomic(&path, &bytes).is_ok() {
                            ledger.base.insert(item, sha256(&bytes));
                            rep.pulled += 1;
                        }
                    }
                    Err(e) => rep.error = Some(e.to_string()),
                }
            }
            Plan::Conflict => {}
        }
    }
    if let Ok(b) = serde_json::to_vec(&ledger) {
        let _ = write_atomic(&ledger_path(paths), &b);
    }
    let _ = m.compact();
    rep.items = m.live_heads().len();
    rep.devices = m.devices().into_values().map(|d| (d.name, d.platform, d.last_written_ms)).collect();
    rep.devices.sort_by(|a, b| b.2.cmp(&a.2));
    rep
}

fn device_name() -> String {
    std::env::var("COMPUTERNAME").or_else(|_| std::env::var("HOSTNAME")).unwrap_or_else(|_| "Computer".into())
}

// ---- the app side: a worker thread per pass, every five minutes and after a game ----

use crate::app::App;
use std::sync::mpsc::{channel, Receiver};
use std::time::{Duration, Instant};

pub struct Job {
    rx: Receiver<Report>,
}

pub struct State {
    pub job: Option<Job>,
    pub last: Option<Instant>,
    pub report: Option<Report>,
    /// A game just ended or settings changed: run soon.
    pub due: bool,
    pub passphrase_input: String,
    pub encrypted_hint: Option<bool>,
}

impl Default for State {
    fn default() -> State {
        State { job: None, last: None, report: None, due: false, passphrase_input: String::new(), encrypted_hint: None }
    }
}

impl App {
    pub fn mirror_rows(&self) -> Vec<Row> {
        self.lib.games.iter().filter(|g| !g.is_native()).map(|g| Row { id: g.id.clone(), title: g.title.clone(), system_id: g.system_id.clone(), file_name: g.file_name.clone() }).collect()
    }

    pub fn mirror_now(&mut self) {
        if self.mirror.job.is_some() || !self.prefs.mirror.enabled || self.prefs.mirror.folder.is_empty() {
            return;
        }
        if self.prefs.mirror.device.is_empty() {
            self.prefs.mirror.device = new_device_id();
            self.save_prefs();
        }
        let (paths, prefs, rows) = (self.paths.clone(), self.prefs.mirror.clone(), self.mirror_rows());
        let busy = self.playing.as_ref().map(|p| p.game_id.clone());
        let (tx, rx) = channel();
        std::thread::spawn(move || {
            let _ = tx.send(sync_pass(&paths, &prefs, load_passphrase(), &rows, busy.as_deref()));
        });
        self.mirror.job = Some(Job { rx });
        self.mirror.due = false;
    }

    /// Called every frame: collects a finished pass and starts the next one when it is time.
    pub fn poll_mirror(&mut self) {
        if let Some(j) = &self.mirror.job {
            if let Ok(r) = j.rx.try_recv() {
                self.mirror.job = None;
                self.mirror.last = Some(Instant::now());
                if r.pulled > 0 {
                    // The pulled saves are on disk; cached last frames and covers do not depend on them.
                    self.say(crate::i18n::fill("Synced: {n} items brought in from other devices", &[("n", &r.pulled.to_string())]));
                }
                self.mirror.report = Some(r);
            }
        }
        let p = &self.prefs.mirror;
        if !p.enabled || p.folder.is_empty() || self.mirror.job.is_some() {
            return;
        }
        let due = self.mirror.due || self.mirror.last.map(|t| t.elapsed() > Duration::from_secs(300)).unwrap_or(true);
        // A game being played is left alone until it ends (finish_play marks it due).
        if due && self.playing.is_none() {
            self.mirror_now();
        }
    }

    pub fn mirror_forget(&mut self) {
        self.prefs.mirror = MirrorPrefs { sram: self.prefs.mirror.sram, states: self.prefs.mirror.states, library: self.prefs.mirror.library, device: self.prefs.mirror.device.clone(), ..Default::default() };
        clear_passphrase();
        self.mirror.report = None;
        self.mirror.last = None;
        self.save_prefs();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_plan_follows_the_three_hashes() {
        assert_eq!(plan(None, None, None), Plan::Nothing);
        assert_eq!(plan(Some("a"), None, None), Plan::Push);
        assert_eq!(plan(Some("a"), None, Some("a")), Plan::Nothing);
        assert_eq!(plan(None, Some("b"), None), Plan::Pull);
        assert_eq!(plan(Some("a"), Some("a"), None), Plan::Nothing);
        assert_eq!(plan(Some("a"), Some("b"), Some("a")), Plan::Pull);
        assert_eq!(plan(Some("a"), Some("b"), Some("b")), Plan::Push);
        assert_eq!(plan(Some("a"), Some("b"), Some("c")), Plan::Conflict);
        assert_eq!(plan(Some("a"), Some("b"), None), Plan::Conflict);
    }

    #[test]
    fn the_default_policy_never_carries_game_files_or_settings() {
        let p = MirrorPrefs::default().policy();
        assert!(matches!(p.decide("rom.abc", 10), parlor_mirror::Decision::Deny(_)));
        assert!(matches!(p.decide("settings.x", 10), parlor_mirror::Decision::Deny(_)));
        assert!(matches!(p.decide("G.sram", 10), parlor_mirror::Decision::Allow));
        assert!(matches!(p.decide("G.slot.3", 10), parlor_mirror::Decision::Allow));
        assert!(matches!(p.decide("G.slot.4", 10), parlor_mirror::Decision::Deny(_)));
        let off = MirrorPrefs { states: false, ..Default::default() }.policy();
        assert!(matches!(off.decide("G.slot.1", 10), parlor_mirror::Decision::Deny(_)));
    }

    fn tmp(name: &str) -> PathBuf {
        let d = std::env::temp_dir().join(format!("parlor-mirror-{name}-{}-{}", std::process::id(), now_ms()));
        std::fs::create_dir_all(&d).unwrap();
        d
    }

    fn rows(id: &str) -> Vec<Row> {
        vec![Row { id: id.into(), title: "Test Game".into(), system_id: "nes".into(), file_name: "x.nes".into() }]
    }

    #[test]
    fn a_save_travels_from_one_computer_to_another_and_edits_come_back() {
        let folder = tmp("folder");
        let (a_root, b_root) = (tmp("a"), tmp("b"));
        let (a, b) = (Paths::new(&a_root), Paths::new(&b_root));
        let id = "11111111-2222-3333-4444-555555555555";
        let prefs = |dev: &str| MirrorPrefs { enabled: true, folder: folder.to_string_lossy().into_owned(), device: dev.into(), ..Default::default() };
        // A has a battery save and a state; B has the game but no files.
        std::fs::write(a.srm(id), b"A-save-1").unwrap();
        std::fs::create_dir_all(a.state_dir(id)).unwrap();
        std::fs::write(a.slot(id, 1), b"A-state-1").unwrap();
        let ra = sync_pass(&a, &prefs("aaaaaaaaaaaaaaaa"), Some("pw".into()), &rows(id), None);
        assert!(ra.error.is_none(), "{:?}", ra.error);
        assert_eq!(ra.pushed, 3, "two files and the library row");
        assert!(ra.encrypted);
        let rb = sync_pass(&b, &prefs("bbbbbbbbbbbbbbbb"), Some("pw".into()), &rows(id), None);
        assert!(rb.error.is_none(), "{:?}", rb.error);
        assert_eq!(rb.pulled, 2);
        assert_eq!(std::fs::read(b.srm(id)).unwrap(), b"A-save-1");
        assert_eq!(std::fs::read(b.slot(id, 1)).unwrap(), b"A-state-1");
        // B plays on and saves again; A picks it up and keeps nothing stale.
        std::fs::write(b.srm(id), b"B-save-2").unwrap();
        let rb2 = sync_pass(&b, &prefs("bbbbbbbbbbbbbbbb"), Some("pw".into()), &rows(id), None);
        assert_eq!(rb2.pushed, 1);
        let ra2 = sync_pass(&a, &prefs("aaaaaaaaaaaaaaaa"), Some("pw".into()), &rows(id), None);
        assert_eq!(ra2.pulled, 1);
        assert_eq!(std::fs::read(a.srm(id)).unwrap(), b"B-save-2");
        assert_eq!(ra2.conflicts, 0);
        // Nothing changed: a quiet pass.
        let quiet = sync_pass(&a, &prefs("aaaaaaaaaaaaaaaa"), Some("pw".into()), &rows(id), None);
        assert_eq!((quiet.pushed, quiet.pulled), (0, 0));
        for d in [folder, a_root, b_root] {
            let _ = std::fs::remove_dir_all(d);
        }
    }

    #[test]
    fn the_wrong_passphrase_is_refused_and_the_game_being_played_is_left_alone() {
        let folder = tmp("folder2");
        let (a_root, b_root) = (tmp("a2"), tmp("b2"));
        let (a, b) = (Paths::new(&a_root), Paths::new(&b_root));
        let id = "99999999-2222-3333-4444-555555555555";
        let prefs = |dev: &str| MirrorPrefs { enabled: true, folder: folder.to_string_lossy().into_owned(), device: dev.into(), ..Default::default() };
        std::fs::write(a.srm(id), b"secret save").unwrap();
        assert!(sync_pass(&a, &prefs("aaaaaaaaaaaaaaaa"), Some("right".into()), &rows(id), None).error.is_none());
        let bad = sync_pass(&b, &prefs("bbbbbbbbbbbbbbbb"), Some("wrong".into()), &rows(id), None);
        assert!(bad.error.is_some());
        assert!(!b.srm(id).exists());
        // Playing that very game on B: its files are not touched.
        let busy = sync_pass(&b, &prefs("bbbbbbbbbbbbbbbb"), Some("right".into()), &rows(id), Some(id));
        assert!(busy.error.is_none(), "{:?}", busy.error);
        assert!(!b.srm(id).exists());
        assert!(busy.skipped > 0);
        for d in [folder, a_root, b_root] {
            let _ = std::fs::remove_dir_all(d);
        }
    }

    #[test]
    fn a_conflict_keeps_the_losing_copy_as_a_backup() {
        let folder = tmp("folder3");
        let (a_root, b_root) = (tmp("a3"), tmp("b3"));
        let (a, b) = (Paths::new(&a_root), Paths::new(&b_root));
        let id = "77777777-2222-3333-4444-555555555555";
        let prefs = |dev: &str| MirrorPrefs { enabled: true, folder: folder.to_string_lossy().into_owned(), device: dev.into(), ..Default::default() };
        std::fs::write(a.srm(id), b"v1").unwrap();
        sync_pass(&a, &prefs("aaaaaaaaaaaaaaaa"), None, &rows(id), None);
        sync_pass(&b, &prefs("bbbbbbbbbbbbbbbb"), None, &rows(id), None);
        // Both edit while apart.
        std::fs::write(a.srm(id), b"from-a").unwrap();
        std::fs::write(b.srm(id), b"from-b").unwrap();
        sync_pass(&a, &prefs("aaaaaaaaaaaaaaaa"), None, &rows(id), None);
        let rb = sync_pass(&b, &prefs("bbbbbbbbbbbbbbbb"), None, &rows(id), None);
        assert_eq!(rb.conflicts, 1);
        // B's file is either the winner or a backup of it exists; nothing is lost.
        let backups: Vec<_> = std::fs::read_dir(b.dir("Backups")).map(|r| r.flatten().collect()).unwrap_or_default();
        let kept_b = std::fs::read(b.srm(id)).unwrap() == b"from-b" || !backups.is_empty();
        assert!(kept_b);
        for d in [folder, a_root, b_root] {
            let _ = std::fs::remove_dir_all(d);
        }
    }
}
