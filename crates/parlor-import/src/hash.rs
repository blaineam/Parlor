// SPDX-License-Identifier: AGPL-3.0-or-later
//! Streaming hashes. Hashes a game the way the No-Intro / Redump databases do: copier headers (iNES, SNES, PC Engine, Lynx,
//! A7800), interleaved Mega Drive dumps (.smd) and byte-swapped N64 dumps are normalised first. 1 MiB chunks, never whole-file.
use crate::crc::Crc32;
use sha1::{Digest as _, Sha1};
use std::fs::File;
use std::io::{Read, Seek, SeekFrom};
use std::path::Path;

pub const CHUNK: usize = 1 << 20;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct HashResult {
    pub crc32: String,
    /// CRC-32 of the file with `skip` leading bytes removed (copier / iNES / Lynx / A78 headers), when asked for.
    pub crc32_skipped: Option<String>,
    pub sha1: String,
    pub size: u64,
}

/// Hashes a file in 1 MiB chunks. `skip` also computes a CRC with that many leading bytes dropped.
/// `is_cancelled` is polled between chunks; returns `None` if it fires or the file cannot be read.
pub fn hash_file(path: &Path, skip: usize, want_sha1: bool, is_cancelled: &dyn Fn() -> bool) -> Option<HashResult> {
    let mut f = File::open(path).ok()?;
    let (mut full, mut trimmed) = (Crc32::new(), Crc32::new());
    let mut sha = Sha1::new();
    let (mut offset, mut total) = (0usize, 0u64);
    let mut buf = vec![0u8; CHUNK];
    loop {
        if is_cancelled() {
            return None;
        }
        let n = read_full(&mut f, &mut buf).ok()?;
        if n == 0 {
            break;
        }
        let d = &buf[..n];
        full.update(d);
        if want_sha1 {
            sha.update(d);
        }
        if skip > 0 {
            if offset + n > skip {
                trimmed.update(&d[skip.saturating_sub(offset)..]);
            }
            offset += n;
        }
        total += n as u64;
    }
    let digest = if want_sha1 { sha.finalize().iter().map(|b| format!("{b:02x}")).collect() } else { String::new() };
    Some(HashResult { crc32: full.hex(), crc32_skipped: (skip > 0 && total > skip as u64).then(|| trimmed.hex()), sha1: digest, size: total })
}

fn read_full(f: &mut File, buf: &mut [u8]) -> std::io::Result<usize> {
    let mut got = 0;
    while got < buf.len() {
        match f.read(&mut buf[got..])? {
            0 => break,
            k => got += k,
        }
    }
    Ok(got)
}

/// Reads at most `count` bytes from `offset` (header sniffing).
pub fn head(path: &Path, count: usize, offset: u64) -> Vec<u8> {
    let Ok(mut f) = File::open(path) else { return vec![] };
    if f.seek(SeekFrom::Start(offset)).is_err() {
        return vec![];
    }
    let mut v = vec![0u8; count];
    let n = read_full(&mut f, &mut v).unwrap_or(0);
    v.truncate(n);
    v
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum N64Order {
    /// v64: 16-bit pairs swapped
    ByteSwapped,
    /// n64: 32-bit words reversed
    LittleEndian,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Transform {
    None,
    Skip(usize),
    N64(N64Order),
    /// 512-byte header, then 16 KiB blocks (odd bytes first half, even bytes second half)
    Smd,
}

pub const SMD_BLOCK: usize = 16384;

/// Super Magic Drive dump: 512-byte header with 0xAA 0xBB at offsets 8 and 9, then whole 16 KiB blocks.
pub fn is_smd(head: &[u8], size: u64) -> bool {
    head.len() >= 10 && head[8] == 0xAA && head[9] == 0xBB && size > 512 && (size - 512) % SMD_BLOCK as u64 == 0
}

/// The ways this file may be hashed, the raw file first. `head` is at least the first 0x200 bytes (or the whole file).
pub fn transforms(system: &str, head: &[u8], size: u64) -> Vec<Transform> {
    let mut out = vec![Transform::None];
    let h = &head[..head.len().min(16)];
    let starts = |s: &[u8]| h.len() >= s.len() && &h[..s.len()] == s;
    match system {
        "nes" => {
            if (starts(b"NES\x1a") || starts(b"FDS\x1a")) && size > 16 {
                out.push(Transform::Skip(16));
            }
        }
        "snes" if size % 1024 == 512 && size > 512 => out.push(Transform::Skip(512)),
        "pce" if size % 8192 == 512 && size > 512 => out.push(Transform::Skip(512)),
        "lynx" if starts(b"LYNX") && size > 64 => out.push(Transform::Skip(64)),
        "atari7800" if h.len() > 1 && h[1] == 0x41 && size > 128 => out.push(Transform::Skip(128)),
        "genesis" if is_smd(head, size) => out.push(Transform::Smd),
        "n64" if h.len() >= 4 => {
            if h[..4] == [0x37, 0x80, 0x40, 0x12] {
                out.push(Transform::N64(N64Order::ByteSwapped));
            } else if h[..4] == [0x40, 0x12, 0x37, 0x80] {
                out.push(Transform::N64(N64Order::LittleEndian));
            }
        }
        _ => {}
    }
    out
}

/// One 16 KiB block, de-interleaved (odd bytes come first in the file, even bytes second).
pub fn deinterleave_block(block: &[u8], out: &mut Vec<u8>) {
    let half = block.len() / 2;
    let start = out.len();
    out.resize(start + half * 2, 0);
    for i in 0..half {
        out[start + 2 * i + 1] = block[i];
        out[start + 2 * i] = block[half + i];
    }
}

/// The playable Mega Drive image from an interleaved .smd file (what cores that only read plain dumps need).
pub fn deinterleave_smd(data: &[u8]) -> Option<Vec<u8>> {
    if !is_smd(&data[..data.len().min(0x200)], data.len() as u64) {
        return None;
    }
    let mut out = Vec::with_capacity(data.len() - 512);
    let mut off = 512;
    while off + SMD_BLOCK <= data.len() {
        deinterleave_block(&data[off..off + SMD_BLOCK], &mut out);
        off += SMD_BLOCK;
    }
    Some(out)
}

/// N64 dump in big-endian ("z64") order from a byte-swapped (v64) or little-endian (n64) one.
pub fn n64_to_z64(data: &mut [u8], order: N64Order) {
    match order {
        N64Order::ByteSwapped => data.chunks_exact_mut(2).for_each(|c| c.swap(0, 1)),
        N64Order::LittleEndian => data.chunks_exact_mut(4).for_each(|c| c.reverse()),
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Digest {
    pub crc32: String,
    pub sha1: String,
}

/// Every CRC-32 / SHA-1 the file can be known by, the raw file first. Streams in 1 MiB chunks (a 64 MiB N64 dump is converted
/// chunk by chunk; a Mega Drive .smd is read whole because it is at most a few MiB).
pub fn digests(system: &str, path: &Path, is_cancelled: &dyn Fn() -> bool) -> Option<Vec<Digest>> {
    let hd = head(path, 0x200, 0);
    let size = std::fs::metadata(path).ok()?.len();
    let mut out = vec![];
    for t in transforms(system, &hd, size) {
        let d = match t {
            Transform::None => {
                let h = hash_file(path, 0, true, is_cancelled)?;
                Digest { crc32: h.crc32, sha1: h.sha1 }
            }
            Transform::Skip(n) => {
                let h = hash_file(path, n, true, is_cancelled)?;
                // SHA-1 of the trimmed bytes needs its own pass.
                let mut f = File::open(path).ok()?;
                f.seek(SeekFrom::Start(n as u64)).ok()?;
                let mut sha = Sha1::new();
                let mut buf = vec![0u8; CHUNK];
                loop {
                    if is_cancelled() {
                        return None;
                    }
                    let k = read_full(&mut f, &mut buf).ok()?;
                    if k == 0 {
                        break;
                    }
                    sha.update(&buf[..k]);
                }
                Digest { crc32: h.crc32_skipped?, sha1: sha.finalize().iter().map(|b| format!("{b:02x}")).collect() }
            }
            Transform::N64(order) => {
                let mut f = File::open(path).ok()?;
                let (mut crc, mut sha) = (Crc32::new(), Sha1::new());
                let mut buf = vec![0u8; CHUNK];
                loop {
                    if is_cancelled() {
                        return None;
                    }
                    let k = read_full(&mut f, &mut buf).ok()?;
                    if k == 0 {
                        break;
                    }
                    n64_to_z64(&mut buf[..k], order);
                    crc.update(&buf[..k]);
                    sha.update(&buf[..k]);
                }
                Digest { crc32: crc.hex(), sha1: sha.finalize().iter().map(|b| format!("{b:02x}")).collect() }
            }
            Transform::Smd => {
                let data = std::fs::read(path).ok()?;
                let plain = deinterleave_smd(&data)?;
                let mut crc = Crc32::new();
                crc.update(&plain);
                Digest { crc32: crc.hex(), sha1: Sha1::digest(&plain).iter().map(|b| format!("{b:02x}")).collect() }
            }
        };
        out.push(d);
    }
    Some(out)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::zip::tests_support::tmp;

    fn pseudo(n: usize) -> Vec<u8> {
        let mut x: u32 = 12345;
        (0..n).map(|_| { x = x.wrapping_mul(1664525).wrapping_add(1013904223); (x >> 24) as u8 }).collect()
    }

    #[test]
    fn chunked_hash_matches_whole_and_skips() {
        let t = tmp("hash");
        let d = pseudo(3 * (1 << 20) + 17);
        let p = t.join("big.bin");
        std::fs::write(&p, &d).unwrap();
        let h = hash_file(&p, 16, true, &|| false).unwrap();
        assert_eq!(h.crc32, format!("{:08X}", crate::crc::crc32(&d)));
        assert_eq!(h.crc32_skipped.unwrap(), format!("{:08X}", crate::crc::crc32(&d[16..])));
        assert_eq!(h.size, d.len() as u64);
        assert_eq!(h.sha1.len(), 40);
        let polls = std::cell::Cell::new(0);
        assert!(hash_file(&p, 0, false, &|| { polls.set(polls.get() + 1); polls.get() > 1 }).is_none());
    }

    #[test]
    fn nes_header_gives_a_second_digest_and_smd_deinterleaves() {
        let t = tmp("hash2");
        let mut nes = b"NES\x1a".to_vec();
        nes.resize(16, 0);
        nes.extend(pseudo(1000));
        let p = t.join("a.nes");
        std::fs::write(&p, &nes).unwrap();
        let d = digests("nes", &p, &|| false).unwrap();
        assert_eq!(d.len(), 2);
        assert_eq!(d[1].crc32, format!("{:08X}", crate::crc::crc32(&nes[16..])));
        let mut smd = vec![0u8; 512];
        smd[8] = 0xAA;
        smd[9] = 0xBB;
        let block: Vec<u8> = (0..SMD_BLOCK).map(|i| (i % 251) as u8).collect();
        smd.extend(&block);
        let plain = deinterleave_smd(&smd).unwrap();
        assert_eq!(plain.len(), SMD_BLOCK);
        assert_eq!(plain[1], block[0]);
        assert_eq!(plain[0], block[SMD_BLOCK / 2]);
        let mut v64 = [0x80u8, 0x37, 0x12, 0x40, 1, 2];
        n64_to_z64(&mut v64, N64Order::ByteSwapped);
        assert_eq!(v64, [0x37, 0x80, 0x40, 0x12, 2, 1]);
    }
}
