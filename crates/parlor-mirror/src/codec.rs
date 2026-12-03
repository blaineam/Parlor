// SPDX-License-Identifier: AGPL-3.0-or-later
//! Container for segments (`PMSG`) and blobs (`PMBL`):
//!
//! ```text
//! magic[4] | version u8 | flags u8 (b0 encrypted, b1 deflated) | kid[8] | len u32 BE | payload[len] | sha256(all preceding)[32]
//! ```
//! The trailing digest makes a truncated or half-synced file detectable without the key.
use crate::crypto::{self, Keys};
use crate::error::{MirrorError, Result};
use flate2::{read::DeflateDecoder, write::DeflateEncoder, Compression};
use sha2::{Digest, Sha256};
use std::io::{Read, Write};

pub const SEG_MAGIC: &[u8; 4] = b"PMSG";
pub const BLOB_MAGIC: &[u8; 4] = b"PMBL";
pub const VERSION: u8 = 1;
const HEADER: usize = 4 + 1 + 1 + 8 + 4;

#[derive(Debug, Clone)]
pub struct Parsed { pub kid: [u8; 8], pub encrypted: bool, pub deflated: bool, pub payload: Vec<u8> }

pub fn encode(magic: &[u8; 4], keys: Option<&Keys>, plain: &[u8], compress: bool) -> Vec<u8> {
    let mut body = plain.to_vec();
    let mut deflated = false;
    if compress && plain.len() > 64 {
        let mut e = DeflateEncoder::new(Vec::new(), Compression::new(6));
        e.write_all(plain).unwrap();
        let z = e.finish().unwrap();
        if z.len() < plain.len() { body = z; deflated = true }
    }
    let (payload, kid) = match keys { Some(k) => (crypto::seal(k, &body), k.kid()), None => (body, [0u8; 8]) };
    let mut out = Vec::with_capacity(HEADER + payload.len() + 32);
    out.extend_from_slice(magic);
    out.push(VERSION);
    out.push(keys.is_some() as u8 | (deflated as u8) << 1);
    out.extend_from_slice(&kid);
    out.extend_from_slice(&(payload.len() as u32).to_be_bytes());
    out.extend_from_slice(&payload);
    let d = Sha256::digest(&out);
    out.extend_from_slice(&d);
    out
}

/// Structural parse + integrity check (no key needed).
pub fn parse(magic: &[u8; 4], bytes: &[u8]) -> Result<Parsed> {
    let c = |m: &str| MirrorError::Corrupt(m.into());
    if bytes.len() < HEADER + 32 { return Err(c("truncated header")) }
    if &bytes[..4] != magic { return Err(c("bad magic")) }
    if bytes[4] != VERSION { return Err(MirrorError::UnsupportedVersion(bytes[4] as u32)) }
    let len = u32::from_be_bytes(bytes[14..18].try_into().unwrap()) as usize;
    if bytes.len() != HEADER + len + 32 { return Err(c("length mismatch (truncated or extended)")) }
    let (body, tail) = bytes.split_at(HEADER + len);
    if Sha256::digest(body).as_slice() != tail { return Err(c("checksum mismatch")) }
    let mut kid = [0u8; 8];
    kid.copy_from_slice(&bytes[6..14]);
    Ok(Parsed { kid, encrypted: bytes[5] & 1 != 0, deflated: bytes[5] & 2 != 0, payload: body[HEADER..].to_vec() })
}

pub fn unwrap_payload(p: &Parsed, keys: Option<&Keys>) -> Result<Vec<u8>> {
    let body = if p.encrypted {
        let k = keys.ok_or(MirrorError::PassphraseRequired)?;
        crypto::open(k, &p.payload)?
    } else { p.payload.clone() };
    if p.deflated {
        let mut out = Vec::new();
        DeflateDecoder::new(&body[..]).read_to_end(&mut out).map_err(|e| MirrorError::Corrupt(format!("inflate: {e}")))?;
        Ok(out)
    } else { Ok(body) }
}
