// SPDX-License-Identifier: AGPL-3.0-or-later
//! Presentation data per system (`data/system-looks.json`, the same table Apple, Android and the web draw from): media format,
//! era, colour story, native resolution. Original, generic artwork parameters: no logos, no console silhouettes.
use serde::Deserialize;
use std::sync::OnceLock;

const JSON: &str = include_str!("../../../data/system-looks.json");

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Era {
    Bit8,
    Bit16,
    Bit3d,
    Handheld,
    /// Flash movies: Apple-only for now, so it is not in `ALL` (the desktop library shows no Web shelf), but the shared
    /// looks file names it and must still parse.
    Web,
}

impl Era {
    pub const ALL: [Era; 4] = [Era::Bit8, Era::Bit16, Era::Bit3d, Era::Handheld];
    pub fn title(self) -> &'static str {
        match self {
            Era::Bit8 => crate::i18n::tr("8-bit"),
            Era::Bit16 => crate::i18n::tr("16-bit"),
            Era::Bit3d => crate::i18n::tr("32/64-bit"),
            Era::Handheld => crate::i18n::tr("Handheld"),
            Era::Web => crate::i18n::tr("Web"),
        }
    }
    pub fn blurb(self) -> &'static str {
        match self {
            Era::Bit8 => crate::i18n::tr("Cartridges and cards, a few colours at a time."),
            Era::Bit16 => crate::i18n::tr("Wider cartridges, richer sound, the arcade at home."),
            Era::Bit3d => crate::i18n::tr("The jump to 3D, on discs and cartridges."),
            Era::Handheld => crate::i18n::tr("Games in your pocket, from four shades to two screens."),
            Era::Web => crate::i18n::tr("Movies and games that run in a web player."),
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Kind {
    Cart,
    Card,
    Disc,
    Caddy,
}

#[derive(Debug, Clone, Deserialize)]
pub struct Media {
    pub kind: Kind,
    pub aspect: f32,
    pub size: f32,
    #[serde(default)]
    pub shoulder: f32,
    #[serde(default)]
    pub notch: String,
    #[serde(default)]
    pub grip: String,
    pub label: [f32; 4],
    #[serde(default)]
    pub outline: Option<String>,
}

#[derive(Debug, Clone, Deserialize)]
pub struct Shell {
    pub body: String,
    pub shade: String,
    pub plate: String,
    pub ink: String,
    #[serde(default)]
    pub material: String,
}

#[derive(Debug, Clone, Deserialize)]
#[allow(dead_code)] // the table is shared with the other apps; this one reads what it draws
pub struct Native {
    pub width: u32,
    pub height: u32,
    #[serde(default = "one")]
    pub screens: u32,
}
fn one() -> u32 {
    1
}

#[derive(Debug, Clone, Deserialize)]
#[allow(dead_code)]
pub struct Look {
    pub id: String,
    pub era: Era,
    #[serde(default)]
    pub years: String,
    pub media: Media,
    pub shell: Shell,
    pub native: Native,
    #[serde(default)]
    pub palette: Vec<String>,
    /// How the system's name is lettered on Apple ("bitmap" for the pixel-era systems); the desktop letters those in capitals.
    #[serde(default)]
    pub voice: String,
}

#[derive(Deserialize)]
struct Doc {
    looks: Vec<Look>,
}

pub fn all() -> &'static [Look] {
    static L: OnceLock<Vec<Look>> = OnceLock::new();
    L.get_or_init(|| serde_json::from_str::<Doc>(JSON).expect("data/system-looks.json parses").looks)
}

pub fn look(id: &str) -> &'static Look {
    all().iter().find(|l| l.id == id).unwrap_or_else(fallback)
}

/// A neutral card for unknown systems and Parlor's own arcade shelf.
pub fn fallback() -> &'static Look {
    static F: OnceLock<Look> = OnceLock::new();
    F.get_or_init(|| Look {
        id: "parlor".into(),
        era: Era::Bit16,
        years: String::new(),
        media: Media { kind: Kind::Cart, aspect: 0.95, size: 1.0, shoulder: 0.06, notch: "topRight".into(), grip: "ridges".into(), label: [0.1, 0.12, 0.8, 0.6], outline: None },
        shell: Shell { body: "#3B3764".into(), shade: "#262250".into(), plate: "#5A2E6B".into(), ink: "#FFF3EA".into(), material: "gloss".into() },
        native: Native { width: 320, height: 240, screens: 1 },
        palette: vec![],
        voice: String::new(),
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn every_system_has_a_look_and_a_drawn_outline() {
        for s in parlor_import::systems() {
            let l = all().iter().find(|l| l.id == s.id).unwrap_or_else(|| panic!("{} has a look", s.id));
            if let Some(o) = &l.media.outline {
                assert!(crate::media_geom::vertices(o).is_some(), "{} outline {o}", s.id);
                assert!(crate::media_geom::size_mm(o).is_some());
            }
            let sum: f32 = l.media.label[0] + l.media.label[2];
            assert!(sum <= 1.01, "{} label fits", s.id);
        }
        assert_eq!(look("nope").id, "parlor");
    }
}
