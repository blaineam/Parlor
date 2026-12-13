// SPDX-License-Identifier: AGPL-3.0-or-later
//! What a `.swf` file is, read from its header alone (port of `FlashFormat.swift`). A movie starts with a three letter signature
//! ("FWS" plain, "CWS" zlib after the first 8 bytes, "ZWS" LZMA after them), a version byte and the length of the unpacked file.
//! Extensions lie (and zips hold renamed files); the signature does not.
use std::io::Read;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Packing {
    None,
    Zlib,
    Lzma,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Header {
    pub packing: Packing,
    /// SWF version, 1 to 50.
    pub version: u8,
    pub declared_length: u32,
}

/// The header, or None when these bytes are not a Flash movie.
pub fn sniff(head: &[u8]) -> Option<Header> {
    if head.len() < 8 {
        return None;
    }
    let packing = match &head[..3] {
        b"FWS" => Packing::None,
        b"CWS" => Packing::Zlib,
        b"ZWS" => Packing::Lzma,
        _ => return None,
    };
    let version = head[3];
    if !(1..=50).contains(&version) {
        return None;
    }
    let declared_length = u32::from_le_bytes([head[4], head[5], head[6], head[7]]);
    // The unpacked length covers the 8 header bytes, a RECT (at least 1 byte), a frame rate and a frame count.
    if declared_length < 12 {
        return None;
    }
    Some(Header { packing, version, declared_length })
}

/// The movie's stage size in pixels, when it can be read without an LZMA decoder (plain and zlib movies).
pub fn stage_size(data: &[u8]) -> Option<(u32, u32)> {
    let h = sniff(data)?;
    let body: Vec<u8> = match h.packing {
        Packing::None => data[8..data.len().min(8 + 32)].to_vec(),
        Packing::Zlib => {
            let mut out = vec![0u8; 32];
            let mut dec = flate2::read::ZlibDecoder::new(&data[8..]);
            let mut n = 0;
            while n < out.len() {
                match dec.read(&mut out[n..]) {
                    Ok(0) | Err(_) => break,
                    Ok(k) => n += k,
                }
            }
            out.truncate(n);
            out
        }
        Packing::Lzma => return None,
    };
    rect(&body)
}

/// The width and height of a leading SWF RECT (twips, 20 to the pixel).
pub fn rect(b: &[u8]) -> Option<(u32, u32)> {
    let bits = (*b.first()? >> 3) as usize;
    if !(1..=31).contains(&bits) || b.len() < (5 + 4 * bits).div_ceil(8) {
        return None;
    }
    let mut pos = 5usize;
    let mut read = || {
        let mut v: i64 = 0;
        for _ in 0..bits {
            let bit = (b[pos >> 3] >> (7 - (pos & 7))) & 1;
            v = (v << 1) | bit as i64;
            pos += 1;
        }
        if v & (1 << (bits - 1)) != 0 {
            v -= 1 << bits; // sign-extend
        }
        v
    };
    let (xmin, xmax, ymin, ymax) = (read(), read(), read(), read());
    let (w, h) = ((xmax - xmin) / 20, (ymax - ymin) / 20);
    if w <= 0 || h <= 0 || w > 8192 || h > 8192 {
        return None;
    }
    Some((w as u32, h as u32))
}

/// A tiny valid movie for tests: a stage of `w` x `h` pixels, 12 frames per second, a background colour and no frames to speak of.
/// Plain ("FWS") or zlib ("CWS"). Real files come from `Homebrew/flash/burrowpop.py`.
#[cfg(test)]
pub fn tiny_swf(w: u32, h: u32, rgb: [u8; 3], zlib: bool) -> Vec<u8> {
    use std::io::Write;
    // RECT: 16 bits per field; xmin 0, xmax w*20, ymin 0, ymax h*20.
    let mut bits = String::from("10000");
    for v in [0u32, w * 20, 0, h * 20] {
        bits.push_str(&format!("{v:016b}"));
    }
    while bits.len() % 8 != 0 {
        bits.push('0');
    }
    let mut body: Vec<u8> = (0..bits.len() / 8).map(|i| u8::from_str_radix(&bits[i * 8..i * 8 + 8], 2).unwrap()).collect();
    body.extend([0, 12, 1, 0]); // frame rate 12.0 (8.8 fixed), one frame
    body.extend([0x43, 0x02, rgb[0], rgb[1], rgb[2]]); // SetBackgroundColor
    body.extend([0x40, 0x00]); // ShowFrame
    body.extend([0, 0]); // End
    let total = (8 + body.len()) as u32;
    let mut out = Vec::new();
    out.extend(if zlib { b"CWS" } else { b"FWS" });
    out.push(8);
    out.extend(total.to_le_bytes());
    if zlib {
        let mut e = flate2::write::ZlibEncoder::new(Vec::new(), flate2::Compression::default());
        e.write_all(&body).unwrap();
        out.extend(e.finish().unwrap());
    } else {
        out.extend(body);
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_signature_decides_not_the_extension() {
        assert_eq!(sniff(&tiny_swf(550, 400, [1, 2, 3], false)).unwrap().packing, Packing::None);
        assert_eq!(sniff(&tiny_swf(550, 400, [1, 2, 3], true)).unwrap().packing, Packing::Zlib);
        assert_eq!(sniff(b"ZWS\x0a\x40\x00\x00\x00rest").unwrap().packing, Packing::Lzma);
        assert!(sniff(b"MZ\x90\x00\x03\x00\x00\x00").is_none());
        assert!(sniff(b"FWS\x00\x40\x00\x00\x00").is_none(), "version 0");
        assert!(sniff(b"FWS\x33\x40\x00\x00\x00").is_none(), "version 51");
        assert!(sniff(b"FWS\x08\x0b\x00\x00\x00").is_none(), "declared length under 12");
        assert!(sniff(b"FWS\x08").is_none(), "short");
        assert!(sniff(&[]).is_none());
    }

    #[test]
    fn the_stage_size_is_read_from_plain_and_zlib_movies() {
        assert_eq!(stage_size(&tiny_swf(550, 400, [0, 0, 0], false)), Some((550, 400)));
        assert_eq!(stage_size(&tiny_swf(800, 600, [9, 9, 9], true)), Some((800, 600)));
        assert_eq!(stage_size(b"ZWS\x0a\x40\x00\x00\x00rest"), None, "LZMA movies report no size");
        assert_eq!(stage_size(b"nope nope nope"), None);
    }
}
