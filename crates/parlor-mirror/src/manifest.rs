// SPDX-License-Identifier: AGPL-3.0-or-later
use serde::{Deserialize, Serialize};
use crate::crypto::KdfParams;

pub const FORMAT: &str = "parlor-mirror";
pub const FORMAT_VERSION: u32 = 1;
pub const MANIFEST_PATH: &str = "parlor-mirror.json";

/// The only plaintext file. Holds nothing about the user's games, only what a reader needs to open the rest.
#[derive(Serialize, Deserialize, Clone, Debug)]
pub struct Manifest {
    pub format: String,
    pub version: u32,
    pub folder_id: String,
    pub created_ms: i64,
    pub writer: String,
    pub encryption: Option<EncInfo>,
}

#[derive(Serialize, Deserialize, Clone, Debug)]
pub struct EncInfo {
    pub alg: String,
    pub kdf: String,
    pub params: KdfParams,
    pub salt_b64: String,
    /// `seal("parlor-mirror")` base64; lets us say "wrong passphrase" instead of failing later.
    pub check_b64: String,
}

pub fn parse(bytes: &[u8]) -> Option<Manifest> {
    let b = bytes.strip_prefix(&[0xEF, 0xBB, 0xBF][..]).unwrap_or(bytes); // a Windows editor/sync tool may add a BOM
    let m: Manifest = serde_json::from_slice(b).ok()?;
    if m.format != FORMAT { return None }
    Some(m)
}
