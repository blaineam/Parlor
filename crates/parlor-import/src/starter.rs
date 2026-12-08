// SPDX-License-Identifier: AGPL-3.0-or-later
//! The opt-in starter pack: freely licensed homebrew plus Parlor's own arcade games, shipped beside the program (nothing is
//! downloaded). Installing copies the chosen games into the library; each keeps its real system, credit and licence.
//! Port of `StarterPack.swift` / `StarterCatalog.swift`; the catalog is `Apple/Parlor/Resources/StarterPack/catalog.json`.
use crate::crc::Crc32;
use crate::library::{Game, Library, Paths, COLLECTION_ARCADE, NATIVE_SYSTEM};
use serde::Deserialize;
use std::path::{Path, PathBuf};

#[derive(Debug, Clone, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase", default)]
pub struct Entry {
    pub id: String,
    pub title: String,
    #[serde(rename = "systemID")]
    pub system_id: String,
    pub collection: String,
    pub core: String,
    pub players: String,
    pub author: String,
    pub year: Option<i32>,
    pub genre: String,
    pub blurb: String,
    pub license: String,
    pub credit: String,
    #[serde(rename = "sourceURL")]
    pub source_url: String,
    pub file: String,
    pub cover: String,
    pub size_bytes: u64,
}

impl Default for Entry {
    fn default() -> Self {
        Entry { id: String::new(), title: String::new(), system_id: String::new(), collection: String::new(), core: String::new(), players: String::new(), author: String::new(), year: None, genre: String::new(), blurb: String::new(), license: String::new(), credit: String::new(), source_url: String::new(), file: String::new(), cover: String::new(), size_bytes: 0 }
    }
}

impl Entry {
    /// A Parlor original that is a core of its own (no game file).
    pub fn is_native(&self) -> bool {
        self.system_id == NATIVE_SYSTEM
    }
    pub fn ext(&self) -> String {
        crate::pathx::ext(&self.file)
    }
}

#[derive(Debug, Deserialize)]
struct Doc {
    entries: Vec<Entry>,
}

pub struct Catalog {
    pub dir: PathBuf,
    pub entries: Vec<Entry>,
}

impl Catalog {
    /// Reads `<dir>/catalog.json`.
    pub fn load(dir: &Path) -> Option<Catalog> {
        let d: Doc = serde_json::from_slice(&std::fs::read(dir.join("catalog.json")).ok()?).ok()?;
        Some(Catalog { dir: dir.to_path_buf(), entries: d.entries })
    }

    /// Where the pack lives: `PARLOR_STARTER`, a `starter` folder beside the program, or (running from a checkout) the Apple resources.
    pub fn locate() -> Option<Catalog> {
        let mut dirs: Vec<PathBuf> = vec![];
        if let Ok(p) = std::env::var("PARLOR_STARTER") {
            dirs.push(PathBuf::from(p));
        }
        if let Ok(exe) = std::env::current_exe() {
            let mut d = exe.parent().map(|p| p.to_path_buf());
            for _ in 0..6 {
                let Some(cur) = d else { break };
                dirs.push(cur.join("starter"));
                dirs.push(cur.join("Apple/Parlor/Resources/StarterPack"));
                d = cur.parent().map(|p| p.to_path_buf());
            }
        }
        dirs.into_iter().find_map(|d| Catalog::load(&d))
    }

    pub fn installed_ids(lib: &Library) -> std::collections::HashSet<String> {
        lib.games.iter().filter(|g| !g.starter_id.is_empty()).map(|g| g.starter_id.clone()).collect()
    }

    /// Installs the entries that are not already in the library. Returns how many were added.
    pub fn install(&self, entries: &[Entry], paths: &Paths, lib: &mut Library) -> usize {
        let have = Self::installed_ids(lib);
        let mut added = 0;
        for e in entries.iter().filter(|e| !have.contains(&e.id)) {
            let mut g = Game::new(&e.title, &e.system_id, "");
            if !e.is_native() {
                let Ok(data) = std::fs::read(self.dir.join(&e.file)) else { continue };
                let stored = format!("starter-{}.{}", e.id, e.ext());
                if crate::library::write_atomic(&paths.roms().join(&stored), &data).is_err() {
                    continue;
                }
                let mut crc = Crc32::new();
                crc.update(&data);
                g.file_name = stored;
                g.crc32 = crc.hex();
                g.size_bytes = data.len() as u64;
            } else {
                g.core_override = e.core.clone();
            }
            if let Some(n) = self.write_cover(e, paths) {
                g.cover_file_name = n;
            }
            g.starter_id = e.id.clone();
            g.collection = if e.collection.is_empty() && e.is_native() { COLLECTION_ARCADE.into() } else { e.collection.clone() };
            g.publisher = e.author.clone();
            g.genre = e.genre.clone();
            g.release_year = e.year;
            g.notes = e.blurb.clone();
            g.license = e.license.clone();
            g.credit = e.credit.clone();
            g.source_url = e.source_url.clone();
            g.identified = true; // curated details; the database lookup is for files the player adds
            lib.games.push(g);
            added += 1;
        }
        let _ = lib.save();
        added
    }

    /// Copies the entry's bundled cover into the covers folder under its canonical name (`starter-<id>.png`).
    pub fn write_cover(&self, e: &Entry, paths: &Paths) -> Option<String> {
        if e.cover.is_empty() {
            return None;
        }
        let data = std::fs::read(self.dir.join(&e.cover)).ok()?;
        let name = format!("starter-{}.png", e.id);
        crate::library::write_atomic(&paths.covers().join(&name), &data).ok()?;
        Some(name)
    }

    /// Launch-time repair: a starter game whose cover file is missing gets its bundled cover again (a chosen cover is left alone).
    pub fn repair_covers(&self, paths: &Paths, lib: &mut Library) -> usize {
        let mut n = 0;
        for g in lib.games.iter_mut().filter(|g| !g.starter_id.is_empty() && !g.cover_is_custom) {
            let present = g.cover_path(paths).map(|p| std::fs::metadata(p).map(|m| m.len() > 0).unwrap_or(false)).unwrap_or(false);
            if present {
                continue;
            }
            if let Some(e) = self.entries.iter().find(|e| e.id == g.starter_id) {
                if let Some(name) = self.write_cover(e, paths) {
                    g.cover_file_name = name;
                    n += 1;
                }
            }
        }
        n
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::zip::tests_support::tmp;

    #[test]
    fn the_real_catalog_parses_and_installs_into_a_scratch_library() {
        let dir = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../Apple/Parlor/Resources/StarterPack");
        let Some(cat) = Catalog::load(&dir) else { return }; // a checkout without the pack: nothing to check
        assert!(cat.entries.len() >= 30);
        for e in &cat.entries {
            assert!(crate::systems::system(&e.system_id).is_some() || e.is_native(), "{} has a known system", e.id);
            assert!(e.is_native() || dir.join(&e.file).exists(), "{} file", e.id);
        }
        let t = tmp("starter");
        let paths = Paths::new(&t);
        let mut lib = Library::load(paths.clone());
        let n = cat.install(&cat.entries, &paths, &mut lib);
        assert_eq!(n, cat.entries.len());
        assert_eq!(cat.install(&cat.entries, &paths, &mut lib), 0, "installing twice adds nothing");
        let natives = lib.games.iter().filter(|g| g.is_native()).count();
        assert!(natives >= 1);
        assert!(lib.games.iter().filter(|g| g.is_native()).all(|g| !g.core_override.is_empty() && g.is_arcade()));
        for g in lib.games.iter().filter(|g| !g.is_native()) {
            assert!(paths.roms().join(&g.file_name).exists());
        }
        // a wiped covers folder is repaired
        std::fs::remove_dir_all(paths.covers()).unwrap();
        assert!(cat.repair_covers(&paths, &mut lib) >= 30);
        // the starter games import-detect to their own system by extension
        for g in lib.games.iter().filter(|g| !g.is_native() && !["bin", "iso", "cso", "pbp", "chd"].iter().any(|e| g.file_name.ends_with(e))) {
            let Some((s, _)) = crate::detect::detect_rom(&paths.roms().join(&g.file_name)) else { panic!("{} ({}) does not detect", g.starter_id, g.file_name) };
            // a .gb file with the colour flag set is a Game Boy Color game either way
            let same = s.id == g.system_id || (s.id.starts_with("gb") && g.system_id.starts_with("gb"));
            assert!(same, "{}: {} vs {}", g.starter_id, s.id, g.system_id);
        }
    }
}
