// SPDX-License-Identifier: AGPL-3.0-or-later
//! The wall's handheld, ported from `HandheldView` / `WallPiece` in `Apple/Parlor/Sources/{Design/Handheld,Core/WallPiece}.swift`.
//! Systems whose era is `Handheld` are drawn as a handheld device instead of an arcade cabinet: flat vector parts, one colour each,
//! the cover on the screen, the system colour on the buttons and the stripe, and `lit` adds the only glow. Original shapes, no logos.
//! Every part lives in a 100-wide design grid; the body stands on the bottom edge of the cabinet's cell so wall rows stay aligned.
use crate::looks::{self, Era};
use crate::theme::*;
use crate::ui_kit::cover_tile;
use eframe::egui::{pos2, vec2, Align2, Color32, CornerRadius, FontId, Painter, Rect, Stroke, StrokeKind, TextureId};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Form {
    /// Upright body, screen over the controls (Game Boy family, WonderSwan, Neo Geo Pocket, Pokemon mini).
    Portrait,
    /// Wide body, controls either side of the screen (GBA, Game Gear, Lynx).
    Landscape,
    /// Very wide body, big screen (PSP).
    Wide,
    /// Two screens on a hinge (DS).
    Clamshell,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Piece {
    Cabinet,
    Handheld(Form),
}

/// `x, y, w, h` in the design grid.
type R = [f32; 4];

pub struct Spec {
    pub height: f32,
    pub radius: f32,
    pub bottom_trailing_radius: f32,
    pub bodies: &'static [R],
    pub bezels: &'static [R],
    pub screens: &'static [R],
    pub stripe: R,
    pub label: Option<[f32; 2]>,
    pub dpad: [f32; 2],
    pub dpad_arm: f32,
    pub buttons: &'static [[f32; 2]],
    pub button_radius: f32,
    pub pills: &'static [[f32; 2]],
    pub dots: &'static [[f32; 2]],
}

impl Form {
    pub const ALL: [Form; 4] = [Form::Portrait, Form::Landscape, Form::Wide, Form::Clamshell];

    pub fn spec(self) -> &'static Spec {
        match self {
            Form::Portrait => &PORTRAIT,
            Form::Landscape => &LANDSCAPE,
            Form::Wide => &WIDE,
            Form::Clamshell => &CLAMSHELL,
        }
    }
    /// Body width / height.
    pub fn aspect(self) -> f32 {
        100.0 / self.spec().height
    }
    /// Share of the wall cell's width the body takes: tall bodies are narrower so they stand about as tall as their neighbours.
    pub fn width_fraction(self) -> f32 {
        match self {
            Form::Portrait => 0.8,
            Form::Landscape | Form::Wide => 1.0,
            Form::Clamshell => 0.9,
        }
    }

    /// Explicit shapes for the shipped handhelds (a Game Gear's screen is nearly square, but the device is landscape); anything new
    /// falls back to its native screen: two screens = clamshell, a wide screen = wide, a landscape one = landscape, else portrait.
    pub fn of(look: &looks::Look) -> Form {
        match look.id.as_str() {
            "gb" | "gbc" | "ngpc" | "wswan" | "pokemini" => Form::Portrait,
            "gba" | "gg" | "lynx" => Form::Landscape,
            "psp" => Form::Wide,
            "nds" => Form::Clamshell,
            _ => {
                if look.native.screens > 1 {
                    return Form::Clamshell;
                }
                let r = look.native.width as f32 / look.native.height.max(1) as f32;
                if r >= 1.7 {
                    Form::Wide
                } else if r >= 1.3 {
                    Form::Landscape
                } else {
                    Form::Portrait
                }
            }
        }
    }
}

/// A system the table does not know (and the Parlor Arcade shelf) stays a cabinet.
pub fn piece_for(system_id: &str) -> Piece {
    match looks::all().iter().find(|l| l.id == system_id) {
        Some(l) if l.era == Era::Handheld => Piece::Handheld(Form::of(l)),
        _ => Piece::Cabinet,
    }
}

static PORTRAIT: Spec = Spec {
    height: 161.0,
    radius: 6.0,
    bottom_trailing_radius: 18.0,
    bodies: &[[0.0, 0.0, 100.0, 161.0]],
    bezels: &[[6.0, 6.0, 88.0, 76.0]],
    screens: &[[17.0, 15.0, 66.0, 58.0]],
    stripe: [6.0, 84.0, 88.0, 2.0],
    label: Some([50.0, 92.0]),
    dpad: [27.0, 114.0],
    dpad_arm: 7.0,
    buttons: &[[82.0, 106.0], [68.0, 115.0]],
    button_radius: 5.5,
    pills: &[[38.0, 142.0], [54.0, 142.0]],
    dots: &[[70.0, 148.0], [74.5, 143.5], [79.0, 139.0], [83.5, 134.5], [88.0, 130.0]],
};
static LANDSCAPE: Spec = Spec {
    height: 54.0,
    radius: 8.0,
    bottom_trailing_radius: 8.0,
    bodies: &[[0.0, 0.0, 100.0, 54.0]],
    bezels: &[[23.0, 5.0, 54.0, 44.0]],
    screens: &[[27.0, 10.0, 46.0, 34.0]],
    stripe: [23.0, 50.5, 54.0, 1.5],
    label: None,
    dpad: [11.5, 27.0],
    dpad_arm: 5.0,
    buttons: &[[88.0, 23.0], [80.0, 30.0]],
    button_radius: 3.8,
    pills: &[],
    dots: &[[86.0, 45.0], [89.0, 45.0], [92.0, 45.0]],
};
static WIDE: Spec = Spec {
    height: 41.0,
    radius: 10.0,
    bottom_trailing_radius: 10.0,
    bodies: &[[0.0, 0.0, 100.0, 41.0]],
    bezels: &[[21.0, 3.5, 58.0, 34.0]],
    screens: &[[23.5, 6.0, 53.0, 29.0]],
    stripe: [21.0, 38.5, 58.0, 1.0],
    label: None,
    dpad: [10.5, 20.5],
    dpad_arm: 4.5,
    buttons: &[[87.0, 20.5], [92.5, 20.5]],
    button_radius: 3.0,
    pills: &[],
    dots: &[[88.0, 8.0], [91.0, 8.0], [94.0, 8.0]],
};
static CLAMSHELL: Spec = Spec {
    height: 109.0,
    radius: 5.0,
    bottom_trailing_radius: 5.0,
    bodies: &[[0.0, 0.0, 100.0, 52.0], [0.0, 57.0, 100.0, 52.0]],
    bezels: &[[20.0, 4.0, 60.0, 45.0], [20.0, 60.0, 60.0, 45.0]],
    screens: &[[24.0, 7.0, 52.0, 39.0], [24.0, 63.0, 52.0, 39.0]],
    stripe: [0.0, 52.0, 100.0, 5.0],
    label: None,
    dpad: [10.0, 83.0],
    dpad_arm: 4.5,
    buttons: &[[91.0, 78.0], [86.0, 86.0]],
    button_radius: 3.8,
    pills: &[],
    dots: &[[8.0, 18.0], [8.0, 22.0], [8.0, 26.0], [92.0, 18.0], [92.0, 22.0], [92.0, 26.0]],
};

/// Paints a handheld inside `cell`, a wall cell with the cabinet's aspect: the body stands on the cell's bottom edge, centred.
/// Returns the body's rect (for the focus ring).
#[allow(clippy::too_many_arguments)]
pub fn paint_handheld(p: &Painter, cell: Rect, form: Form, body_color: Color32, color: Color32, label: &str, cover: Option<(TextureId, [f32; 2])>, title: &str, lit: bool) -> Rect {
    let s = form.spec();
    let w = cell.width() * form.width_fraction();
    let u = w / 100.0;
    let origin = pos2(cell.center().x - w * 0.5, cell.bottom() - s.height * u);
    let rect = Rect::from_min_size(origin, vec2(w, s.height * u));
    let at = |x: f32, y: f32| pos2(origin.x + x * u, origin.y + y * u);
    let rc = |r: &R| Rect::from_min_size(at(r[0], r[1]), vec2(r[2] * u, r[3] * u));
    let cr = |r: f32| r.round().clamp(0.0, 255.0) as u8;
    let corners = CornerRadius { nw: cr(s.radius * u), ne: cr(s.radius * u), sw: cr(s.radius * u), se: cr(s.bottom_trailing_radius * u) };
    if lit {
        for (grow, a) in [(6.0, 0.10), (3.5, 0.16), (1.5, 0.28)] {
            for b in s.bodies {
                p.rect_filled(rc(b).expand(grow * u * 0.5), CornerRadius::same(cr((s.radius + grow * 0.5) * u)), alpha(color, a));
            }
        }
    }
    for b in s.bodies {
        p.rect_filled(rc(b), corners, body_color);
        p.rect_stroke(rc(b), corners, Stroke::new((u * 0.5).max(0.75), alpha(LINE, 0.7)), StrokeKind::Inside);
    }
    p.rect_filled(rc(&s.stripe), 0.0, alpha(color, 0.9));
    for (i, bz) in s.bezels.iter().enumerate() {
        p.rect_filled(rc(bz), CornerRadius::same(cr(3.0 * u)), Color32::from_rgb(0x07, 0x06, 0x0F));
        let screen = rc(&s.screens[i]);
        if i == 0 {
            cover_tile(p, screen, cover, title, color, 1.5 * u, false);
            // glare across the top-left of the glass, as on the cabinet
            use eframe::egui::{epaint::Vertex, Mesh, Shape};
            let mut m = Mesh::default();
            let c0 = alpha(Color32::WHITE, 0.14);
            let c1 = alpha(Color32::WHITE, 0.0);
            for (pos, c) in [(screen.left_top(), c0), (screen.right_top(), c1), (screen.right_bottom(), c1), (screen.left_bottom(), c1)] {
                m.vertices.push(Vertex { pos, uv: eframe::egui::epaint::WHITE_UV, color: c });
            }
            m.indices.extend([0, 1, 2, 0, 2, 3]);
            p.add(Shape::mesh(m));
        } else {
            p.rect_filled(screen, CornerRadius::same(cr(1.5 * u)), alpha(color, 0.18));
        }
    }
    if let Some(l) = s.label {
        p.text(at(l[0], l[1]), Align2::CENTER_CENTER, label.to_uppercase(), FontId::proportional((5.6 * u).max(6.0)), color);
    }
    // d-pad: a plain cross
    let d = at(s.dpad[0], s.dpad[1]);
    let arm = s.dpad_arm * u;
    p.rect_filled(Rect::from_center_size(d, vec2(arm * 2.0, arm * 0.9)), CornerRadius::same(cr(0.8 * u)), INK);
    p.rect_filled(Rect::from_center_size(d, vec2(arm * 0.9, arm * 2.0)), CornerRadius::same(cr(0.8 * u)), INK);
    for (i, b) in s.buttons.iter().enumerate() {
        p.circle_filled(at(b[0], b[1]), s.button_radius * u, alpha(color, if i == 0 { 0.95 } else { 0.75 }));
    }
    for pl in s.pills {
        p.rect_filled(Rect::from_center_size(at(pl[0], pl[1]), vec2(9.0 * u, 2.6 * u)), CornerRadius::same(cr(1.3 * u)), alpha(INK, 0.8));
    }
    for dt in s.dots {
        p.circle_filled(at(dt[0], dt[1]), 0.9 * u, alpha(INK, 0.7));
    }
    rect
}

#[cfg(test)]
mod tests {
    use super::*;

    fn inside(outer: &R, inner: &R) -> bool {
        inner[0] >= outer[0] && inner[1] >= outer[1] && inner[0] + inner[2] <= outer[0] + outer[2] && inner[1] + inner[3] <= outer[1] + outer[3]
    }

    #[test]
    fn handhelds_are_picked_by_era() {
        for l in looks::all() {
            let want = if l.era == Era::Handheld { Piece::Handheld(Form::of(l)) } else { Piece::Cabinet };
            assert_eq!(piece_for(&l.id), want, "{}", l.id);
        }
        for id in ["nes", "psx", "snes", "genesis"] {
            assert_eq!(piece_for(id), Piece::Cabinet, "{id}");
        }
        assert_eq!(piece_for("parlor"), Piece::Cabinet);
        assert_eq!(piece_for("no-such-system"), Piece::Cabinet);
    }

    #[test]
    fn forms_match_the_real_proportions() {
        for (id, f) in [("gb", Form::Portrait), ("gbc", Form::Portrait), ("wswan", Form::Portrait), ("gba", Form::Landscape), ("gg", Form::Landscape), ("lynx", Form::Landscape), ("psp", Form::Wide), ("nds", Form::Clamshell)] {
            assert_eq!(piece_for(id), Piece::Handheld(f), "{id}");
        }
        assert!(Form::Portrait.aspect() < 1.0);
        assert!(Form::Landscape.aspect() > 1.5);
        assert!(Form::Wide.aspect() > Form::Landscape.aspect());
    }

    #[test]
    fn parts_fit_their_bodies_and_the_cell() {
        let cell_h = 100.0 / crate::cabinet::ASPECT;
        for f in Form::ALL {
            let s = f.spec();
            assert!(s.height * f.width_fraction() <= cell_h, "{f:?} taller than the cabinet cell");
            let body: R = [0.0, 0.0, 100.0, s.height];
            for r in s.bezels.iter().chain(s.screens).chain(s.bodies) {
                assert!(inside(&body, r), "{f:?} {r:?}");
            }
            for (i, scr) in s.screens.iter().enumerate() {
                assert!(inside(&s.bezels[i], scr), "{f:?} screen {i}");
            }
            for p in s.buttons.iter().chain(s.pills).chain(s.dots).chain(std::iter::once(&s.dpad)) {
                assert!(inside(&body, &[p[0], p[1], 0.0, 0.0]), "{f:?} {p:?}");
            }
        }
    }
}
