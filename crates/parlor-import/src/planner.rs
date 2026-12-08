// SPDX-License-Identifier: AGPL-3.0-or-later
//! Turns a flat list of files (paths relative to one root) into library entries: single ROMs, single discs and multi-disc
//! sets. Pure logic over names, so it is unit-tested without touching the disk. Port of `ImportPlanner.swift`.
use crate::cue::{CueSheet, DiscSet};
use crate::pathx::{base, dir, ext, stem};
use std::collections::{BTreeMap, HashMap, HashSet};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Kind {
    Rom,
    Disc,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Bundle {
    pub kind: Kind,
    pub title: String,
    /// File the core is given (the ROM, the .cue/.chd/.iso/.pbp, or the .m3u).
    pub main: String,
    /// Everything that belongs to the entry (relative paths), including `main` unless the playlist is generated.
    pub files: Vec<String>,
    /// Disc images in play order (empty for ROMs). More than one means a playlist is used.
    pub discs: Vec<String>,
    /// True when `main` does not exist yet and must be written as a playlist of `discs`.
    pub generate_playlist: bool,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Skipped {
    pub path: String,
    pub reason: String,
}

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Plan {
    pub bundles: Vec<Bundle>,
    pub skipped: Vec<Skipped>,
}

pub const DISC_EXTENSIONS: &[&str] = &["cue", "chd", "iso", "img", "pbp", "m3u", "cso"];
/// Files that ride along with discs or are harmless clutter in a backup folder; never reported as unsupported.
pub const IGNORABLE: &[&str] = &[
    "txt", "nfo", "jpg", "jpeg", "png", "gif", "sub", "sbi", "ccd", "mds", "mdf", "xml", "dat", "db", "ini", "pdf", "md5", "sha1", "sfv", "log", "ds_store", "url", "html", "htm", "lnk", "m3u8", "srm", "sav", "state", "ips", "bps", "ups",
];
const TRACK_EXTS: &[&str] = &["bin", "img", "iso", "wav", "ape", "flac", "mp3", "ogg", "raw"];
/// Extensions that real games share with ordinary documents (`.md` is both Mega Drive and Markdown).
pub const AMBIGUOUS_EXTENSIONS: &[&str] = &["md"];

fn sega_at(b: &[u8], o: usize) -> bool {
    b.len() >= o + 4 && &b[o..o + 4] == b"SEGA"
}

/// Whether the first bytes of a file with an ambiguous extension look like game data rather than a text document.
/// Mega Drive: "SEGA" at 0x100 (or an interleaved .smd header). Otherwise anything that reads as plain text is not a game.
pub fn looks_like_game_data(b: &[u8]) -> bool {
    if sega_at(b, 0x100) || sega_at(b, 0x101) {
        return true;
    }
    if b.len() >= 10 && b[8] == 0xAA && b[9] == 0xBB {
        return true;
    }
    if b.is_empty() {
        return false;
    }
    if b.contains(&0) {
        return b.len() >= 0x104; // binary but no console header: a headerless homebrew; accept
    }
    let text = b.iter().filter(|&&c| c == 9 || c == 10 || c == 13 || (32..127).contains(&c) || c >= 0xC2).count();
    (text as f64) / (b.len() as f64) < 0.9 // mostly printable = a document
}

/// A Mega Drive cartridge dump: "SEGA" at 0x100. 32X and Sega CD images are not these.
pub fn looks_like_mega_drive_cartridge(b: &[u8]) -> bool {
    b.len() >= 0x110 && &b[0x100..0x104] == b"SEGA" && &b[0x100..0x108] != b"SEGA 32X"
}

/// - `files`: relative paths of regular files.
/// - `rom_extensions`: extensions the systems registry accepts for single-file content.
/// - `read_text`: the text of a relative path (for .cue and .m3u); `None` if unreadable.
/// - `is_cartridge`: for a stray `.bin` (no cue sheet), whether it is a cartridge dump (Mega Drive) rather than a CD track.
pub fn plan(
    files: &[String],
    rom_extensions: &HashSet<String>,
    read_text: &dyn Fn(&str) -> Option<String>,
    is_cartridge: &dyn Fn(&str) -> bool,
) -> Plan {
    let mut plan = Plan::default();
    let mut by_dir: BTreeMap<&str, Vec<String>> = BTreeMap::new();
    for f in files {
        if !base(f).starts_with("._") && !f.starts_with("__MACOSX/") {
            by_dir.entry(dir(f)).or_default().push(f.clone());
        }
    }
    for (_, mut fs) in by_dir {
        fs.sort();
        plan_directory(&fs, rom_extensions, read_text, is_cartridge, &mut plan);
    }
    plan
}

fn plan_directory(
    files: &[String],
    rom_extensions: &HashSet<String>,
    read_text: &dyn Fn(&str) -> Option<String>,
    is_cartridge: &dyn Fn(&str) -> bool,
    plan: &mut Plan,
) {
    let mut consumed: HashSet<String> = HashSet::new();
    let names: Vec<String> = files.iter().map(|f| base(f).to_string()).collect();
    let path = |name: &str| -> Option<String> { files.iter().find(|f| base(f).to_lowercase() == name.to_lowercase()).cloned() };
    let resolve = |r: &str| -> Option<String> { path(base(&r.replace('\\', "/"))) };

    // 1. Playlists the user already has.
    for m3u in files.iter().filter(|f| ext(f) == "m3u") {
        let Some(text) = read_text(m3u) else {
            plan.skipped.push(Skipped { path: m3u.clone(), reason: "Could not read the playlist".into() });
            consumed.insert(m3u.clone());
            continue;
        };
        let (mut discs, mut members, mut missing) = (vec![], vec![m3u.clone()], vec![]);
        for item in DiscSet::parse_m3u(&text) {
            let Some(p) = resolve(&item) else {
                missing.push(item);
                continue;
            };
            discs.push(p.clone());
            members.push(p.clone());
            if ext(&p) == "cue" {
                if let Some(t) = read_text(&p) {
                    for r in CueSheet::parse(&t).resolve(&names).into_iter().flatten() {
                        if let Some(rp) = path(&r) {
                            members.push(rp);
                        }
                    }
                }
            }
        }
        consumed.insert(m3u.clone());
        if discs.is_empty() {
            plan.skipped.push(Skipped { path: m3u.clone(), reason: "The playlist lists no files that are present".into() });
            continue;
        }
        if !missing.is_empty() {
            plan.skipped.push(Skipped { path: m3u.clone(), reason: format!("Playlist entry missing: {}", missing[0]) });
            members.iter().for_each(|m| {
                consumed.insert(m.clone());
            });
            continue;
        }
        members.iter().for_each(|m| {
            consumed.insert(m.clone());
        });
        let mut seen = HashSet::new();
        members.retain(|m| seen.insert(m.clone()));
        plan.bundles.push(Bundle { kind: Kind::Disc, title: stem(m3u).to_string(), main: m3u.clone(), files: members, discs, generate_playlist: false });
    }

    // 2. Cue sheets (each one disc), then group "(Disc N)" sets.
    let mut cue_discs: Vec<(String, Vec<String>)> = vec![];
    for cue in files.iter().filter(|f| ext(f) == "cue") {
        if consumed.contains(cue) {
            continue;
        }
        let Some(text) = read_text(cue) else {
            plan.skipped.push(Skipped { path: cue.clone(), reason: "Could not read the cue sheet".into() });
            consumed.insert(cue.clone());
            continue;
        };
        let sheet = CueSheet::parse(&text);
        let resolved = sheet.resolve(&names);
        if sheet.entries.is_empty() {
            plan.skipped.push(Skipped { path: cue.clone(), reason: "The cue sheet has no FILE entries".into() });
            consumed.insert(cue.clone());
            continue;
        }
        if resolved.iter().any(|r| r.is_none()) {
            plan.skipped.push(Skipped { path: cue.clone(), reason: "The cue sheet points to a file that is not there".into() });
            consumed.insert(cue.clone());
            for r in resolved.iter().flatten() {
                if let Some(p) = path(r) {
                    consumed.insert(p);
                }
            }
            continue;
        }
        let members: Vec<String> = resolved.iter().flatten().filter_map(|r| path(r)).collect();
        consumed.insert(cue.clone());
        members.iter().for_each(|m| {
            consumed.insert(m.clone());
        });
        let mut all = vec![cue.clone()];
        all.extend(members);
        cue_discs.push((cue.clone(), all));
    }
    let add_discs = |items: Vec<(String, Vec<String>)>, plan: &mut Plan| {
        let mains: Vec<String> = items.iter().map(|i| base(&i.0).to_string()).collect();
        let (sets, singles) = DiscSet::group(&mains);
        let mut by_base: HashMap<String, &(String, Vec<String>)> = HashMap::new();
        for it in &items {
            by_base.entry(base(&it.0).to_string()).or_insert(it);
        }
        for (title, set_files) in sets {
            let parts: Vec<&(String, Vec<String>)> = set_files.iter().filter_map(|f| by_base.get(f).copied()).collect();
            plan.bundles.push(Bundle {
                kind: Kind::Disc,
                main: format!("{title}.m3u"),
                files: parts.iter().flat_map(|p| p.1.clone()).collect(),
                discs: parts.iter().map(|p| p.0.clone()).collect(),
                generate_playlist: true,
                title,
            });
        }
        for s in singles {
            let Some(it) = by_base.get(&s) else { continue };
            plan.bundles.push(Bundle {
                kind: Kind::Disc,
                title: stem(&s).to_string(),
                main: it.0.clone(),
                files: it.1.clone(),
                discs: vec![it.0.clone()],
                generate_playlist: false,
            });
        }
    };
    add_discs(cue_discs, plan);

    // 3. Single-file disc images and PBP/CHD.
    let sibling = |e: &str, f: &str| -> bool {
        let st = crate::pathx::without_ext(f).to_lowercase();
        files.iter().any(|o| ext(o) == e && crate::pathx::without_ext(o).to_lowercase() == st)
    };
    let images: Vec<String> = files
        .iter()
        .filter(|f| !consumed.contains(*f) && ["chd", "iso", "img", "pbp", "cso"].contains(&ext(f).as_str()) && !(ext(f) == "img" && sibling("cue", f)))
        .cloned()
        .collect();
    images.iter().for_each(|i| {
        consumed.insert(i.clone());
    });
    add_discs(images.into_iter().map(|i| (i.clone(), vec![i])).collect(), plan);

    // 4. Everything else.
    for f in files.iter().filter(|f| !consumed.contains(*f)) {
        let e = ext(f);
        if rom_extensions.contains(&e) || (e == "bin" && is_cartridge(f)) {
            plan.bundles.push(Bundle { kind: Kind::Rom, title: stem(f).to_string(), main: f.clone(), files: vec![f.clone()], discs: vec![], generate_playlist: false });
        } else if TRACK_EXTS.contains(&e.as_str()) || IGNORABLE.contains(&e.as_str()) || e.is_empty() {
            if e == "bin" || e == "wav" {
                plan.skipped.push(Skipped { path: f.clone(), reason: "No .cue sheet found for this track".into() });
            }
        } else {
            plan.skipped.push(Skipped { path: f.clone(), reason: format!("Not a format Parlor plays (.{e})") });
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn set(v: &[&str]) -> HashSet<String> {
        v.iter().map(|s| s.to_string()).collect()
    }

    #[test]
    fn planner_groups_everything() {
        let cue1 = "FILE \"G (Disc 1).bin\" BINARY\n TRACK 01 MODE2/2352\n";
        let cue2 = "FILE \"G (Disc 2).bin\" BINARY\n TRACK 01 MODE2/2352\n";
        let texts: HashMap<&str, &str> = [
            ("Set/G (Disc 1).cue", cue1),
            ("Set/G (Disc 2).cue", cue2),
            ("Own/X.m3u", "X1.chd\nX2.chd\n"),
            ("Bad/B.cue", "FILE \"gone1.bin\" BINARY\nFILE \"gone2.bin\" BINARY\n"),
        ]
        .into_iter()
        .collect();
        let files: Vec<String> = [
            "Set/G (Disc 1).cue", "Set/G (Disc 1).bin", "Set/G (Disc 2).cue", "Set/G (Disc 2).bin", "Own/X.m3u", "Own/X1.chd", "Own/X2.chd", "Bad/B.cue", "Bad/B.bin", "Roms/a.gba", "Roms/readme.txt",
            "Roms/b.7z", "Roms/._a.gba", "Roms/Solo.chd", "Roms/Pair (Disc 1).chd", "Roms/Pair (Disc 2).chd", "Roms/loose.bin",
        ]
        .iter()
        .map(|s| s.to_string())
        .collect();
        let p = plan(&files, &set(&["gba"]), &|f| texts.get(f).map(|s| s.to_string()), &|_| false);
        let mut titles: Vec<&str> = p.bundles.iter().map(|b| b.title.as_str()).collect();
        titles.sort();
        assert_eq!(titles, ["G", "Pair", "Solo", "X", "a"]);
        let g = p.bundles.iter().find(|b| b.title == "G").unwrap();
        assert!(g.generate_playlist);
        assert_eq!(g.discs, ["Set/G (Disc 1).cue", "Set/G (Disc 2).cue"]);
        assert_eq!(g.files.len(), 4);
        let x = p.bundles.iter().find(|b| b.title == "X").unwrap();
        assert_eq!(x.main, "Own/X.m3u");
        assert_eq!(x.discs.len(), 2);
        assert!(!x.generate_playlist);
        assert_eq!(p.bundles.iter().find(|b| b.title == "Pair").unwrap().discs.len(), 2);
        assert_eq!(p.bundles.iter().find(|b| b.title == "a").unwrap().kind, Kind::Rom);
        assert!(p.bundles.iter().any(|b| b.title == "Solo"));
        let why: HashMap<&str, &str> = p.skipped.iter().map(|s| (s.path.as_str(), s.reason.as_str())).collect();
        assert!(why.contains_key("Bad/B.cue") && why.contains_key("Roms/b.7z") && why.contains_key("Roms/loose.bin"));
        assert!(!why.contains_key("Roms/readme.txt") && !why.contains_key("Roms/._a.gba"));
        assert!(!p.bundles.iter().any(|b| b.files.contains(&"Roms/._a.gba".to_string())));
        assert!(!p.bundles.iter().any(|b| b.files.contains(&"Bad/B.bin".to_string()) && b.title != "B"));
    }

    #[test]
    fn markdown_is_not_a_mega_drive_game() {
        let doc = b"# Parlor\n\nA free emulator. See [the docs](docs/IMPORT.md) for more.\n";
        assert!(!looks_like_game_data(doc));
        assert!(!looks_like_game_data(&[]));
        let mut rom = vec![0u8; 0x200];
        rom[0x100..0x110].copy_from_slice(b"SEGA MEGA DRIVE ");
        assert!(looks_like_game_data(&rom));
        let mut padded = vec![0u8; 0x200];
        padded[0x101..0x105].copy_from_slice(b"SEGA");
        assert!(looks_like_game_data(&padded)); // " SEGA" variant
        let mut smd = vec![0u8; 0x200];
        smd[8] = 0xAA;
        smd[9] = 0xBB;
        assert!(looks_like_game_data(&smd));
        let mut bin: Vec<u8> = (0..0x200u32).map(|i| ((i * 37 + 1) & 255) as u8).collect();
        bin.push(0); // headerless binary homebrew
        assert!(looks_like_game_data(&bin));
        assert!(looks_like_mega_drive_cartridge(&rom));
        let mut x32 = rom.clone();
        x32[0x100..0x108].copy_from_slice(b"SEGA 32X");
        assert!(!looks_like_mega_drive_cartridge(&x32));
    }

    #[test]
    fn m3u_with_a_missing_disc_is_refused_with_its_name() {
        let files: Vec<String> = ["Own/X.m3u", "Own/X1.chd"].iter().map(|s| s.to_string()).collect();
        let p = plan(&files, &set(&[]), &|_| Some("X1.chd\nX2.chd\n".into()), &|_| false);
        assert!(p.bundles.is_empty());
        assert_eq!(p.skipped[0].reason, "Playlist entry missing: X2.chd");
    }

    #[test]
    fn stray_bin_is_a_game_only_when_it_is_a_cartridge() {
        let files = vec!["a/game.bin".to_string(), "a/track.bin".to_string()];
        let p = plan(&files, &set(&[]), &|_| None, &|f| f.ends_with("game.bin"));
        assert_eq!(p.bundles.len(), 1);
        assert_eq!(p.bundles[0].main, "a/game.bin");
        assert_eq!(p.skipped.len(), 1);
    }
}
