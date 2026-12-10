// SPDX-License-Identifier: AGPL-3.0-or-later
//! Game identification against the libretro-database DATs (No-Intro for cartridges, Redump for discs; CC BY-SA 4.0): the Rust
//! port of the Apple app's `DatParser`, `DatIndex`, `TitleKey` and `ThumbnailNaming`. Pure text and hash logic only; the
//! shell downloads a list when the player asks, caches it under `Databases/` and never bundles one.

/// One game in a DAT.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct DatEntry {
    pub name: String,
    pub region: String,
    pub crc: String,
    pub sha1: String,
    pub serial: String,
    pub size: u64,
}

impl DatEntry {
    /// Release year when the name says so ("(1994)", "(1994-05-01)").
    pub fn year(&self) -> Option<i32> {
        let b = self.name.as_bytes();
        let mut i = 0;
        while i + 6 <= b.len() {
            if b[i] == b'(' && b[i + 1..i + 5].iter().all(u8::is_ascii_digit) && matches!(b[i + 5], b')' | b'-') {
                let y: i32 = self.name[i + 1..i + 5].parse().ok()?;
                if (1970..=2100).contains(&y) {
                    return Some(y);
                }
            }
            i += 1;
        }
        None
    }

    /// "USA, Europe" from the DAT's region field, or from the region tags in the name.
    pub fn region_label(&self) -> String {
        if !self.region.is_empty() {
            return self.region.clone();
        }
        const KNOWN: [&str; 19] = ["usa", "europe", "japan", "world", "asia", "australia", "brazil", "canada", "china", "france", "germany", "italy", "korea", "netherlands", "russia", "spain", "sweden", "taiwan", "uk"];
        let mut out: Vec<String> = vec![];
        for tag in paren_groups(&self.name) {
            for part in tag.split(',') {
                let k = part.trim();
                if KNOWN.contains(&k.to_lowercase().as_str()) && !out.iter().any(|o| o == k) {
                    out.push(k.to_string());
                }
            }
        }
        out.join(", ")
    }
}

fn paren_groups(s: &str) -> Vec<&str> {
    let mut out = vec![];
    let mut start = None;
    for (i, c) in s.char_indices() {
        match c {
            '(' => start = Some(i + 1),
            ')' => {
                if let Some(a) = start.take() {
                    out.push(&s[a..i]);
                }
            }
            _ => {}
        }
    }
    out
}

fn strip_quoted(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    let mut inq = false;
    for c in s.chars() {
        if c == '"' {
            inq = !inq;
        } else if !inq {
            out.push(c);
        }
    }
    out
}

fn balanced(s: &str) -> bool {
    let t = strip_quoted(s);
    t.matches('(').count() <= t.matches(')').count()
}

fn unquote(line: &str, after: &str) -> String {
    let rest = &line[after.len().min(line.len())..];
    match rest.find('"') {
        Some(a) => match rest[a + 1..].find('"') {
            Some(b) => rest[a + 1..a + 1 + b].to_string(),
            None => String::new(),
        },
        None => String::new(),
    }
}

/// Parses a clrmamepro-style DAT. A `rom ( ... )` entry may wrap over lines and names contain parentheses, so an entry is
/// collected until the brackets outside quotes balance.
pub fn parse_dat(text: &str) -> Vec<DatEntry> {
    let mut out = vec![];
    let (mut game, mut region, mut game_serial) = (String::new(), String::new(), String::new());
    let mut buf: Option<String> = None;
    let mut finish = |b: &str, game: &str, region: &str, game_serial: &str| {
        // Names and serials are quoted; take the serial from the raw text, the hashes from the unquoted rest.
        let serial = match b.find("serial \"") {
            Some(i) => unquote(&b[i + 7..], ""),
            None => String::new(),
        };
        let stripped = strip_quoted(b);
        let toks: Vec<&str> = stripped.split_whitespace().collect();
        let field = |k: &str| toks.iter().position(|t| *t == k).and_then(|i| toks.get(i + 1)).map(|s| s.to_string());
        let mut e = DatEntry { name: game.to_string(), region: region.to_string(), ..Default::default() };
        if let Some(c) = field("crc") {
            if c.len() <= 8 && c.chars().all(|c| c.is_ascii_hexdigit()) {
                e.crc = format!("{:0>8}", c.to_uppercase());
            }
        }
        if let Some(s) = field("sha1") {
            if s.len() == 40 && s.chars().all(|c| c.is_ascii_hexdigit()) {
                e.sha1 = s.to_lowercase();
            }
        }
        if let Some(z) = field("size") {
            e.size = z.parse().unwrap_or(0);
        }
        e.serial = if serial.is_empty() { game_serial.to_string() } else { serial };
        if !e.name.is_empty() && !(e.crc.is_empty() && e.sha1.is_empty()) {
            out.push(e);
        }
    };
    for raw in text.lines() {
        let line = raw.trim();
        if let Some(b) = buf.take() {
            let n = format!("{b} {line}");
            if balanced(&n) {
                finish(&n, &game, &region, &game_serial);
            } else {
                buf = Some(n);
            }
            continue;
        }
        if line.starts_with("game (") || line.starts_with("machine (") || line.starts_with("resource (") {
            game.clear();
            region.clear();
            game_serial.clear();
        } else if line.starts_with("name \"") {
            game = unquote(line, "name ");
        } else if line.starts_with("region \"") {
            region = unquote(line, "region ");
        } else if line.starts_with("serial \"") {
            game_serial = unquote(line, "serial ");
        } else if line.starts_with("rom (") {
            if balanced(line) {
                finish(line, &game, &region, &game_serial);
            } else {
                buf = Some(line.to_string());
            }
        }
    }
    out
}

const SEPARATORS: &str = "&*/:`<>?\\|\"~_";

/// Lower-case, `[tags]` dropped, separators and runs of spaces collapsed.
pub fn key_exact(s: &str) -> String {
    let mut t = String::with_capacity(s.len());
    let mut depth = 0;
    for c in s.chars() {
        match c {
            '[' => {
                depth += 1;
                t.push(' ');
            }
            ']' if depth > 0 => depth -= 1,
            _ if depth > 0 => {}
            c if SEPARATORS.contains(c) => t.push(' '),
            c => t.push(c),
        }
    }
    t.split_whitespace().collect::<Vec<_>>().join(" ").to_lowercase()
}

/// `key_exact` with every (parenthesised tag) removed: the bare title.
pub fn key_base(s: &str) -> String {
    let mut t = String::with_capacity(s.len());
    let mut depth = 0;
    for c in s.chars() {
        match c {
            '(' => {
                depth += 1;
                t.push(' ');
            }
            ')' if depth > 0 => depth -= 1,
            _ if depth > 0 => {}
            c => t.push(c),
        }
    }
    key_exact(&t)
}

/// The parenthesised tags of a name, lower-cased ("(USA, Europe) (Rev 1)" gives usa, europe, rev 1).
pub fn tags(s: &str) -> Vec<String> {
    let s = s.replace('_', " ");
    let mut out: Vec<String> = vec![];
    for g in paren_groups(&s) {
        for p in g.split(',') {
            let t = p.trim().to_lowercase();
            if !out.contains(&t) {
                out.push(t);
            }
        }
    }
    out
}

fn serial_key(s: &str) -> String {
    s.to_uppercase().chars().filter(|c| c.is_alphanumeric()).collect()
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Method {
    Sha1,
    Crc,
    Serial,
    Name,
    ApproximateName,
}

#[derive(Debug, Clone)]
pub struct Match {
    pub entry: DatEntry,
    pub method: Method,
}

/// A parsed DAT with lookups by SHA-1, CRC-32, serial and name.
pub struct Index {
    pub entries: Vec<DatEntry>,
    base_keys: Vec<String>,
    by_sha1: std::collections::HashMap<String, usize>,
    by_crc: std::collections::HashMap<String, usize>,
    by_serial: std::collections::HashMap<String, usize>,
    by_name: std::collections::HashMap<String, Vec<usize>>,
    by_base: std::collections::HashMap<String, Vec<usize>>,
}

const REGION_RANK: [&str; 4] = ["usa", "world", "europe", "japan"];

fn region_order(name: &str) -> usize {
    let t = tags(name);
    REGION_RANK.iter().position(|r| t.iter().any(|x| x == r)).unwrap_or(REGION_RANK.len())
}

impl Index {
    pub fn new(entries: Vec<DatEntry>) -> Index {
        let base_keys: Vec<String> = entries.iter().map(|e| key_base(&e.name)).collect();
        let (mut by_sha1, mut by_crc, mut by_serial) = (std::collections::HashMap::new(), std::collections::HashMap::new(), std::collections::HashMap::new());
        let (mut by_name, mut by_base): (std::collections::HashMap<String, Vec<usize>>, std::collections::HashMap<String, Vec<usize>>) = Default::default();
        let mut seen = std::collections::HashSet::new();
        for (i, e) in entries.iter().enumerate() {
            if !e.sha1.is_empty() {
                by_sha1.entry(e.sha1.clone()).or_insert(i);
            }
            if !e.crc.is_empty() {
                by_crc.entry(e.crc.clone()).or_insert(i);
            }
            if !e.serial.is_empty() {
                by_serial.entry(serial_key(&e.serial)).or_insert(i);
            }
            if seen.insert(e.name.clone()) {
                by_name.entry(key_exact(&e.name)).or_default().push(i);
                by_base.entry(base_keys[i].clone()).or_default().push(i);
            }
        }
        Index { entries, base_keys, by_sha1, by_crc, by_serial, by_name, by_base }
    }

    pub fn len(&self) -> usize {
        self.entries.len()
    }

    pub fn is_empty(&self) -> bool {
        self.entries.is_empty()
    }

    /// Best match: content hashes first (exact), then the disc serial, then the file name.
    pub fn find(&self, sha1: &str, crc: &str, serial: &str, file_name: &str) -> Option<Match> {
        let hit = |i: usize, method| Some(Match { entry: self.entries[i].clone(), method });
        if !sha1.is_empty() {
            if let Some(&i) = self.by_sha1.get(&sha1.to_lowercase()) {
                return hit(i, Method::Sha1);
            }
        }
        if !crc.is_empty() {
            if let Some(&i) = self.by_crc.get(&crc.to_uppercase()) {
                return hit(i, Method::Crc);
            }
        }
        if !serial.is_empty() {
            if let Some(&i) = self.by_serial.get(&serial_key(serial)) {
                return hit(i, Method::Serial);
            }
        }
        if !file_name.is_empty() {
            let stem = file_name.rsplit_once('.').map(|(a, _)| a).unwrap_or(file_name);
            if let Some(i) = self.by_name.get(&key_exact(stem)).and_then(|v| v.first()) {
                return hit(*i, Method::Name);
            }
            let base = key_base(stem);
            if !base.is_empty() {
                if let Some(ids) = self.by_base.get(&base) {
                    let want = tags(stem);
                    let rank = |i: usize| {
                        let have = tags(&self.entries[i].name);
                        (std::cmp::Reverse(want.iter().filter(|w| have.contains(w)).count()), region_order(&self.entries[i].name))
                    };
                    if let Some(&best) = ids.iter().min_by_key(|&&i| rank(i)) {
                        return hit(best, Method::ApproximateName);
                    }
                }
            }
        }
        None
    }

    /// Other entries with the same bare title as `name` (other regions), best region first: artwork fall-backs.
    pub fn siblings(&self, name: &str) -> Vec<&DatEntry> {
        let mut v: Vec<&DatEntry> = self.by_base.get(&key_base(name)).map(|ids| ids.iter().map(|&i| &self.entries[i]).filter(|e| e.name != name).collect()).unwrap_or_default();
        v.sort_by_key(|e| region_order(&e.name));
        v
    }

    /// Search by title: every word of the query must appear in the bare title; shorter titles and better regions first.
    pub fn search(&self, query: &str, limit: usize) -> Vec<&DatEntry> {
        let words: Vec<String> = key_exact(query).split(' ').filter(|w| !w.is_empty()).map(String::from).collect();
        if words.is_empty() {
            return vec![];
        }
        let mut hits: Vec<(usize, usize, usize)> = vec![];
        let mut seen = std::collections::HashSet::new();
        for (i, k) in self.base_keys.iter().enumerate() {
            if words.iter().all(|w| k.contains(w.as_str())) && seen.insert(self.entries[i].name.clone()) {
                let starts = if k.starts_with(words[0].as_str()) { 0 } else { 1 };
                hits.push((starts, k.len(), i));
            }
        }
        hits.sort_by_key(|&(s, l, i)| (s, l, region_order(&self.entries[i].name)));
        hits.into_iter().take(limit).map(|(_, _, i)| &self.entries[i]).collect()
    }
}

/// libretro-thumbnails file and repository names replace these characters with "_".
pub fn thumbnail_file_name(name: &str) -> String {
    name.chars().map(|c| if "&*/:`<>?\\|\"".contains(c) { '_' } else { c }).collect()
}

fn enc(s: &str) -> String {
    let mut o = String::with_capacity(s.len() * 2);
    for b in s.bytes() {
        if b.is_ascii_alphanumeric() || matches!(b, b'-' | b'.' | b'_' | b'~' | b'/') {
            o.push(b as char);
        } else {
            o.push_str(&format!("%{b:02X}"));
        }
    }
    o
}

/// The kinds of picture to try, in order.
pub const THUMBNAIL_KINDS: [&str; 3] = ["Named_Boxarts", "Named_Titles", "Named_Snaps"];

/// Candidate URLs in the order to try: the thumbnail server, then the per-system repository it mirrors.
pub fn thumbnail_urls(system_db_name: &str, game: &str, kind: &str) -> Vec<String> {
    if system_db_name.is_empty() || game.is_empty() {
        return vec![];
    }
    let file = enc(&format!("{}.png", thumbnail_file_name(game)));
    let sys = thumbnail_file_name(system_db_name);
    let repo = enc(&sys.replace(' ', "_"));
    vec![
        format!("https://thumbnails.libretro.com/{}/{kind}/{file}", enc(&sys)),
        format!("https://raw.githubusercontent.com/libretro-thumbnails/{repo}/master/{kind}/{file}"),
    ]
}

/// The two folders of libretro-database that hold DATs: cartridge systems are in no-intro, disc systems in redump.
pub const DAT_FOLDERS: [&str; 2] = ["no-intro", "redump"];

pub fn dat_url(folder: &str, database: &str) -> String {
    format!("https://raw.githubusercontent.com/libretro/libretro-database/master/metadat/{folder}/{}.dat", enc(database))
}

pub fn is_png(d: &[u8]) -> bool {
    d.len() > 100 && d.starts_with(&[0x89, b'P', b'N', b'G', 0x0D, 0x0A, 0x1A, 0x0A])
}

#[cfg(test)]
mod tests {
    use super::*;

    const DAT: &str = r#"
clrmamepro (
	name "Nintendo - Nintendo Entertainment System"
)

game (
	name "Super Mario Bros. (World)"
	region "World"
	rom ( name "Super Mario Bros. (World).nes" size 40976 crc 3337EC46 md5 AAAA sha1 FACEE9C577A5262DBE33AC4930BB0B58C8C037F7 )
)
game (
	name "Super Mario Bros. (USA)"
	rom ( name "Super Mario Bros. (USA).nes" size 40976 crc 0ABCDEF1
		sha1 1111111111111111111111111111111111111111 )
)
game (
	name "Sonic The Hedgehog (Europe) (Rev 1)"
	serial "MK-1234"
	rom ( name "Sonic (Europe).md" size 1 crc 5 )
)
"#;

    #[test]
    fn a_dat_parses_with_wrapped_rom_lines_and_padded_crcs() {
        let e = parse_dat(DAT);
        assert_eq!(e.len(), 3);
        assert_eq!(e[0].crc, "3337EC46");
        assert_eq!(e[0].sha1, "facee9c577a5262dbe33ac4930bb0b58c8c037f7");
        assert_eq!(e[0].region, "World");
        assert_eq!(e[1].sha1, "1".repeat(40));
        assert_eq!(e[2].crc, "00000005");
        assert_eq!(e[2].serial, "MK-1234");
    }

    #[test]
    fn matching_prefers_hashes_then_serial_then_names() {
        let idx = Index::new(parse_dat(DAT));
        assert_eq!(idx.find("", "3337ec46", "", "").unwrap().method, Method::Crc);
        assert_eq!(idx.find(&"1".repeat(40), "", "", "").unwrap().entry.name, "Super Mario Bros. (USA)");
        assert_eq!(idx.find("", "", "mk 1234", "").unwrap().method, Method::Serial);
        let by_name = idx.find("", "", "", "Super_Mario_Bros._(World).nes").unwrap();
        assert_eq!(by_name.method, Method::Name);
        let approx = idx.find("", "", "", "Super Mario Bros. (Japan).nes").unwrap();
        assert_eq!(approx.method, Method::ApproximateName);
        assert!(idx.find("", "", "", "Unknown Game.nes").is_none());
    }

    #[test]
    fn siblings_are_other_regions_of_the_same_title_best_region_first() {
        let idx = Index::new(parse_dat(DAT));
        let s = idx.siblings("Super Mario Bros. (World)");
        assert_eq!(s.len(), 1);
        assert_eq!(s[0].name, "Super Mario Bros. (USA)");
    }

    #[test]
    fn search_needs_every_word_and_ranks_prefix_matches_first() {
        let idx = Index::new(parse_dat(DAT));
        assert_eq!(idx.search("mario bros", 10).len(), 2);
        assert_eq!(idx.search("sonic hedgehog", 10).len(), 1);
        assert!(idx.search("zelda", 10).is_empty());
    }

    #[test]
    fn year_and_region_come_from_the_name() {
        let e = DatEntry { name: "Game (USA, Europe) (1994-05-01)".into(), ..Default::default() };
        assert_eq!(e.year(), Some(1994));
        assert_eq!(e.region_label(), "USA, Europe");
        assert_eq!(DatEntry { name: "Plain".into(), ..Default::default() }.year(), None);
    }

    #[test]
    fn thumbnail_names_follow_the_libretro_rules() {
        assert_eq!(thumbnail_file_name("Q*bert: The Game (USA)"), "Q_bert_ The Game (USA)");
        let u = thumbnail_urls("Nintendo - Super Nintendo Entertainment System", "Zelda (USA)", "Named_Boxarts");
        assert_eq!(u[0], "https://thumbnails.libretro.com/Nintendo%20-%20Super%20Nintendo%20Entertainment%20System/Named_Boxarts/Zelda%20%28USA%29.png");
        assert!(u[1].contains("libretro-thumbnails/Nintendo_-_Super_Nintendo_Entertainment_System/master"));
        assert!(thumbnail_urls("", "x", "Named_Boxarts").is_empty());
    }

    #[test]
    fn png_signature_is_checked() {
        let mut d = vec![0x89, b'P', b'N', b'G', 0x0D, 0x0A, 0x1A, 0x0A];
        d.resize(200, 0);
        assert!(is_png(&d));
        assert!(!is_png(&d[..50]));
        assert!(!is_png(b"<html>not a png at all, but long enough to pass the size check, yes it is so long indeed, very long text here to pass"));
    }
}
