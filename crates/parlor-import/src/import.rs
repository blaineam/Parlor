// SPDX-License-Identifier: AGPL-3.0-or-later
//! The importer: gathers files, plans them, copies them into the library and records them (port of `Importer.importFiles` and
//! `ImportFiles.place`). The report is for the user's own screen; it is never written to a log or sent anywhere.
use crate::chd;
use crate::cue::{CueSheet, DiscSet};
use crate::detect::{detect_rom, sniff_disc};
use crate::gather::{gather, Root};
use crate::hash::{self, hash_file};
use crate::library::{new_uuid, Game, Library, Paths};
use crate::pathx::{base, ext, stem};
use crate::planner::{self, looks_like_game_data, looks_like_mega_drive_cartridge, Bundle, Kind, AMBIGUOUS_EXTENSIONS};
use crate::systems::{importable_extensions, system, system_for_extension, System};
use crate::title;
use std::collections::HashSet;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Status {
    Waiting,
    Working,
    Added,
    Duplicate,
    Unsupported(String),
    Failed(String),
}

#[derive(Debug, Clone)]
pub struct Item {
    pub name: String,
    pub status: Status,
}

#[derive(Debug, Clone, Default)]
pub struct Snapshot {
    pub phase: String,
    pub current: String,
    pub items: Vec<Item>,
    pub finished: bool,
    pub cancelled: bool,
}

impl Snapshot {
    pub fn completed(&self) -> usize {
        self.items.iter().filter(|i| !matches!(i.status, Status::Waiting | Status::Working)).count()
    }
    pub fn added(&self) -> usize {
        self.items.iter().filter(|i| i.status == Status::Added).count()
    }
    pub fn duplicates(&self) -> usize {
        self.items.iter().filter(|i| i.status == Status::Duplicate).count()
    }
    pub fn problems(&self) -> Vec<&Item> {
        self.items.iter().filter(|i| matches!(i.status, Status::Unsupported(_) | Status::Failed(_))).collect()
    }
    pub fn fraction(&self) -> f32 {
        if self.items.is_empty() {
            0.0
        } else {
            self.completed() as f32 / self.items.len() as f32
        }
    }
}

/// Shared between the import thread and the window: counts, a status per entry, and cancel.
#[derive(Clone, Default)]
pub struct Progress {
    inner: Arc<Mutex<Snapshot>>,
    cancel: Arc<AtomicBool>,
}

impl Progress {
    pub fn new() -> Progress {
        let p = Progress::default();
        p.set_phase("Looking for games");
        p
    }
    pub fn cancel(&self) {
        self.cancel.store(true, Ordering::SeqCst);
        self.inner.lock().unwrap().cancelled = true;
    }
    pub fn is_cancelled(&self) -> bool {
        self.cancel.load(Ordering::SeqCst)
    }
    pub fn snapshot(&self) -> Snapshot {
        self.inner.lock().unwrap().clone()
    }
    fn with(&self, f: impl FnOnce(&mut Snapshot)) {
        f(&mut self.inner.lock().unwrap());
    }
    pub fn set_phase(&self, s: &str) {
        self.with(|p| p.phase = s.into());
    }
    fn set_current(&self, s: &str) {
        self.with(|p| p.current = s.into());
    }
    fn plan(&self, names: &[String]) {
        self.with(|p| p.items = names.iter().map(|n| Item { name: n.clone(), status: Status::Waiting }).collect());
    }
    fn add_skipped(&self, name: &str, reason: &str) {
        self.with(|p| p.items.push(Item { name: name.into(), status: Status::Unsupported(reason.into()) }));
    }
    fn set(&self, i: usize, s: Status) {
        self.with(|p| {
            if let Some(it) = p.items.get_mut(i) {
                it.status = s
            }
        });
    }
    fn finish(&self) {
        self.with(|p| {
            p.finished = true;
            p.current.clear();
            p.phase = if p.cancelled { "Stopped".into() } else { "Done".into() };
        });
    }
}

#[derive(Debug, Default)]
pub struct Report {
    pub added: Vec<Game>,
    pub duplicates: usize,
    /// (name, reason) for everything that was not imported. Names are the user's own file names, shown only on their screen.
    pub unsupported: Vec<(String, String)>,
    pub cancelled: bool,
}

struct Prepared {
    system: &'static System,
    crcs: Vec<String>,
    sha1: String,
    problem: Option<String>,
}

fn read_text(p: &Path) -> Option<String> {
    let d = std::fs::read(p).ok()?;
    if d.len() >= 4 << 20 {
        return None;
    }
    Some(String::from_utf8(d.clone()).unwrap_or_else(|_| d.iter().map(|&b| b as char).collect()))
}

/// Imports files and folders (recursively), zips, disc images, cue/bin pairs and multi-disc sets into the library.
/// Blocking: run it on a worker thread and watch `progress`.
pub fn import_paths(paths: &Paths, lib: &mut Library, inputs: &[PathBuf], progress: &Progress) -> Report {
    let mut report = Report::default();
    let rom_exts: HashSet<String> = importable_extensions().into_iter().collect();
    let cancel = || progress.is_cancelled();
    let staging = paths.staging();
    progress.set_phase("Looking for games");
    let gathered = gather(inputs, &rom_exts, &staging, &cancel, &|p| progress.set_phase(p));

    struct Job {
        bundle: Bundle,
        root: Root,
    }
    let mut jobs: Vec<Job> = vec![];
    let mut skipped: Vec<(String, String)> = gathered.failures.clone();
    for root in &gathered.roots {
        // Extensions shared with documents (.md = Mega Drive and Markdown): keep only files that look like game data.
        let files: Vec<String> = root
            .files
            .iter()
            .filter(|rel| !AMBIGUOUS_EXTENSIONS.contains(&ext(rel).as_str()) || looks_like_game_data(&hash::head(&root.base.join(rel), 0x200, 0)))
            .cloned()
            .collect();
        let plan = planner::plan(
            &files,
            &rom_exts,
            &|rel| read_text(&root.base.join(rel)),
            &|rel| looks_like_mega_drive_cartridge(&hash::head(&root.base.join(rel), 0x200, 0)),
        );
        for b in plan.bundles {
            jobs.push(Job { bundle: b, root: root.clone() });
        }
        skipped.extend(plan.skipped.into_iter().map(|s| (base(&s.path).to_string(), s.reason)));
    }
    progress.plan(&jobs.iter().map(|j| j.bundle.title.clone()).collect::<Vec<_>>());
    for (n, r) in &skipped {
        progress.add_skipped(n, r);
        report.unsupported.push((n.clone(), r.clone()));
    }

    let mut known = lib.identity_keys();
    for (i, job) in jobs.iter().enumerate() {
        if progress.is_cancelled() {
            report.cancelled = true;
            break;
        }
        let b = &job.bundle;
        progress.set(i, Status::Working);
        progress.set_current(&b.title);
        progress.set_phase("Importing");
        let Some(prep) = prepare(b, &job.root, &cancel) else {
            if progress.is_cancelled() {
                report.cancelled = true;
                break;
            }
            let why = "Could not be identified or read";
            progress.set(i, Status::Unsupported(why.into()));
            report.unsupported.push((b.title.clone(), why.into()));
            continue;
        };
        if prep.problem.is_none() && prep.system.status == "planned" {
            let why = format!("{} is not playable in Parlor yet", prep.system.name);
            progress.set(i, Status::Unsupported(why.clone()));
            report.unsupported.push((b.title.clone(), why));
            continue;
        }
        if let Some(reason) = prep.problem {
            progress.set(i, Status::Unsupported(reason.clone()));
            report.unsupported.push((b.title.clone(), reason));
            continue;
        }
        let key = format!("{}|{}", if prep.sha1.is_empty() { &prep.crcs[0] } else { &prep.sha1 }, prep.system.id);
        if known.contains(&key) {
            report.duplicates += 1;
            progress.set(i, Status::Duplicate);
            continue;
        }
        let id = new_uuid();
        match place(paths, b, &job.root, &id) {
            Ok(placed) => {
                known.insert(key);
                let mut g = Game::new(&title::from_file_name(&b.title), &prep.system.id, &placed.file_name);
                g.id = id;
                g.crc32 = prep.crcs[0].clone();
                g.size_bytes = placed.bytes;
                g.sha1 = prep.sha1;
                g.rom_folder = placed.folder;
                g.disc_count = placed.disc_count;
                lib.games.push(g.clone());
                report.added.push(g);
                progress.set(i, Status::Added);
            }
            Err(e) => {
                let why = format!("Could not be copied: {e}");
                progress.set(i, Status::Failed(why.clone()));
                report.unsupported.push((b.title.clone(), why));
            }
        }
    }
    let _ = lib.save();
    let _ = std::fs::remove_dir_all(&staging);
    progress.finish();
    report
}

fn prepare(b: &Bundle, root: &Root, cancel: &dyn Fn() -> bool) -> Option<Prepared> {
    let main = root.base.join(&b.main);
    if b.kind == Kind::Rom {
        let (system, _) = detect_rom(&main)?;
        let digests = hash::digests(&system.id, &main, cancel)?;
        if digests.is_empty() {
            return None;
        }
        return Some(Prepared { system, crcs: digests.into_iter().map(|d| d.crc32).collect(), sha1: String::new(), problem: None });
    }
    // Disc: system from the registry by extension, refined by content for ambiguous images; identity from the first disc.
    let first = root.base.join(b.discs.first().unwrap_or(&b.main));
    let mut image = first.clone();
    let first_s = first.to_string_lossy().into_owned();
    if ext(&first_s) == "cue" {
        let text = read_text(&first).unwrap_or_default();
        let names: Vec<String> = b.files.iter().map(|f| base(f).to_string()).collect();
        if let Some(r) = CueSheet::parse(&text).resolve(&names).into_iter().flatten().next() {
            if let Some(rel) = b.files.iter().find(|f| base(f) == r) {
                image = root.base.join(rel);
            }
        }
    }
    let image_s = image.to_string_lossy().into_owned();
    let e = ext(&image_s);
    let mut system_id: Option<String> = system_for_extension(&ext(&b.main)).or_else(|| system_for_extension(&e)).map(|s| s.id.clone());
    let psx = system("psx")?;
    let (crc, sha1);
    if e == "chd" {
        let Some(hdr) = chd::parse(&hash::head(&image, 128, 0)) else {
            return Some(Prepared { system: psx, crcs: vec![String::new()], sha1: String::new(), problem: Some("Not a valid CHD file".into()) });
        };
        if hdr.has_parent {
            let sys = system(system_id.as_deref().unwrap_or("psx")).unwrap_or(psx);
            return Some(Prepared { system: sys, crcs: vec![String::new()], sha1: String::new(), problem: Some("This CHD needs its parent CHD file next to it".into()) });
        }
        // Identity only: a CHD's SHA-1 is not a database hash, so these discs match by name.
        crc = hdr.sha1.chars().take(8).collect::<String>().to_uppercase();
        sha1 = hdr.sha1;
    } else {
        if let Some(s) = sniff_disc(&image) {
            if system(s).is_some() {
                system_id = Some(s.to_string());
            }
        }
        let h = hash_file(&image, 0, false, cancel)?;
        crc = h.crc32;
        sha1 = String::new();
    }
    let system = system(&system_id?)?;
    let mut crc = crc;
    if b.discs.len() > 1 {
        crc.push_str(&format!("x{}", b.discs.len()));
    }
    Some(Prepared { system, crcs: vec![crc], sha1, problem: None })
}

pub fn unique_name(name: &str, used: &mut HashSet<String>) -> String {
    let mut n = name.to_string();
    let mut i = 2;
    while used.contains(&n.to_lowercase()) {
        let e = ext(name);
        n = if e.is_empty() { format!("{} {i}", stem(name)) } else { format!("{} {i}.{}", stem(name), &name[name.len() - e.len()..]) };
        i += 1;
    }
    used.insert(n.to_lowercase());
    n
}

pub fn sanitize(s: &str) -> String {
    let t: String = s.chars().map(|c| if "/\\:*?\"<>|\0".contains(c) || c.is_control() { ' ' } else { c }).collect();
    t.trim().chars().take(80).collect()
}

#[derive(Debug)]
pub struct Placed {
    pub file_name: String,
    pub folder: String,
    pub disc_count: u32,
    pub bytes: u64,
}

fn put(src: &Path, dst: &Path, mv: bool) -> std::io::Result<()> {
    if mv && std::fs::rename(src, dst).is_ok() {
        return Ok(());
    }
    std::fs::copy(src, dst)?;
    if mv {
        let _ = std::fs::remove_file(src);
    }
    Ok(())
}

fn size(p: &Path) -> u64 {
    std::fs::metadata(p).map(|m| m.len()).unwrap_or(0)
}

/// Puts a bundle into the library. ROMs become `<id8>-<name>`; discs get their own folder with a repaired cue and an m3u when needed.
pub fn place(paths: &Paths, b: &Bundle, root: &Root, id: &str) -> std::io::Result<Placed> {
    let prefix: String = id.chars().take(8).collect();
    let roms = paths.roms();
    if b.kind == Kind::Rom {
        let src = root.base.join(&b.main);
        let stored = format!("{prefix}-{}", base(&b.main));
        let dst = roms.join(&stored);
        if let Err(e) = put(&src, &dst, root.is_staging) {
            let _ = std::fs::remove_file(&dst);
            return Err(e);
        }
        return Ok(Placed { file_name: stored, folder: String::new(), disc_count: 0, bytes: size(&dst) });
    }
    let folder = format!("{prefix}-{}", sanitize(&b.title));
    let dir = roms.join(&folder);
    std::fs::create_dir_all(&dir)?;
    let r = place_disc(b, root, &dir, &folder);
    if r.is_err() {
        let _ = std::fs::remove_dir_all(&dir);
    }
    r
}

fn place_disc(b: &Bundle, root: &Root, dir: &Path, folder: &str) -> std::io::Result<Placed> {
    let mut used = HashSet::new();
    let mut rename: Vec<(String, String)> = vec![];
    let mut bytes = 0u64;
    for rel in &b.files {
        let n = unique_name(base(rel), &mut used);
        put(&root.base.join(rel), &dir.join(&n), root.is_staging)?;
        bytes += size(&dir.join(&n));
        rename.push((rel.clone(), n));
    }
    let names: Vec<String> = rename.iter().map(|r| r.1.clone()).collect();
    for (rel, n) in rename.iter().filter(|(rel, _)| ext(rel) == "cue") {
        let u = dir.join(n);
        let Some(text) = read_text(&u) else { continue };
        let sheet = CueSheet::parse(&text);
        let res = sheet.resolve(&names);
        let same: Vec<Option<String>> = sheet.referenced_files().into_iter().map(Some).collect();
        if res != same {
            std::fs::write(&u, sheet.rewritten(&text, &res))?;
        }
        let _ = rel;
    }
    let lookup = |rel: &str| rename.iter().find(|r| r.0 == rel).map(|r| r.1.clone());
    let mut main = lookup(&b.main).unwrap_or_else(|| base(&b.main).to_string());
    let disc_names: Vec<String> = b.discs.iter().filter_map(|d| lookup(d)).collect();
    if b.generate_playlist {
        main = format!("{}.m3u", sanitize(&b.title));
        std::fs::write(dir.join(&main), DiscSet::make_m3u(&disc_names))?;
    } else if ext(&b.main) == "m3u" {
        let u = dir.join(&main);
        let listed = DiscSet::parse_m3u(&std::fs::read_to_string(&u).unwrap_or_default());
        let flat: Vec<String> = listed.iter().map(|l| base(l).to_string()).collect();
        std::fs::write(&u, DiscSet::make_m3u(&flat))?;
    }
    Ok(Placed { file_name: format!("{folder}/{main}"), folder: folder.to_string(), disc_count: b.discs.len().max(1) as u32, bytes })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::zip::testzip::{zip, Spec};
    use crate::zip::tests_support::tmp;

    fn setup(tag: &str) -> (PathBuf, Paths, Library) {
        let t = tmp(tag);
        let paths = Paths::new(t.join("lib"));
        let lib = Library::load(paths.clone());
        (t, paths, lib)
    }
    fn pseudo(n: usize, seed: u32) -> Vec<u8> {
        let mut x: u32 = seed;
        (0..n).map(|_| { x = x.wrapping_mul(1664525).wrapping_add(1013904223); (x >> 24) as u8 }).collect()
    }

    #[test]
    fn single_roms_zip_and_duplicates() {
        let (t, paths, mut lib) = setup("imp1");
        let src = t.join("in");
        std::fs::create_dir_all(&src).unwrap();
        let mut nes = b"NES\x1a".to_vec();
        nes.resize(16, 0);
        nes.extend(pseudo(4000, 1));
        std::fs::write(src.join("hello_world.nes"), &nes).unwrap();
        std::fs::write(src.join("a.gba"), pseudo(3000, 2)).unwrap();
        std::fs::write(src.join("notes.txt"), "hi").unwrap();
        std::fs::write(src.join("readme.md"), "# a document about the project\n").unwrap();
        std::fs::write(src.join("x.7z"), "7z").unwrap();
        let mut deflated = Spec::new("sub/c.gb", pseudo(2000, 3));
        deflated.deflate = true;
        std::fs::write(src.join("pack.zip"), zip(&[deflated, Spec::new("junk.txt", vec![1])])).unwrap();
        let p = Progress::new();
        let r = import_paths(&paths, &mut lib, &[src.clone()], &p);
        let mut got: Vec<(String, String)> = r.added.iter().map(|g| (g.title.clone(), g.system_id.clone())).collect();
        got.sort();
        assert_eq!(got, [("a".into(), "gba".into()), ("c".into(), "gb".into()), ("hello world".into(), "nes".into())]);
        assert_eq!(r.unsupported.len(), 1, "{:?}", r.unsupported); // x.7z; the document and notes are dropped quietly
        assert!(r.unsupported[0].1.contains(".7z"));
        assert_eq!(lib.games.len(), 3);
        for g in &lib.games {
            let f = paths.roms().join(&g.file_name);
            assert!(f.exists(), "{} copied", g.file_name);
            assert_eq!(g.file_name.chars().nth(8), Some('-'));
        }
        // the nes entry is identified by the raw file's CRC (the headerless one is a second candidate, not the key)
        let nes_game = lib.games.iter().find(|g| g.system_id == "nes").unwrap();
        assert_eq!(nes_game.crc32, format!("{:08X}", crate::crc::crc32(&nes)));
        // importing again adds nothing
        let again = import_paths(&paths, &mut lib, &[src.clone()], &Progress::new());
        assert_eq!(again.added.len(), 0);
        assert_eq!(again.duplicates, 3);
        assert_eq!(lib.games.len(), 3);
        // the library reloads from disk
        assert_eq!(Library::load(paths.clone()).games.len(), 3);
        assert!(!paths.staging().exists() || std::fs::read_dir(paths.staging()).unwrap().count() == 0);
    }

    #[test]
    fn a_swf_is_added_as_a_flash_game_and_a_renamed_file_is_not() {
        let (t, paths, mut lib) = setup("imp-swf");
        let src = t.join("in");
        std::fs::create_dir_all(&src).unwrap();
        std::fs::write(src.join("mole_game.swf"), crate::flash::tiny_swf(550, 400, [200, 30, 120], true)).unwrap();
        std::fs::write(src.join("not_flash.swf"), pseudo(400, 7)).unwrap();
        let r = import_paths(&paths, &mut lib, &[src.clone()], &Progress::new());
        assert_eq!(r.added.len(), 1, "{:?} {:?}", r.added.len(), r.unsupported);
        let g = &r.added[0];
        assert_eq!((g.system_id.as_str(), g.title.as_str()), ("flash", "mole game"));
        assert!(paths.roms().join(&g.file_name).exists());
        assert_eq!(crate::systems::system(&g.system_id).unwrap().default_core, "ruffle");
        assert_eq!(g.core_id(), "ruffle");
    }

    #[test]
    fn cue_bin_repair_and_multi_disc() {
        let (t, paths, mut lib) = setup("imp2");
        let src = t.join("in");
        std::fs::create_dir_all(&src).unwrap();
        // a disc whose bin was renamed: the cue is repaired
        let mut iso = vec![0u8; 0x9000];
        iso[0x8008..0x8013].copy_from_slice(b"PLAYSTATION");
        std::fs::write(src.join("Game (Disc 1).bin"), &iso).unwrap();
        std::fs::write(src.join("Game (Disc 1).cue"), "FILE \"GAME (DISC 1).BIN\" BINARY\n  TRACK 01 MODE2/2352\n    INDEX 01 00:00:00\n").unwrap();
        iso[0] = 7;
        std::fs::write(src.join("Game (Disc 2).bin"), &iso).unwrap();
        std::fs::write(src.join("Game (Disc 2).cue"), "FILE \"Game (Disc 2).bin\" BINARY\n  TRACK 01 MODE2/2352\n").unwrap();
        // a lone disc whose bin was renamed: repaired by position
        std::fs::create_dir_all(src.join("Solo")).unwrap();
        std::fs::write(src.join("Solo/Solo.bin"), pseudo(5000, 5)).unwrap();
        std::fs::write(src.join("Solo/Solo.cue"), "FILE \"wrong name.bin\" BINARY\n  TRACK 01 MODE2/2352\n").unwrap();
        let r = import_paths(&paths, &mut lib, &[src], &Progress::new());
        assert_eq!(r.added.len(), 2, "{:?}", r.unsupported);
        let solo = r.added.iter().find(|g| g.title == "Solo").unwrap();
        let solo_cue = std::fs::read_to_string(paths.roms().join(&solo.rom_folder).join("Solo.cue")).unwrap();
        assert!(solo_cue.contains("FILE \"Solo.bin\" BINARY"), "{solo_cue}");
        let g = r.added.iter().find(|g| g.title == "Game").unwrap();
        assert_eq!((g.system_id.as_str(), g.disc_count), ("psx", 2));
        assert!(g.file_name.ends_with("/Game.m3u"), "{}", g.file_name);
        let dir = paths.roms().join(&g.rom_folder);
        let m3u = std::fs::read_to_string(dir.join("Game.m3u")).unwrap();
        assert_eq!(m3u, "Game (Disc 1).cue\nGame (Disc 2).cue\n");
        let cue = std::fs::read_to_string(dir.join("Game (Disc 1).cue")).unwrap();
        assert!(cue.contains("FILE \"Game (Disc 1).bin\" BINARY"), "{cue}");
        lib.delete(&g.id.clone());
        assert!(!dir.exists());
    }

    #[test]
    fn chd_with_parent_is_refused_and_plain_chd_is_added_with_its_sha1() {
        let (t, paths, mut lib) = setup("imp3");
        let src = t.join("in");
        std::fs::create_dir_all(&src).unwrap();
        let mk = |parent: bool| {
            let mut h = b"MComprHD".to_vec();
            h.extend(124u32.to_be_bytes());
            h.extend(5u32.to_be_bytes());
            h.resize(124, 0);
            for i in 0..20 {
                h[84 + i] = 0xA0 + i as u8;
            }
            if parent {
                h[104] = 1;
            }
            h
        };
        std::fs::write(src.join("good.chd"), mk(false)).unwrap();
        std::fs::write(src.join("child.chd"), mk(true)).unwrap();
        std::fs::write(src.join("bad.chd"), b"nope").unwrap();
        let r = import_paths(&paths, &mut lib, &[src], &Progress::new());
        assert_eq!(r.added.len(), 1);
        assert_eq!(r.added[0].sha1, (0..20).map(|i| format!("{:02x}", 0xA0 + i)).collect::<String>());
        assert_eq!(r.added[0].crc32, "A0A1A2A3");
        let reasons: Vec<&str> = r.unsupported.iter().map(|u| u.1.as_str()).collect();
        assert!(reasons.contains(&"This CHD needs its parent CHD file next to it") && reasons.contains(&"Not a valid CHD file"), "{reasons:?}");
    }

    #[test]
    fn bad_zips_are_reported_not_fatal() {
        let (t, paths, mut lib) = setup("imp4");
        let src = t.join("in");
        std::fs::create_dir_all(&src).unwrap();
        let mut bad = Spec::new("a.nes", pseudo(100, 9));
        bad.bad_crc = true;
        std::fs::write(src.join("bad.zip"), zip(&[bad])).unwrap();
        std::fs::write(src.join("evil.zip"), zip(&[Spec::new("../x.nes", vec![1, 2, 3])])).unwrap();
        std::fs::write(src.join("empty.zip"), zip(&[Spec::new("readme.txt", vec![1])])).unwrap();
        std::fs::write(src.join("junk.zip"), [1u8; 50]).unwrap();
        let p = Progress::new();
        let r = import_paths(&paths, &mut lib, &[src.clone()], &p);
        assert!(r.added.is_empty());
        let m: std::collections::HashMap<_, _> = r.unsupported.iter().cloned().collect();
        assert_eq!(m["bad.zip"], "Damaged zip (checksum mismatch)");
        assert_eq!(m["evil.zip"], "Rejected: the archive tries to write outside its folder");
        assert_eq!(m["empty.zip"], "The archive has nothing Parlor can play");
        assert_eq!(m["junk.zip"], "Not a readable zip file");
        assert!(!src.join("x.nes").exists() && !t.join("x.nes").exists());
        assert!(p.snapshot().finished);
    }

    #[test]
    fn mega_drive_md_and_bin_rules_and_cancel() {
        let (t, paths, mut lib) = setup("imp5");
        let src = t.join("in");
        std::fs::create_dir_all(&src).unwrap();
        let mut rom = vec![0u8; 0x400];
        rom[0x100..0x110].copy_from_slice(b"SEGA MEGA DRIVE ");
        std::fs::write(src.join("game.md"), &rom).unwrap();
        std::fs::write(src.join("README.md"), "# Title\nSome words.\n").unwrap();
        rom[0x200] = 9;
        std::fs::write(src.join("other.bin"), &rom).unwrap();
        std::fs::write(src.join("track01.bin"), vec![0u8; 0x400]).unwrap();
        let r = import_paths(&paths, &mut lib, &[src.clone()], &Progress::new());
        let mut titles: Vec<&str> = r.added.iter().map(|g| g.title.as_str()).collect();
        titles.sort();
        assert_eq!(titles, ["game", "other"]);
        assert!(r.added.iter().all(|g| g.system_id == "genesis"));
        assert_eq!(r.unsupported.len(), 1);
        assert_eq!(r.unsupported[0].1, "No .cue sheet found for this track");
        // cancelling before the work starts imports nothing
        let (t2, paths2, mut lib2) = setup("imp5b");
        std::fs::write(t2.join("a.gba"), pseudo(100, 4)).unwrap();
        let p = Progress::new();
        p.cancel();
        let r2 = import_paths(&paths2, &mut lib2, &[t2.join("a.gba")], &p);
        assert!(r2.added.is_empty());
        assert!(p.snapshot().cancelled);
    }

    #[test]
    fn names_are_made_unique_and_safe() {
        let mut used = HashSet::new();
        assert_eq!(unique_name("a.bin", &mut used), "a.bin");
        assert_eq!(unique_name("A.bin", &mut used), "A 2.bin");
        assert_eq!(sanitize("Game: The/Sequel?"), "Game  The Sequel");
        assert_eq!(sanitize(&"x".repeat(200)).len(), 80);
    }
}
