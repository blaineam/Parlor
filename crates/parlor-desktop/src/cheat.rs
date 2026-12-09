// SPDX-License-Identifier: AGPL-3.0-or-later
//! Cheat lists per game (the Apple app's `Cheats/<GAME-UUID>.json`, same shape) and the community libretro-database lookup.
//! Codes are community-scraped and downloaded only when the player asks, per game. libretro-database cheats: CC BY-SA 4.0.
use crate::http;
use parlor_host::cheats as host;
use parlor_import::library::{new_uuid, Paths};
use serde::{Deserialize, Serialize};
use std::collections::HashSet;

pub const LICENSE: &str = "libretro-database cheats, CC BY-SA 4.0";
const RAW: &str = "https://raw.githubusercontent.com/libretro/libretro-database/master/cht";
const API: &str = "https://api.github.com/repos/libretro/libretro-database/git/trees/master:cht%2F";
const UA: &str = "Parlor (cheat download, user-initiated)";

#[derive(Clone, Serialize, Deserialize, PartialEq, Debug)]
pub struct Cheat {
    pub id: String,
    pub desc: String,
    pub code: String,
    #[serde(default)]
    pub enabled: bool,
    /// "custom" or "database".
    #[serde(default = "custom")]
    pub source: String,
}

fn custom() -> String {
    "custom".into()
}

#[derive(Default, Serialize, Deserialize)]
struct File {
    #[serde(default)]
    cheats: Vec<Cheat>,
    #[serde(default)]
    attribution: Option<String>,
}

pub struct Store {
    path: std::path::PathBuf,
    pub cheats: Vec<Cheat>,
    pub attribution: Option<String>,
}

impl Store {
    pub fn load(paths: &Paths, game_id: &str) -> Store {
        let path = paths.dir(crate::i18n::tr("Cheats")).join(format!("{game_id}.json"));
        let f: File = std::fs::read(&path).ok().and_then(|b| serde_json::from_slice(&b).ok()).unwrap_or_default();
        Store { path, cheats: f.cheats, attribution: f.attribution }
    }
    pub fn save(&self) {
        let f = File { cheats: self.cheats.clone(), attribution: self.attribution.clone() };
        if let Ok(b) = serde_json::to_vec(&f) {
            let _ = parlor_import::library::write_atomic(&self.path, &b);
        }
    }
    pub fn add(&mut self, desc: &str, code: &str, source: &str) {
        self.cheats.push(Cheat { id: new_uuid(), desc: desc.into(), code: code.into(), enabled: false, source: source.into() });
        self.save();
    }
    /// Merges downloaded entries, skipping codes already present. Returns how many were new.
    pub fn add_downloaded(&mut self, entries: &[host::ChtEntry], attribution: &str) -> usize {
        let have: HashSet<String> = self.cheats.iter().map(|c| c.code.to_uppercase()).collect();
        let mut n = 0;
        for e in entries.iter().filter(|e| !have.contains(&e.code.to_uppercase())) {
            self.cheats.push(Cheat { id: new_uuid(), desc: e.desc.clone(), code: e.code.clone(), enabled: false, source: "database".into() });
            n += 1;
        }
        self.attribution = Some(attribution.into());
        self.save();
        n
    }
    pub fn remove(&mut self, index: usize) {
        if index < self.cheats.len() {
            self.cheats.remove(index);
            self.save();
        }
    }
    pub fn toggle(&mut self, index: usize) {
        if let Some(c) = self.cheats.get_mut(index) {
            c.enabled = !c.enabled;
            self.save();
        }
    }
    /// What the emulation thread is given: (code, enabled) per slot.
    pub fn slots(&self) -> Vec<(String, bool)> {
        self.cheats.iter().map(|c| (c.code.clone(), c.enabled)).collect()
    }
    pub fn any_enabled(&self) -> bool {
        self.cheats.iter().any(|c| c.enabled)
    }
}

/// The libretro-database folder for a system (its database name, except Genesis).
pub fn folder_for(system_id: &str) -> Option<String> {
    if !host::supported_system(system_id) {
        return None;
    }
    if system_id == "genesis" {
        return Some("Sega - Mega Drive - Genesis".into());
    }
    parlor_import::systems::system(system_id).map(|s| s.hash_database.clone()).filter(|d| !d.is_empty())
}

/// "Super Mario Land (World) (Rev 1)" -> ["super", "mario", "land"]
pub fn tokens(s: &str) -> Vec<String> {
    let base = s.split('(').next().unwrap_or(s);
    base.to_lowercase().split(|c: char| !c.is_alphanumeric()).filter(|t| !t.is_empty()).map(String::from).collect()
}

/// Jaccard similarity of the two titles' words.
pub fn score(want: &[String], file: &str) -> f64 {
    let a: HashSet<&String> = want.iter().collect();
    let have = tokens(file.strip_suffix(".cht").unwrap_or(file));
    let b: HashSet<&String> = have.iter().collect();
    if a.is_empty() {
        return 0.0;
    }
    a.intersection(&b).count() as f64 / a.union(&b).count() as f64
}

/// Candidate files for a game: the exact database name first, then close matches (best eight at 0.5 or better).
pub fn find(system_id: &str, names: &[String]) -> Result<Vec<String>, String> {
    let folder = folder_for(system_id).ok_or(crate::i18n::tr("Cheats aren't available for this system."))?;
    for n in names.iter().filter(|n| !n.is_empty()) {
        let (status, _) = http::get(&format!("{RAW}/{}/{}.cht", http::encode(&folder), http::encode(n)), UA).map_err(|_| offline())?;
        if status == 200 {
            return Ok(vec![format!("{n}.cht")]);
        }
    }
    let (status, body) = http::get(&format!("{API}{}", http::encode(&folder)), UA).map_err(|_| offline())?;
    let none = || crate::i18n::tr("No community codes found for this game.").to_string();
    if status != 200 {
        return Err(none());
    }
    let v: serde_json::Value = serde_json::from_slice(&body).map_err(|_| none())?;
    let want = tokens(names.first().map(|s| s.as_str()).unwrap_or(""));
    let mut scored: Vec<(String, f64)> = v["tree"]
        .as_array()
        .map(|a| a.iter().filter_map(|t| t["path"].as_str()).filter(|p| p.ends_with(".cht")).map(|p| (p.to_string(), score(&want, p))).filter(|(_, s)| *s >= 0.5).collect())
        .unwrap_or_default();
    scored.sort_by(|a, b| b.1.partial_cmp(&a.1).unwrap_or(std::cmp::Ordering::Equal));
    scored.truncate(8);
    if scored.is_empty() {
        return Err(none());
    }
    Ok(scored.into_iter().map(|(f, _)| f).collect())
}

fn offline() -> String {
    crate::i18n::tr("Couldn't reach the cheat database. Check your connection.").into()
}

pub fn download(system_id: &str, file: &str) -> Result<Vec<host::ChtEntry>, String> {
    let folder = folder_for(system_id).ok_or(crate::i18n::tr("Cheats aren't available for this system."))?;
    let (status, body) = http::get(&format!("{RAW}/{}/{}", http::encode(&folder), http::encode(file)), UA).map_err(|_| offline())?;
    if status != 200 {
        return Err(crate::i18n::tr("No community codes found for this game.").into());
    }
    let text = String::from_utf8(body.clone()).unwrap_or_else(|_| body.iter().map(|&b| b as char).collect());
    let parsed = host::parse_cht(&text);
    if parsed.is_empty() {
        return Err(crate::i18n::tr("No community codes found for this game.").into());
    }
    Ok(parsed)
}

/// Whether `code` is valid for the system, and why not.
pub fn check(system_id: &str, code: &str) -> Result<(), String> {
    let v: serde_json::Value = serde_json::from_str(&host::analyze_json("", system_id, code)).unwrap_or_default();
    if v["valid"].as_bool().unwrap_or(false) {
        Ok(())
    } else {
        let e = v["error"].as_str().unwrap_or("");
        Err(if e.is_empty() { crate::i18n::tr("That code is not valid for this system.").into() } else { e.to_string() })
    }
}

/// One-line label for how a cheat is being applied.
pub fn mode_label(mode: u8) -> &'static str {
    match mode {
        1 => crate::i18n::tr("core"),
        2 => crate::i18n::tr("memory"),
        _ => crate::i18n::tr("can't apply"),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn titles_match_by_their_words_not_their_tags() {
        let want = tokens("Super Mario Land (World)");
        assert_eq!(want, ["super", "mario", "land"]);
        assert!(score(&want, "Super Mario Land (World) (Rev 1).cht") > 0.99);
        assert!(score(&want, "Super Mario Land 2 - 6 Golden Coins (World).cht") < 0.5);
    }
    #[test]
    fn folders_follow_the_database_names() {
        assert_eq!(folder_for("genesis").unwrap(), "Sega - Mega Drive - Genesis");
        assert_eq!(folder_for("nes").unwrap(), "Nintendo - Nintendo Entertainment System");
        assert!(folder_for("atari2600").is_none());
    }
    #[test]
    fn the_store_round_trips_apples_shape_and_skips_known_codes() {
        let d = std::env::temp_dir().join(format!("parlor-cheat-{}", std::process::id()));
        let p = Paths::new(&d);
        let mut s = Store::load(&p, "ABC");
        s.add(crate::i18n::tr("Infinite lives"), "010203", "custom");
        let e = host::ChtEntry { desc: "dup".into(), code: "010203".into(), enabled: false };
        let f = host::ChtEntry { desc: "new".into(), code: "AABBCC".into(), enabled: false };
        assert_eq!(s.add_downloaded(&[e, f], LICENSE), 1);
        s.toggle(0);
        let r = Store::load(&p, "ABC");
        assert_eq!(r.cheats.len(), 2);
        assert!(r.cheats[0].enabled && r.any_enabled());
        assert_eq!(r.attribution.as_deref(), Some(LICENSE));
        assert_eq!(r.slots()[1], ("AABBCC".to_string(), false));
        let _ = std::fs::remove_dir_all(d);
    }
}
