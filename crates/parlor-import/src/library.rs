// SPDX-License-Identifier: AGPL-3.0-or-later
//! The library on disk. The folder layout is the one Apple and Android use, so a mirror folder (docs/MIRROR.md) is portable:
//!
//! ```text
//! <root>/ROMs/<id8>-<file>            one file per game, or ROMs/<id8>-<title>/ for a disc game (cue, bins, m3u)
//! <root>/Covers/<name>.png|jpg        covers; the bundled one for a starter game is starter-<id>.png
//! <root>/Saves/<GAME-UUID>.srm        battery save (and .alt.srm for a diverged copy)
//! <root>/States/<GAME-UUID>/slotN.state, auto.state, lastframe.jpg
//! <root>/Databases, System/           identification lists and the cores' system files
//! <root>/library.json                 the library rows (the Apple app keeps them in SwiftData; this is the same fields as JSON)
//! ```
//! Game UUIDs are upper-case, exactly as `UUID.uuidString` writes them, so item ids (`<UUID>.sram`, `<UUID>.slot.N`, `<UUID>.auto`)
//! are the same strings on every platform.
use serde::{Deserialize, Serialize};
use std::collections::hash_map::RandomState;
use std::hash::{BuildHasher, Hasher};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};

#[derive(Debug, Clone)]
pub struct Paths {
    pub root: PathBuf,
}

impl Paths {
    pub fn new(root: impl Into<PathBuf>) -> Paths {
        let p = Paths { root: root.into() };
        let _ = std::fs::create_dir_all(&p.root);
        p
    }
    /// `PARLOR_DATA_ROOT`, else `%LOCALAPPDATA%\Parlor` (Windows), `$XDG_DATA_HOME/parlor` or `~/.local/share/parlor` (Linux),
    /// `~/Library/Application Support/Parlor` (macOS, for development).
    pub fn default_root() -> PathBuf {
        if let Ok(r) = std::env::var("PARLOR_DATA_ROOT") {
            if !r.is_empty() {
                return PathBuf::from(r);
            }
        }
        let home = || std::env::var_os("HOME").map(PathBuf::from).unwrap_or_else(std::env::temp_dir);
        if cfg!(windows) {
            std::env::var_os("LOCALAPPDATA").map(|p| PathBuf::from(p).join("Parlor")).unwrap_or_else(|| home().join("Parlor"))
        } else if cfg!(target_os = "macos") {
            home().join("Library/Application Support/Parlor")
        } else {
            std::env::var_os("XDG_DATA_HOME").filter(|v| !v.is_empty()).map(|p| PathBuf::from(p).join("parlor")).unwrap_or_else(|| home().join(".local/share/parlor"))
        }
    }
    pub fn dir(&self, name: &str) -> PathBuf {
        let d = self.root.join(name);
        let _ = std::fs::create_dir_all(&d);
        d
    }
    pub fn roms(&self) -> PathBuf {
        self.dir("ROMs")
    }
    pub fn covers(&self) -> PathBuf {
        self.dir("Covers")
    }
    pub fn saves(&self) -> PathBuf {
        self.dir("Saves")
    }
    pub fn states(&self) -> PathBuf {
        self.dir("States")
    }
    pub fn databases(&self) -> PathBuf {
        self.dir("Databases")
    }
    pub fn system(&self) -> PathBuf {
        self.dir("System")
    }
    pub fn staging(&self) -> PathBuf {
        self.dir("Staging")
    }
    pub fn state_dir(&self, game_id: &str) -> PathBuf {
        self.dir(&format!("States/{game_id}"))
    }
    pub fn srm(&self, game_id: &str) -> PathBuf {
        self.saves().join(format!("{game_id}.srm"))
    }
    pub fn slot(&self, game_id: &str, n: u8) -> PathBuf {
        self.state_dir(game_id).join(format!("slot{n}.state"))
    }
    pub fn auto_state(&self, game_id: &str) -> PathBuf {
        self.state_dir(game_id).join("auto.state")
    }
    pub fn last_frame(&self, game_id: &str) -> PathBuf {
        self.state_dir(game_id).join("lastframe.jpg")
    }
    pub fn library_file(&self) -> PathBuf {
        self.root.join("library.json")
    }
}

static COUNTER: AtomicU64 = AtomicU64::new(1);

/// A random (v4) UUID in the upper-case form `UUID.uuidString` writes.
pub fn new_uuid() -> String {
    let rs = RandomState::new();
    let mut bytes = [0u8; 16];
    for half in 0..2 {
        let mut h = rs.build_hasher();
        h.write_u64(COUNTER.fetch_add(1, Ordering::Relaxed));
        h.write_u128(std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_nanos()).unwrap_or(0));
        h.write_u32(std::process::id());
        bytes[half * 8..half * 8 + 8].copy_from_slice(&h.finish().to_le_bytes());
    }
    bytes[6] = (bytes[6] & 0x0F) | 0x40;
    bytes[8] = (bytes[8] & 0x3F) | 0x80;
    let h: Vec<String> = bytes.iter().map(|b| format!("{b:02X}")).collect();
    format!("{}-{}-{}-{}-{}", h[0..4].concat(), h[4..6].concat(), h[6..8].concat(), h[8..10].concat(), h[10..16].concat())
}

pub fn now_ms() -> i64 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_millis() as i64).unwrap_or(0)
}

/// One library entry. The same fields as the Apple `Game` model; dates are Unix milliseconds.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase", default)]
pub struct Game {
    pub id: String,
    pub title: String,
    #[serde(rename = "systemID")]
    pub system_id: String,
    /// File name inside ROMs (empty for no-content originals).
    pub file_name: String,
    pub crc32: String,
    pub size_bytes: u64,
    pub added_at: i64,
    pub last_played_at: Option<i64>,
    pub play_seconds: f64,
    pub is_favorite: bool,
    pub release_year: Option<i32>,
    pub publisher: String,
    pub genre: String,
    pub notes: String,
    pub region: String,
    pub database_title: String,
    pub identified: bool,
    pub cover_file_name: String,
    pub cover_is_custom: bool,
    pub identity_pinned: bool,
    /// Preferred core id, empty = the system's default. Always set for Parlor's own (no-content) games.
    pub core_override: String,
    /// Shelf the game belongs to ("arcade" = Parlor Arcade).
    pub collection: String,
    #[serde(rename = "starterID")]
    pub starter_id: String,
    pub license: String,
    pub credit: String,
    #[serde(rename = "sourceURL")]
    pub source_url: String,
    /// SHA-1 of the decoded content for CHD discs, empty otherwise.
    pub sha1: String,
    /// Folder under ROMs holding a disc game's files (empty for single-file games).
    pub rom_folder: String,
    /// Number of discs (0 or 1 = single disc). More than one means `file_name` is an .m3u playlist.
    pub disc_count: u32,
}

impl Default for Game {
    fn default() -> Self {
        Game {
            id: String::new(),
            title: String::new(),
            system_id: String::new(),
            file_name: String::new(),
            crc32: String::new(),
            size_bytes: 0,
            added_at: 0,
            last_played_at: None,
            play_seconds: 0.0,
            is_favorite: false,
            release_year: None,
            publisher: String::new(),
            genre: String::new(),
            notes: String::new(),
            region: String::new(),
            database_title: String::new(),
            identified: false,
            cover_file_name: String::new(),
            cover_is_custom: false,
            identity_pinned: false,
            core_override: String::new(),
            collection: String::new(),
            starter_id: String::new(),
            license: String::new(),
            credit: String::new(),
            source_url: String::new(),
            sha1: String::new(),
            rom_folder: String::new(),
            disc_count: 0,
        }
    }
}

pub const COLLECTION_ARCADE: &str = "arcade";
/// The id Parlor's own no-content games keep (they are a collection, not a system).
pub const NATIVE_SYSTEM: &str = "parlor";

impl Game {
    pub fn new(title: &str, system_id: &str, file_name: &str) -> Game {
        Game { id: new_uuid(), title: title.into(), system_id: system_id.into(), file_name: file_name.into(), added_at: now_ms(), ..Game::default() }
    }
    pub fn is_native(&self) -> bool {
        self.system_id == NATIVE_SYSTEM
    }
    pub fn is_arcade(&self) -> bool {
        self.collection == COLLECTION_ARCADE
    }
    pub fn is_multi_disc(&self) -> bool {
        self.disc_count > 1
    }
    /// Key for duplicate detection: the CHD SHA-1 when there is one, else the CRC-32.
    pub fn identity_key(&self) -> String {
        format!("{}|{}", if self.sha1.is_empty() { &self.crc32 } else { &self.sha1 }, self.system_id)
    }
    pub fn rom_path(&self, p: &Paths) -> Option<PathBuf> {
        (!self.file_name.is_empty()).then(|| p.roms().join(&self.file_name))
    }
    /// Everything that must be removed with the game.
    pub fn storage_path(&self, p: &Paths) -> Option<PathBuf> {
        if self.rom_folder.is_empty() {
            self.rom_path(p)
        } else {
            Some(p.roms().join(&self.rom_folder))
        }
    }
    pub fn cover_path(&self, p: &Paths) -> Option<PathBuf> {
        (!self.cover_file_name.is_empty()).then(|| p.covers().join(&self.cover_file_name))
    }
    /// The core that plays it: the override, else the system's default.
    pub fn core_id(&self) -> String {
        if !self.core_override.is_empty() {
            return self.core_override.clone();
        }
        crate::systems::system(&self.system_id).map(|s| s.default_core.clone()).unwrap_or_default()
    }
    pub fn sort_title(&self) -> String {
        let t = self.title.to_lowercase();
        t.strip_prefix("the ").map(|s| s.to_string()).unwrap_or(t)
    }
}

#[derive(Serialize, Deserialize, Default)]
struct File {
    version: u32,
    games: Vec<Game>,
}

/// The library rows, kept in `library.json`, written atomically (temp file then rename).
pub struct Library {
    pub paths: Paths,
    pub games: Vec<Game>,
}

impl Library {
    pub fn load(paths: Paths) -> Library {
        let games = std::fs::read(paths.library_file()).ok().and_then(|b| serde_json::from_slice::<File>(&b).ok()).map(|f| f.games).unwrap_or_default();
        Library { paths, games }
    }
    pub fn save(&self) -> std::io::Result<()> {
        let f = File { version: 1, games: self.games.clone() };
        let bytes = serde_json::to_vec_pretty(&f).map_err(|e| std::io::Error::new(std::io::ErrorKind::Other, e))?;
        write_atomic(&self.paths.library_file(), &bytes)
    }
    pub fn get(&self, id: &str) -> Option<&Game> {
        self.games.iter().find(|g| g.id == id)
    }
    pub fn get_mut(&mut self, id: &str) -> Option<&mut Game> {
        self.games.iter_mut().find(|g| g.id == id)
    }
    pub fn identity_keys(&self) -> std::collections::HashSet<String> {
        self.games.iter().map(|g| g.identity_key()).collect()
    }
    /// Removes the game, its files (ROM or disc folder, save, states) and its cover (unless it is the bundled one).
    pub fn delete(&mut self, id: &str) {
        let Some(i) = self.games.iter().position(|g| g.id == id) else { return };
        let g = self.games.remove(i);
        if let Some(p) = g.storage_path(&self.paths) {
            if p.is_dir() {
                let _ = std::fs::remove_dir_all(&p);
            } else {
                let _ = std::fs::remove_file(&p);
            }
        }
        let _ = std::fs::remove_file(self.paths.srm(&g.id));
        let _ = std::fs::remove_dir_all(self.paths.states().join(&g.id));
        if let Some(c) = g.cover_path(&self.paths) {
            let bundled = !g.starter_id.is_empty() && g.cover_file_name == format!("starter-{}.png", g.starter_id);
            if !bundled {
                let _ = std::fs::remove_file(c);
            }
        }
        let _ = self.save();
    }
}

pub fn write_atomic(path: &Path, bytes: &[u8]) -> std::io::Result<()> {
    let tmp = path.with_extension(format!("tmp-{}", std::process::id()));
    std::fs::write(&tmp, bytes)?;
    std::fs::rename(&tmp, path).or_else(|_| {
        // Windows will not rename over an open or existing file in some cases: remove, then rename.
        let _ = std::fs::remove_file(path);
        std::fs::rename(&tmp, path)
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::zip::tests_support::tmp;

    #[test]
    fn uuids_look_like_uuid_strings_and_do_not_repeat() {
        let a = new_uuid();
        assert_eq!(a.len(), 36);
        assert_eq!(a.chars().filter(|c| *c == '-').count(), 4);
        assert_eq!(&a[14..15], "4");
        assert_ne!(a, new_uuid());
        assert_eq!(a, a.to_uppercase());
    }

    #[test]
    fn library_round_trip_layout_and_delete() {
        let t = tmp("lib");
        let paths = Paths::new(&t);
        let mut lib = Library::load(paths.clone());
        let mut g = Game::new("Robot", "nes", "ABCD1234-robot.nes");
        g.crc32 = "DEADBEEF".into();
        std::fs::write(paths.roms().join(&g.file_name), b"x").unwrap();
        std::fs::write(paths.srm(&g.id), b"s").unwrap();
        std::fs::write(paths.slot(&g.id, 2), b"state").unwrap();
        let id = g.id.clone();
        lib.games.push(g);
        lib.save().unwrap();
        let again = Library::load(paths.clone());
        assert_eq!(again.games.len(), 1);
        assert_eq!(again.games[0].identity_key(), "DEADBEEF|nes");
        assert!(paths.slot(&id, 2).ends_with(format!("States/{id}/slot2.state")));
        let json = std::fs::read_to_string(paths.library_file()).unwrap();
        assert!(json.contains("\"systemID\"") && json.contains("\"fileName\""));
        let mut lib = again;
        lib.delete(&id);
        assert!(lib.games.is_empty());
        assert!(!paths.roms().join("ABCD1234-robot.nes").exists());
        assert!(!paths.srm(&id).exists());
        assert!(!paths.states().join(&id).exists());
    }

    #[test]
    fn core_defaults_to_the_systems_core() {
        assert_eq!(Game::new("a", "gbc", "x.gbc").core_id(), "mgba");
        let mut g = Game::new("a", "parlor", "");
        g.core_override = "bumperbash".into();
        assert_eq!(g.core_id(), "bumperbash");
        assert_eq!(Game::new("The Thing", "nes", "").sort_title(), "thing");
    }
}
