// SPDX-License-Identifier: AGPL-3.0-or-later
use serde::{Deserialize, Serialize};
use std::collections::BTreeSet;

#[derive(Serialize, Deserialize, Clone, Copy, Debug, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum Op { Put, Delete }

/// One immutable fact: "item X became version V (or was deleted) at Lamport time L, authored by device D".
/// Records are never edited; a device only ever *adds* records to its own folder. Heads are computed by every
/// reader as the record with the highest `(lamport, device_id, rid)` per item, so all readers agree.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct Record {
    /// Globally unique: `<device_id>-<seq>-<index>`. Merging is a set union keyed by this.
    pub rid: String,
    /// Same grammar as the Apple `ItemID.raw`: `<gameUUID>.sram`, `.sram.alt`, `.slot.N`, `.auto`, `settings.<key>`,
    /// plus `library.<gameUUID>` (metadata rows) and `skin.<id>`.
    pub item: String,
    pub op: Op,
    pub lamport: u64,
    /// SHA-256 hex of the plaintext bytes (what the Apple engine's three-way merge compares).
    #[serde(default)] pub hash: String,
    #[serde(default)] pub size: u64,
    /// Wall-clock of the edit on the authoring device (may be skewed; only a *policy* hint, never used for ordering).
    pub modified_ms: i64,
    pub device_id: String,
    #[serde(default)] pub device_name: String,
    #[serde(default)] pub platform: String,
    /// Device that first produced these bytes (kept when a bridge device republishes). Informational.
    #[serde(default)] pub origin: String,
    #[serde(default)] pub core_tag: String,
    #[serde(default)] pub game_title: String,
    #[serde(default)] pub system_id: String,
    #[serde(default)] pub play_seconds: f64,
    #[serde(default)] pub thumb_b64: Option<String>,
    /// Blob id under `blobs/` (absent for deletes).
    #[serde(default)] pub blob: Option<String>,
    pub written_ms: i64,
}

impl Record {
    pub fn order_key(&self) -> (u64, &str, &str) { (self.lamport, &self.device_id, &self.rid) }
}

#[derive(Serialize, Deserialize, Debug)]
pub struct SegmentBody { pub device: String, pub seq: u64, pub records: Vec<Record> }

/// Item grammar helpers (mirrors `ItemID` in Swift).
pub mod item {
    pub fn game_id(item: &str) -> Option<&str> {
        if item.starts_with("settings.") || item.starts_with("skin.") { return None }
        if let Some(g) = item.strip_prefix("library.") { return Some(g) }
        item.split('.').next()
    }
    pub fn slot(item: &str) -> Option<u32> { item.rsplit_once(".slot.").and_then(|(_, n)| n.parse().ok()) }
    pub fn is_auto(item: &str) -> bool { item.ends_with(".auto") }
    pub fn is_sram(item: &str) -> bool { item.ends_with(".sram") || item.ends_with(".sram.alt") }
    pub fn is_setting(item: &str) -> bool { item.starts_with("settings.") }
    pub fn is_rom(item: &str) -> bool { item.starts_with("rom.") }
}

/// What the user lets onto third-party storage. Applied by `Mirror::publish`; refused items are reported, never errors.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct Policy {
    pub include_library: bool,
    pub include_sram: bool,
    pub include_settings: bool,
    pub include_skins: bool,
    pub include_auto_state: bool,
    /// Save-state slots 1..=N are mirrored (default 3, the number of slots in the Player).
    pub max_state_slots: u32,
    /// ROM/disc images are never mirrored unless the user opts in.
    pub include_roms: bool,
    pub max_item_bytes: u64,
    /// Per-game opt-out (game UUID strings).
    pub excluded_games: BTreeSet<String>,
}
impl Default for Policy {
    fn default() -> Self {
        Self { include_library: true, include_sram: true, include_settings: true, include_skins: true, include_auto_state: true,
               max_state_slots: 3, include_roms: false, max_item_bytes: 64 << 20, excluded_games: BTreeSet::new() }
    }
}

#[derive(Debug, Clone, PartialEq)]
pub enum Decision { Allow, Deny(&'static str) }

impl Policy {
    pub fn decide(&self, it: &str, size: u64) -> Decision {
        use item::*;
        if size > self.max_item_bytes { return Decision::Deny("larger than the size limit") }
        if let Some(g) = game_id(it) { if self.excluded_games.contains(g) { return Decision::Deny("game excluded") } }
        if is_rom(it) { return if self.include_roms { Decision::Allow } else { Decision::Deny("game files are not mirrored") } }
        if is_sram(it) { return if self.include_sram { Decision::Allow } else { Decision::Deny("saves off") } }
        if is_auto(it) { return if self.include_auto_state { Decision::Allow } else { Decision::Deny("auto states off") } }
        if let Some(n) = slot(it) { return if n >= 1 && n <= self.max_state_slots { Decision::Allow } else { Decision::Deny("state slot beyond limit") } }
        if is_setting(it) { return if self.include_settings { Decision::Allow } else { Decision::Deny("settings off") } }
        if it.starts_with("skin.") { return if self.include_skins { Decision::Allow } else { Decision::Deny("skins off") } }
        if it.starts_with("library.") { return if self.include_library { Decision::Allow } else { Decision::Deny("library off") } }
        Decision::Deny("unknown item kind")
    }
}
