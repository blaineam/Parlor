// SPDX-License-Identifier: AGPL-3.0-or-later
//! "Identify" and "Fetch artwork" for one game, on the player's request only: the libretro-database list for the game's system is
//! downloaded once and cached under `Databases/`, the game is matched by SHA-1, CRC-32 or file name, and box art comes from the
//! community libretro-thumbnails project. Nothing is bundled, re-hosted or sent anywhere but those two public hosts, and no
//! game data leaves the computer: only the title the list names is asked for.
use crate::app::App;
use crate::http;
use parlor_import::identify::{self, DatEntry, Index};
use parlor_import::library::{new_uuid, write_atomic, Paths};
use parlor_import::Game;
use std::sync::mpsc::{channel, Receiver};

const UA: &str = "Parlor (game identification, user-initiated)";

pub enum Outcome {
    Identified(DatEntry),
    NotFound,
    NoDatabase,
    Offline(String),
    Art { png: Vec<u8> },
    NoArt,
    ArtOffline(String),
}

pub struct Job {
    pub game_id: String,
    pub rx: Receiver<Outcome>,
    /// Fetch artwork right after a successful identification.
    pub then_art: bool,
}

/// The cached or freshly downloaded list for a system, or why there is none.
fn load_index(paths: &Paths, db: &str, download: bool) -> Result<Index, Outcome> {
    if db.is_empty() {
        return Err(Outcome::NoDatabase);
    }
    let file = paths.dir("Databases").join(format!("{db}.dat"));
    let read = |p: &std::path::Path| -> Option<Index> {
        let b = std::fs::read(p).ok()?;
        let text = String::from_utf8(b.clone()).unwrap_or_else(|_| b.iter().map(|&c| c as char).collect());
        let idx = Index::new(identify::parse_dat(&text));
        (!idx.is_empty()).then_some(idx)
    };
    if let Some(i) = read(&file) {
        return Ok(i);
    }
    if !download {
        return Err(Outcome::NotFound);
    }
    let mut last = String::from("no list for this system");
    for folder in identify::DAT_FOLDERS {
        match http::get_big(&identify::dat_url(folder, db), UA, 96 << 20, 90) {
            Ok((200, body)) => {
                let _ = write_atomic(&file, &body);
                return match read(&file) {
                    Some(i) => Ok(i),
                    None => {
                        let _ = std::fs::remove_file(&file);
                        Err(Outcome::Offline("the downloaded list could not be read".into()))
                    }
                };
            }
            Ok((404, _)) => continue,
            Ok((s, _)) => last = format!("server answered {s}"),
            Err(e) => return Err(Outcome::Offline(e)),
        }
    }
    Err(Outcome::Offline(last))
}

fn do_identify(paths: &Paths, g: &Game, db: &str) -> Outcome {
    let idx = match load_index(paths, db, true) {
        Ok(i) => i,
        Err(o) => return o,
    };
    match idx.find(&g.sha1, &g.crc32, "", &g.file_name) {
        Some(m) => Outcome::Identified(m.entry),
        None => Outcome::NotFound,
    }
}

fn do_art(paths: &Paths, g: &Game, db: &str) -> Outcome {
    let mut names = vec![g.database_title.clone()];
    if let Ok(idx) = load_index(paths, db, false) {
        names.extend(idx.siblings(&g.database_title).into_iter().take(4).map(|e| e.name.clone()));
    }
    let mut errors = 0;
    let mut last_err = String::new();
    for kind in identify::THUMBNAIL_KINDS {
        for name in &names {
            for url in identify::thumbnail_urls(db, name, kind) {
                match http::get(&url, UA) {
                    Ok((200, body)) if identify::is_png(&body) => return Outcome::Art { png: body },
                    Ok(_) => errors = 0,
                    Err(e) => {
                        errors += 1;
                        last_err = e;
                        if errors >= 2 {
                            return Outcome::ArtOffline(last_err);
                        }
                    }
                }
            }
        }
    }
    if !last_err.is_empty() {
        return Outcome::ArtOffline(last_err);
    }
    Outcome::NoArt
}

/// Pure decision: what a lookup may do to a game's cover. A cover the player chose, or a starter game's own, is never replaced.
pub fn may_replace_cover(g: &Game) -> bool {
    !g.cover_is_custom && g.starter_id.is_empty()
}

impl App {
    pub fn identify_busy(&self) -> bool {
        self.ident.is_some()
    }

    /// `art_only`: only fetch the picture for an already identified game.
    pub fn start_identify(&mut self, game_id: &str, art_only: bool) {
        let t = crate::i18n::tr;
        if self.ident.is_some() {
            return;
        }
        let Some(g) = self.lib.get(game_id).cloned() else { return };
        let db = parlor_import::systems::system(&g.system_id).map(|s| s.hash_database.clone()).unwrap_or_default();
        if art_only && !may_replace_cover(&g) {
            self.say(if g.cover_is_custom { t("You chose this cover yourself, so it was left as it is") } else { t("This game's own artwork ships with it, so it was left as it is") });
            return;
        }
        if art_only && g.database_title.is_empty() {
            self.say(t("Identify the game first, so there is a title to look up"));
            return;
        }
        let paths = self.paths.clone();
        let (tx, rx) = channel();
        std::thread::spawn(move || {
            let _ = tx.send(if art_only { do_art(&paths, &g, &db) } else { do_identify(&paths, &g, &db) });
        });
        self.ident = Some(Job { game_id: game_id.to_string(), rx, then_art: !art_only });
        self.say(if art_only { t("Fetching artwork\u{2026}") } else { t("Identifying\u{2026}") });
    }

    /// Applies a finished lookup. Called every frame.
    pub fn poll_identify(&mut self) {
        let t = crate::i18n::tr;
        let Some(job) = &self.ident else { return };
        let Ok(out) = job.rx.try_recv() else { return };
        let (id, then_art) = (job.game_id.clone(), job.then_art);
        self.ident = None;
        match out {
            Outcome::Identified(e) => {
                if let Some(g) = self.lib.get_mut(&id) {
                    let orig_name = g.file_name.get(9..).filter(|_| g.file_name.as_bytes().get(8) == Some(&b'-')).unwrap_or(&g.file_name).to_string();
                    let previous_auto = g.title.is_empty() || g.title == parlor_import::title::display_title(&g.database_title) || g.title == parlor_import::title::from_file_name(&orig_name);
                    g.database_title = e.name.clone();
                    g.identified = true;
                    if !e.region_label().is_empty() {
                        g.region = e.region_label();
                    }
                    if g.release_year.is_none() {
                        g.release_year = e.year();
                    }
                    // Only a title the player did not edit is replaced (Apple's `keepManualTitle`).
                    if !g.identity_pinned && previous_auto {
                        g.title = parlor_import::title::display_title(&e.name);
                    }
                }
                let _ = self.lib.save();
                self.say(crate::i18n::fill("Identified as {name}", &[("name", &e.name)]));
                if then_art {
                    self.start_identify(&id, true);
                }
            }
            Outcome::NotFound => self.say(t("Not found in the game database")),
            Outcome::NoDatabase => self.say(t("No game database covers this system")),
            Outcome::Offline(why) => self.say(crate::i18n::fill("Could not reach the game database: {why}", &[("why", &why)])),
            Outcome::Art { png } => {
                let name = format!("{id}-{}.png", &new_uuid()[..6].to_lowercase());
                let covers = self.paths.covers();
                let _ = std::fs::create_dir_all(&covers);
                if write_atomic(&covers.join(&name), &png).is_ok() {
                    if let Some(g) = self.lib.get_mut(&id) {
                        if may_replace_cover(g) {
                            let old = std::mem::replace(&mut g.cover_file_name, name);
                            if !old.is_empty() && old.starts_with(&id) {
                                let _ = std::fs::remove_file(covers.join(old));
                            }
                        }
                    }
                    let _ = self.lib.save();
                    self.covers.clear();
                    self.say(t("Artwork added"));
                } else {
                    self.say(t("Could not save the picture"));
                }
            }
            Outcome::NoArt => self.say(t("The artwork project has no picture for this title")),
            Outcome::ArtOffline(why) => self.say(crate::i18n::fill("Could not reach the artwork server: {why}", &[("why", &why)])),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_chosen_or_bundled_cover_is_never_replaced() {
        let mut g = Game::new("T", "nes", "x.nes");
        assert!(may_replace_cover(&g));
        g.cover_is_custom = true;
        assert!(!may_replace_cover(&g));
        g.cover_is_custom = false;
        g.starter_id = "robotfindskitten".into();
        assert!(!may_replace_cover(&g));
    }

    #[test]
    fn an_unknown_system_has_no_database() {
        let dir = std::env::temp_dir().join(format!("parlor-ident-{}", std::process::id()));
        let paths = Paths::new(dir.clone());
        assert!(matches!(load_index(&paths, "", true), Err(Outcome::NoDatabase)));
        // Nothing cached and no download allowed: reported as not found, no network touched.
        assert!(matches!(load_index(&paths, "Nintendo - Nintendo Entertainment System", false), Err(Outcome::NotFound)));
        let _ = std::fs::remove_dir_all(dir);
    }

    #[test]
    fn a_cached_list_identifies_by_crc_without_the_network() {
        let dir = std::env::temp_dir().join(format!("parlor-ident2-{}", std::process::id()));
        let paths = Paths::new(dir.clone());
        let db = "Test - System";
        std::fs::write(paths.dir("Databases").join(format!("{db}.dat")), "game (\n name \"Cool Game (USA) (1991)\"\n rom ( name \"Cool Game (USA).nes\" size 10 crc DEADBEEF )\n)\n").unwrap();
        let mut g = Game::new("T", "nes", "x.nes");
        g.crc32 = "deadbeef".into();
        match do_identify(&paths, &g, db) {
            Outcome::Identified(e) => {
                assert_eq!(e.name, "Cool Game (USA) (1991)");
                assert_eq!(e.year(), Some(1991));
            }
            _ => panic!("not identified"),
        }
        let _ = std::fs::remove_dir_all(dir);
    }
}
