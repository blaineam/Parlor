// SPDX-License-Identifier: AGPL-3.0-or-later
//! ZIP reader: central directory, Stored + Deflate, ZIP64, streaming extraction to disk. Nothing is ever held whole in
//! memory; entries are inflated through a 1 MiB window. Port of `ZipReader.swift` (same limits, same refusals).
use crate::crc::Crc32;
use flate2::read::DeflateDecoder;
use std::fs::File;
use std::io::{Read, Seek, SeekFrom, Write};
use std::path::{Path, PathBuf};

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Entry {
    pub name: String,
    pub method: u16,
    pub compressed_size: u64,
    pub size: u64,
    pub crc32: u32,
    pub local_offset: u64,
    pub encrypted: bool,
}

impl Entry {
    pub fn is_directory(&self) -> bool {
        self.name.ends_with('/')
    }
}

#[derive(Debug, Clone)]
pub struct Limits {
    pub max_entry_bytes: u64,
    pub max_total_bytes: u64,
    pub max_entries: usize,
    /// Inflated / compressed ratio above which an entry of any real size is refused as a zip bomb.
    pub max_ratio: u64,
    pub ratio_floor: u64,
}

impl Default for Limits {
    fn default() -> Self {
        Limits { max_entry_bytes: 8 << 30, max_total_bytes: 16 << 30, max_entries: 20_000, max_ratio: 1_100, ratio_floor: 8 << 20 }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Failure {
    NotAZip,
    Truncated,
    TooManyEntries,
    UnsupportedMethod(u16),
    Encrypted,
    UnsafePath(String),
    TooLarge(String),
    Bomb(String),
    Corrupt(String),
    CrcMismatch(String),
    Cancelled,
    Io(String),
}

impl std::fmt::Display for Failure {
    /// The sentence the import report shows (same wording as the Apple app).
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        let s = match self {
            Failure::NotAZip => "Not a readable zip file".to_string(),
            Failure::UnsupportedMethod(m) => format!("Zip compression method {m} is not supported (re-zip with Deflate or Store)"),
            Failure::Encrypted => "Password-protected zip".into(),
            Failure::TooLarge(_) => "Too large to unpack safely".into(),
            Failure::Bomb(_) => "Rejected: the archive expands far more than it should".into(),
            Failure::UnsafePath(_) => "Rejected: the archive tries to write outside its folder".into(),
            Failure::CrcMismatch(_) => "Damaged zip (checksum mismatch)".into(),
            Failure::TooManyEntries => "Too many files in the archive".into(),
            Failure::Truncated | Failure::Corrupt(_) => "Damaged zip".into(),
            Failure::Cancelled => "Stopped".into(),
            Failure::Io(m) => m.clone(),
        };
        f.write_str(&s)
    }
}
impl std::error::Error for Failure {}

fn le16(b: &[u8], o: usize) -> u16 {
    u16::from_le_bytes([b[o], b[o + 1]])
}
fn le32(b: &[u8], o: usize) -> u32 {
    u32::from_le_bytes([b[o], b[o + 1], b[o + 2], b[o + 3]])
}
fn le64(b: &[u8], o: usize) -> u64 {
    le32(b, o) as u64 | (le32(b, o + 4) as u64) << 32
}

fn read_at(f: &mut File, off: u64, n: usize) -> Result<Vec<u8>, Failure> {
    f.seek(SeekFrom::Start(off)).map_err(|e| Failure::Io(e.to_string()))?;
    let mut v = vec![0u8; n];
    let mut got = 0;
    while got < n {
        match f.read(&mut v[got..]) {
            Ok(0) => break,
            Ok(k) => got += k,
            Err(e) => return Err(Failure::Io(e.to_string())),
        }
    }
    v.truncate(got);
    Ok(v)
}

pub struct ZipReader {
    pub entries: Vec<Entry>,
    pub limits: Limits,
    file: File,
}

impl ZipReader {
    pub fn open(path: &Path) -> Result<ZipReader, Failure> {
        Self::open_with(path, Limits::default())
    }

    pub fn open_with(path: &Path, limits: Limits) -> Result<ZipReader, Failure> {
        let mut file = File::open(path).map_err(|_| Failure::Io("cannot open".into()))?;
        let entries = read_directory(&mut file, &limits)?;
        Ok(ZipReader { entries, limits, file })
    }

    /// A relative path that stays inside the destination: no absolute paths, drive letters, `..`, NULs or empty parts.
    pub fn safe_relative_path(name: &str) -> Option<String> {
        let n = name.replace('\\', "/");
        if n.is_empty() || n.starts_with('/') || n.contains('\0') {
            return None;
        }
        let parts: Vec<&str> = n.split('/').filter(|p| !p.is_empty()).collect();
        if parts.is_empty() {
            return None;
        }
        for p in &parts {
            if *p == ".." || *p == "." {
                return None;
            }
            if p.chars().count() == 2 && p.ends_with(':') {
                return None;
            }
        }
        Some(parts.join("/"))
    }

    /// Inflates one entry into `destination/<safe path>`, creating folders. Verifies size and CRC and enforces limits.
    /// Returns the file written. On any failure the partial file is deleted.
    pub fn extract(&mut self, e: &Entry, destination: &Path, flatten: bool, is_cancelled: &dyn Fn() -> bool) -> Result<PathBuf, Failure> {
        if e.is_directory() {
            return Err(Failure::Corrupt("directory".into()));
        }
        let rel = Self::safe_relative_path(&e.name).ok_or_else(|| Failure::UnsafePath(e.name.clone()))?;
        if e.encrypted {
            return Err(Failure::Encrypted);
        }
        if e.method != 0 && e.method != 8 {
            return Err(Failure::UnsupportedMethod(e.method));
        }
        let lim = self.limits.clone();
        if e.size > lim.max_entry_bytes {
            return Err(Failure::TooLarge(e.name.clone()));
        }
        if e.size > lim.ratio_floor && (e.compressed_size == 0 || e.size / e.compressed_size.max(1) > lim.max_ratio) {
            return Err(Failure::Bomb(e.name.clone()));
        }
        let rel_path = if flatten { rel.rsplit('/').next().unwrap().to_string() } else { rel };
        let out = destination.join(&rel_path);
        std::fs::create_dir_all(out.parent().unwrap()).map_err(|e| Failure::Io(e.to_string()))?;
        // Belt and braces: the resolved parent must still be inside the destination.
        let dest_abs = std::fs::canonicalize(destination).map_err(|e| Failure::Io(e.to_string()))?;
        let parent_abs = std::fs::canonicalize(out.parent().unwrap()).map_err(|e| Failure::Io(e.to_string()))?;
        if !parent_abs.starts_with(&dest_abs) {
            return Err(Failure::UnsafePath(e.name.clone()));
        }
        let mut w = File::create(&out).map_err(|_| Failure::Io("cannot create".into()))?;
        let r = self.copy_entry(e, &mut w, is_cancelled);
        drop(w);
        if r.is_err() {
            let _ = std::fs::remove_file(&out);
        }
        r.map(|_| out)
    }

    fn copy_entry(&mut self, e: &Entry, w: &mut File, is_cancelled: &dyn Fn() -> bool) -> Result<(), Failure> {
        let hdr = read_at(&mut self.file, e.local_offset, 30)?;
        if hdr.len() != 30 || le32(&hdr, 0) != 0x0403_4b50 {
            return Err(Failure::Corrupt("local header".into()));
        }
        let data_start = e.local_offset + 30 + le16(&hdr, 26) as u64 + le16(&hdr, 28) as u64;
        self.file.seek(SeekFrom::Start(data_start)).map_err(|e| Failure::Io(e.to_string()))?;
        let limit = self.limits.max_entry_bytes;
        let src = (&mut self.file).take(e.compressed_size);
        let mut reader: Box<dyn Read + '_> = if e.method == 0 { Box::new(src) } else { Box::new(DeflateDecoder::new(src)) };
        let mut crc = Crc32::new();
        let mut produced: u64 = 0;
        let mut buf = vec![0u8; 1 << 20];
        loop {
            if is_cancelled() {
                return Err(Failure::Cancelled);
            }
            let n = match reader.read(&mut buf) {
                Ok(n) => n,
                Err(err) if err.kind() == std::io::ErrorKind::UnexpectedEof => return Err(Failure::Truncated),
                Err(_) => return Err(Failure::Corrupt(e.name.clone())),
            };
            if n == 0 {
                break;
            }
            produced += n as u64;
            if produced > e.size || produced > limit {
                return Err(Failure::Bomb(e.name.clone()));
            }
            crc.update(&buf[..n]);
            w.write_all(&buf[..n]).map_err(|e| Failure::Io(e.to_string()))?;
        }
        if e.method == 0 && produced < e.compressed_size {
            return Err(Failure::Truncated);
        }
        if produced != e.size {
            return Err(Failure::Corrupt("size mismatch".into()));
        }
        if crc.value() != e.crc32 {
            return Err(Failure::CrcMismatch(e.name.clone()));
        }
        Ok(())
    }
}

fn read_directory(f: &mut File, limits: &Limits) -> Result<Vec<Entry>, Failure> {
    let end = f.seek(SeekFrom::End(0)).map_err(|e| Failure::Io(e.to_string()))?;
    if end < 22 {
        return Err(Failure::NotAZip);
    }
    let tail_len = end.min(22 + 65_535 + 20) as usize;
    let tail_start = end - tail_len as u64;
    let tail = read_at(f, tail_start, tail_len)?;
    let mut eocd: Option<usize> = None;
    let mut i = tail.len() as isize - 22;
    while i >= 0 {
        if le32(&tail, i as usize) == 0x0605_4b50 {
            eocd = Some(i as usize);
            break;
        }
        i -= 1;
    }
    let eocd = eocd.ok_or(Failure::NotAZip)?;
    let mut count = le16(&tail, eocd + 10) as u64;
    let mut cd_size = le32(&tail, eocd + 12) as u64;
    let mut cd_offset = le32(&tail, eocd + 16) as u64;
    if (count == 0xFFFF || cd_size == 0xFFFF_FFFF || cd_offset == 0xFFFF_FFFF) && eocd >= 20 && le32(&tail, eocd - 20) == 0x0706_4b50 {
        let z64 = le64(&tail, eocd - 20 + 8);
        let rec = read_at(f, z64, 56)?;
        if rec.len() < 56 || le32(&rec, 0) != 0x0606_4b50 {
            return Err(Failure::Corrupt("zip64 end record".into()));
        }
        count = le64(&rec, 32);
        cd_size = le64(&rec, 40);
        cd_offset = le64(&rec, 48);
    }
    if count > limits.max_entries as u64 {
        return Err(Failure::TooManyEntries);
    }
    if cd_size > 256 << 20 || cd_offset + cd_size > end {
        return Err(Failure::Corrupt("central directory".into()));
    }
    let cd = read_at(f, cd_offset, cd_size as usize)?;
    if cd.len() != cd_size as usize {
        return Err(Failure::Truncated);
    }
    let mut out = vec![];
    let mut p = 0usize;
    for _ in 0..count {
        if p + 46 > cd.len() || le32(&cd, p) != 0x0201_4b50 {
            return Err(Failure::Corrupt("central entry".into()));
        }
        let flags = le16(&cd, p + 8);
        let method = le16(&cd, p + 10);
        let crc = le32(&cd, p + 16);
        let mut csize = le32(&cd, p + 20) as u64;
        let mut usize_ = le32(&cd, p + 24) as u64;
        let (nlen, xlen, clen) = (le16(&cd, p + 28) as usize, le16(&cd, p + 30) as usize, le16(&cd, p + 32) as usize);
        let mut local = le32(&cd, p + 42) as u64;
        if p + 46 + nlen + xlen + clen > cd.len() {
            return Err(Failure::Corrupt("central entry length".into()));
        }
        let name = String::from_utf8_lossy(&cd[p + 46..p + 46 + nlen]).into_owned();
        let mut x = p + 46 + nlen;
        let x_end = x + xlen;
        while x + 4 <= x_end {
            let id = le16(&cd, x);
            let sz = le16(&cd, x + 2) as usize;
            if id == 0x0001 && x + 4 + sz <= x_end {
                let mut q = x + 4;
                if usize_ == 0xFFFF_FFFF && q + 8 <= x_end {
                    usize_ = le64(&cd, q);
                    q += 8;
                }
                if csize == 0xFFFF_FFFF && q + 8 <= x_end {
                    csize = le64(&cd, q);
                    q += 8;
                }
                if local == 0xFFFF_FFFF && q + 8 <= x_end {
                    local = le64(&cd, q);
                }
            }
            x += 4 + sz;
        }
        out.push(Entry { name, method, compressed_size: csize, size: usize_, crc32: crc, local_offset: local, encrypted: flags & 1 != 0 });
        p += 46 + nlen + xlen + clen;
    }
    Ok(out)
}

#[cfg(test)]
pub mod testzip {
    //! A synthetic zip builder (stored or deflate; optional zip64). Fixtures are generated from synthetic bytes only.
    use crate::crc::crc32;
    use flate2::write::DeflateEncoder;
    use flate2::Compression;
    use std::io::Write;

    pub struct Spec {
        pub name: String,
        pub data: Vec<u8>,
        pub deflate: bool,
        pub zip64: bool,
        pub bad_crc: bool,
    }
    impl Spec {
        pub fn new(name: &str, data: Vec<u8>) -> Spec {
            Spec { name: name.into(), data, deflate: false, zip64: false, bad_crc: false }
        }
    }
    pub fn le(v: u64, n: usize) -> Vec<u8> {
        (0..n).map(|i| ((v >> (8 * i)) & 255) as u8).collect()
    }
    pub fn zip(specs: &[Spec]) -> Vec<u8> {
        let (mut out, mut central) = (vec![], vec![]);
        let mut any64 = false;
        for sp in specs {
            let payload = if sp.deflate {
                let mut e = DeflateEncoder::new(vec![], Compression::default());
                e.write_all(&sp.data).unwrap();
                e.finish().unwrap()
            } else {
                sp.data.clone()
            };
            let crc = if sp.bad_crc { crc32(&sp.data) ^ 1 } else { crc32(&sp.data) };
            let nm = sp.name.as_bytes();
            let offset = out.len();
            let m = if sp.deflate { 8 } else { 0 };
            out.extend([le(0x04034b50, 4), le(20, 2), le(0, 2), le(m, 2), le(0, 4), le(crc as u64, 4), le(payload.len() as u64, 4), le(sp.data.len() as u64, 4), le(nm.len() as u64, 2), le(0, 2), nm.to_vec()].concat());
            out.extend(&payload);
            let (mut extra, mut cs, mut us) = (vec![], payload.len() as u64, sp.data.len() as u64);
            if sp.zip64 {
                any64 = true;
                extra = [le(1, 2), le(16, 2), le(us, 8), le(cs, 8)].concat();
                cs = 0xFFFF_FFFF;
                us = 0xFFFF_FFFF;
            }
            central.extend(
                [le(0x02014b50, 4), le(45, 2), le(20, 2), le(0, 2), le(m, 2), le(0, 4), le(crc as u64, 4), le(cs, 4), le(us, 4), le(nm.len() as u64, 2), le(extra.len() as u64, 2), le(0, 2), le(0, 2), le(0, 2), le(0, 4), le(offset as u64, 4), nm.to_vec(), extra].concat(),
            );
        }
        let cd_offset = out.len();
        out.extend(&central);
        let n = specs.len() as u64;
        if any64 {
            let z64 = out.len();
            out.extend([le(0x06064b50, 4), le(44, 8), le(45, 2), le(45, 2), le(0, 4), le(0, 4), le(n, 8), le(n, 8), le(central.len() as u64, 8), le(cd_offset as u64, 8)].concat());
            out.extend([le(0x07064b50, 4), le(0, 4), le(z64 as u64, 8), le(1, 4)].concat());
            out.extend([le(0x06054b50, 4), le(0, 2), le(0, 2), le(0xFFFF, 2), le(0xFFFF, 2), le(0xFFFF_FFFF, 4), le(0xFFFF_FFFF, 4), le(0, 2)].concat());
        } else {
            out.extend([le(0x06054b50, 4), le(0, 2), le(0, 2), le(n, 2), le(n, 2), le(central.len() as u64, 4), le(cd_offset as u64, 4), le(0, 2)].concat());
        }
        out
    }
}

#[cfg(test)]
pub mod tests_support {
    use std::path::PathBuf;
    pub fn tmp(tag: &str) -> PathBuf {
        let d = std::env::temp_dir().join(format!("parlor-import-{tag}-{}-{}", std::process::id(), crate::library::new_uuid()));
        std::fs::create_dir_all(&d).unwrap();
        d
    }
}

#[cfg(test)]
mod tests {
    use super::testzip::*;
    use super::tests_support::tmp;
    use super::*;

    fn pseudo(n: usize) -> Vec<u8> {
        let mut x: u32 = 12345;
        (0..n).map(|_| { x = x.wrapping_mul(1664525).wrapping_add(1013904223); (x >> 24) as u8 }).collect()
    }
    fn write(d: &Path, bytes: &[u8], name: &str) -> PathBuf {
        let p = d.join(name);
        std::fs::write(&p, bytes).unwrap();
        p
    }
    const NO: &dyn Fn() -> bool = &|| false;

    #[test]
    fn stored_and_deflate_round_trip() {
        let t = tmp("zip1");
        let (a, b) = (pseudo(5000), vec![7u8; 3_000_000]);
        let mut sb = Spec::new("dir/b.bin", b.clone());
        sb.deflate = true;
        let url = write(&t, &zip(&[Spec::new("a.bin", a.clone()), sb]), "a.zip");
        let mut z = ZipReader::open(&url).unwrap();
        assert_eq!(z.entries.iter().map(|e| e.name.as_str()).collect::<Vec<_>>(), ["a.bin", "dir/b.bin"]);
        let out = t.join("out");
        let es = z.entries.clone();
        z.extract(&es[0], &out, false, NO).unwrap();
        z.extract(&es[1], &out, false, NO).unwrap();
        assert_eq!(std::fs::read(out.join("a.bin")).unwrap(), a);
        assert_eq!(std::fs::read(out.join("dir/b.bin")).unwrap(), b);
    }

    #[test]
    fn zip64_directory() {
        let t = tmp("zip2");
        let d = pseudo(2000);
        let mut s = Spec::new("x.bin", d.clone());
        s.deflate = true;
        s.zip64 = true;
        let mut z = ZipReader::open(&write(&t, &zip(&[s]), "a.zip")).unwrap();
        assert_eq!(z.entries[0].size, 2000);
        let e = z.entries[0].clone();
        z.extract(&e, &t.join("o"), false, NO).unwrap();
        assert_eq!(std::fs::read(t.join("o/x.bin")).unwrap(), d);
    }

    #[test]
    fn zip_slip_rejected() {
        let t = tmp("zip3");
        for evil in ["../evil.bin", "/abs/evil.bin", "a/../../evil.bin", "C:/evil.bin", "..\\evil.bin"] {
            let mut z = ZipReader::open(&write(&t, &zip(&[Spec::new(evil, vec![1, 2, 3])]), "a.zip")).unwrap();
            let e = z.entries[0].clone();
            assert_eq!(z.extract(&e, &t.join("o"), false, NO).unwrap_err(), Failure::UnsafePath(evil.into()), "{evil}");
        }
        assert!(!t.join("evil.bin").exists());
        assert_eq!(ZipReader::safe_relative_path("a//b/./c"), None);
        assert_eq!(ZipReader::safe_relative_path("a/b/c.bin").as_deref(), Some("a/b/c.bin"));
    }

    #[test]
    fn bomb_limits() {
        let t = tmp("zip4");
        let mut s = Spec::new("z.bin", vec![0u8; 4_000_000]);
        s.deflate = true;
        let url = write(&t, &zip(&[s]), "a.zip");
        let lim = Limits { ratio_floor: 1000, max_ratio: 50, ..Limits::default() };
        let mut z = ZipReader::open_with(&url, lim).unwrap();
        let e = z.entries[0].clone();
        assert_eq!(z.extract(&e, &t.join("o"), false, NO).unwrap_err(), Failure::Bomb("z.bin".into()));
        let small = Limits { max_entry_bytes: 1000, ratio_floor: 1 << 40, ..Limits::default() };
        let mut z2 = ZipReader::open_with(&url, small).unwrap();
        let e2 = z2.entries[0].clone();
        assert!(z2.extract(&e2, &t.join("o2"), false, NO).is_err());
        let few = Limits { max_entries: 1, ..Limits::default() };
        let two = write(&t, &zip(&[Spec::new("a", vec![1]), Spec::new("b", vec![2])]), "two.zip");
        assert!(ZipReader::open_with(&two, few).is_err());
    }

    #[test]
    fn declared_size_lie_and_crc() {
        let t = tmp("zip5");
        let mut s = Spec::new("c.bin", pseudo(100));
        s.bad_crc = true;
        let mut z = ZipReader::open(&write(&t, &zip(&[s]), "a.zip")).unwrap();
        let e = z.entries[0].clone();
        assert_eq!(z.extract(&e, &t.join("o"), false, NO).unwrap_err(), Failure::CrcMismatch("c.bin".into()));
        assert!(!t.join("o/c.bin").exists(), "partial file removed");
        assert!(ZipReader::open(&write(&t, &[1u8; 100], "junk.zip")).is_err());
    }

    #[test]
    fn encrypted_and_cancel() {
        let t = tmp("zip6");
        let mut bytes = zip(&[Spec::new("e.bin", pseudo(100))]);
        // set the encrypted flag (bit 0) in the central directory entry
        let cd = bytes.windows(4).rposition(|w| w == [0x50, 0x4b, 0x01, 0x02]).unwrap();
        bytes[cd + 8] |= 1;
        let mut z = ZipReader::open(&write(&t, &bytes, "e.zip")).unwrap();
        let e = z.entries[0].clone();
        assert_eq!(z.extract(&e, &t.join("o"), false, NO).unwrap_err(), Failure::Encrypted);
        let mut z2 = ZipReader::open(&write(&t, &zip(&[Spec::new("a.bin", pseudo(100))]), "a.zip")).unwrap();
        let e2 = z2.entries[0].clone();
        assert_eq!(z2.extract(&e2, &t.join("o"), false, &|| true).unwrap_err(), Failure::Cancelled);
    }
}
