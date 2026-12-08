// SPDX-License-Identifier: AGPL-3.0-or-later
//! Turns a database or file name like "Tetris (World) (Rev 1)" into a readable title (port of `TitleCleaner.swift`).

pub fn display_title(name: &str) -> String {
    let mut s = name.to_string();
    // strip trailing "(...)" groups
    loop {
        let t = s.trim_end();
        if t.ends_with(')') {
            if let Some(open) = t.rfind('(') {
                if !t[open..t.len() - 1].contains(')') {
                    s = t[..open].trim_end().to_string();
                    continue;
                }
            }
        }
        break;
    }
    s = s.replace(" - ", ": ");
    // "Legend of Zelda, The: Link's Awakening" -> "The Legend of Zelda: Link's Awakening"
    for art in ["The", "A", "An"] {
        let pat = format!(", {art}");
        let mut from = 1;
        while let Some(i) = s.get(from..).and_then(|r| r.find(&pat)).map(|i| i + from) {
            let after = &s[i + pat.len()..];
            if after.is_empty() || after.starts_with(':') {
                s = format!("{art} {}{}", &s[..i], after);
                break;
            }
            from = i + 1;
        }
        if s.starts_with(&format!("{art} ")) && !name.starts_with(&format!("{art} ")) {
            break;
        }
    }
    if s.is_empty() {
        name.to_string()
    } else {
        s
    }
}

/// File name -> readable title for unidentified games.
pub fn from_file_name(file: &str) -> String {
    display_title(&crate::pathx::stem(file).replace('_', " "))
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn titles() {
        assert_eq!(display_title("Tetris (World) (Rev 1)"), "Tetris");
        assert_eq!(display_title("Legend of Zelda, The - Link's Awakening (USA)"), "The Legend of Zelda: Link's Awakening");
        assert_eq!(display_title("Legend of Zelda, The"), "The Legend of Zelda");
        assert_eq!(from_file_name("Sonic_The_Hedgehog (USA).md"), "Sonic The Hedgehog");
        assert_eq!(display_title("(Only)"), "(Only)");
        assert_eq!(from_file_name("robotfindskitten.nes"), "robotfindskitten");
    }
}
