// SPDX-License-Identifier: AGPL-3.0-or-later
//! Per-core netplay allow-list. Data lives in `data/allowlist.json` (embedded); every entry
//! carries the test evidence that earned its status. Nothing is assumed deterministic.
use serde_json::Value;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CoreStatus {
    /// Passed the sync-test and a two-peer rollback soak on the listed platforms.
    Verified,
    /// Passed locally, but cross-architecture / cross-build parity is unproven: allowed between
    /// devices running the same Parlor build (native apps), refused for browser guests.
    SameBuild,
    /// Failed or unproven; refused with the reason shown.
    Blocked,
}

#[derive(Clone, Debug)]
pub struct CoreEntry {
    pub id: String,
    pub status: CoreStatus,
    pub max_prediction: u8,
    pub input_delay: u8,
    /// Wire/lockstep only (no rollback): the core is deterministic but too heavy to resimulate.
    pub lockstep_only: bool,
    pub reason: String,
    pub evidence: String,
    pub platforms: Vec<String>,
    /// Controllers the core exposes (the roster never offers more seats than this; extra people can watch).
    pub max_players: u8,
    /// Systems this core runs that are NOT cleared even though the core is: `(system id, plain-language reason)`.
    /// A core id alone cannot tell Game Boy from Game Boy Advance, so the content's system is checked too.
    pub blocked_systems: Vec<(String, String)>,
}

#[derive(Clone, Debug, PartialEq)]
pub enum AllowError {
    Unknown(String),
    Blocked { core: String, reason: String },
    NeedsNativePeers { core: String, evidence: String },
    /// Players are on different kinds of device and this core's cross-platform parity (see `CoreEntry::platforms`) does not cover them.
    PlatformMismatch { core: String, platforms: Vec<String> },
}

impl std::fmt::Display for AllowError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::Unknown(c) => write!(f, "Remote play hasn't been tested with the {c} core yet, so it isn't available."),
            Self::Blocked { core, reason } => write!(f, "Remote play is off for the {core} core: {reason}"),
            Self::PlatformMismatch { core, .. } => write!(f, "The {core} core has not been proven to play identically on these different kinds of device (for example a Mac and an iPhone), so everyone needs to be on the same kind of device for this game."),
            Self::NeedsNativePeers { core, .. } => write!(f, "The {core} core works for remote play between devices running the same version of Parlor, but not yet with browser guests."),
        }
    }
}
impl std::error::Error for AllowError {}

pub struct Allowlist { pub entries: Vec<CoreEntry> }

impl Allowlist {
    pub fn embedded() -> Allowlist { Self::parse(include_str!("../data/allowlist.json")).expect("embedded allowlist is valid") }

    pub fn parse(text: &str) -> Result<Allowlist, String> {
        let v: Value = serde_json::from_str(text).map_err(|e| e.to_string())?;
        let mut entries = Vec::new();
        for c in v.get("cores").and_then(Value::as_array).ok_or("missing cores")? {
            let s = |k: &str| c.get(k).and_then(Value::as_str).unwrap_or("").to_string();
            let status = match s("status").as_str() { "verified" => CoreStatus::Verified, "same_build" => CoreStatus::SameBuild, "blocked" => CoreStatus::Blocked, o => return Err(format!("bad status {o}")) };
            let evidence = s("evidence");
            if status != CoreStatus::Blocked && evidence.is_empty() { return Err(format!("{}: allowed cores need evidence", s("id"))); }
            entries.push(CoreEntry {
                id: s("id"), status, evidence, reason: s("reason"),
                max_prediction: c.get("max_prediction").and_then(Value::as_u64).unwrap_or(12) as u8,
                input_delay: c.get("input_delay").and_then(Value::as_u64).unwrap_or(2) as u8,
                lockstep_only: c.get("lockstep_only").and_then(Value::as_bool).unwrap_or(false),
                max_players: c.get("max_players").and_then(Value::as_u64).unwrap_or(4).clamp(1, 4) as u8,
                blocked_systems: c.get("blocked_systems").and_then(Value::as_object)
                    .map(|o| o.iter().filter_map(|(k, v)| v.as_str().map(|r| (k.clone(), r.to_string()))).collect()).unwrap_or_default(),
                platforms: c.get("platforms").and_then(Value::as_array).map(|a| a.iter().filter_map(|x| x.as_str().map(String::from)).collect()).unwrap_or_default(),
            });
        }
        Ok(Allowlist { entries })
    }

    pub fn get(&self, id: &str) -> Option<&CoreEntry> { self.entries.iter().find(|e| e.id == id) }

    /// Like [`check`](Self::check) for a particular game: also refuses a system the core is not cleared for
    /// (`system` is the library's system id, e.g. "gba"; empty = unknown, only the core is checked).
    pub fn check_content(&self, id: &str, system: &str, cross_platform: bool) -> Result<&CoreEntry, AllowError> {
        let e = self.check(id, cross_platform)?;
        match e.blocked_systems.iter().find(|(s, _)| s == system) {
            Some((_, reason)) => Err(AllowError::Blocked { core: id.to_string(), reason: reason.clone() }),
            None => Ok(e),
        }
    }

    /// Like [`check_content`](Self::check_content) for a session whose players run on `platforms` (`"macos-arm64"`, `"ios-arm64"`,
    /// `"tvos-arm64"`, one entry per player; empty entries are ignored). One kind of device needs only a local pass. A mix needs the
    /// core to be `Verified`, or every platform in the mix to be listed in the entry's `platforms`, which is only ever written after the
    /// golden hash vectors from each of those platforms matched (docs/NETPLAY.md, "Cross-platform parity").
    pub fn check_peers(&self, id: &str, system: &str, platforms: &[&str]) -> Result<&CoreEntry, AllowError> {
        let mut kinds: Vec<&str> = platforms.iter().copied().filter(|p| !p.is_empty()).collect();
        kinds.sort_unstable();
        kinds.dedup();
        let e = self.check_content(id, system, false)?;
        if kinds.len() <= 1 || e.status == CoreStatus::Verified { return Ok(e); }
        if kinds.iter().all(|k| e.platforms.iter().any(|p| p == k)) { Ok(e) }
        else { Err(AllowError::PlatformMismatch { core: id.to_string(), platforms: kinds.iter().map(|k| k.to_string()).collect() }) }
    }

    /// `cross_platform` = a browser/other-architecture peer is in the session (needs `Verified`).
    pub fn check(&self, id: &str, cross_platform: bool) -> Result<&CoreEntry, AllowError> {
        let e = self.get(id).ok_or_else(|| AllowError::Unknown(id.to_string()))?;
        match e.status {
            CoreStatus::Verified => Ok(e),
            CoreStatus::SameBuild if !cross_platform => Ok(e),
            CoreStatus::SameBuild => Err(AllowError::NeedsNativePeers { core: id.to_string(), evidence: e.evidence.clone() }),
            CoreStatus::Blocked => Err(AllowError::Blocked { core: id.to_string(), reason: e.reason.clone() }),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn embedded_parses_and_gates() {
        let a = Allowlist::embedded();
        assert!(a.check("bumperbash", true).is_ok(), "verified cores may play with browser guests");
        assert!(a.check("fceumm", false).is_ok());
        assert!(matches!(a.check("fceumm", true), Err(AllowError::NeedsNativePeers { .. })));
        assert!(matches!(a.check("not-a-core", true), Err(AllowError::Unknown(_))));
        assert!(matches!(a.check("pcsx_rearmed", false), Err(AllowError::Blocked { .. })));
        for e in &a.entries { assert!(e.status == CoreStatus::Blocked || !e.evidence.is_empty()); }
    }
    #[test]
    fn per_system_blocks_and_seat_limits() {
        let a = Allowlist::parse(r#"{"cores":[{"id":"c","status":"same_build","evidence":"e","max_players":1,"blocked_systems":{"gba":"too flaky"}}]}"#).unwrap();
        assert!(a.check_content("c", "gb", false).is_ok());
        assert!(matches!(a.check_content("c", "gba", false), Err(AllowError::Blocked { .. })));
        assert!(a.check_content("c", "", false).is_ok());
        assert_eq!(a.get("c").unwrap().max_players, 1);
        assert_eq!(Allowlist::embedded().get("bumperbash").unwrap().max_players, 4);
    }
    #[test]
    fn mixed_devices_need_proven_parity() {
        let a = Allowlist::parse(r#"{"cores":[
            {"id":"both","status":"same_build","evidence":"e","platforms":["macos-arm64","ios-arm64"]},
            {"id":"macOnly","status":"same_build","evidence":"e","platforms":["macos-arm64"]},
            {"id":"v","status":"verified","evidence":"e"}]}"#).unwrap();
        assert!(a.check_peers("macOnly", "", &["macos-arm64", "macos-arm64"]).is_ok(), "same kind of device always passes");
        assert!(a.check_peers("macOnly", "", &["ios-arm64", ""]).is_ok(), "unknown peers are ignored");
        assert!(matches!(a.check_peers("macOnly", "", &["macos-arm64", "ios-arm64"]), Err(AllowError::PlatformMismatch { .. })));
        assert!(a.check_peers("both", "", &["macos-arm64", "ios-arm64", "ios-arm64"]).is_ok());
        assert!(matches!(a.check_peers("both", "", &["ios-arm64", "tvos-arm64"]), Err(AllowError::PlatformMismatch { .. })));
        assert!(a.check_peers("v", "", &["macos-arm64", "tvos-arm64"]).is_ok());
        assert!(matches!(a.check_peers("nope", "", &["macos-arm64"]), Err(AllowError::Unknown(_))));
    }
    #[test]
    fn evidence_required() {
        assert!(Allowlist::parse(r#"{"cores":[{"id":"x","status":"verified"}]}"#).is_err());
    }
}
