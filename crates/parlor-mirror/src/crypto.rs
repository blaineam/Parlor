// SPDX-License-Identifier: AGPL-3.0-or-later
//! Key derivation + chunked AEAD. XChaCha20-Poly1305, 1 MiB chunks, 24-byte nonce = 16 random bytes
//! (per file) || u64 big-endian chunk counter; the AAD carries a "last chunk" flag so truncation at a chunk
//! boundary is detected.
use crate::error::{MirrorError, Result};
use chacha20poly1305::aead::{Aead, KeyInit, Payload};
use chacha20poly1305::{XChaCha20Poly1305, XNonce};
use hmac::{Hmac, KeyInit as HmacKeyInit, Mac};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};

pub const CHUNK: usize = 1 << 20;

#[derive(Clone, Serialize, Deserialize, Debug, PartialEq)]
pub struct KdfParams { pub m_kib: u32, pub t: u32, pub p: u32 }
impl KdfParams {
    /// Phone-friendly Argon2id defaults (64 MiB, 3 passes).
    pub fn interactive() -> Self { Self { m_kib: 64 * 1024, t: 3, p: 1 } }
    /// Whether parameters read from a synced folder are sane. The manifest is writable by anyone with
    /// access to the folder, so it must not be able to make a device allocate gigabytes or spin for
    /// minutes before the passphrase is even checked. Generous next to `interactive()`.
    pub fn within_limits(&self) -> bool {
        (8..=512 * 1024).contains(&self.m_kib) && (1..=16).contains(&self.t) && (1..=8).contains(&self.p)
    }
    /// Tiny parameters for tests only.
    pub fn insecure_fast() -> Self { Self { m_kib: 8, t: 1, p: 1 } }
}

#[derive(Clone)]
pub struct Keys { pub enc: [u8; 32], pub name: [u8; 32] }
impl Keys {
    pub fn kid(&self) -> [u8; 8] { let h = Sha256::digest(self.enc); let mut k = [0u8; 8]; k.copy_from_slice(&h[..8]); k }
}

pub fn derive(passphrase: &str, salt: &[u8], kdf: &KdfParams) -> Result<Keys> {
    let params = argon2::Params::new(kdf.m_kib, kdf.t, kdf.p, Some(32)).map_err(|e| MirrorError::BadArgument(e.to_string()))?;
    let a = argon2::Argon2::new(argon2::Algorithm::Argon2id, argon2::Version::V0x13, params);
    let mut master = [0u8; 32];
    a.hash_password_into(passphrase.as_bytes(), salt, &mut master).map_err(|e| MirrorError::BadArgument(e.to_string()))?;
    let sub = |label: &[u8]| -> [u8; 32] {
        let mut m = <Hmac<Sha256> as HmacKeyInit>::new_from_slice(&master).unwrap();
        m.update(label);
        m.finalize().into_bytes().into()
    };
    Ok(Keys { enc: sub(b"parlor-mirror/v1/enc"), name: sub(b"parlor-mirror/v1/name") })
}

pub fn hmac_hex(key: &[u8; 32], msg: &[u8]) -> String {
    let mut m = <Hmac<Sha256> as HmacKeyInit>::new_from_slice(key).unwrap();
    m.update(msg);
    crate::storage::hex(&m.finalize().into_bytes())
}

pub fn random(n: usize) -> Vec<u8> {
    let mut v = vec![0u8; n];
    getrandom::getrandom(&mut v).expect("os rng");
    v
}

fn nonce(prefix: &[u8], i: u64) -> XNonce {
    let mut n = [0u8; 24];
    n[..16].copy_from_slice(prefix);
    n[16..].copy_from_slice(&i.to_be_bytes());
    XNonce::from(n)
}

pub fn seal(keys: &Keys, plain: &[u8]) -> Vec<u8> {
    let c = XChaCha20Poly1305::new((&keys.enc).into());
    let prefix = random(16);
    let mut out = prefix.clone();
    let chunks: Vec<&[u8]> = if plain.is_empty() { vec![&[][..]] } else { plain.chunks(CHUNK).collect() };
    for (i, ch) in chunks.iter().enumerate() {
        let last = (i + 1 == chunks.len()) as u8;
        let ct = c.encrypt(&nonce(&prefix, i as u64), Payload { msg: ch, aad: &[last] }).expect("encrypt");
        out.extend_from_slice(&(ct.len() as u32).to_be_bytes());
        out.extend_from_slice(&ct);
    }
    out
}

pub fn open(keys: &Keys, sealed: &[u8]) -> Result<Vec<u8>> {
    let bad = || MirrorError::Corrupt("authentication failed".into());
    if sealed.len() < 16 { return Err(bad()) }
    let c = XChaCha20Poly1305::new((&keys.enc).into());
    let (prefix, mut rest) = sealed.split_at(16);
    let mut out = Vec::new();
    let mut i = 0u64;
    loop {
        if rest.len() < 4 { return Err(bad()) }
        let len = u32::from_be_bytes(rest[..4].try_into().unwrap()) as usize;
        if len > rest.len() - 4 { return Err(bad()) }
        let ct = &rest[4..4 + len];
        rest = &rest[4 + len..];
        let last = rest.is_empty() as u8;
        let pt = c.decrypt(&nonce(prefix, i), Payload { msg: ct, aad: &[last] }).map_err(|_| bad())?;
        out.extend_from_slice(&pt);
        i += 1;
        if last == 1 { return Ok(out) }
    }
}

#[cfg(test)]
mod limit_tests {
    use super::*;
    #[test]
    fn manifest_kdf_params_are_bounded() {
        assert!(KdfParams::interactive().within_limits());
        assert!(KdfParams::insecure_fast().within_limits());
        assert!(!KdfParams { m_kib: u32::MAX, t: 3, p: 1 }.within_limits());
        assert!(!KdfParams { m_kib: 64 * 1024, t: 1_000_000, p: 1 }.within_limits());
        assert!(!KdfParams { m_kib: 64 * 1024, t: 3, p: 0 }.within_limits());
    }
    #[test]
    fn a_chunk_length_past_the_end_is_refused_without_overflow() {
        let keys = Keys { enc: [1; 32], name: [2; 32] };
        let mut sealed = seal(&keys, b"hello");
        let n = sealed.len();
        sealed[16..20].copy_from_slice(&u32::MAX.to_be_bytes());
        sealed.truncate(n);
        assert!(open(&keys, &sealed).is_err());
    }
}
