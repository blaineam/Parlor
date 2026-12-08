// SPDX-License-Identifier: AGPL-3.0-or-later
//! MAME CHD container header (v3 to v5), read without decompressing anything. `sha1` is the hash of the decoded content
//! (v5: the data SHA-1, which is what disc databases list).

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ChdHeader {
    pub version: u32,
    pub logical_bytes: u64,
    pub hunk_bytes: u32,
    pub sha1: String,
    pub raw_sha1: String,
    pub has_parent: bool,
}

pub const TAG: &[u8; 8] = b"MComprHD";

pub fn parse(d: &[u8]) -> Option<ChdHeader> {
    let b = &d[..d.len().min(128)];
    if b.len() < 16 || &b[0..8] != TAG {
        return None;
    }
    let u32_at = |o: usize| -> u32 {
        if b.len() >= o + 4 {
            u32::from_be_bytes([b[o], b[o + 1], b[o + 2], b[o + 3]])
        } else {
            0
        }
    };
    let u64_at = |o: usize| -> u64 { (u32_at(o) as u64) << 32 | u32_at(o + 4) as u64 };
    let hex = |o: usize, n: usize| -> String {
        if b.len() >= o + n {
            b[o..o + n].iter().map(|x| format!("{x:02x}")).collect()
        } else {
            String::new()
        }
    };
    let zero = |s: &str| s.is_empty() || s.bytes().all(|c| c == b'0');
    let (len, version) = (u32_at(8), u32_at(12));
    match (version, len) {
        (5, 124) => Some(ChdHeader {
            version: 5,
            logical_bytes: u64_at(32),
            hunk_bytes: u32_at(56),
            sha1: hex(84, 20),
            raw_sha1: hex(64, 20),
            has_parent: !zero(&hex(104, 20)),
        }),
        (4, 108) => Some(ChdHeader {
            version: 4,
            logical_bytes: u64_at(28),
            hunk_bytes: u32_at(44),
            sha1: hex(48, 20),
            raw_sha1: hex(88, 20),
            has_parent: !zero(&hex(68, 20)),
        }),
        (3, 120) => Some(ChdHeader {
            version: 3,
            logical_bytes: u64_at(28),
            hunk_bytes: u32_at(76),
            sha1: hex(80, 20),
            raw_sha1: String::new(),
            has_parent: !zero(&hex(100, 20)),
        }),
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    fn v5() -> Vec<u8> {
        let mut h = b"MComprHD".to_vec();
        h.extend(124u32.to_be_bytes());
        h.extend(5u32.to_be_bytes());
        h.resize(124, 0);
        h[32..40].copy_from_slice(&0x0123_4567_89ABu64.to_be_bytes());
        h[56..60].copy_from_slice(&19584u32.to_be_bytes());
        h[64..84].fill(0x11);
        for i in 0..20 {
            h[84 + i] = i as u8;
        }
        h
    }
    #[test]
    fn header_v5() {
        let mut h = v5();
        let p = parse(&h).unwrap();
        assert_eq!(p.version, 5);
        assert_eq!(p.logical_bytes, 0x0123_4567_89AB);
        assert_eq!(p.hunk_bytes, 19584);
        assert_eq!(p.sha1, "000102030405060708090a0b0c0d0e0f10111213");
        assert_eq!(p.raw_sha1, "11".repeat(20));
        assert!(!p.has_parent);
        h[104] = 1;
        assert!(parse(&h).unwrap().has_parent);
        assert!(parse(b"NotAChdFileAtAll").is_none());
        assert!(parse(&h[..10]).is_none());
    }
}
