// SPDX-License-Identifier: AGPL-3.0-or-later
//! Several simulated devices share ONE folder, each through its own fault-injecting view (like each device's
//! sync client). Asserts convergence and that no fault loses or corrupts data.
use parlor_mirror::crypto::KdfParams;
use parlor_mirror::mirror::{sha256_hex, Config};
use parlor_mirror::testkit::FaultStorage;
use parlor_mirror::*;
use std::collections::BTreeMap;
use std::sync::atomic::{AtomicI64, Ordering};
use std::sync::Arc;

const T0: i64 = 1_800_000_000_000;

struct Dev { m: Mirror, fs: Arc<FaultStorage>, clock: Arc<AtomicI64>, name: &'static str }

fn dev(root: &std::path::Path, id: &str, name: &'static str, platform: &str, skew_ms: i64, pass: Option<&str>) -> Dev {
    let fs = FaultStorage::new(Arc::new(FsStorage::new(root)));
    let clock = Arc::new(AtomicI64::new(T0 + skew_ms));
    let c2 = clock.clone();
    let mut cfg = Config::new(id, name, platform);
    cfg.kdf = KdfParams::insecure_fast();
    cfg.passphrase = pass.map(String::from);
    cfg.now_ms = Arc::new(move || c2.fetch_add(1, Ordering::SeqCst));
    let m = Mirror::open(fs.clone(), cfg).expect("open");
    Dev { m, fs, clock, name }
}
impl Dev {
    fn put(&mut self, item: &str, data: &[u8]) -> Outcome {
        let now = self.clock.load(Ordering::SeqCst);
        self.m.put_one(Put::new(item, data.to_vec(), now)).unwrap()
    }
    fn read(&mut self, item: &str) -> Vec<u8> { self.m.refresh().unwrap(); let r = self.m.head(item).unwrap().clone(); self.m.read_blob(&r).unwrap() }
    fn view(&mut self) -> BTreeMap<String, (String, bool)> {
        self.m.refresh().unwrap();
        self.m.heads().into_iter().map(|h| (h.item.clone(), (h.rid.clone(), h.op == Op::Put))).collect()
    }
}
fn tmp() -> tempfile::TempDir { tempfile::tempdir().unwrap() }

fn three(root: &std::path::Path, pass: Option<&str>) -> (Dev, Dev, Dev) {
    // apple = normal; android = 3 days behind; windows = 2 h ahead
    let a = dev(root, "a1a1a1a1a1a1a1a1", "iPhone", "ios", 0, pass);
    let b = dev(root, "b2b2b2b2b2b2b2b2", "Pixel", "android", -3 * 86_400_000, pass);
    let c = dev(root, "c3c3c3c3c3c3c3c3", "Desktop", "windows", 2 * 3_600_000, pass);
    (a, b, c)
}

#[test]
fn roundtrip_and_clock_skew_does_not_reorder_causality() {
    let d = tmp();
    let (mut a, mut b, _c) = three(d.path(), None);
    a.put("g1.sram", b"first save");
    assert_eq!(b.read("g1.sram"), b"first save");
    // Android's clock is 3 days behind, but it edited AFTER seeing Apple's version: it must win.
    b.put("g1.sram", b"android continued the save");
    assert_eq!(a.read("g1.sram"), b"android continued the save");
    let h = a.m.head("g1.sram").unwrap();
    assert!(h.modified_ms < T0, "skewed wall clock is only metadata");
    assert_eq!(h.device_name, "Pixel");
}

#[test]
fn concurrent_edits_converge_to_the_same_head_everywhere() {
    let d = tmp();
    let (mut a, mut b, mut c) = three(d.path(), Some("correct horse"));
    // all three edit the same item without seeing each other... except each publish refreshes first, so
    // force staleness by writing through views that cannot see the others yet.
    a.fs.with(|f| f.reverse_listing = true);
    let (ra, rb, rc) = (a.put("g.slot.1", b"from apple"), b.put("g.slot.1", b"from android"), c.put("g.slot.1", b"from windows"));
    assert!(matches!((ra, rb, rc), (Outcome::Written(_), Outcome::Written(_), Outcome::Written(_))));
    let (va, vb, vc) = (a.view(), b.view(), c.view());
    assert_eq!(va, vb);
    assert_eq!(vb, vc);
    let v = a.m.verify().unwrap();
    assert!(v.healthy(), "{v:?}");
    assert_eq!(v.records, 3);
}

#[test]
fn truncated_write_is_ignored_until_it_completes() {
    let d = tmp();
    let (mut a, mut b, _) = three(d.path(), None);
    b.fs.with(|f| f.partial_match = Some(".pmseg".into()));
    b.put("g.sram", b"android save, big enough to be cut in half by a sync client");
    let rep = a.m.refresh().unwrap();
    assert_eq!(rep.truncated.len(), 1, "{rep:?}");
    assert!(a.m.head("g.sram").is_none());
    a.put("g.auto", b"apple continues meanwhile"); // writing is unaffected
    b.fs.heal();
    assert_eq!(a.read("g.sram"), b"android save, big enough to be cut in half by a sync client");
    assert!(a.m.verify().unwrap().healthy());
}

#[test]
fn truncated_blob_is_a_retryable_error_not_bad_data() {
    let d = tmp();
    let (mut a, mut b, _) = three(d.path(), None);
    b.fs.with(|f| f.partial_match = Some("blobs/".into()));
    b.put("g.sram", b"android save whose data file is still arriving over the sync client");
    a.m.refresh().unwrap();
    let rec = a.m.head("g.sram").unwrap().clone();
    assert!(matches!(a.m.read_blob(&rec), Err(MirrorError::Corrupt(_))), "never hand out half a save");
    b.fs.heal();
    assert_eq!(a.read("g.sram"), b"android save whose data file is still arriving over the sync client");
}

#[test]
fn dataless_placeholders_are_reported_not_fatal() {
    let d = tmp();
    let (mut a, mut b, _) = three(d.path(), None);
    b.put("g.sram", b"progress");
    let seg = std::fs::read_dir(d.path().join("devices/b2b2b2b2b2b2b2b2")).unwrap().next().unwrap().unwrap().file_name().into_string().unwrap();
    let path = format!("devices/b2b2b2b2b2b2b2b2/{seg}");
    a.fs.with(|f| { f.dataless.insert(path.clone()); });
    let rep = a.m.refresh().unwrap();
    assert_eq!(rep.not_materialized, vec![path.clone()]);
    assert!(a.m.head("g.sram").is_none());
    a.put("g.slot.1", b"apple still plays and saves while android's files are still downloading");
    a.fs.with(|f| f.dataless.clear()); // File Provider finished downloading
    assert_eq!(a.read("g.sram"), b"progress");
}

#[test]
fn conflicted_copies_are_detected_deduplicated_and_compacted_away() {
    let d = tmp();
    let (mut a, _, mut c) = three(d.path(), None);
    c.fs.with(|f| f.conflicted_copy_on_write = true);
    c.put("g.sram", b"windows save");
    c.put("g.slot.2", b"windows state");
    let rep = a.m.refresh().unwrap();
    assert_eq!(rep.conflicted_copies.len(), 2, "{rep:?}");
    assert_eq!(a.m.record_count(), 2, "copies carry the same record ids: idempotent merge, no duplicates");
    assert_eq!(a.read("g.sram"), b"windows save");
    c.fs.with(|f| f.conflicted_copy_on_write = false);
    assert!(c.m.compact().unwrap() >= 2);
    let rep = a.m.refresh().unwrap();
    assert!(rep.conflicted_copies.is_empty(), "{rep:?}");
    assert_eq!(a.m.record_count(), 2);
    assert!(a.m.verify().unwrap().healthy());
}

#[test]
fn windows_style_manifest_rewrite_is_tolerated() {
    let d = tmp();
    {
        let fs = FaultStorage::new(Arc::new(FsStorage::new(d.path())));
        fs.with(|f| f.mangle_text = true);
        let mut cfg = Config::new("c3c3c3c3c3c3c3c3", "Desktop", "windows");
        cfg.kdf = KdfParams::insecure_fast();
        cfg.passphrase = Some("pw".into());
        Mirror::open(fs, cfg).unwrap();
    }
    let raw = std::fs::read(d.path().join("parlor-mirror.json")).unwrap();
    assert_eq!(&raw[..3], &[0xEF, 0xBB, 0xBF]);
    let mut a = dev(d.path(), "a1a1a1a1a1a1a1a1", "iPhone", "ios", 0, Some("pw"));
    a.put("settings.display.filter", b"crt");
    assert_eq!(a.read("settings.display.filter"), b"crt");
}

#[test]
fn encryption_hides_content_and_names_and_checks_passphrase() {
    let d = tmp();
    let marker = b"SUPER-SECRET-GAME-PROGRESS-MARKER-0123456789";
    let payload = [marker.as_slice(), &[7u8; 5000]].concat();
    let mut a = dev(d.path(), "a1a1a1a1a1a1a1a1", "iPhone", "ios", 0, Some("hunter2"));
    a.put("game-uuid-zelda.sram", &payload);
    let hash = sha256_hex(&payload);
    fn walk(p: &std::path::Path, out: &mut Vec<std::path::PathBuf>) {
        for e in std::fs::read_dir(p).unwrap() {
            let e = e.unwrap().path();
            if e.is_dir() { walk(&e, out) } else { out.push(e) }
        }
    }
    let mut files = vec![];
    walk(d.path(), &mut files);
    for f in &files {
        if f.file_name().unwrap() == "parlor-mirror.json" { continue }
        let bytes = std::fs::read(f).unwrap();
        assert!(!bytes.windows(marker.len()).any(|w| w == marker), "plaintext leaked in {f:?}");
        assert!(!bytes.windows(10).any(|w| w == b"game-uuid-"), "item id leaked in {f:?}");
        assert!(!f.to_string_lossy().contains(&hash), "blob name reveals plaintext hash");
    }
    let manifest = std::fs::read_to_string(d.path().join("parlor-mirror.json")).unwrap();
    assert!(!manifest.contains("hunter2") && !manifest.contains("zelda"));
    let mk = |p: Option<&str>| {
        let mut c = Config::new("b2b2b2b2b2b2b2b2", "Pixel", "android");
        c.passphrase = p.map(String::from);
        Mirror::open(Arc::new(FsStorage::new(d.path())), c)
    };
    assert_eq!(mk(None).err(), Some(MirrorError::PassphraseRequired));
    assert_eq!(mk(Some("nope")).err(), Some(MirrorError::WrongPassphrase));
    let m = mk(Some("hunter2")).unwrap();
    assert_eq!(m.live_heads().len(), 1);
}

fn copy_tree(from: &std::path::Path, to: &std::path::Path, manifest_name: &str) {
    for e in std::fs::read_dir(from).unwrap() {
        let e = e.unwrap();
        let p = e.path();
        let n = e.file_name().to_string_lossy().to_string();
        if p.is_dir() {
            std::fs::create_dir_all(to.join(&n)).unwrap();
            copy_tree(&p, &to.join(&n), manifest_name)
        } else if n == "parlor-mirror.json" {
            std::fs::copy(&p, to.join(manifest_name)).unwrap();
        } else {
            std::fs::copy(&p, to.join(&n)).unwrap();
        }
    }
}

#[test]
fn simultaneous_folder_creation_race_is_reconciled() {
    // Two devices set up the same (empty, synced) folder at the same moment, each with its own salt/key.
    let (da, db, dm) = (tmp(), tmp(), tmp());
    let mut a = dev(da.path(), "a1a1a1a1a1a1a1a1", "iPhone", "ios", 0, Some("pw"));
    let mut b = dev(db.path(), "b2b2b2b2b2b2b2b2", "Pixel", "android", 0, Some("pw"));
    a.put("one.sram", b"from a");
    b.put("two.sram", b"from b");
    // the sync service merges both trees; one manifest becomes a "conflicted copy"
    copy_tree(da.path(), dm.path(), "parlor-mirror.json");
    copy_tree(db.path(), dm.path(), "parlor-mirror (conflicted copy).json");
    let mut c = dev(dm.path(), "c3c3c3c3c3c3c3c3", "Desktop", "windows", 0, Some("pw"));
    c.m.refresh().unwrap();
    assert_eq!(c.read("one.sram"), b"from a");
    assert_eq!(c.read("two.sram"), b"from b");
    c.put("three.sram", b"from c");
    assert!(c.m.verify().unwrap().healthy());
}

#[test]
fn compaction_only_touches_own_files_and_gc_respects_grace() {
    let d = tmp();
    let (mut a, mut b, _) = three(d.path(), None);
    b.put("other.sram", b"android data");
    let b_files: Vec<_> = std::fs::read_dir(d.path().join("devices/b2b2b2b2b2b2b2b2")).unwrap().map(|e| { let p = e.unwrap().path(); (p.clone(), std::fs::read(&p).unwrap()) }).collect();
    for i in 0..10u8 { a.put("g.sram", &[i; 300]); }
    assert!(a.m.verify().unwrap().segments_ok >= 11);
    a.m.compact().unwrap();
    let own = std::fs::read_dir(d.path().join("devices/a1a1a1a1a1a1a1a1")).unwrap().count();
    assert_eq!(own, 1, "ten superseded versions collapse into one segment");
    for (p, bytes) in b_files { assert_eq!(std::fs::read(p).unwrap(), bytes, "foreign files are never rewritten"); }
    // superseded blobs are protected by the grace period (their files are brand new)
    assert_eq!(a.m.gc_blobs(i64::MAX / 2).unwrap(), 0);
    // with no grace they go (9 superseded versions of g.sram)
    assert_eq!(a.m.gc_blobs(-1).unwrap(), 9);
    assert_eq!(b.read("g.sram"), vec![9u8; 300]);
    assert_eq!(b.read("other.sram"), b"android data");
    assert!(b.m.verify().unwrap().healthy());
}

#[test]
fn tombstones_and_optimistic_concurrency() {
    let d = tmp();
    let (mut a, mut b, _) = three(d.path(), None);
    a.put("g.slot.1", b"state");
    b.m.refresh().unwrap();
    let head = b.m.head("g.slot.1").unwrap().rid.clone();
    b.m.publish(vec![WriteOp::Delete { item: "g.slot.1".into(), expect_head: Some(Some(head.clone())) }]).unwrap();
    assert!(!a.view()["g.slot.1"].1, "tombstone head");
    // stale writer: expects the old head -> Conflict, nothing written
    let mut p = Put::new("g.slot.1", b"stale".to_vec(), 0);
    p.expect_head = Some(Some(head));
    assert!(matches!(a.m.publish(vec![WriteOp::Put(p)]), Err(MirrorError::Conflict { .. })));
    // a later write beats the tombstone
    a.put("g.slot.1", b"resurrected");
    assert_eq!(b.read("g.slot.1"), b"resurrected");
}

#[test]
fn policy_keeps_roms_and_excluded_games_off_third_party_storage() {
    let d = tmp();
    let mut a = dev(d.path(), "a1a1a1a1a1a1a1a1", "iPhone", "ios", 0, None);
    a.m.cfg.policy.excluded_games.insert("private-game".into());
    for (item, ok) in [("g.sram", true), ("g.slot.3", true), ("g.slot.4", false), ("rom.abc", false), ("private-game.sram", false), ("settings.x", true), ("library.g", true)] {
        let o = a.put(item, b"x");
        assert_eq!(matches!(o, Outcome::Written(_)), ok, "{item}: {o:?}");
    }
    a.m.cfg.policy.max_item_bytes = 10;
    assert!(matches!(a.put("g.auto", &[0u8; 11]), Outcome::Skipped(_)));
    a.m.cfg.policy.include_roms = true;
    a.m.cfg.policy.max_item_bytes = 1 << 30;
    assert!(matches!(a.put("rom.abc", b"rom"), Outcome::Written(_)));
}

#[test]
fn unchanged_content_is_idempotent_so_bridges_cannot_loop() {
    let d = tmp();
    let (mut a, mut b, _) = three(d.path(), None);
    a.put("g.sram", b"same");
    // a bridge republishing identical bytes (e.g. an echo from CloudKit) writes nothing new
    assert!(matches!(b.put("g.sram", b"same"), Outcome::Unchanged(_)));
    assert_eq!(a.view().len(), 1);
    assert_eq!(a.m.record_count(), 1);
}

#[test]
fn newer_format_version_is_refused_not_corrupted() {
    let d = tmp();
    std::fs::write(d.path().join("parlor-mirror.json"), br#"{"format":"parlor-mirror","version":99,"folder_id":"zz","created_ms":0,"writer":"future","encryption":null}"#).unwrap();
    let r = Mirror::open(Arc::new(FsStorage::new(d.path())), Config::new("a1a1a1a1a1a1a1a1", "x", "ios"));
    assert_eq!(r.err(), Some(MirrorError::UnsupportedVersion(99)));
}

#[test]
fn chaos_three_devices_converge() {
    // deterministic pseudo-random edits across items, with faults toggled per round; at the end heal and compare.
    let d = tmp();
    let (mut a, mut b, mut c) = three(d.path(), Some("pw"));
    let mut s: u64 = 0x9E37_79B9_7F4A_7C15;
    let mut rnd = move |n: u64| {
        s ^= s << 13;
        s ^= s >> 7;
        s ^= s << 17;
        s % n
    };
    let items = ["g1.sram", "g1.slot.1", "g2.sram", "g2.auto", "settings.display.filter", "library.g1"];
    let mut devs = [&mut a, &mut b, &mut c];
    for round in 0..60 {
        let i = rnd(3) as usize;
        let dv = &mut *devs[i];
        dv.fs.with(|f| {
            f.partial_next_write = rnd(7) == 0;
            f.conflicted_copy_on_write = rnd(5) == 0;
            f.reverse_listing = rnd(2) == 0;
        });
        if rnd(4) != 0 { dv.m.refresh().ok(); }
        let item = items[rnd(items.len() as u64) as usize];
        let payload = format!("{} r{round} {}", dv.name, rnd(1000)).into_bytes();
        let now = dv.clock.load(Ordering::SeqCst);
        let _ = dv.m.put_one(Put::new(item, payload, now));
        if rnd(9) == 0 { let _ = dv.m.compact(); }
    }
    for dv in devs.iter_mut() {
        dv.fs.heal();
        dv.fs.with(|f| {
            f.partial_next_write = false;
            f.conflicted_copy_on_write = false;
        });
    }
    for dv in devs.iter_mut() { dv.m.compact().unwrap(); }
    let views: Vec<_> = devs.iter_mut().map(|d| d.view()).collect();
    assert_eq!(views[0], views[1]);
    assert_eq!(views[1], views[2]);
    let v = devs[0].m.verify().unwrap();
    assert!(v.healthy(), "{v:?}");
}

#[test]
fn ffi_smoke() {
    use parlor_mirror::ffi::*;
    use std::ffi::{CStr, CString};
    let d = tmp();
    let root = CString::new(d.path().to_str().unwrap()).unwrap();
    let cfg = CString::new(r#"{"device_id":"f0f0f0f0f0f0f0f0","device_name":"ffi","platform":"test","passphrase":"pw","fast_kdf":true}"#).unwrap();
    unsafe {
        let h = pm_open(root.as_ptr(), cfg.as_ptr());
        assert!(!h.is_null());
        let meta = CString::new(r#"{"item":"g.sram","modified_ms":5,"expect_head":null}"#).unwrap();
        let r = pm_put(h, meta.as_ptr(), b"hello".as_ptr(), 5);
        assert!(CStr::from_ptr(r).to_str().unwrap().contains("written"));
        pm_free_string(r);
        let heads = pm_heads(h);
        assert!(CStr::from_ptr(heads).to_str().unwrap().contains("g.sram"));
        pm_free_string(heads);
        let item = CString::new("g.sram").unwrap();
        let (mut p, mut n) = (std::ptr::null_mut(), 0usize);
        assert_eq!(pm_read(h, item.as_ptr(), &mut p, &mut n), 0);
        assert_eq!(std::slice::from_raw_parts(p, n), b"hello");
        pm_free_bytes(p, n);
        let again = pm_put(h, meta.as_ptr(), b"hello".as_ptr(), 5);
        assert!(again.is_null(), "expect_head=null must conflict once the item exists");
        pm_close(h);
    }
}
