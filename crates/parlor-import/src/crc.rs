// SPDX-License-Identifier: AGPL-3.0-or-later
//! Incremental CRC-32 (IEEE), so large files are hashed in chunks and never loaded whole.

const fn table() -> [u32; 256] {
    let mut t = [0u32; 256];
    let mut i = 0;
    while i < 256 {
        let mut c = i as u32;
        let mut k = 0;
        while k < 8 {
            c = if c & 1 != 0 { 0xEDB8_8320 ^ (c >> 1) } else { c >> 1 };
            k += 1;
        }
        t[i] = c;
        i += 1;
    }
    t
}
static TABLE: [u32; 256] = table();

#[derive(Clone, Copy)]
pub struct Crc32 {
    state: u32,
}

impl Default for Crc32 {
    fn default() -> Self {
        Crc32 { state: 0xFFFF_FFFF }
    }
}

impl Crc32 {
    pub fn new() -> Crc32 {
        Crc32::default()
    }
    pub fn update(&mut self, bytes: &[u8]) {
        let mut c = self.state;
        for b in bytes {
            c = TABLE[((c ^ *b as u32) & 0xFF) as usize] ^ (c >> 8);
        }
        self.state = c;
    }
    pub fn value(&self) -> u32 {
        self.state ^ 0xFFFF_FFFF
    }
    /// Eight upper-case hex digits, the way the databases and the Apple app write it.
    pub fn hex(&self) -> String {
        format!("{:08X}", self.value())
    }
}

pub fn crc32(bytes: &[u8]) -> u32 {
    let mut c = Crc32::new();
    c.update(bytes);
    c.value()
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn known_vector_and_chunking() {
        let mut c = Crc32::new();
        c.update(b"1234");
        c.update(b"56789");
        assert_eq!(c.hex(), "CBF43926");
        assert_eq!(crc32(b"123456789"), 0xCBF4_3926);
    }
}
