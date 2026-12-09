// SPDX-License-Identifier: AGPL-3.0-or-later
//! The mirror engine. See docs/MIRROR.md for the format and the reasoning.
use crate::codec::{self, BLOB_MAGIC, SEG_MAGIC};
use crate::crypto::{self, KdfParams, Keys};
use crate::error::{MirrorError, Result};
use crate::manifest::{self, EncInfo, Manifest, FORMAT, FORMAT_VERSION, MANIFEST_PATH};
use crate::storage::{hex, Storage};
use crate::types::*;
use base64::{engine::general_purpose::STANDARD as B64, Engine};
use sha2::{Digest, Sha256};
use std::collections::{BTreeMap, BTreeSet, HashMap};
use std::sync::Arc;

pub type Clock = Arc<dyn Fn() -> i64 + Send + Sync>;

#[derive(Clone)]
pub struct Config {
    pub device_id: String,
    pub device_name: String,
    pub platform: String,
    pub passphrase: Option<String>,
    /// Used only when this device creates the folder.
    pub kdf: KdfParams,
    pub now_ms: Clock,
    pub policy: Policy,
    pub create_if_missing: bool,
    /// Own segment files above which `publish` compacts automatically.
    pub compact_after_segments: usize,
    pub tombstone_ttl_ms: i64,
}

impl Config {
    pub fn new(device_id: &str, device_name: &str, platform: &str) -> Self {
        Self { device_id: device_id.into(), device_name: device_name.into(), platform: platform.into(), passphrase: None,
               kdf: KdfParams::interactive(), now_ms: Arc::new(system_now), policy: Policy::default(), create_if_missing: true,
               compact_after_segments: 24, tombstone_ttl_ms: 90 * 86_400_000 }
    }
}

pub fn system_now() -> i64 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_millis() as i64).unwrap_or(0)
}

pub fn sha256_hex(d: &[u8]) -> String { hex(&Sha256::digest(d)) }

#[derive(Default, Debug, Clone)]
pub struct RefreshReport {
    pub segments_read: usize,
    pub new_records: usize,
    pub truncated: Vec<String>,
    pub not_materialized: Vec<String>,
    pub no_key: Vec<String>,
    pub conflicted_copies: Vec<String>,
    pub manifests: usize,
}

#[derive(Debug, Clone, PartialEq)]
pub enum Outcome { Written(Record), Unchanged(Record), Skipped(String) }

pub struct Put {
    pub item: String,
    pub data: Vec<u8>,
    pub modified_ms: i64,
    pub core_tag: String,
    pub game_title: String,
    pub system_id: String,
    pub play_seconds: f64,
    pub thumb: Option<Vec<u8>>,
    /// Origin device when bridging someone else's change (defaults to this device).
    pub origin: Option<String>,
    /// Optimistic concurrency: `Some(None)` = "item must not exist", `Some(Some(rid))` = "head must be rid".
    pub expect_head: Option<Option<String>>,
}
impl Put {
    pub fn new(item: &str, data: Vec<u8>, modified_ms: i64) -> Self {
        Self { item: item.into(), data, modified_ms, core_tag: String::new(), game_title: String::new(), system_id: String::new(),
               play_seconds: 0.0, thumb: None, origin: None, expect_head: None }
    }
}
pub enum WriteOp { Put(Put), Delete { item: String, expect_head: Option<Option<String>> } }

#[derive(Default, Debug, Clone)]
pub struct VerifyReport {
    pub manifests: usize,
    pub segments_ok: usize,
    pub segments_bad: Vec<(String, String)>,
    pub not_materialized: Vec<String>,
    pub conflicted_copies: Vec<String>,
    pub records: usize,
    pub items: usize,
    pub tombstones: usize,
    pub missing_blobs: Vec<String>,
    pub corrupt_blobs: Vec<String>,
    pub orphan_blobs: usize,
    pub devices: BTreeMap<String, DeviceInfo>,
}
impl VerifyReport { pub fn healthy(&self) -> bool { self.segments_bad.is_empty() && self.missing_blobs.is_empty() && self.corrupt_blobs.is_empty() } }

#[derive(Debug, Clone, Default)]
pub struct DeviceInfo { pub name: String, pub platform: String, pub records: usize, pub last_written_ms: i64 }

#[derive(Clone)]
enum Cached { Body(Arc<SegmentBody>), Bad(String), NoKey }

struct Loaded { key: (u64, i64), cached: Cached }

pub struct Mirror {
    st: Arc<dyn Storage>,
    pub cfg: Config,
    keyring: Vec<([u8; 8], Keys)>,
    derived: HashMap<String, Keys>,
    write_keys: Option<Keys>,
    pub folder_id: String,
    segs: HashMap<String, Loaded>,
    records: BTreeMap<String, Record>,
    heads: BTreeMap<String, String>,
    own_seq: u64,
    max_lamport: u64,
    /// Records we wrote that no listing has shown us yet (a lagging sync client): kept in memory until they appear.
    pending: BTreeSet<String>,
}

fn canonical_seg_name(n: &str) -> bool {
    let b = n.as_bytes();
    n.ends_with(".pmseg") && n.len() == 10 + 1 + 8 + 6 && b[..10].iter().all(u8::is_ascii_digit) && b[10] == b'-' && b[11..19].iter().all(|c| c.is_ascii_hexdigit() && !c.is_ascii_uppercase())
}

impl Mirror {
    pub fn open(st: Arc<dyn Storage>, cfg: Config) -> Result<Mirror> {
        let mut m = Mirror { st, cfg, keyring: vec![], derived: HashMap::new(), write_keys: None, folder_id: String::new(), segs: HashMap::new(),
                             records: BTreeMap::new(), heads: BTreeMap::new(), own_seq: 0, max_lamport: 0, pending: BTreeSet::new() };
        let mans = m.load_manifests()?;
        if mans.is_empty() {
            if !m.cfg.create_if_missing { return Err(MirrorError::NotFound(MANIFEST_PATH.into())) }
            m.create_manifest()?;
        }
        m.refresh()?;
        Ok(m)
    }

    fn load_manifests(&mut self) -> Result<Vec<Manifest>> {
        let mut out = vec![];
        let mut pending_err = None;
        for e in self.st.list("")? {
            if e.is_dir || !(e.name.starts_with("parlor-mirror") && e.name.contains(".json")) { continue }
            match self.st.read(&e.name) {
                Ok(b) => if let Some(mf) = manifest::parse(&b) {
                    if mf.version > FORMAT_VERSION { return Err(MirrorError::UnsupportedVersion(mf.version)) }
                    out.push(mf)
                },
                Err(MirrorError::NotMaterialized(p)) => pending_err = Some(MirrorError::NotMaterialized(p)),
                Err(_) => {}
            }
        }
        if out.is_empty() { if let Some(e) = pending_err { return Err(e) } }
        out.sort_by(|a, b| a.folder_id.cmp(&b.folder_id));
        out.dedup_by(|a, b| a.folder_id == b.folder_id);
        // keys for every manifest (a creation race can leave two); the smallest folder_id is canonical for writing
        self.keyring.clear();
        for (i, mf) in out.iter().enumerate() {
            if let Some(enc) = &mf.encryption {
                let pass = self.cfg.passphrase.clone().ok_or(MirrorError::PassphraseRequired)?;
                let keys = match self.derived.get(&enc.salt_b64) {
                    Some(k) => k.clone(),
                    None => {
                        let salt = B64.decode(&enc.salt_b64).map_err(|_| MirrorError::Corrupt("salt".into()))?;
                        if !enc.params.within_limits() { return Err(MirrorError::Corrupt("key derivation parameters".into())); }
                        let k = crypto::derive(&pass, &salt, &enc.params)?;
                        let check = B64.decode(&enc.check_b64).map_err(|_| MirrorError::Corrupt("check".into()))?;
                        match crypto::open(&k, &check) { Ok(p) if p == FORMAT.as_bytes() => {}, _ => return Err(MirrorError::WrongPassphrase) }
                        self.derived.insert(enc.salt_b64.clone(), k.clone());
                        k
                    }
                };
                self.keyring.push((keys.kid(), keys.clone()));
                if i == 0 { self.write_keys = Some(keys) }
            } else if i == 0 { self.write_keys = None }
        }
        if let Some(c) = out.first() { self.folder_id = c.folder_id.clone() }
        Ok(out)
    }

    fn create_manifest(&mut self) -> Result<()> {
        let encryption = match &self.cfg.passphrase {
            Some(p) => {
                let salt = crypto::random(16);
                let keys = crypto::derive(p, &salt, &self.cfg.kdf)?;
                let info = EncInfo { alg: "xchacha20poly1305".into(), kdf: "argon2id".into(), params: self.cfg.kdf.clone(),
                                     salt_b64: B64.encode(&salt), check_b64: B64.encode(crypto::seal(&keys, FORMAT.as_bytes())) };
                Some(info)
            }
            None => None,
        };
        let mf = Manifest { format: FORMAT.into(), version: FORMAT_VERSION, folder_id: hex(&crypto::random(8)), created_ms: (self.cfg.now_ms)(),
                            writer: format!("parlor-mirror {}", env!("CARGO_PKG_VERSION")), encryption };
        let json = serde_json::to_vec_pretty(&mf).unwrap();
        // The manifest is the one shared mutable-name file. Two devices creating at once is resolved by readers (keyring).
        if !self.st.exists(MANIFEST_PATH) { self.st.write_atomic(MANIFEST_PATH, &json)?; }
        self.load_manifests()?;
        Ok(())
    }

    pub fn is_encrypted(&self) -> bool { self.write_keys.is_some() }

    pub fn refresh(&mut self) -> Result<RefreshReport> {
        let mut rep = RefreshReport::default();
        rep.manifests = self.load_manifests()?.len();
        let before = self.records.len();
        let mut seen = BTreeSet::new();
        for d in self.st.list("devices")? {
            if !d.is_dir { continue }
            let dir = format!("devices/{}", d.name);
            for f in self.st.list(&dir)? {
                if f.is_dir || !f.name.contains(".pmseg") { continue }
                let path = format!("{dir}/{}", f.name);
                if !canonical_seg_name(&f.name) { rep.conflicted_copies.push(path.clone()) }
                seen.insert(path.clone());
                let key = (f.size, f.modified_ms);
                if let Some(l) = self.segs.get(&path) { if l.key == key { if let Cached::Bad(_) = l.cached { rep.truncated.push(path.clone()) } ; if let Cached::NoKey = l.cached { rep.no_key.push(path.clone()) }; continue } }
                match self.read_segment(&path) {
                    Ok(c) => { rep.segments_read += 1; if let Cached::Bad(_) = c { rep.truncated.push(path.clone()) } if let Cached::NoKey = c { rep.no_key.push(path.clone()) } self.segs.insert(path, Loaded { key, cached: c }); }
                    Err(MirrorError::NotMaterialized(p)) => rep.not_materialized.push(p),
                    Err(e) => { rep.truncated.push(path.clone()); self.segs.insert(path, Loaded { key, cached: Cached::Bad(e.to_string()) }); }
                }
            }
        }
        self.segs.retain(|k, _| seen.contains(k));
        self.rebuild();
        rep.new_records = self.records.len().saturating_sub(before);
        Ok(rep)
    }

    fn keys_for(&self, kid: &[u8; 8]) -> Option<&Keys> { self.keyring.iter().find(|(k, _)| k == kid).map(|(_, v)| v) }

    fn read_segment(&self, path: &str) -> Result<Cached> {
        let bytes = self.st.read(path)?;
        let p = match codec::parse(SEG_MAGIC, &bytes) { Ok(p) => p, Err(MirrorError::UnsupportedVersion(v)) => return Err(MirrorError::UnsupportedVersion(v)), Err(e) => return Ok(Cached::Bad(e.to_string())) };
        let keys = if p.encrypted { match self.keys_for(&p.kid) { Some(k) => Some(k), None => return Ok(Cached::NoKey) } } else { None };
        let plain = match codec::unwrap_payload(&p, keys) { Ok(b) => b, Err(e) => return Ok(Cached::Bad(e.to_string())) };
        match serde_json::from_slice::<SegmentBody>(&plain) { Ok(b) => Ok(Cached::Body(Arc::new(b))), Err(e) => Ok(Cached::Bad(format!("json: {e}"))) }
    }

    fn rebuild(&mut self) {
        let mut recs: BTreeMap<String, Record> = BTreeMap::new();
        let mut own_seq = self.own_seq;
        for l in self.segs.values() {
            if let Cached::Body(b) = &l.cached {
                if b.device == self.cfg.device_id { own_seq = own_seq.max(b.seq) }
                for r in &b.records {
                    match recs.get(&r.rid) { Some(old) if old == r || old.written_ms >= r.written_ms => {}, _ => { recs.insert(r.rid.clone(), r.clone()); } }
                }
            }
        }
        // keep not-yet-visible local records (written but the folder listing lags)
        for k in self.pending.clone() { if recs.contains_key(&k) { self.pending.remove(&k); } else if let Some(v) = self.records.get(&k) { recs.insert(k, v.clone()); } }
        self.own_seq = own_seq;
        self.max_lamport = recs.values().map(|r| r.lamport).max().unwrap_or(0).max(self.max_lamport);
        let mut heads: BTreeMap<String, &Record> = BTreeMap::new();
        for r in recs.values() {
            match heads.get(&r.item) { Some(h) if h.order_key() >= r.order_key() => {}, _ => { heads.insert(r.item.clone(), r); } }
        }
        self.heads = heads.into_iter().map(|(k, v)| (k, v.rid.clone())).collect();
        self.records = recs;
    }

    // ---- reading ----------------------------------------------------------------------------

    pub fn head(&self, item: &str) -> Option<&Record> { self.heads.get(item).and_then(|r| self.records.get(r)) }
    /// All current heads (puts and tombstones), sorted by item.
    pub fn heads(&self) -> Vec<&Record> { self.heads.values().filter_map(|r| self.records.get(r)).collect() }
    pub fn live_heads(&self) -> Vec<&Record> { self.heads().into_iter().filter(|r| r.op == Op::Put).collect() }
    pub fn record_count(&self) -> usize { self.records.len() }
    pub fn devices(&self) -> BTreeMap<String, DeviceInfo> {
        let mut m: BTreeMap<String, DeviceInfo> = BTreeMap::new();
        for r in self.records.values() {
            let d = m.entry(r.device_id.clone()).or_default();
            d.records += 1;
            if r.written_ms >= d.last_written_ms { d.last_written_ms = r.written_ms; d.name = r.device_name.clone(); d.platform = r.platform.clone() }
        }
        m
    }

    fn blob_id(&self, hash: &str) -> String {
        match &self.write_keys { Some(k) => crypto::hmac_hex(&k.name, format!("blob:{hash}").as_bytes()), None => hash.to_string() }
    }
    fn blob_path(id: &str) -> String { format!("blobs/{}/{}.pmbl", &id[..2], id) }

    fn read_container(&self, path: &str) -> Result<Vec<u8>> {
        let bytes = self.st.read(path)?;
        let p = codec::parse(BLOB_MAGIC, &bytes)?;
        let keys = if p.encrypted { Some(self.keys_for(&p.kid).ok_or(MirrorError::PassphraseRequired)?) } else { None };
        codec::unwrap_payload(&p, keys)
    }

    /// Bytes of a record (verified against its recorded SHA-256).
    pub fn read_blob(&self, r: &Record) -> Result<Vec<u8>> {
        let id = r.blob.as_ref().ok_or_else(|| MirrorError::NotFound(format!("{} has no data", r.item)))?;
        let data = self.read_container(&Self::blob_path(id))?;
        if sha256_hex(&data) != r.hash { return Err(MirrorError::Corrupt(format!("hash mismatch for {}", r.item))) }
        Ok(data)
    }

    // ---- writing ----------------------------------------------------------------------------

    fn write_blob(&self, hash: &str, data: &[u8]) -> Result<String> {
        let id = self.blob_id(hash);
        let path = Self::blob_path(&id);
        if !self.st.exists(&path) { self.st.write_atomic(&path, &codec::encode(BLOB_MAGIC, self.write_keys.as_ref(), data, true))?; }
        Ok(id)
    }

    /// Refreshes, applies the policy, writes blobs first and then **one new immutable segment** in this device's folder.
    pub fn publish(&mut self, ops: Vec<WriteOp>) -> Result<Vec<Outcome>> {
        self.refresh()?;
        let now = (self.cfg.now_ms)();
        let mut outs = vec![];
        let mut fresh: Vec<Record> = vec![];
        let seq = self.own_seq + 1;
        for op in ops {
            let (item, expect) = match &op { WriteOp::Put(p) => (p.item.clone(), p.expect_head.clone()), WriteOp::Delete { item, expect_head } => (item.clone(), expect_head.clone()) };
            let head = fresh.iter().rev().find(|r| r.item == item).cloned().or_else(|| self.head(&item).cloned());
            if let Some(exp) = expect { if head.as_ref().map(|h| h.rid.clone()) != exp { return Err(MirrorError::Conflict { head: head.map(|h| h.rid) }) } }
            let idx = fresh.len();
            let rid = format!("{}-{:010}-{}", self.cfg.device_id, seq, idx);
            match op {
                WriteOp::Put(p) => {
                    if let Decision::Deny(why) = self.cfg.policy.decide(&p.item, p.data.len() as u64) { outs.push(Outcome::Skipped(format!("{}: {why}", p.item))); continue }
                    let hash = sha256_hex(&p.data);
                    if let Some(h) = &head { if h.op == Op::Put && h.hash == hash { outs.push(Outcome::Unchanged(h.clone())); continue } }
                    let blob = self.write_blob(&hash, &p.data)?;
                    self.max_lamport += 1;
                    let rec = Record { rid, item: p.item, op: Op::Put, lamport: self.max_lamport, hash, size: p.data.len() as u64, modified_ms: p.modified_ms,
                        device_id: self.cfg.device_id.clone(), device_name: self.cfg.device_name.clone(), platform: self.cfg.platform.clone(),
                        origin: p.origin.unwrap_or_else(|| self.cfg.device_id.clone()), core_tag: p.core_tag, game_title: p.game_title, system_id: p.system_id,
                        play_seconds: p.play_seconds, thumb_b64: p.thumb.map(|t| B64.encode(t)), blob: Some(blob), written_ms: now };
                    outs.push(Outcome::Written(rec.clone()));
                    fresh.push(rec);
                }
                WriteOp::Delete { item, .. } => {
                    match &head { Some(h) if h.op == Op::Put => {}, _ => { outs.push(Outcome::Skipped(format!("{item}: nothing to delete"))); continue } }
                    self.max_lamport += 1;
                    let rec = Record { rid, item, op: Op::Delete, lamport: self.max_lamport, hash: String::new(), size: 0, modified_ms: now,
                        device_id: self.cfg.device_id.clone(), device_name: self.cfg.device_name.clone(), platform: self.cfg.platform.clone(),
                        origin: self.cfg.device_id.clone(), core_tag: String::new(), game_title: String::new(), system_id: String::new(),
                        play_seconds: 0.0, thumb_b64: None, blob: None, written_ms: now };
                    outs.push(Outcome::Written(rec.clone()));
                    fresh.push(rec);
                }
            }
        }
        if fresh.is_empty() { return Ok(outs) }
        let body = SegmentBody { device: self.cfg.device_id.clone(), seq, records: fresh.clone() };
        let bytes = codec::encode(SEG_MAGIC, self.write_keys.as_ref(), &serde_json::to_vec(&body).unwrap(), true);
        let name = format!("{:010}-{}.pmseg", seq, hex(&crypto::random(4)));
        self.st.write_atomic(&format!("devices/{}/{}", self.cfg.device_id, name), &bytes)?;
        self.own_seq = seq;
        for r in fresh { self.pending.insert(r.rid.clone()); self.records.insert(r.rid.clone(), r); }
        self.rebuild();
        if self.own_segment_paths().len() > self.cfg.compact_after_segments { let _ = self.compact(); }
        Ok(outs)
    }

    pub fn put_one(&mut self, p: Put) -> Result<Outcome> { Ok(self.publish(vec![WriteOp::Put(p)])?.remove(0)) }

    fn own_segment_paths(&self) -> Vec<String> {
        self.segs.iter().filter(|(p, l)| p.starts_with(&format!("devices/{}/", self.cfg.device_id)) || matches!(&l.cached, Cached::Body(b) if b.device == self.cfg.device_id)).map(|(p, _)| p.clone()).collect()
    }

    // ---- named parts (opt-in ROM chunks etc.) ----------------------------------------------

    fn part_path(&self, name: &str) -> String {
        let id = match &self.write_keys { Some(k) => crypto::hmac_hex(&k.name, format!("part:{name}").as_bytes()), None => sha256_hex(name.as_bytes()) };
        format!("parts/{}/{}.pmbl", &id[..2], id)
    }
    pub fn has_part(&self, name: &str) -> bool { self.st.exists(&self.part_path(name)) }
    pub fn put_part(&self, name: &str, data: &[u8]) -> Result<()> {
        let p = self.part_path(name);
        if self.st.exists(&p) { return Ok(()) }
        self.st.write_atomic(&p, &codec::encode(BLOB_MAGIC, self.write_keys.as_ref(), data, false))
    }
    pub fn get_part(&self, name: &str) -> Result<Vec<u8>> { self.read_container(&self.part_path(name)) }

    // ---- maintenance ------------------------------------------------------------------------

    /// Rewrites **only this device's own** segments into one, dropping records that are superseded or expired
    /// tombstones. The new file is written before any old one is removed; only files fully read are removed.
    pub fn compact(&mut self) -> Result<usize> {
        self.refresh()?;
        let now = (self.cfg.now_ms)();
        let mut paths = vec![];
        let mut keep: BTreeMap<String, Record> = BTreeMap::new();
        for (p, l) in &self.segs {
            if let Cached::Body(b) = &l.cached {
                if b.device != self.cfg.device_id { continue }
                paths.push(p.clone());
                for r in &b.records {
                    let is_head = self.heads.get(&r.item) == Some(&r.rid);
                    let expired = r.op == Op::Delete && now - r.written_ms > self.cfg.tombstone_ttl_ms;
                    if is_head && !expired { keep.insert(r.rid.clone(), r.clone()); }
                }
            }
        }
        if paths.len() <= 1 && keep.len() == paths.iter().filter_map(|p| match &self.segs[p].cached { Cached::Body(b) => Some(b.records.len()), _ => None }).sum::<usize>() && paths.iter().all(|p| canonical_seg_name(p.rsplit('/').next().unwrap())) { return Ok(0) }
        let seq = self.own_seq + 1;
        if !keep.is_empty() {
            let body = SegmentBody { device: self.cfg.device_id.clone(), seq, records: keep.values().cloned().collect() };
            let bytes = codec::encode(SEG_MAGIC, self.write_keys.as_ref(), &serde_json::to_vec(&body).unwrap(), true);
            self.st.write_atomic(&format!("devices/{}/{:010}-{}.pmseg", self.cfg.device_id, seq, hex(&crypto::random(4))), &bytes)?;
            self.own_seq = seq;
        }
        for p in &paths { self.st.remove(p)?; self.segs.remove(p); }
        self.refresh()?;
        Ok(paths.len())
    }

    /// Deletes blobs/parts no record references, and only if older than `grace_ms` (a writer uploads the blob first,
    /// so a fresh blob without a visible record yet is normal).
    pub fn gc_blobs(&mut self, grace_ms: i64) -> Result<usize> {
        self.refresh()?;
        let now = (self.cfg.now_ms)();
        let live: BTreeSet<String> = self.records.values().filter_map(|r| r.blob.clone()).collect();
        let mut n = 0;
        for d in self.st.list("blobs")? {
            if !d.is_dir { continue }
            for f in self.st.list(&format!("blobs/{}", d.name))? {
                let id = f.name.trim_end_matches(".pmbl");
                if live.contains(id) || now - f.modified_ms < grace_ms { continue }
                self.st.remove(&format!("blobs/{}/{}", d.name, f.name))?;
                n += 1;
            }
        }
        Ok(n)
    }

    pub fn verify(&mut self) -> Result<VerifyReport> {
        let r = self.refresh()?;
        let mut v = VerifyReport { manifests: r.manifests, not_materialized: r.not_materialized, conflicted_copies: r.conflicted_copies, ..Default::default() };
        for (p, l) in &self.segs {
            match &l.cached { Cached::Body(_) => v.segments_ok += 1, Cached::Bad(e) => v.segments_bad.push((p.clone(), e.clone())), Cached::NoKey => v.segments_bad.push((p.clone(), "written with a key we do not have".into())) }
        }
        v.records = self.records.len();
        v.devices = self.devices();
        let mut live = BTreeSet::new();
        for h in self.heads() {
            if h.op == Op::Delete { v.tombstones += 1; continue }
            v.items += 1;
            let id = h.blob.clone().unwrap_or_default();
            live.insert(id.clone());
            match self.read_blob(h) { Ok(_) => {}, Err(MirrorError::NotFound(_)) => v.missing_blobs.push(h.item.clone()), Err(MirrorError::NotMaterialized(p)) => v.not_materialized.push(p), Err(e) => v.corrupt_blobs.push(format!("{}: {e}", h.item)) }
        }
        let all: BTreeSet<String> = self.records.values().filter_map(|r| r.blob.clone()).collect();
        for d in self.st.list("blobs")? { if d.is_dir { for f in self.st.list(&format!("blobs/{}", d.name))? { if !all.contains(f.name.trim_end_matches(".pmbl")) { v.orphan_blobs += 1 } } } }
        Ok(v)
    }
}
