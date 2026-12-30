// SPDX-License-Identifier: AGPL-3.0-or-later
//! The player's settings, kept beside the library (`<root>/settings.json`). Missing or unreadable means defaults.
use crate::emu::RewindLevel;
use crate::pad::Profile;
use parlor_import::library::Paths;
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

#[derive(Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Debug)]
#[serde(rename_all = "lowercase")]
pub enum Layout {
    Wall,
    Shelf,
    Grid,
    List,
}

#[derive(Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Debug)]
#[serde(rename_all = "lowercase")]
pub enum Sort {
    Title,
    Recent,
    Added,
    Played,
}

impl Sort {
    pub const ALL: [Sort; 4] = [Sort::Title, Sort::Recent, Sort::Added, Sort::Played];
    pub fn label(self) -> &'static str {
        match self {
            Sort::Title => crate::i18n::tr("Title"),
            Sort::Recent => crate::i18n::tr("Recently played"),
            Sort::Added => crate::i18n::tr("Recently added"),
            Sort::Played => crate::i18n::tr("Most played"),
        }
    }
}

#[derive(Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Debug)]
#[serde(rename_all = "lowercase")]
pub enum Filter {
    Sharp,
    Crt,
    Lcd,
}

impl Filter {
    pub const ALL: [Filter; 3] = [Filter::Sharp, Filter::Crt, Filter::Lcd];
    pub fn label(self) -> &'static str {
        match self {
            Filter::Sharp => crate::i18n::tr("Sharp pixels"),
            Filter::Crt => crate::i18n::tr("CRT glow"),
            Filter::Lcd => crate::i18n::tr("LCD grid"),
        }
    }
}

#[derive(Clone, Serialize, Deserialize, Debug)]
#[serde(default)]
pub struct Prefs {
    pub layout: Layout,
    pub sort: Sort,
    pub filter: Filter,
    /// Sync across platforms (docs/MIRROR.md).
    pub mirror: crate::mirror_sync::MirrorPrefs,
    /// Picture filter per system (Apple's per-system picture settings); a system not listed uses `filter`.
    pub system_filter: std::collections::BTreeMap<String, Filter>,
    pub integer_scale: bool,
    pub resume: bool,
    pub rewind: String,
    pub first_run_done: bool,
    /// The first-launch screen has been shown (Apple's `onboarded`).
    pub onboarded: bool,
    /// RetroAchievements: the account name (the token is in the credential store), on/off and hardcore.
    pub ra_user: String,
    pub ra_enabled: bool,
    pub ra_hardcore: bool,
    /// The owner's own RomM server (docs/ROMM.md): its address and the account name. The password is in the credential store, never here.
    pub romm_address: String,
    pub romm_user: String,
    /// The name shown to friends in a room.
    pub net_name: String,
    pub slot: u8,
    pub pad_profiles: BTreeMap<String, Profile>,
    /// System ids the player collapsed on the shelves.
    pub collapsed: Vec<String>,
    /// The library's left panel in wide windows (Apple's sidebar).
    pub sidebar: bool,
    /// Interface size (a zoom on the window's own scale) and reduced motion (Settings > Look and feel).
    pub ui_scale: f32,
    pub reduce_motion: bool,
    /// How far the back hotkey and the pause menu's jump reach, in seconds (10, 30 or 60 as on Apple).
    pub jump_secs: u32,
    /// Friends can play in a web browser (the game menu's seat entry).
    pub remote_seat: bool,
    /// Game cards show the last frame instead of the artwork when the game has a saved one.
    pub cover_last_frame: bool,
}

impl Default for Prefs {
    fn default() -> Self {
        Prefs {
            layout: Layout::Shelf,
            sort: Sort::Title,
            filter: Filter::Sharp,
            mirror: Default::default(),
            system_filter: Default::default(),
            integer_scale: false,
            resume: true,
            rewind: RewindLevel::Short.as_str().into(),
            first_run_done: false,
            onboarded: false,
            ra_user: String::new(),
            ra_enabled: true,
            ra_hardcore: false,
            romm_address: String::new(),
            romm_user: String::new(),
            net_name: String::new(),
            slot: 1,
            pad_profiles: BTreeMap::new(),
            collapsed: vec![],
            sidebar: true,
            ui_scale: 1.0,
            reduce_motion: false,
            jump_secs: 30,
            remote_seat: true,
            cover_last_frame: false,
        }
    }
}

impl Prefs {
    /// The picture filter for a system: its own choice, else the default.
    pub fn filter_for(&self, system: &str) -> Filter {
        self.system_filter.get(system).copied().unwrap_or(self.filter)
    }

    pub fn load(p: &Paths) -> Prefs {
        std::fs::read(p.root.join("settings.json")).ok().and_then(|b| serde_json::from_slice(&b).ok()).unwrap_or_default()
    }
    pub fn save(&self, p: &Paths) {
        if let Ok(b) = serde_json::to_vec_pretty(self) {
            let _ = parlor_import::library::write_atomic(&p.root.join("settings.json"), &b);
        }
    }
    pub fn rewind_level(&self) -> RewindLevel {
        RewindLevel::from_str(&self.rewind).unwrap_or(RewindLevel::Short)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn round_trip_and_garbage_falls_back_to_defaults() {
        let d = std::env::temp_dir().join(format!("parlor-prefs-{}", std::process::id()));
        let p = Paths::new(&d);
        assert!(!Prefs::load(&p).first_run_done);
        let mut a = Prefs::default();
        a.first_run_done = true;
        a.layout = Layout::List;
        a.pad_profiles.entry("Pad".into()).or_default().insert("South".into(), 1);
        a.save(&p);
        let b = Prefs::load(&p);
        assert!(b.first_run_done && b.layout == Layout::List && b.pad_profiles["Pad"]["South"] == 1);
        std::fs::write(d.join("settings.json"), b"{nope").unwrap();
        assert_eq!(Prefs::load(&p).layout, Layout::Shelf);
        let _ = std::fs::remove_dir_all(d);
    }
}
