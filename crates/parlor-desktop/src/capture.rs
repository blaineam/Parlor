// SPDX-License-Identifier: AGPL-3.0-or-later
//! Clips: "Record a clip" in the pause menu (and F9) turns the game's picture into a looping GIF, like Apple's capture clips and
//! `GIFExport` (15 frames a second, at most 480 pixels wide). The encoder is written here (a fixed 252-colour palette and a plain LZW
//! coder) so no codec is added to the program. Clips are saved in `Captures/` in the library folder and stay on this computer.
use crate::app::App;
use std::time::{Duration, Instant};

pub const FPS: u32 = 15;
pub const MAX_WIDTH: usize = 480;
/// A clip never runs longer than this; the oldest seconds are not kept, the recording just stops.
pub const MAX_SECONDS: u64 = 20;

/// Palette index of an RGB colour in the fixed 6 x 7 x 6 cube (252 colours).
pub fn palette_index(r: u8, g: u8, b: u8) -> u8 {
    let r6 = (r as u32 * 5 + 127) / 255;
    let g7 = (g as u32 * 6 + 127) / 255;
    let b6 = (b as u32 * 5 + 127) / 255;
    (r6 * 42 + g7 * 6 + b6) as u8
}

fn palette() -> Vec<u8> {
    let mut p = Vec::with_capacity(768);
    for i in 0..256u32 {
        let (r6, g7, b6) = ((i / 42).min(5), ((i % 42) / 6).min(6), i % 6);
        p.push((r6 * 255 / 5) as u8);
        p.push((g7 * 255 / 6) as u8);
        p.push((b6 * 255 / 5) as u8);
    }
    p
}

/// A frame reduced for the clip: palette indices, `w` x `h`.
pub struct Small {
    pub w: usize,
    pub h: usize,
    pub idx: Vec<u8>,
}

/// Shrinks a BGRA frame by whole-number steps until it is at most `MAX_WIDTH` wide, and maps it to the palette.
pub fn reduce(bgra: &[u8], w: usize, h: usize) -> Small {
    let step = w.div_ceil(MAX_WIDTH).max(1);
    let (ow, oh) = (w / step, h / step);
    let mut idx = Vec::with_capacity(ow * oh);
    for y in 0..oh {
        for x in 0..ow {
            let i = ((y * step) * w + x * step) * 4;
            idx.push(palette_index(bgra[i + 2], bgra[i + 1], bgra[i]));
        }
    }
    Small { w: ow, h: oh, idx }
}

struct Bits {
    out: Vec<u8>,
    acc: u32,
    n: u32,
}

impl Bits {
    fn put(&mut self, code: u32, size: u32) {
        self.acc |= code << self.n;
        self.n += size;
        while self.n >= 8 {
            self.out.push((self.acc & 0xFF) as u8);
            self.acc >>= 8;
            self.n -= 8;
        }
    }
    fn flush(&mut self) {
        if self.n > 0 {
            self.out.push((self.acc & 0xFF) as u8);
        }
        self.acc = 0;
        self.n = 0;
    }
}

/// GIF's variable-width LZW with 8-bit symbols.
fn lzw(data: &[u8]) -> Vec<u8> {
    const CLEAR: u32 = 256;
    const END: u32 = 257;
    let mut bits = Bits { out: vec![], acc: 0, n: 0 };
    let mut dict: std::collections::HashMap<(u32, u8), u32> = std::collections::HashMap::new();
    let (mut next, mut size) = (258u32, 9u32);
    bits.put(CLEAR, size);
    let mut it = data.iter();
    let Some(&first) = it.next() else {
        bits.put(END, size);
        bits.flush();
        return bits.out;
    };
    let mut cur = first as u32;
    for &b in it {
        if let Some(&c) = dict.get(&(cur, b)) {
            cur = c;
            continue;
        }
        bits.put(cur, size);
        if next < 4096 {
            dict.insert((cur, b), next);
            if next == (1 << size) && size < 12 {
                size += 1;
            }
            next += 1;
        } else {
            bits.put(CLEAR, size);
            dict.clear();
            next = 258;
            size = 9;
        }
        cur = b as u32;
    }
    bits.put(cur, size);
    bits.put(END, size);
    bits.flush();
    bits.out
}

/// Collects frames and writes one looping GIF89a.
pub struct Encoder {
    pub w: usize,
    pub h: usize,
    frames: Vec<Vec<u8>>,
}

impl Encoder {
    pub fn new(w: usize, h: usize) -> Encoder {
        Encoder { w, h, frames: vec![] }
    }

    pub fn len(&self) -> usize {
        self.frames.len()
    }

    pub fn add(&mut self, s: &Small) {
        if s.w == self.w && s.h == self.h {
            self.frames.push(s.idx.clone());
        }
    }

    pub fn finish(&self) -> Vec<u8> {
        let mut g = Vec::new();
        g.extend_from_slice(b"GIF89a");
        g.extend_from_slice(&(self.w as u16).to_le_bytes());
        g.extend_from_slice(&(self.h as u16).to_le_bytes());
        g.extend_from_slice(&[0xF7, 0, 0]); // global table, 8 bits, 256 entries
        g.extend_from_slice(&palette());
        g.extend_from_slice(&[0x21, 0xFF, 0x0B]);
        g.extend_from_slice(b"NETSCAPE2.0");
        g.extend_from_slice(&[0x03, 0x01, 0x00, 0x00, 0x00]); // loop forever
        let delay = (100 / FPS) as u16;
        for f in &self.frames {
            g.extend_from_slice(&[0x21, 0xF9, 0x04, 0x00]);
            g.extend_from_slice(&delay.to_le_bytes());
            g.extend_from_slice(&[0x00, 0x00]);
            g.push(0x2C);
            g.extend_from_slice(&[0, 0, 0, 0]);
            g.extend_from_slice(&(self.w as u16).to_le_bytes());
            g.extend_from_slice(&(self.h as u16).to_le_bytes());
            g.push(0x00);
            g.push(8);
            for chunk in lzw(f).chunks(255) {
                g.push(chunk.len() as u8);
                g.extend_from_slice(chunk);
            }
            g.push(0);
        }
        g.push(0x3B);
        g
    }
}

/// An active recording.
pub struct Recorder {
    enc: Option<Encoder>,
    pub started: Instant,
    last: Instant,
}

impl Recorder {
    pub fn new() -> Recorder {
        let now = Instant::now();
        Recorder { enc: None, started: now, last: now - Duration::from_secs(1) }
    }

    /// Offers the current picture; takes it when a frame is due. True once the clip has reached its limit.
    pub fn offer(&mut self, bgra: &[u8], w: usize, h: usize) -> bool {
        if w == 0 || h == 0 || self.last.elapsed() < Duration::from_millis(1000 / FPS as u64) {
            return self.started.elapsed().as_secs() >= MAX_SECONDS;
        }
        self.last = Instant::now();
        let s = reduce(bgra, w, h);
        let enc = self.enc.get_or_insert_with(|| Encoder::new(s.w, s.h));
        enc.add(&s);
        self.started.elapsed().as_secs() >= MAX_SECONDS
    }

    pub fn frames(&self) -> usize {
        self.enc.as_ref().map(|e| e.len()).unwrap_or(0)
    }

    pub fn finish(self) -> Option<Vec<u8>> {
        self.enc.filter(|e| e.len() > 0).map(|e| e.finish())
    }
}

impl App {
    pub fn recording(&self) -> bool {
        self.recorder.is_some()
    }

    pub fn toggle_recording(&mut self) {
        let t = crate::i18n::tr;
        if self.recorder.is_some() {
            self.stop_recording();
        } else if self.playing.is_some() {
            self.recorder = Some(Recorder::new());
            self.say(t("Recording a clip. Press F9 or use the pause menu to stop."));
        }
    }

    /// Writes the clip to `Captures/` and says where it went.
    pub fn stop_recording(&mut self) {
        let t = crate::i18n::tr;
        let Some(r) = self.recorder.take() else { return };
        match r.finish() {
            Some(bytes) => {
                let dir = self.paths.dir("Captures");
                let path = dir.join(format!("parlor-{}.gif", parlor_import::library::now_ms()));
                match parlor_import::library::write_atomic(&path, &bytes) {
                    Ok(_) => self.say(crate::i18n::fill("Clip saved: {name}", &[("name", &path.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default())])),
                    Err(_) => self.say(t("Could not save the clip")),
                }
            }
            None => self.say(t("Nothing was recorded")),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A reference GIF LZW decoder, to prove the encoder's output is what a viewer expects.
    fn unlzw(data: &[u8]) -> Vec<u8> {
        let mut out = vec![];
        let mut dict: Vec<Vec<u8>> = (0..256u32).map(|i| vec![i as u8]).collect();
        dict.push(vec![]);
        dict.push(vec![]);
        let (mut size, mut acc, mut n, mut pos) = (9u32, 0u32, 0u32, 0usize);
        let mut prev: Option<Vec<u8>> = None;
        loop {
            while n < size {
                if pos >= data.len() {
                    return out;
                }
                acc |= (data[pos] as u32) << n;
                pos += 1;
                n += 8;
            }
            let code = acc & ((1 << size) - 1);
            acc >>= size;
            n -= size;
            if code == 256 {
                dict.truncate(258);
                size = 9;
                prev = None;
                continue;
            }
            if code == 257 {
                return out;
            }
            let entry = if (code as usize) < dict.len() {
                dict[code as usize].clone()
            } else {
                let p = prev.clone().unwrap();
                let mut e = p.clone();
                e.push(p[0]);
                e
            };
            out.extend_from_slice(&entry);
            if let Some(p) = prev {
                let mut e = p;
                e.push(entry[0]);
                dict.push(e);
                if dict.len() == (1 << size) && size < 12 {
                    size += 1;
                }
            }
            prev = Some(entry);
        }
    }

    #[test]
    fn lzw_round_trips_flat_noisy_and_long_data() {
        let flat = vec![7u8; 5000];
        let noisy: Vec<u8> = (0..20_000u32).map(|i| ((i * 2654435761u32) >> 13) as u8).collect();
        let patterned: Vec<u8> = (0..60_000u32).map(|i| ((i / 7) % 253) as u8).collect();
        for d in [flat, noisy, patterned, vec![1u8], vec![]] {
            assert_eq!(unlzw(&lzw(&d)), d);
        }
    }

    #[test]
    fn a_clip_is_a_valid_looping_gif() {
        let (w, h) = (64usize, 48usize);
        let mut bgra = vec![0u8; w * h * 4];
        let mut enc = Encoder::new(w, h);
        for f in 0..3u8 {
            for (i, px) in bgra.chunks_exact_mut(4).enumerate() {
                px.copy_from_slice(&[(i as u8).wrapping_add(f * 40), 30, 200, 255]);
            }
            enc.add(&reduce(&bgra, w, h));
        }
        let g = enc.finish();
        assert_eq!(&g[..6], b"GIF89a");
        assert_eq!(u16::from_le_bytes([g[6], g[7]]) as usize, w);
        assert_eq!(u16::from_le_bytes([g[8], g[9]]) as usize, h);
        assert_eq!(*g.last().unwrap(), 0x3B);
        assert!(g.windows(11).any(|x| x == b"NETSCAPE2.0"));
        assert_eq!(g.iter().filter(|&&b| b == 0x2C).count() >= 3, true);
    }

    #[test]
    fn wide_frames_are_shrunk_to_the_limit() {
        let (w, h) = (1280usize, 720usize);
        let s = reduce(&vec![0u8; w * h * 4], w, h);
        assert!(s.w <= MAX_WIDTH && s.w > 0);
        assert_eq!(s.idx.len(), s.w * s.h);
        let small = reduce(&vec![0u8; 160 * 144 * 4], 160, 144);
        assert_eq!((small.w, small.h), (160, 144));
    }

    #[test]
    fn palette_covers_black_and_white_without_yellow_bias() {
        let p = palette();
        let i = palette_index(255, 255, 255) as usize;
        assert_eq!(&p[i * 3..i * 3 + 3], &[255, 255, 255]);
        let i = palette_index(0, 0, 0) as usize;
        assert_eq!(&p[i * 3..i * 3 + 3], &[0, 0, 0]);
        assert!(palette_index(255, 255, 255) < 252);
    }
}
