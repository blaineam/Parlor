// SPDX-License-Identifier: AGPL-3.0-or-later
//! Fault-injecting `Storage` wrapper used by the integration tests (and handy for other hosts' tests).
//! Each simulated device gets its own wrapper over the *same* underlying folder, like each device's
//! sync client has its own view of the shared directory.
use crate::error::{MirrorError, Result};
use crate::storage::{DirEntry, Storage};
use std::collections::{BTreeMap, HashSet};
use std::sync::{Arc, Mutex};

#[derive(Default)]
pub struct Faults {
    /// Reads of these paths fail with NotMaterialized (cloud placeholder not downloaded yet).
    pub dataless: HashSet<String>,
    /// The next write is exposed half-written at its final path (a sync client uploading/downloading mid-file).
    pub partial_next_write: bool,
    /// Like `partial_next_write` but only for paths containing this text (e.g. ".pmseg" or "blobs/").
    pub partial_match: Option<String>,
    /// Every write also produces a "(conflicted copy)" duplicate next to it.
    pub conflicted_copy_on_write: bool,
    pub fail_writes: bool,
    pub reverse_listing: bool,
    /// Windows-like sync agent: rewrites text files with a BOM and CRLF.
    pub mangle_text: bool,
    /// Full contents of partially exposed files, delivered by `heal`.
    pub pending_full: BTreeMap<String, Vec<u8>>,
}

pub struct FaultStorage {
    pub inner: Arc<dyn Storage>,
    pub faults: Mutex<Faults>,
}

impl FaultStorage {
    pub fn new(inner: Arc<dyn Storage>) -> Arc<Self> { Arc::new(Self { inner, faults: Mutex::new(Faults::default()) }) }
    pub fn with<R>(&self, f: impl FnOnce(&mut Faults) -> R) -> R { f(&mut self.faults.lock().unwrap()) }
    /// The rest of every partially exposed file arrives.
    pub fn heal(&self) {
        let pend = std::mem::take(&mut self.faults.lock().unwrap().pending_full);
        for (p, d) in pend { let _ = self.inner.write_atomic(&p, &d); }
    }
}

fn conflicted_name(path: &str) -> String {
    match path.rsplit_once('.') { Some((a, ext)) if !path.ends_with(".json") || true => format!("{a} (conflicted copy).{ext}"), _ => format!("{path} (conflicted copy)") }
}

impl Storage for FaultStorage {
    fn list(&self, dir: &str) -> Result<Vec<DirEntry>> {
        let mut v = self.inner.list(dir)?;
        if self.faults.lock().unwrap().reverse_listing { v.reverse() }
        Ok(v)
    }
    fn read(&self, path: &str) -> Result<Vec<u8>> {
        if self.faults.lock().unwrap().dataless.contains(path) { return Err(MirrorError::NotMaterialized(path.into())) }
        self.inner.read(path)
    }
    fn exists(&self, path: &str) -> bool { self.inner.exists(path) }
    fn write_atomic(&self, path: &str, data: &[u8]) -> Result<()> {
        let (partial, copy, fail, mangle) = { let mut f = self.faults.lock().unwrap(); let mut p = f.partial_next_write; f.partial_next_write = false; if f.partial_match.as_deref().is_some_and(|m| path.contains(m)) { p = true; f.partial_match = None } (p, f.conflicted_copy_on_write, f.fail_writes, f.mangle_text) };
        if fail { return Err(MirrorError::Io("injected write failure".into())) }
        let mut data = data.to_vec();
        if mangle && path.ends_with(".json") {
            let mut m = vec![0xEF, 0xBB, 0xBF];
            m.extend_from_slice(String::from_utf8_lossy(&data).replace('\n', "\r\n").as_bytes());
            data = m;
        }
        if partial {
            self.faults.lock().unwrap().pending_full.insert(path.into(), data.clone());
            return self.inner.write_atomic(path, &data[..data.len() / 2]);
        }
        self.inner.write_atomic(path, &data)?;
        if copy { self.inner.write_atomic(&conflicted_name(path), &data)?; }
        Ok(())
    }
    fn remove(&self, path: &str) -> Result<()> { self.inner.remove(path) }
    fn modified_ms(&self, path: &str) -> Result<i64> { self.inner.modified_ms(path) }
}
