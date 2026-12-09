// SPDX-License-Identifier: AGPL-3.0-or-later
//! egui's built-in fonts have no Japanese, Korean or Chinese glyphs. For those languages, add a system font as a fallback
//! (after the built-in ones, so Latin text keeps its look). If none is installed the text shows as empty boxes, nothing worse.
use crate::strings::Lang;
use eframe::egui::{FontData, FontDefinitions, FontFamily};
use std::path::PathBuf;
use std::sync::Arc;

/// Candidate files, best first: Windows ships these with the language's UI font.
fn candidates(lang: Lang) -> Vec<PathBuf> {
    let win = std::env::var_os("WINDIR")
        .or_else(|| std::env::var_os("SystemRoot"))
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from(r"C:\Windows"))
        .join("Fonts");
    // PARLOR_FONT: a font file to use instead (testing, or a machine with unusual fonts).
    let manual: Vec<PathBuf> = std::env::var_os("PARLOR_FONT").map(PathBuf::from).into_iter().collect();
    let (windows, linux): (&[&str], &[&str]) = match lang {
        // Yu Gothic UI, Meiryo UI, MS Gothic
        Lang::Ja => (
            &["YuGothR.ttc", "yugothr.ttc", "meiryo.ttc", "msgothic.ttc"],
            &["/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc", "/usr/share/fonts/noto-cjk/NotoSansCJK-Regular.ttc"],
        ),
        // Malgun Gothic
        Lang::Ko => (
            &["malgun.ttf", "gulim.ttc"],
            &["/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc", "/usr/share/fonts/noto-cjk/NotoSansCJK-Regular.ttc"],
        ),
        // Microsoft YaHei UI, SimSun
        Lang::ZhHans => (
            &["msyh.ttc", "msyh.ttf", "simsun.ttc"],
            &["/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc", "/usr/share/fonts/noto-cjk/NotoSansCJK-Regular.ttc"],
        ),
        _ => (&[], &[]),
    };
    manual
        .into_iter()
        .chain(windows.iter()
        .map(|f| win.join(f)))
        .chain(linux.iter().map(PathBuf::from))
        .collect()
}

/// The default fonts plus the first installed CJK font as a fallback for this language, and the file used (if any).
pub fn definitions(lang: Lang) -> (FontDefinitions, Option<PathBuf>) {
    let mut fonts = FontDefinitions::default();
    if !lang.is_cjk() {
        return (fonts, None);
    }
    let Some((path, bytes)) = candidates(lang).into_iter().find_map(|p| std::fs::read(&p).ok().map(|b| (p, b))) else {
        return (fonts, None);
    };
    fonts.font_data.insert("system-cjk".into(), Arc::new(FontData::from_owned(bytes)));
    for family in [FontFamily::Proportional, FontFamily::Monospace] {
        fonts.families.entry(family).or_default().push("system-cjk".into());
    }
    (fonts, Some(path))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_cjk_languages_have_candidates() {
        for l in crate::strings::ALL {
            assert_eq!(!candidates(l).is_empty(), l.is_cjk(), "{l:?}");
        }
    }
}
