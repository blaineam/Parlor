// SPDX-License-Identifier: AGPL-3.0-or-later
//! The folder abstraction. Paths are relative, `/`-separated, lowercase ASCII (so case-insensitive and
//! backslash-native filesystems behave the same). Implementations must make `write_atomic` all-or-nothing
//! *locally*; the format additionally tolerates a sync client exposing partial files remotely.
use crate::error::{MirrorError, Result};
use std::path::{Path, PathBuf};

#[derive(Debug, Clone, PartialEq)]
pub struct DirEntry {
    pub name: String,
    pub is_dir: bool,
    pub size: u64,
    pub modified_ms: i64,
}

pub trait Storage: Send + Sync {
    fn list(&self, dir: &str) -> Result<Vec<DirEntry>>;
    fn read(&self, path: &str) -> Result<Vec<u8>>;
    fn exists(&self, path: &str) -> bool;
    /// Write to a temp name in the same directory, fsync, rename over `path`. Creates parent dirs.
    fn write_atomic(&self, path: &str, data: &[u8]) -> Result<()>;
    fn remove(&self, path: &str) -> Result<()>;
    fn modified_ms(&self, path: &str) -> Result<i64>;
}

pub struct FsStorage {
    root: PathBuf,
}

fn io(e: std::io::Error, p: &str) -> MirrorError {
    if e.kind() == std::io::ErrorKind::NotFound { MirrorError::NotFound(p.into()) } else { MirrorError::Io(format!("{p}: {e}")) }
}

impl FsStorage {
    pub fn new(root: impl Into<PathBuf>) -> Self { Self { root: root.into() } }
    fn abs(&self, rel: &str) -> PathBuf {
        let mut p = self.root.clone();
        for c in rel.split('/').filter(|c| !c.is_empty() && *c != "." && *c != "..") { p.push(c); }
        p
    }
    pub fn root(&self) -> &Path { &self.root }
}

/// macOS/iOS File Provider "dataless" placeholder: metadata present, bytes not downloaded.
#[cfg(target_vendor = "apple")]
fn is_dataless(p: &Path) -> bool {
    use std::os::unix::ffi::OsStrExt;
    const SF_DATALESS: u32 = 0x4000_0000;
    let Ok(c) = std::ffi::CString::new(p.as_os_str().as_bytes()) else { return false };
    let mut st: libc::stat = unsafe { std::mem::zeroed() };
    unsafe { libc::stat(c.as_ptr(), &mut st) == 0 && (st.st_flags & SF_DATALESS) != 0 }
}
#[cfg(not(target_vendor = "apple"))]
fn is_dataless(_p: &Path) -> bool { false }

fn ms(t: std::io::Result<std::time::SystemTime>) -> i64 {
    t.ok().and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok()).map(|d| d.as_millis() as i64).unwrap_or(0)
}

impl Storage for FsStorage {
    fn list(&self, dir: &str) -> Result<Vec<DirEntry>> {
        let p = self.abs(dir);
        let rd = match std::fs::read_dir(&p) { Ok(r) => r, Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(vec![]), Err(e) => return Err(io(e, dir)) };
        let mut out = vec![];
        for e in rd.flatten() {
            let name = e.file_name().to_string_lossy().to_string();
            if name.starts_with('.') { continue } // our temp files, .DS_Store, sync-client droppings
            let md = match e.metadata() { Ok(m) => m, Err(_) => continue };
            out.push(DirEntry { name, is_dir: md.is_dir(), size: md.len(), modified_ms: ms(md.modified()) });
        }
        out.sort_by(|a, b| a.name.cmp(&b.name));
        Ok(out)
    }
    fn read(&self, path: &str) -> Result<Vec<u8>> {
        let p = self.abs(path);
        if is_dataless(&p) { return Err(MirrorError::NotMaterialized(path.into())) }
        std::fs::read(&p).map_err(|e| io(e, path))
    }
    fn exists(&self, path: &str) -> bool { self.abs(path).exists() }
    fn write_atomic(&self, path: &str, data: &[u8]) -> Result<()> {
        use std::io::Write;
        let dst = self.abs(path);
        let dir = dst.parent().ok_or_else(|| MirrorError::BadArgument(path.into()))?;
        std::fs::create_dir_all(dir).map_err(|e| io(e, path))?;
        let mut r = [0u8; 6];
        getrandom::getrandom(&mut r).map_err(|e| MirrorError::Io(e.to_string()))?;
        let tmp = dir.join(format!(".{}.tmp-{}", dst.file_name().unwrap().to_string_lossy(), hex(&r)));
        let res = (|| -> std::io::Result<()> {
            let mut f = std::fs::File::create(&tmp)?;
            f.write_all(data)?;
            f.sync_all()?;
            std::fs::rename(&tmp, &dst)
        })();
        if let Err(e) = res { let _ = std::fs::remove_file(&tmp); return Err(io(e, path)) }
        Ok(())
    }
    fn remove(&self, path: &str) -> Result<()> {
        match std::fs::remove_file(self.abs(path)) { Ok(()) => Ok(()), Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(()), Err(e) => Err(io(e, path)) }
    }
    fn modified_ms(&self, path: &str) -> Result<i64> {
        std::fs::metadata(self.abs(path)).map(|m| ms(m.modified())).map_err(|e| io(e, path))
    }
}

pub fn hex(b: &[u8]) -> String { b.iter().map(|x| format!("{x:02x}")).collect() }
