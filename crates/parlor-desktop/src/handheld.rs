// SPDX-License-Identifier: AGPL-3.0-or-later
//! The wall's handhelds, ported from `HandheldView` / `HandheldSpec` in `Apple/Parlor/Sources/{Design/Handheld,Core/WallPiece}.swift`
//! (PR #88 redrew them from real hardware: ten bodies, each with its own proportions, bezel, controls, speaker slits, lamps, shoulder
//! tabs and hinge). Systems whose era is `Handheld` are drawn as a handheld; every other system is a console set (`console.rs`) and only
//! the Parlor Arcade shelf keeps the arcade cabinet. Flat vector parts in painter code, no raster assets, no logos. Every part lives in a
//! 100-wide design grid, so a frame is correct at any size; the body stands on the bottom edge of the cabinet's cell so wall rows
//! stay aligned. The cover goes on `screens[0]`, which is where the emulator picture is placed.
use crate::grid::{self, black, white, G, CLEAR};
use crate::looks::{self, Era};
use crate::theme::*;
use crate::ui_kit::cover_tile;
use eframe::egui::{pos2, vec2, Align2, Color32, FontId, Painter, Rect, Stroke, TextureId};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Form {
    /// Upright brick, screen over a d-pad and two round buttons in a tilted well, slanted start/select, diagonal speaker slits.
    GameBoy,
    /// Shorter and rounder than the brick, a power lamp beside the screen.
    GameBoyColor,
    /// Wide, round-ended, a screen between the controls, shoulder tabs on top.
    Advance,
    /// Two screens on a hinge (DS family).
    Clamshell,
    /// Very wide, one big wide screen, d-pad over a stick on the left, four buttons on the right.
    Psp,
    /// Wide, a large screen between a d-pad and two buttons, a start button on top.
    GameGear,
    /// Widest and shallowest, bulged grips, option buttons on the top edge.
    Lynx,
    /// Landscape, screen between two button groups, a start button.
    WonderSwan,
    /// Landscape, near-square screen, a dished clicky stick, two buttons and an option button.
    PocketColor,
    /// Small and squat with a rounded body, a cartridge slot on top and a C button.
    Mini,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Piece {
    /// The Parlor Arcade shelf, and ids the table does not know.
    Cabinet,
    Handheld(Form),
    Console(crate::console::Form),
}

/// `x, y, w, h` in the design grid.
pub type R = [f32; 4];

/// How a small part is painted: `accent` is the system colour, the rest are neutral plastics.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Tone {
    Accent,
    AccentDim,
    Dark,
    Recess,
}

/// One control or detail on a handheld, in the 100-wide design grid.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Part {
    /// A d-pad plus; `arm` is half its length.
    Cross(f32, f32, f32),
    /// A recessed well (round d-pad or button-cluster surround).
    Ring(f32, f32, f32),
    /// A thumb stick or clicky pad: a dished disc.
    Stick(f32, f32, f32),
    Button(f32, f32, f32, Tone),
    /// A start/select pill or a tilted recess: centre, width, height, angle in degrees.
    Pill(f32, f32, f32, f32, f32, Tone),
    /// A speaker grille of parallel slits: centre, count, length, tilt from vertical.
    Slits(f32, f32, u32, f32, f32),
    /// A speaker grille of dots: centre, columns, rows, pitch.
    Grille(f32, f32, u32, u32, f32),
    Lamp(f32, f32, f32),
    /// A dark slot (cartridge slot).
    Slot(R),
}

/// Pitch between the slits of a `Slits` grille.
pub const SLIT_PITCH: f32 = 3.2;

impl Part {
    /// The box the part occupies, generous for tilted parts: a part must stay inside its body.
    pub fn footprint(&self) -> R {
        match *self {
            Part::Cross(x, y, a) => [x - a, y - a, a * 2.0, a * 2.0],
            Part::Ring(x, y, r) | Part::Stick(x, y, r) | Part::Lamp(x, y, r) | Part::Button(x, y, r, _) => [x - r, y - r, r * 2.0, r * 2.0],
            Part::Pill(x, y, w, h, deg, _) => {
                let a = deg.to_radians();
                let hw = (w * a.cos()).abs() + (h * a.sin()).abs();
                let hh = (w * a.sin()).abs() + (h * a.cos()).abs();
                [x - hw / 2.0, y - hh / 2.0, hw, hh]
            }
            Part::Slits(x, y, n, len, deg) => {
                let a = deg.to_radians();
                let hw = (n as f32 - 1.0) * SLIT_PITCH / 2.0 + (len * a.sin()).abs() / 2.0 + 1.0;
                let hh = (len * a.cos()).abs() / 2.0 + 1.0;
                [x - hw, y - hh, hw * 2.0, hh * 2.0]
            }
            Part::Grille(x, y, c, r, pitch) => {
                let w = (c as f32 - 1.0) * pitch + 1.6;
                let h = (r as f32 - 1.0) * pitch + 1.6;
                [x - w / 2.0, y - h / 2.0, w, h]
            }
            Part::Slot(r) => r,
        }
    }
}

pub struct Spec {
    pub height: f32,
    /// Corner radii of the first body: top-left, top-right, bottom-right, bottom-left. A second body (the DS lid) is the same flipped.
    pub corners: [f32; 4],
    pub bodies: &'static [R],
    pub bezels: &'static [R],
    pub screens: &'static [R],
    /// The dark glass or plastic around each screen (`0xRRGGBB`, always a cool neutral).
    pub bezel_tone: u32,
    pub parts: &'static [Part],
    pub hinge: Option<R>,
    pub stripe: Option<R>,
    pub label: Option<[f32; 2]>,
    /// Shoulder-button tabs along the top edge.
    pub shoulders: &'static [R],
}

impl Form {
    pub const ALL: [Form; 10] = [Form::GameBoy, Form::GameBoyColor, Form::Advance, Form::Clamshell, Form::Psp, Form::GameGear, Form::Lynx, Form::WonderSwan, Form::PocketColor, Form::Mini];

    pub fn spec(self) -> &'static Spec {
        match self {
            Form::GameBoy => &GAME_BOY,
            Form::GameBoyColor => &GAME_BOY_COLOR,
            Form::Advance => &ADVANCE,
            Form::Clamshell => &CLAMSHELL,
            Form::Psp => &PSP,
            Form::GameGear => &GAME_GEAR,
            Form::Lynx => &LYNX,
            Form::WonderSwan => &WONDER_SWAN,
            Form::PocketColor => &POCKET_COLOR,
            Form::Mini => &MINI,
        }
    }
    /// Body width / height.
    pub fn aspect(self) -> f32 {
        100.0 / self.spec().height
    }
    /// Share of the wall cell's width the body takes: the upright ones are narrower so they stand about as tall as their neighbours,
    /// and the small ones (the Mini) really are smaller.
    pub fn width_fraction(self) -> f32 {
        match self {
            Form::GameBoy => 0.78,
            Form::GameBoyColor => 0.72,
            Form::Mini => 0.62,
            _ => 1.0,
        }
    }

    /// Explicit shapes for the shipped handhelds; anything new falls back to its native screen: two screens = clamshell,
    /// a wide screen = psp, a landscape one = advance, else the upright brick.
    pub fn of(look: &looks::Look) -> Form {
        match look.id.as_str() {
            "gb" => Form::GameBoy,
            "gbc" => Form::GameBoyColor,
            "gba" => Form::Advance,
            "nds" => Form::Clamshell,
            "psp" => Form::Psp,
            "gg" => Form::GameGear,
            "lynx" => Form::Lynx,
            "wswan" => Form::WonderSwan,
            "ngpc" => Form::PocketColor,
            "pokemini" => Form::Mini,
            _ => {
                if look.native.screens > 1 {
                    return Form::Clamshell;
                }
                let r = look.native.width as f32 / look.native.height.max(1) as f32;
                if r >= 1.7 {
                    Form::Psp
                } else if r >= 1.3 {
                    Form::Advance
                } else {
                    Form::GameBoy
                }
            }
        }
    }
}

/// What the wall draws for a system: a handheld for the handheld era, a console set for every other system in the table, and the
/// arcade cabinet only for the Parlor Arcade shelf (the fallback look is not a system) and ids the table does not know.
pub fn piece_for(system_id: &str) -> Piece {
    match looks::all().iter().find(|l| l.id == system_id) {
        Some(l) if l.era == Era::Handheld => Piece::Handheld(Form::of(l)),
        Some(l) => Piece::Console(crate::console::Form::of(l)),
        None => Piece::Cabinet,
    }
}

use Part::*;
use Tone::*;

const NONE_R: Option<R> = None;

// 90 x 148 mm brick: the screen sits in a wide dark bezel, the buttons in a tilted well.
static GAME_BOY: Spec = Spec {
    height: 164.0,
    corners: [4.0, 4.0, 24.0, 4.0],
    bodies: &[[0.0, 0.0, 100.0, 164.0]],
    bezels: &[[9.0, 8.0, 82.0, 74.0]],
    screens: &[[19.0, 15.0, 62.0, 56.0]],
    bezel_tone: 0x4A4B58,
    parts: &[
        Lamp(14.0, 36.0, 1.5),
        Ring(27.0, 119.0, 12.5),
        Cross(27.0, 119.0, 8.0),
        Pill(76.0, 112.0, 32.0, 17.0, -24.0, Recess),
        Button(84.0, 105.0, 6.2, Accent),
        Button(69.0, 114.0, 6.2, AccentDim),
        Pill(40.0, 143.0, 10.0, 3.4, -25.0, Dark),
        Pill(56.0, 140.0, 10.0, 3.4, -25.0, Dark),
        Slits(80.0, 148.0, 6, 13.0, 32.0),
    ],
    hinge: NONE_R,
    stripe: Some([14.0, 77.0, 72.0, 1.6]),
    label: Some([50.0, 94.0]),
    shoulders: &[],
};
// 75 x 133 mm: narrower and rounder, a power lamp left of the screen, no printed stripes.
static GAME_BOY_COLOR: Spec = Spec {
    height: 178.0,
    corners: [7.0, 7.0, 18.0, 18.0],
    bodies: &[[0.0, 0.0, 100.0, 178.0]],
    bezels: &[[6.0, 6.0, 88.0, 70.0]],
    screens: &[[20.0, 12.0, 60.0, 54.0]],
    bezel_tone: 0x1D1E26,
    parts: &[
        Lamp(12.5, 38.0, 1.5),
        Ring(26.0, 118.0, 12.0),
        Cross(26.0, 118.0, 7.5),
        Pill(74.0, 112.0, 31.0, 16.0, -22.0, Recess),
        Button(81.0, 105.0, 6.0, Accent),
        Button(67.0, 113.0, 6.0, AccentDim),
        Pill(40.0, 144.0, 10.0, 3.4, -25.0, Dark),
        Pill(56.0, 142.0, 10.0, 3.4, -25.0, Dark),
        Slits(80.0, 157.0, 6, 12.0, 30.0),
    ],
    hinge: NONE_R,
    stripe: None,
    label: Some([50.0, 90.0]),
    shoulders: &[],
};
// 144 x 82 mm: round-ended, shoulder tabs, the d-pad and speaker on the left, the buttons and start/select on the right.
static ADVANCE: Spec = Spec {
    height: 57.0,
    corners: [9.0, 9.0, 20.0, 20.0],
    bodies: &[[0.0, 0.0, 100.0, 57.0]],
    bezels: &[[22.0, 6.0, 56.0, 44.0]],
    screens: &[[28.0, 12.5, 44.0, 29.3]],
    bezel_tone: 0x1A1B22,
    parts: &[
        Lamp(25.0, 9.0, 0.9),
        Ring(12.5, 24.0, 8.5),
        Cross(12.5, 24.0, 5.4),
        Slits(12.0, 44.5, 5, 7.0, 30.0),
        Pill(88.0, 25.5, 16.0, 10.0, -30.0, Recess),
        Button(92.5, 22.0, 3.8, Accent),
        Button(83.5, 28.5, 3.8, AccentDim),
        Pill(83.0, 46.0, 6.0, 2.2, -25.0, Dark),
        Pill(92.0, 44.0, 6.0, 2.2, -25.0, Dark),
    ],
    hinge: NONE_R,
    stripe: None,
    label: None,
    shoulders: &[[3.0, 0.0, 19.0, 2.6], [78.0, 0.0, 19.0, 2.6]],
};
// Two screens on a hinge; the lower half carries the controls.
static CLAMSHELL: Spec = Spec {
    height: 111.0,
    corners: [12.0, 12.0, 4.0, 4.0],
    bodies: &[[0.0, 0.0, 100.0, 52.0], [0.0, 59.0, 100.0, 52.0]],
    bezels: &[[21.0, 4.0, 58.0, 44.0], [21.0, 63.0, 58.0, 44.0]],
    screens: &[[24.0, 6.5, 52.0, 39.0], [24.0, 65.5, 52.0, 39.0]],
    bezel_tone: 0x15161C,
    parts: &[
        Grille(11.0, 22.0, 3, 6, 2.5),
        Grille(89.0, 22.0, 3, 6, 2.5),
        Lamp(7.0, 49.0, 0.9),
        Ring(10.5, 84.0, 7.6),
        Cross(10.5, 84.0, 4.8),
        Button(89.5, 75.5, 2.9, AccentDim),
        Button(83.5, 82.0, 2.9, AccentDim),
        Button(95.5, 82.0, 2.9, Accent),
        Button(89.5, 88.5, 2.9, AccentDim),
        Pill(90.5, 97.0, 6.0, 2.2, 0.0, Dark),
        Pill(90.5, 101.0, 6.0, 2.2, 0.0, Dark),
        Lamp(9.5, 99.0, 1.0),
    ],
    hinge: Some([8.0, 51.0, 84.0, 9.0]),
    stripe: None,
    label: None,
    shoulders: &[],
};
// 170 x 74 mm: gloss black, thin bezel round a wide screen.
static PSP: Spec = Spec {
    height: 44.0,
    corners: [13.0, 13.0, 13.0, 13.0],
    bodies: &[[0.0, 0.0, 100.0, 44.0]],
    bezels: &[[20.0, 4.0, 60.0, 36.0]],
    screens: &[[22.5, 6.5, 55.0, 31.0]],
    bezel_tone: 0x0A0B10,
    parts: &[
        Grille(8.0, 6.0, 3, 2, 2.0),
        Grille(92.0, 6.0, 3, 2, 2.0),
        Ring(10.5, 16.0, 6.4),
        Cross(10.5, 16.0, 4.2),
        Stick(11.0, 30.0, 3.2),
        Button(89.5, 11.0, 2.6, AccentDim),
        Button(84.5, 16.5, 2.6, AccentDim),
        Button(94.5, 16.5, 2.6, Accent),
        Button(89.5, 22.0, 2.6, AccentDim),
        Pill(85.0, 35.0, 5.5, 2.0, 0.0, Dark),
        Pill(93.0, 35.0, 5.5, 2.0, 0.0, Dark),
        Lamp(17.5, 38.5, 0.8),
    ],
    hinge: NONE_R,
    stripe: None,
    label: None,
    shoulders: &[],
};
// 190 x 93 mm: wide body, a big screen, a d-pad left, two buttons right, start at the top right.
static GAME_GEAR: Spec = Spec {
    height: 50.0,
    corners: [9.0, 9.0, 9.0, 9.0],
    bodies: &[[0.0, 0.0, 100.0, 50.0]],
    bezels: &[[25.0, 3.5, 50.0, 42.0]],
    screens: &[[29.5, 6.5, 41.0, 36.9]],
    bezel_tone: 0x15161B,
    parts: &[
        Lamp(21.5, 9.0, 0.9),
        Ring(12.0, 24.0, 9.0),
        Cross(12.0, 24.0, 5.8),
        Pill(88.0, 27.5, 19.0, 9.0, -26.0, Recess),
        Button(94.0, 25.0, 3.8, Accent),
        Button(84.5, 30.0, 3.8, AccentDim),
        Pill(90.0, 9.0, 6.0, 2.4, 0.0, Dark),
        Slits(86.0, 43.0, 4, 4.5, 0.0),
    ],
    hinge: NONE_R,
    stripe: None,
    label: None,
    shoulders: &[],
};
// 270 x 108 mm: the widest, bulged grips, option buttons along the top, A and B on the right.
static LYNX: Spec = Spec {
    height: 42.0,
    corners: [7.0, 7.0, 14.0, 14.0],
    bodies: &[[0.0, 0.0, 100.0, 42.0]],
    bezels: &[[22.0, 3.0, 56.0, 35.0]],
    screens: &[[25.5, 5.5, 49.0, 30.9]],
    bezel_tone: 0x0E0F13,
    parts: &[
        Ring(11.0, 21.0, 8.2),
        Cross(11.0, 21.0, 5.2),
        Button(92.0, 16.5, 4.3, Accent),
        Button(83.0, 25.0, 4.3, AccentDim),
        Pill(10.0, 5.5, 5.5, 2.2, 0.0, Dark),
        Pill(17.0, 5.5, 5.5, 2.2, 0.0, Dark),
        Pill(90.0, 5.5, 5.5, 2.2, 0.0, Dark),
        Slits(11.0, 35.5, 3, 3.6, 0.0),
    ],
    hinge: NONE_R,
    stripe: None,
    label: None,
    shoulders: &[[0.0, 12.0, 4.0, 18.0], [96.0, 12.0, 4.0, 18.0]],
};
// 121 x 74 mm held sideways: two groups of buttons round the screen.
static WONDER_SWAN: Spec = Spec {
    height: 62.0,
    corners: [10.0, 10.0, 10.0, 10.0],
    bodies: &[[0.0, 0.0, 100.0, 62.0]],
    bezels: &[[24.0, 7.0, 52.0, 36.0]],
    screens: &[[28.0, 10.5, 44.0, 28.3]],
    bezel_tone: 0x2A2B32,
    parts: &[
        Lamp(21.0, 11.0, 0.9),
        Button(12.0, 20.0, 2.3, Dark),
        Button(6.5, 26.0, 2.3, Dark),
        Button(17.5, 26.0, 2.3, Dark),
        Button(12.0, 32.0, 2.3, Dark),
        Button(89.0, 25.0, 3.7, Accent),
        Button(81.0, 32.0, 3.7, AccentDim),
        Pill(88.0, 48.0, 7.0, 2.6, 0.0, Dark),
        Grille(14.0, 50.0, 4, 2, 2.4),
    ],
    hinge: NONE_R,
    stripe: Some([24.0, 46.0, 52.0, 1.4]),
    label: None,
    shoulders: &[],
};
// 128 x 75 mm held sideways: a dished clicky stick on the left, a near-square screen, two buttons and an option button.
static POCKET_COLOR: Spec = Spec {
    height: 58.0,
    corners: [9.0, 9.0, 16.0, 16.0],
    bodies: &[[0.0, 0.0, 100.0, 58.0]],
    bezels: &[[27.0, 5.0, 46.0, 44.0]],
    screens: &[[31.0, 8.5, 38.0, 36.2]],
    bezel_tone: 0x16171C,
    parts: &[
        Lamp(24.0, 9.0, 0.9),
        Ring(13.5, 26.0, 9.5),
        Stick(13.5, 26.0, 6.0),
        Pill(86.0, 29.0, 22.0, 11.0, -26.0, Recess),
        Button(91.0, 26.0, 4.2, Accent),
        Button(81.5, 31.5, 4.2, AccentDim),
        Pill(87.0, 47.0, 9.0, 3.0, 0.0, Dark),
        Slits(13.0, 48.0, 3, 4.5, 0.0),
    ],
    hinge: NONE_R,
    stripe: None,
    label: None,
    shoulders: &[],
};
// 58 x 74 mm: a rounded body, the cartridge sliding in at the top, a D-pad, A and B, a C button.
static MINI: Spec = Spec {
    height: 128.0,
    corners: [24.0, 24.0, 24.0, 24.0],
    bodies: &[[0.0, 0.0, 100.0, 128.0]],
    bezels: &[[13.0, 13.0, 74.0, 52.0]],
    screens: &[[17.0, 17.0, 66.0, 44.0]],
    bezel_tone: 0x2B2E3A,
    parts: &[
        Slot([30.0, 0.0, 40.0, 4.0]),
        Ring(28.0, 93.0, 11.0),
        Cross(28.0, 93.0, 7.0),
        Pill(72.0, 95.0, 28.0, 15.0, -24.0, Recess),
        Button(79.0, 89.0, 5.2, Accent),
        Button(65.0, 98.0, 5.2, AccentDim),
        Pill(50.0, 105.0, 9.0, 4.0, 0.0, Dark),
        Slits(50.0, 119.0, 5, 8.0, 0.0),
    ],
    hinge: NONE_R,
    stripe: None,
    label: Some([50.0, 73.0]),
    shoulders: &[],
};

/// The cover on a screen of a handheld or TV: the picture, with a glare across the top-left of the glass.
pub fn cover_glass(g: &G, screen: Rect, radius: f32, cover: Option<(TextureId, [f32; 2])>, title: &str, color: Color32) {
    cover_tile(g.p, screen, cover, title, color, radius * g.u, false);
    g.gradient(screen, [radius; 4], &[(0.0, white(0.14)), (0.55, CLEAR)]);
}

/// Where a handheld body lands in `cell`, a wall cell with the cabinet's aspect: centred, standing on the bottom edge.
pub fn body_rect(form: Form, cell: Rect) -> Rect {
    let w = cell.width() * form.width_fraction();
    Rect::from_min_size(pos2(cell.center().x - w * 0.5, cell.bottom() - form.spec().height * w / 100.0), vec2(w, form.spec().height * w / 100.0))
}

fn tone_color(t: Tone, accent: Color32) -> Color32 {
    match t {
        Tone::Accent => alpha(accent, 0.95),
        Tone::AccentDim => alpha(accent, 0.72),
        Tone::Dark => alpha(INK, 0.85),
        Tone::Recess => alpha(Color32::BLACK, 0.16),
    }
}

fn paint_part(g: &G, part: &Part, accent: Color32) {
    let u = g.u;
    let edge = g.edge();
    match *part {
        Part::Cross(x, y, arm) => {
            // a faint drop shadow, then the plus and a highlight at its centre
            let sh = vec2(0.0, 0.4 * u);
            for (w, h) in [(arm * 2.0, arm * 0.78), (arm * 0.78, arm * 2.0)] {
                g.p.rect_filled(Rect::from_center_size(g.at(x, y) + sh, vec2(w * u, h * u)), eframe::egui::CornerRadius::same((0.9 * u).round().clamp(0.0, 255.0) as u8), alpha(Color32::BLACK, 0.25));
            }
            g.cross(x, y, arm, alpha(INK, 0.9));
            g.dot(x, y, arm * 0.25, alpha(Color32::WHITE, 0.10));
        }
        Part::Ring(x, y, r) => {
            g.dot(x, y, r, alpha(Color32::BLACK, 0.13));
            g.p.circle_stroke(g.at(x, y), (r * u - edge * 0.5).max(0.0), Stroke::new(edge, alpha(Color32::BLACK, 0.22)));
        }
        Part::Stick(x, y, r) => {
            g.dot(x, y, r, alpha(INK, 0.8));
            g.dot(x, y, r * 0.55, alpha(INK, 0.95));
            g.p.circle_stroke(g.at(x, y), (r * u - edge * 0.5).max(0.0), Stroke::new(edge, alpha(Color32::WHITE, 0.18)));
        }
        Part::Button(x, y, r, t) => {
            g.dot(x, y, r, tone_color(t, accent));
            g.dot(x, y - r * 0.32, r * 0.55, alpha(Color32::WHITE, 0.16));
            g.p.circle_stroke(g.at(x, y), (r * u - edge * 0.5).max(0.0), Stroke::new(edge, alpha(Color32::BLACK, 0.28)));
        }
        Part::Pill(x, y, w, h, deg, t) => {
            let line = if t == Tone::Recess { alpha(Color32::WHITE, 0.12) } else { alpha(Color32::BLACK, 0.25) };
            g.pill(x, y, w, h, deg, tone_color(t, accent), Stroke::new(edge, line));
        }
        Part::Slits(x, y, n, len, deg) => {
            for i in 0..n {
                let cx = x + (i as f32 - (n as f32 - 1.0) / 2.0) * SLIT_PITCH;
                g.pill(cx, y, 1.5, len, deg, alpha(Color32::BLACK, 0.42), Stroke::NONE);
            }
        }
        Part::Grille(x, y, cols, rows, pitch) => {
            for r in 0..rows {
                for c in 0..cols {
                    g.dot(x + (c as f32 - (cols as f32 - 1.0) / 2.0) * pitch, y + (r as f32 - (rows as f32 - 1.0) / 2.0) * pitch, 0.6, alpha(Color32::BLACK, 0.45));
                }
            }
        }
        Part::Lamp(x, y, r) => {
            g.dot(x, y, r, RED);
            g.dot(x - r * 0.3, y - r * 0.3, r * 0.5, alpha(Color32::WHITE, 0.35));
        }
        Part::Slot(r) => g.bx(r[0], r[1], r[2], r[3], 0.8, alpha(INK, 0.85)),
    }
}

/// Paints a handheld inside `cell`, a wall cell with the cabinet's aspect: the body stands on the cell's bottom edge, centred.
/// Returns the body's rect (for the focus ring).
#[allow(clippy::too_many_arguments)]
pub fn paint_handheld(p: &Painter, cell: Rect, form: Form, look: &looks::Look, color: Color32, label: &str, cover: Option<(TextureId, [f32; 2])>, title: &str, lit: bool) -> Rect {
    let s = form.spec();
    let rect = body_rect(form, cell);
    let u = rect.width() / 100.0;
    let g = G::new(p, rect.min, u);
    let body = hex(&look.shell.body);
    let shade = hex(&look.shell.shade);
    let glossy = matches!(look.shell.material.as_str(), "gloss" | "translucent" | "metal");
    if lit {
        for b in s.bodies {
            grid::glow(p, g.rect_of(b), s.corners[0].max(2.0), color, u);
        }
    }
    // the plastic: body colour, soft shading, a sheen on gloss, a bevelled edge
    for (i, b) in s.bodies.iter().enumerate() {
        let c = s.corners;
        // the lid of a clamshell is the base turned over
        let radii = if i == 0 { c } else { [c[3], c[2], c[1], c[0]] };
        let r = g.rect_of(b);
        g.rrect(r, radii, 0.0, body, Stroke::new((0.6 * u).max(0.75), alpha(Color32::BLACK, 0.34)));
        g.gradient(r, radii, &[(0.0, white(0.12)), (0.5, CLEAR), (1.0, black(0.16))]);
        if glossy {
            g.gradient(r, radii, &[(0.0, white(0.12)), (0.45, CLEAR)]);
        }
        g.p.line_segment([r.left_top() + vec2(radii[0] * u * 0.4, 0.5), r.right_top() + vec2(-radii[1] * u * 0.4, 0.5)], Stroke::new((0.5 * u).max(0.75), alpha(Color32::WHITE, 0.3)));
    }
    for r in s.shoulders {
        g.bx(r[0], r[1], r[2], r[3], 1.2, shade);
    }
    if let Some(h) = s.hinge {
        let r = g.rect_of(&h);
        g.rrect(r, [3.0; 4], 0.0, shade, Stroke::new(g.edge(), alpha(Color32::BLACK, 0.35)));
        g.p.rect_filled(Rect::from_center_size(r.center(), vec2(14.0 * u, 1.8 * u)), eframe::egui::CornerRadius::same((0.9 * u).round() as u8), alpha(color, 0.85));
    }
    if let Some(st) = s.stripe {
        g.p.rect_filled(g.rect_of(&st), 0.0, alpha(color, 0.9));
    }
    // bezels and screens; the cover is on the first
    for (i, bz) in s.bezels.iter().enumerate() {
        let b = g.rect_of(bz);
        g.rrect(b, [3.0; 4], 0.0, hex_rgb(s.bezel_tone), Stroke::new(g.edge(), alpha(Color32::WHITE, 0.08)));
        let screen = g.rect_of(&s.screens[i]);
        if i == 0 {
            cover_glass(&g, screen, 1.5, cover, title, color);
        } else {
            g.p.rect_filled(screen, eframe::egui::CornerRadius::same((1.5 * u).round() as u8), alpha(color, 0.18));
        }
    }
    if let Some(l) = s.label {
        p.text(g.at(l[0], l[1]), Align2::CENTER_CENTER, label.to_uppercase(), FontId::proportional((5.6 * u).max(6.0)), color);
    }
    for part in s.parts {
        paint_part(&g, part, color);
    }
    rect
}

fn hex_rgb(v: u32) -> Color32 {
    Color32::from_rgb((v >> 16) as u8, (v >> 8) as u8, v as u8)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::console;

    fn inside(outer: &R, inner: &R) -> bool {
        let e = 1e-4;
        inner[0] >= outer[0] - e && inner[1] >= outer[1] - e && inner[0] + inner[2] <= outer[0] + outer[2] + e && inner[1] + inner[3] <= outer[1] + outer[3] + e
    }
    fn hits(a: &R, b: &R) -> bool {
        a[0] < b[0] + b[2] && b[0] < a[0] + a[2] && a[1] < b[1] + b[3] && b[1] < a[1] + a[3]
    }

    /// A wall piece for every system: a handheld for the handheld era, a console set for the rest, the cabinet only for the
    /// Arcade shelf and unknown ids.
    #[test]
    fn wall_piece_follows_era() {
        for l in looks::all() {
            let want = if l.era == Era::Handheld { Piece::Handheld(Form::of(l)) } else { Piece::Console(console::Form::of(l)) };
            assert_eq!(piece_for(&l.id), want, "{}", l.id);
            assert_ne!(piece_for(&l.id), Piece::Cabinet, "{} is a real system", l.id);
        }
        assert_eq!(piece_for("nes"), Piece::Console(console::Form::FrontLoader));
        assert_eq!(piece_for("psx"), Piece::Console(console::Form::DiscDeck));
        assert_eq!(piece_for("parlor"), Piece::Cabinet);
        assert_eq!(piece_for("no-such-system"), Piece::Cabinet);
    }

    #[test]
    fn every_registry_system_has_a_frame() {
        for s in parlor_import::systems() {
            assert_ne!(piece_for(&s.id), Piece::Cabinet, "{}", s.id);
        }
    }

    #[test]
    fn forms_match_the_real_proportions() {
        for (id, f) in [("gb", Form::GameBoy), ("gbc", Form::GameBoyColor), ("wswan", Form::WonderSwan), ("ngpc", Form::PocketColor), ("pokemini", Form::Mini), ("gba", Form::Advance), ("gg", Form::GameGear), ("lynx", Form::Lynx), ("psp", Form::Psp), ("nds", Form::Clamshell)] {
            assert_eq!(piece_for(id), Piece::Handheld(f), "{id}");
        }
        assert!(Form::GameBoy.aspect() < 1.0 && Form::GameBoyColor.aspect() < Form::GameBoy.aspect());
        assert!(Form::PocketColor.aspect() > 1.5 && Form::Advance.aspect() > 1.5);
        assert!(Form::Psp.aspect() > Form::Advance.aspect() && Form::Lynx.aspect() > Form::GameGear.aspect());
        assert!(Form::Mini.width_fraction() < Form::GameBoy.width_fraction(), "the Mini is the smallest");
        // every shipped handheld has a body of its own
        let mut seen: Vec<Form> = vec![];
        for id in ["gb", "gbc", "gba", "nds", "psp", "gg", "lynx", "wswan", "ngpc", "pokemini"] {
            let Piece::Handheld(f) = piece_for(id) else { panic!("{id}") };
            assert!(!seen.contains(&f), "{id} shares a body");
            seen.push(f);
        }
        // the wide screens are wide, the Game Boy's is 10:9
        let psp = Form::Psp.spec().screens[0];
        assert!((psp[2] / psp[3] - 16.0 / 9.0).abs() < 0.15);
        let gb = Form::GameBoy.spec().screens[0];
        assert!((gb[2] / gb[3] - 160.0 / 144.0).abs() < 0.05);
    }

    #[test]
    fn parts_fit_their_bodies_screens_stay_clear_of_the_chrome() {
        let cell_h = 100.0 / crate::cabinet::ASPECT;
        for f in Form::ALL {
            let s = f.spec();
            assert!(s.height * f.width_fraction() <= cell_h, "{f:?} taller than the cabinet cell");
            assert_eq!(s.screens.len(), if f == Form::Clamshell { 2 } else { 1 }, "{f:?}");
            assert_eq!(s.bodies.len(), s.screens.len());
            assert_eq!(s.bezels.len(), s.screens.len());
            let body: R = [0.0, 0.0, 100.0, s.height];
            for r in s.bezels.iter().chain(s.screens).chain(s.bodies).chain(s.shoulders) {
                assert!(inside(&body, r), "{f:?} {r:?}");
            }
            for (i, scr) in s.screens.iter().enumerate() {
                assert!(inside(&s.bezels[i], scr), "{f:?} screen {i} inside its bezel");
                assert!(inside(&s.bodies[i], &s.bezels[i]), "{f:?} bezel {i} inside its body");
                // a real margin of bezel on every side
                assert!(scr[0] - s.bezels[i][0] >= 1.0 && scr[1] - s.bezels[i][1] >= 1.0, "{f:?} bezel margin {i}");
                for p in s.parts {
                    if matches!(p, Part::Lamp(..) | Part::Grille(..)) {
                        continue;
                    }
                    assert!(!hits(&p.footprint(), &s.bezels[i]), "{f:?} {p:?} overlaps a bezel");
                    assert!(!hits(&p.footprint(), scr), "{f:?} {p:?} on a screen");
                }
                for r in s.shoulders.iter().chain(s.hinge.iter()).chain(s.stripe.iter()) {
                    assert!(!hits(r, scr), "{f:?} {r:?} overlaps screen {i}");
                }
            }
            for p in s.parts {
                // a part sits inside one of the bodies (or the hinge)
                let fp = p.footprint();
                assert!(s.bodies.iter().any(|b| inside(b, &fp)), "{f:?} {p:?} outside every body");
            }
        }
    }

    #[test]
    fn the_body_scales_with_its_cell_and_stands_on_the_floor() {
        for f in Form::ALL {
            for w in [60.0f32, 120.0, 333.0] {
                let cell = Rect::from_min_size(pos2(10.0, 20.0), vec2(w, w / crate::cabinet::ASPECT));
                let b = body_rect(f, cell);
                assert!(cell.expand(0.01).contains_rect(b), "{f:?} {w}");
                assert!((b.bottom() - cell.bottom()).abs() < 0.01, "{f:?} stands on the bottom edge");
                assert!((b.center().x - cell.center().x).abs() < 0.01);
                assert!((b.width() / b.height() - f.aspect()).abs() < 1e-3);
            }
        }
    }
}
