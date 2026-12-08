// SPDX-License-Identifier: AGPL-3.0-or-later
//! The window's own text in the nine languages Parlor ships in, and the choice of language from the system's settings.
//! Product names (Parlor, Neon Parlor, Bumper Bash) are never translated. The words match the iOS listings
//! (appstore-metadata.<locale>.md), so "core" is the emulation core everywhere.
//!
//! The language comes from, in order: `--lang <tag>`, the `PARLOR_LANG` variable, then the system's preferred languages
//! (Windows: the user's UI languages; Linux: LC_ALL / LC_MESSAGES / LANG). Anything unknown falls back to English.

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Lang {
    En,
    De,
    Es,
    Fr,
    It,
    Ja,
    Ko,
    PtBr,
    ZhHans,
}

#[cfg(test)]
pub const ALL: [Lang; 9] = [
    Lang::En,
    Lang::De,
    Lang::Es,
    Lang::Fr,
    Lang::It,
    Lang::Ja,
    Lang::Ko,
    Lang::PtBr,
    Lang::ZhHans,
];

/// Every string the window can show. A language that leaves one out does not compile.
#[allow(dead_code)] // the first three belong to the single-game window; the library has its own wording
pub struct Strings {
    /// Title of the file dialog (Ctrl+O).
    pub open_title: &'static str,
    /// Shown while a game boots.
    pub starting: &'static str,
    /// Shown when nothing is playing.
    pub drop_hint: &'static str,
    /// `{detail}` is the technical reason.
    pub err_core: &'static str,
    /// `{path}` is the file, `{detail}` the reason.
    pub err_file: &'static str,
    pub err_load: &'static str,
}

impl Lang {
    /// The language tag, as the Store and the listings write it.
    pub fn tag(self) -> &'static str {
        match self {
            Lang::En => "en-US",
            Lang::De => "de-DE",
            Lang::Es => "es-ES",
            Lang::Fr => "fr-FR",
            Lang::It => "it-IT",
            Lang::Ja => "ja-JP",
            Lang::Ko => "ko-KR",
            Lang::PtBr => "pt-BR",
            Lang::ZhHans => "zh-Hans",
        }
    }

    pub fn strings(self) -> &'static Strings {
        match self {
            Lang::En => &EN,
            Lang::De => &DE,
            Lang::Es => &ES,
            Lang::Fr => &FR,
            Lang::It => &IT,
            Lang::Ja => &JA,
            Lang::Ko => &KO,
            Lang::PtBr => &PT_BR,
            Lang::ZhHans => &ZH_HANS,
        }
    }

    /// Does this language need a font with CJK glyphs (egui's built-in fonts have none)?
    pub fn is_cjk(self) -> bool {
        matches!(self, Lang::Ja | Lang::Ko | Lang::ZhHans)
    }
}

static EN: Strings = Strings {
    open_title: "Open a game",
    starting: "Starting…",
    drop_hint: "Drop a game here, or press Ctrl+O",
    err_core: "Couldn't load the emulation core: {detail}",
    err_file: "Couldn't open {path}: {detail}",
    err_load: "Couldn't start this game: {detail}",
};
static DE: Strings = Strings {
    open_title: "Spiel öffnen",
    starting: "Wird gestartet …",
    drop_hint: "Zieh ein Spiel hierher oder drücke Strg+O",
    err_core: "Der Emulationskern konnte nicht geladen werden: {detail}",
    err_file: "{path} konnte nicht geöffnet werden: {detail}",
    err_load: "Das Spiel konnte nicht gestartet werden: {detail}",
};
static ES: Strings = Strings {
    open_title: "Abrir un juego",
    starting: "Iniciando…",
    drop_hint: "Suelta un juego aquí o pulsa Ctrl+O",
    err_core: "No se pudo cargar el núcleo de emulación: {detail}",
    err_file: "No se pudo abrir {path}: {detail}",
    err_load: "No se pudo iniciar el juego: {detail}",
};
static FR: Strings = Strings {
    open_title: "Ouvrir un jeu",
    starting: "Démarrage…",
    drop_hint: "Déposez un jeu ici, ou appuyez sur Ctrl+O",
    err_core: "Impossible de charger le cœur d'émulation : {detail}",
    err_file: "Impossible d'ouvrir {path} : {detail}",
    err_load: "Impossible de lancer ce jeu : {detail}",
};
static IT: Strings = Strings {
    open_title: "Apri un gioco",
    starting: "Avvio…",
    drop_hint: "Trascina qui un gioco, oppure premi Ctrl+O",
    err_core: "Impossibile caricare il core di emulazione: {detail}",
    err_file: "Impossibile aprire {path}: {detail}",
    err_load: "Impossibile avviare il gioco: {detail}",
};
static JA: Strings = Strings {
    open_title: "ゲームを開く",
    starting: "起動しています…",
    drop_hint: "ゲームをここにドロップするか、Ctrl+O を押してください",
    err_core: "エミュレーションコアを読み込めませんでした: {detail}",
    err_file: "{path} を開けませんでした: {detail}",
    err_load: "ゲームを開始できませんでした: {detail}",
};
static KO: Strings = Strings {
    open_title: "게임 열기",
    starting: "시작하는 중…",
    drop_hint: "게임을 여기에 끌어다 놓거나 Ctrl+O를 누르세요",
    err_core: "에뮬레이션 코어를 불러오지 못했습니다: {detail}",
    err_file: "{path}을(를) 열지 못했습니다: {detail}",
    err_load: "게임을 시작하지 못했습니다: {detail}",
};
static PT_BR: Strings = Strings {
    open_title: "Abrir um jogo",
    starting: "Iniciando…",
    drop_hint: "Solte um jogo aqui ou aperte Ctrl+O",
    err_core: "Não foi possível carregar o núcleo de emulação: {detail}",
    err_file: "Não foi possível abrir {path}: {detail}",
    err_load: "Não foi possível iniciar o jogo: {detail}",
};
static ZH_HANS: Strings = Strings {
    open_title: "打开游戏",
    starting: "正在启动…",
    drop_hint: "将游戏拖到这里，或按 Ctrl+O",
    err_core: "无法加载模拟核心：{detail}",
    err_file: "无法打开 {path}：{detail}",
    err_load: "无法启动游戏：{detail}",
};

/// Fill `{name}` placeholders.
pub fn fill(template: &str, values: &[(&str, &str)]) -> String {
    let mut s = template.to_string();
    for (k, v) in values {
        s = s.replace(&format!("{{{k}}}"), v);
    }
    s
}

/// Match a locale tag (`de-DE`, `de_AT.UTF-8`, `zh-CN`, `pt`, `zh-Hans-CN` ...) to one of the nine languages.
/// All Chinese maps to Simplified (the only Chinese Parlor ships); Portuguese is the Brazilian text.
pub fn match_tag(tag: &str) -> Option<Lang> {
    let t = tag
        .split(['.', '@'])
        .next()
        .unwrap_or("")
        .replace('_', "-")
        .to_ascii_lowercase();
    match t.split('-').next().unwrap_or("") {
        "en" => Some(Lang::En),
        "de" => Some(Lang::De),
        "es" => Some(Lang::Es),
        "fr" => Some(Lang::Fr),
        "it" => Some(Lang::It),
        "ja" => Some(Lang::Ja),
        "ko" => Some(Lang::Ko),
        "pt" => Some(Lang::PtBr),
        "zh" => Some(Lang::ZhHans),
        _ => None,
    }
}

/// The first of the user's languages that Parlor has; `C` / `POSIX` and unknown languages are skipped.
pub fn pick<I: IntoIterator<Item = String>>(tags: I) -> Lang {
    tags.into_iter().find_map(|t| match_tag(&t)).unwrap_or(Lang::En)
}

pub fn detect(flag: Option<String>) -> Lang {
    if let Some(l) = flag.or_else(|| std::env::var("PARLOR_LANG").ok()).as_deref().and_then(match_tag) {
        return l;
    }
    pick(sys_locale::get_locales())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_language_defines_every_key() {
        for l in ALL {
            let s = l.strings();
            for (name, v) in [
                ("open_title", s.open_title),
                ("starting", s.starting),
                ("drop_hint", s.drop_hint),
                ("err_core", s.err_core),
                ("err_file", s.err_file),
                ("err_load", s.err_load),
            ] {
                assert!(!v.trim().is_empty(), "{:?}.{name} is empty", l);
            }
            for t in [s.err_core, s.err_file, s.err_load] {
                assert!(t.contains("{detail}"), "{:?}: {t}", l);
            }
            assert!(s.err_file.contains("{path}"), "{:?}", l);
            assert!(s.drop_hint.contains("Ctrl+O") || l == Lang::De, "{:?}", l);
        }
        assert!(Lang::De.strings().drop_hint.contains("Strg+O"));
    }

    #[test]
    fn only_non_english_differs() {
        for l in ALL.into_iter().filter(|l| *l != Lang::En) {
            assert_ne!(l.strings().open_title, EN.open_title, "{:?} still has English", l);
            assert_ne!(l.strings().drop_hint, EN.drop_hint, "{:?}", l);
        }
    }

    #[test]
    fn locale_tags_match() {
        for (tag, want) in [
            ("en-US", Lang::En),
            ("en_GB.UTF-8", Lang::En),
            ("de-DE", Lang::De),
            ("de_AT", Lang::De),
            ("es-MX", Lang::Es),
            ("fr_CA.UTF-8", Lang::Fr),
            ("it", Lang::It),
            ("it-IT", Lang::It),
            ("ja-JP", Lang::Ja),
            ("ja_JP.eucJP", Lang::Ja),
            ("ko-KR", Lang::Ko),
            ("pt", Lang::PtBr),
            ("pt-BR", Lang::PtBr),
            ("pt-PT", Lang::PtBr),
            ("zh-CN", Lang::ZhHans),
            ("zh-Hans", Lang::ZhHans),
            ("zh-Hans-CN", Lang::ZhHans),
            ("zh_CN.UTF-8", Lang::ZhHans),
            ("zh-TW", Lang::ZhHans),
        ] {
            assert_eq!(match_tag(tag), Some(want), "{tag}");
        }
        for tag in ["C", "POSIX", "", "xx-YY", "nl-NL"] {
            assert_eq!(match_tag(tag), None, "{tag}");
        }
    }

    #[test]
    fn first_known_language_wins_and_english_is_the_fallback() {
        let v = |a: &[&str]| a.iter().map(|s| s.to_string()).collect::<Vec<_>>();
        assert_eq!(pick(v(&["nl-NL", "ja-JP", "de-DE"])), Lang::Ja);
        assert_eq!(pick(v(&["C"])), Lang::En);
        assert_eq!(pick(v(&[])), Lang::En);
    }

    #[test]
    fn fill_replaces_placeholders() {
        assert_eq!(fill("a {x} b {y}", &[("x", "1"), ("y", "2")]), "a 1 b 2");
        assert_eq!(fill(EN.err_file, &[("path", "C:\\a.nes"), ("detail", "denied")]), "Couldn't open C:\\a.nes: denied");
    }

    #[test]
    fn tags_round_trip() {
        for l in ALL {
            assert_eq!(match_tag(l.tag()), Some(l));
        }
    }
}
