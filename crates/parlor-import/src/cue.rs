// SPDX-License-Identifier: AGPL-3.0-or-later
//! Cue sheets (FILE and TRACK lines only: all a frontend needs to find and repair the files) and disc-set naming.
use crate::pathx;
use std::collections::HashMap;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Entry {
    pub file: String,
    pub kind: String,
    pub tracks: Vec<String>,
}

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct CueSheet {
    pub entries: Vec<Entry>,
}

fn lines(text: &str) -> impl Iterator<Item = &str> {
    text.split(|c| c == '\n' || c == '\r').filter(|l| !l.is_empty())
}

impl CueSheet {
    pub fn referenced_files(&self) -> Vec<String> {
        self.entries.iter().map(|e| e.file.clone()).collect()
    }

    pub fn parse(text: &str) -> CueSheet {
        let mut sheet = CueSheet::default();
        for raw in lines(text) {
            let line = raw.trim_matches(|c| c == ' ' || c == '\t');
            let up = line.to_uppercase();
            if up.starts_with("FILE ") {
                let rest = line[5..].trim_matches(|c| c == ' ' || c == '\t');
                let (name, kind);
                if let Some(inner) = rest.strip_prefix('"').filter(|r| r.contains('"')) {
                    let close = inner.find('"').unwrap();
                    name = inner[..close].to_string();
                    kind = inner[close + 1..].trim().to_string();
                } else if let Some(sp) = rest.rfind(' ') {
                    name = rest[..sp].to_string();
                    kind = rest[sp + 1..].to_string();
                } else {
                    name = rest.to_string();
                    kind = String::new();
                }
                sheet.entries.push(Entry { file: name, kind: kind.to_uppercase(), tracks: vec![] });
            } else if up.starts_with("TRACK ") && !sheet.entries.is_empty() {
                let parts: Vec<&str> = line.split(' ').filter(|p| !p.is_empty()).collect();
                let n = sheet.entries.len() - 1;
                sheet.entries[n].tracks.push(parts[1..].join(" "));
            }
        }
        sheet
    }

    /// Maps each referenced file to a real file name in `available` (case-insensitive, then by path-stripped base name,
    /// then, if the counts agree and nothing matched by name, by sorted order). `None` for entries that cannot be resolved.
    pub fn resolve(&self, available: &[String]) -> Vec<Option<String>> {
        let mut lower: HashMap<String, &String> = HashMap::new();
        for a in available {
            lower.entry(a.to_lowercase()).or_insert(a);
        }
        let mut out: Vec<Option<String>> = self
            .entries
            .iter()
            .map(|e| {
                let b = pathx::base(&pathx::slashes(&e.file)).to_lowercase();
                lower.get(&e.file.to_lowercase()).or_else(|| lower.get(&b)).map(|s| (*s).clone())
            })
            .collect();
        if !self.entries.is_empty() && out.iter().all(|o| o.is_none()) {
            let mut bins: Vec<&String> = available
                .iter()
                .filter(|a| ["bin", "img", "iso", "wav", "ape", "flac"].contains(&pathx::ext(a).as_str()))
                .collect();
            bins.sort();
            if bins.len() == self.entries.len() {
                out = bins.into_iter().map(|b| Some(b.clone())).collect();
            }
        }
        out
    }

    /// The cue text with FILE lines rewritten to the resolved names. Unresolved entries are left as written.
    pub fn rewritten(&self, text: &str, resolved: &[Option<String>]) -> String {
        let mut idx = 0;
        let mut out: Vec<String> = vec![];
        for raw in text.split('\n').map(|l| l.strip_suffix('\r').unwrap_or(l)) {
            let trimmed = raw.trim_matches(|c| c == ' ' || c == '\t');
            if trimmed.to_uppercase().starts_with("FILE ") && idx < self.entries.len() {
                let i = idx;
                idx += 1;
                if let Some(Some(name)) = resolved.get(i) {
                    let indent: String = raw.chars().take_while(|c| *c == ' ' || *c == '\t').collect();
                    let kind = if self.entries[i].kind.is_empty() { "BINARY" } else { &self.entries[i].kind };
                    out.push(format!("{indent}FILE \"{name}\" {kind}"));
                    continue;
                }
            }
            out.push(raw.to_string());
        }
        out.join("\n")
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DiscName {
    pub base: String,
    pub disc: u32,
    pub of: Option<u32>,
}

pub struct DiscSet;

/// Finds `\s*[\(\[]\s*(Disc|Disk|CD)\s*(\d{1,2})(\s*(of|/)\s*(\d{1,2}))?\s*[\)\]]` (case-insensitive) in `s`.
/// Returns (start of the match, end of the match, disc, of).
fn find_disc_tag(s: &str) -> Option<(usize, usize, u32, Option<u32>)> {
    let b = s.as_bytes();
    let ws = |mut i: usize| {
        while i < b.len() && (b[i] == b' ' || b[i] == b'\t') {
            i += 1;
        }
        i
    };
    let digits = |i: usize| -> Option<(u32, usize)> {
        let mut j = i;
        while j < b.len() && j - i < 2 && b[j].is_ascii_digit() {
            j += 1;
        }
        (j > i).then(|| (s[i..j].parse().unwrap(), j))
    };
    for open in 0..b.len() {
        if b[open] != b'(' && b[open] != b'[' {
            continue;
        }
        let mut i = ws(open + 1);
        let word_len = if s[i..].len() >= 4 && (s[i..i + 4].eq_ignore_ascii_case("disc") || s[i..i + 4].eq_ignore_ascii_case("disk")) {
            4
        } else if s[i..].len() >= 2 && s[i..i + 2].eq_ignore_ascii_case("cd") {
            2
        } else {
            continue;
        };
        i = ws(i + word_len);
        let Some((disc, mut j)) = digits(i) else { continue };
        let mut of = None;
        let k = ws(j);
        let sep = if s[k..].len() >= 2 && s[k..k + 2].eq_ignore_ascii_case("of") {
            Some(2)
        } else if k < b.len() && b[k] == b'/' {
            Some(1)
        } else {
            None
        };
        if let Some(n) = sep {
            let m = ws(k + n);
            if let Some((o, e)) = digits(m) {
                of = Some(o);
                j = e;
            }
        }
        let close = ws(j);
        if close < b.len() && (b[close] == b')' || b[close] == b']') {
            let mut start = open;
            while start > 0 && (b[start - 1] == b' ' || b[start - 1] == b'\t') {
                start -= 1;
            }
            return Some((start, close + 1, disc, of));
        }
    }
    None
}

impl DiscSet {
    /// "Game (USA) (Disc 2)" gives base "Game (USA)", disc 2. Also "(Disc 1 of 3)", "[CD2]".
    pub fn parse(file_name: &str) -> Option<DiscName> {
        let stem = pathx::without_ext(file_name);
        let (s, e, disc, of) = find_disc_tag(stem)?;
        let base = format!("{}{}", &stem[..s], &stem[e..]).trim().to_string();
        Some(DiscName { base, disc, of })
    }

    /// Groups names into sets of 2+ discs sharing a base. Singles come back in `.1`. Each set is (base, files in disc order).
    pub fn group(names: &[String]) -> (Vec<(String, Vec<String>)>, Vec<String>) {
        let mut buckets: HashMap<String, Vec<(u32, String)>> = HashMap::new();
        let mut order: Vec<String> = vec![];
        let mut singles: Vec<String> = vec![];
        for n in names {
            if let Some(p) = DiscSet::parse(n) {
                let key = p.base.to_lowercase();
                if !buckets.contains_key(&key) {
                    order.push(key.clone());
                }
                buckets.entry(key).or_default().push((p.disc, n.clone()));
            } else {
                singles.push(n.clone());
            }
        }
        let mut sets = vec![];
        for key in order {
            let mut items = buckets.remove(&key).unwrap();
            items.sort_by_key(|i| i.0);
            let mut discs: Vec<u32> = items.iter().map(|i| i.0).collect();
            discs.dedup();
            if items.len() >= 2 && discs.len() == items.len() {
                sets.push((DiscSet::parse(&items[0].1).unwrap().base, items.into_iter().map(|i| i.1).collect()));
            } else {
                singles.extend(items.into_iter().map(|i| i.1));
            }
        }
        (sets, singles)
    }

    pub fn parse_m3u(text: &str) -> Vec<String> {
        lines(text)
            .map(|l| l.trim())
            .filter(|l| !l.is_empty() && !l.starts_with('#'))
            .map(pathx::slashes)
            .collect()
    }

    pub fn make_m3u(discs: &[String]) -> String {
        format!("{}\n", discs.join("\n"))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    fn s(v: &[&str]) -> Vec<String> {
        v.iter().map(|x| x.to_string()).collect()
    }

    #[test]
    fn cue_parse_resolve_rewrite() {
        let text = "FILE \"Game (Track 1).bin\" BINARY\n  TRACK 01 MODE2/2352\n    INDEX 01 00:00:00\nFILE \"Game (Track 2).bin\" BINARY\n  TRACK 02 AUDIO\n    INDEX 01 00:00:00\n";
        let sheet = CueSheet::parse(text);
        assert_eq!(sheet.referenced_files(), s(&["Game (Track 1).bin", "Game (Track 2).bin"]));
        assert_eq!(sheet.entries[0].tracks, s(&["01 MODE2/2352"]));
        let res = sheet.resolve(&s(&["game (track 1).BIN", "Game (Track 2).bin", "Game.cue"]));
        assert_eq!(res, vec![Some("game (track 1).BIN".into()), Some("Game (Track 2).bin".into())]);
        assert!(sheet.rewritten(text, &res).contains("FILE \"game (track 1).BIN\" BINARY"));
        // Single bin renamed: repaired by position.
        let one = CueSheet::parse("FILE \"old name.bin\" BINARY\n  TRACK 01 MODE2/2352\n");
        assert_eq!(one.resolve(&s(&["new name.bin", "new name.cue"])), vec![Some("new name.bin".into())]);
        assert_eq!(CueSheet::parse("FILE x.bin BINARY").referenced_files(), s(&["x.bin"]));
        assert_eq!(CueSheet::parse("FILE \"sub\\dir\\a.bin\" BINARY").resolve(&s(&["a.bin"])), vec![Some("a.bin".into())]);
    }

    #[test]
    fn disc_names_and_grouping() {
        assert_eq!(DiscSet::parse("Final Thing (USA) (Disc 2).chd"), Some(DiscName { base: "Final Thing (USA)".into(), disc: 2, of: None }));
        assert_eq!(DiscSet::parse("Game (Disc 1 of 3).cue").unwrap().of, Some(3));
        assert_eq!(DiscSet::parse("Game [CD2].iso").unwrap().disc, 2);
        assert_eq!(DiscSet::parse("Plain Game.chd"), None);
        let (sets, singles) = DiscSet::group(&s(&["A (Disc 2).chd", "A (Disc 1).chd", "B (Disc 1).chd", "C.chd"]));
        assert_eq!(sets.len(), 1);
        assert_eq!(sets[0].1, s(&["A (Disc 1).chd", "A (Disc 2).chd"]));
        let mut singles = singles;
        singles.sort();
        assert_eq!(singles, s(&["B (Disc 1).chd", "C.chd"]));
        assert_eq!(DiscSet::parse_m3u("#EXTM3U\nA (Disc 1).chd\r\n\nsub\\A (Disc 2).chd\n"), s(&["A (Disc 1).chd", "sub/A (Disc 2).chd"]));
        assert_eq!(DiscSet::make_m3u(&s(&["a", "b"])), "a\nb\n");
    }
}
