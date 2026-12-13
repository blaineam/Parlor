// SPDX-License-Identifier: AGPL-3.0-or-later
//! The systems registry, read from `data/systems.json` (the single source of truth shared with Apple, Android and the web).
//! The file is compiled in, so the importer and the shell never disagree about a system or a core.
use serde::Deserialize;
use std::sync::OnceLock;

const JSON: &str = include_str!("../../../data/systems.json");

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Bios {
    pub kind: String,
    #[serde(default)]
    pub files: Vec<String>,
    #[serde(default)]
    pub note: String,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct System {
    pub id: String,
    pub name: String,
    pub short_name: String,
    pub accent: String,
    pub extensions: Vec<String>,
    #[serde(default)]
    pub hash_database: String,
    pub default_core: String,
    #[serde(default)]
    pub alternates: Vec<String>,
    pub aspect: f32,
    pub bios: Bios,
    pub jit: String,
    pub status: String,
    #[serde(default)]
    pub status_note: String,
    #[serde(default)]
    pub summary: String,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Core {
    pub id: String,
    pub name: String,
    pub license: String,
    pub systems: Vec<String>,
    pub bundled: bool,
    pub auto_resume: bool,
    #[serde(default)]
    pub version: String,
    #[serde(default)]
    pub note: String,
    /// "web" for Ruffle (Flash): not a libretro core. Parlor for Windows and Linux plays it by running the Ruffle desktop player, pinned
    /// by hash and shipped beside the program (`parlor-desktop/src/flash.rs`, docs/FLASH.md section 13). `Core::is_external()`.
    #[serde(default)]
    pub runtime: Option<String>,
}

impl Core {
    /// A runtime that is not a libretro library (Ruffle). The desktop app starts it as its own player process instead of loading it.
    pub fn is_external(&self) -> bool {
        self.runtime.is_some()
    }
}

#[derive(Debug, Deserialize)]
pub struct Registry {
    pub systems: Vec<System>,
    pub cores: Vec<Core>,
}

pub fn registry() -> &'static Registry {
    static R: OnceLock<Registry> = OnceLock::new();
    R.get_or_init(|| {
        serde_json::from_str(JSON).expect("data/systems.json parses")
    })
}

pub fn systems() -> &'static [System] {
    &registry().systems
}

pub fn system(id: &str) -> Option<&'static System> {
    systems().iter().find(|s| s.id == id)
}

pub fn core(id: &str) -> Option<&'static Core> {
    registry().cores.iter().find(|c| c.id == id)
}

/// The first system that lists the extension (lower-case, no dot), like `SystemRegistry.system(forExtension:)`.
pub fn system_for_extension(ext: &str) -> Option<&'static System> {
    let e = ext.to_lowercase();
    systems().iter().find(|s| s.extensions.iter().any(|x| *x == e))
}

/// Every extension the registry accepts for single-file content.
pub fn importable_extensions() -> Vec<String> {
    systems().iter().flat_map(|s| s.extensions.iter().cloned()).collect()
}

/// Cores that can run a system, preferred first: the default, then the alternates, then any other core that lists it.
pub fn cores_for(system_id: &str) -> Vec<&'static Core> {
    let mut out: Vec<&'static Core> = vec![];
    if let Some(s) = system(system_id) {
        for id in std::iter::once(&s.default_core).chain(s.alternates.iter()) {
            if let Some(c) = core(id) {
                out.push(c);
            }
        }
    }
    for c in &registry().cores {
        if c.systems.iter().any(|s| s == system_id) && !out.iter().any(|o| o.id == c.id) {
            out.push(c);
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn flash_is_a_system_played_by_an_external_runtime() {
        let ruffle = core("ruffle").expect("ruffle is in the registry");
        assert!(ruffle.is_external() && ruffle.runtime.as_deref() == Some("web"));
        let flash = system("flash").expect("flash is offered");
        assert_eq!((flash.default_core.as_str(), flash.short_name.as_str()), ("ruffle", "SWF"));
        assert_eq!(system_for_extension("SWF").unwrap().id, "flash");
        assert!(!core("mgba").unwrap().is_external());
    }

    #[test]
    fn all_28_systems_load_and_resolve() {
        assert_eq!(systems().len(), 28);
        assert_eq!(system_for_extension("GBA").unwrap().id, "gba");
        assert_eq!(system_for_extension("sfc").unwrap().id, "snes");
        assert_eq!(system_for_extension("md").unwrap().id, "genesis");
        assert_eq!(system_for_extension("chd").unwrap().id, "psx");
        assert!(system_for_extension("7z").is_none());
        for s in systems() {
            assert!(core(&s.default_core).is_some(), "{} has a core", s.id);
            assert!(!s.extensions.is_empty());
            assert!(cores_for(&s.id).iter().any(|c| c.id == s.default_core));
        }
        assert_eq!(cores_for("gbc")[0].id, "mgba");
    }
    #[test]
    fn accents_are_never_yellow_or_gold() {
        for s in systems() {
            let v = u32::from_str_radix(&s.accent[1..], 16).unwrap();
            let (r, g, b) = (((v >> 16) & 255) as f32 / 255.0, ((v >> 8) & 255) as f32 / 255.0, (v & 255) as f32 / 255.0);
            let (mx, mn) = (r.max(g).max(b), r.min(g).min(b));
            if mx - mn < 0.05 {
                continue;
            }
            let h = if mx == r { 60.0 * (((g - b) / (mx - mn)) % 6.0) } else if mx == g { 60.0 * ((b - r) / (mx - mn) + 2.0) } else { 60.0 * ((r - g) / (mx - mn) + 4.0) };
            let h = (h + 360.0) % 360.0;
            assert!(!(40.0..=70.0).contains(&h), "{} accent hue {h}", s.id);
        }
    }
}
