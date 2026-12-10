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
    /// Upright brick, screen over d-pad, A/B, start/select, speaker slits; the bottom-right corner swept round.
    GameBoy,
    /// Shorter and rounder than the brick.
    GameBoyColor,
    /// Wide, very round ends, a screen between the controls, a shoulder-less body.
    Advance,
    /// Two screens on a hinge (DS, DSi, 3DS family).
    Clamshell,
    /// Very wide, one big screen flanked by controls, four face buttons.
    Psp,
    /// Wide, tall screen between the controls, a start button on top.
    GameGear,
    /// Widest and shallowest, option buttons on the top edge.
    Lynx,
    /// Landscape, screen between the controls, a start button.
    WonderSwan,
    /// Tall and slim, small near-square screen, a stick-style pad.
    PocketColor,
    /// Small and squat with a rounded egg-like body.
    Mini,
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
    /// Share of the wall cell's width the body takes: tall bodies are narrower so they stand about as tall as their neighbours.
    pub fn width_fraction(self) -> f32 {
        let h = self.spec().height;
        if h >= 100.0 {
            (128.0 / h).min(0.9)
        } else {
            1.0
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

/// A system the table does not know (and the Parlor Arcade shelf) stays a cabinet.
pub fn piece_for(system_id: &str) -> Piece {
    match looks::all().iter().find(|l| l.id == system_id) {
        Some(l) if l.era == Era::Handheld => Piece::Handheld(Form::of(l)),
        _ => Piece::Cabinet,
    }
}

static GAME_BOY: Spec = Spec {
    height: 160.0,
    radius: 6.0,
    bottom_trailing_radius: 22.0,
    bodies: &[[0.0, 0.0, 100.0, 160.0]],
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
static GAME_BOY_COLOR: Spec = Spec {
    height: 150.0,
    radius: 9.0,
    bottom_trailing_radius: 9.0,
    bodies: &[[0.0, 0.0, 100.0, 150.0]],
    bezels: &[[8.0, 6.0, 84.0, 68.0]],
    screens: &[[18.0, 13.0, 64.0, 54.0]],
    stripe: [8.0, 76.0, 84.0, 2.0],
    label: Some([50.0, 83.0]),
    dpad: [26.0, 106.0],
    dpad_arm: 6.5,
    buttons: &[[80.0, 98.0], [67.0, 106.0]],
    button_radius: 5.0,
    pills: &[[38.0, 134.0], [54.0, 134.0]],
    dots: &[[74.0, 138.0], [78.0, 134.0], [82.0, 130.0]],
};
static ADVANCE: Spec = Spec {
    height: 56.0,
    radius: 14.0,
    bottom_trailing_radius: 14.0,
    bodies: &[[0.0, 0.0, 100.0, 56.0]],
    bezels: &[[25.0, 7.0, 50.0, 42.0]],
    screens: &[[29.0, 13.0, 42.0, 30.0]],
    stripe: [25.0, 50.0, 50.0, 1.5],
    label: None,
    dpad: [12.0, 26.0],
    dpad_arm: 5.0,
    buttons: &[[89.0, 22.0], [81.0, 30.0]],
    button_radius: 4.0,
    pills: &[[12.0, 44.0], [88.0, 44.0]],
    dots: &[],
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
static PSP: Spec = Spec {
    height: 41.0,
    radius: 12.0,
    bottom_trailing_radius: 12.0,
    bodies: &[[0.0, 0.0, 100.0, 41.0]],
    bezels: &[[21.0, 3.5, 58.0, 34.0]],
    screens: &[[23.5, 6.0, 53.0, 29.0]],
    stripe: [21.0, 38.5, 58.0, 1.0],
    label: None,
    dpad: [10.5, 17.0],
    dpad_arm: 4.2,
    buttons: &[[89.0, 11.5], [86.0, 17.0], [92.0, 17.0], [89.0, 22.5]],
    button_radius: 2.6,
    pills: &[[84.0, 32.0], [92.0, 32.0]],
    dots: &[[8.0, 8.0], [11.0, 8.0], [14.0, 8.0]],
};
static GAME_GEAR: Spec = Spec {
    height: 58.0,
    radius: 6.0,
    bottom_trailing_radius: 6.0,
    bodies: &[[0.0, 0.0, 100.0, 58.0]],
    bezels: &[[22.0, 5.0, 56.0, 48.0]],
    screens: &[[27.0, 10.0, 46.0, 38.0]],
    stripe: [22.0, 54.5, 56.0, 1.5],
    label: None,
    dpad: [11.0, 30.0],
    dpad_arm: 5.5,
    buttons: &[[86.0, 33.0], [93.0, 26.0]],
    button_radius: 3.5,
    pills: &[[90.0, 12.0]],
    dots: &[[88.0, 48.0], [91.0, 48.0], [94.0, 48.0]],
};
static LYNX: Spec = Spec {
    height: 45.0,
    radius: 5.0,
    bottom_trailing_radius: 5.0,
    bodies: &[[0.0, 0.0, 100.0, 45.0]],
    bezels: &[[24.0, 5.0, 52.0, 35.0]],
    screens: &[[27.0, 8.0, 46.0, 29.0]],
    stripe: [24.0, 41.5, 52.0, 1.5],
    label: None,
    dpad: [11.0, 22.0],
    dpad_arm: 5.5,
    buttons: &[[86.0, 17.0], [92.0, 25.0]],
    button_radius: 4.0,
    pills: &[[11.0, 7.0], [89.0, 7.0]],
    dots: &[[8.0, 40.0], [11.0, 40.0], [14.0, 40.0]],
};
static WONDER_SWAN: Spec = Spec {
    height: 62.0,
    radius: 10.0,
    bottom_trailing_radius: 10.0,
    bodies: &[[0.0, 0.0, 100.0, 62.0]],
    bezels: &[[25.0, 8.0, 50.0, 35.0]],
    screens: &[[28.0, 11.5, 44.0, 28.5]],
    stripe: [25.0, 45.0, 50.0, 1.5],
    label: None,
    dpad: [12.0, 31.0],
    dpad_arm: 5.0,
    buttons: &[[88.0, 26.0], [80.0, 33.0]],
    button_radius: 3.6,
    pills: &[[88.0, 50.0]],
    dots: &[[10.0, 52.0], [13.0, 52.0], [16.0, 52.0]],
};
static POCKET_COLOR: Spec = Spec {
    height: 170.0,
    radius: 10.0,
    bottom_trailing_radius: 10.0,
    bodies: &[[0.0, 0.0, 100.0, 170.0]],
    bezels: &[[10.0, 7.0, 80.0, 66.0]],
    screens: &[[22.0, 14.0, 56.0, 52.0]],
    stripe: [10.0, 75.0, 80.0, 1.5],
    label: Some([50.0, 82.0]),
    dpad: [30.0, 118.0],
    dpad_arm: 6.0,
    buttons: &[[76.0, 112.0], [66.0, 120.0]],
    button_radius: 4.5,
    pills: &[[50.0, 148.0]],
    dots: &[[44.0, 160.0], [50.0, 160.0], [56.0, 160.0]],
};
static MINI: Spec = Spec {
    height: 128.0,
    radius: 22.0,
    bottom_trailing_radius: 22.0,
    bodies: &[[0.0, 0.0, 100.0, 128.0]],
    bezels: &[[14.0, 10.0, 72.0, 50.0]],
    screens: &[[21.0, 16.0, 58.0, 38.0]],
    stripe: [14.0, 62.0, 72.0, 1.5],
    label: Some([50.0, 70.0]),
    dpad: [28.0, 92.0],
    dpad_arm: 6.0,
    buttons: &[[74.0, 88.0], [66.0, 98.0]],
    button_radius: 4.0,
    pills: &[[50.0, 116.0]],
    dots: &[],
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
        for (id, f) in [("gb", Form::GameBoy), ("gbc", Form::GameBoyColor), ("wswan", Form::WonderSwan), ("ngpc", Form::PocketColor), ("pokemini", Form::Mini), ("gba", Form::Advance), ("gg", Form::GameGear), ("lynx", Form::Lynx), ("psp", Form::Psp), ("nds", Form::Clamshell)] {
            assert_eq!(piece_for(id), Piece::Handheld(f), "{id}");
        }
        assert!(Form::GameBoy.aspect() < 1.0 && Form::PocketColor.aspect() < Form::GameBoy.aspect());
        assert!(Form::Advance.aspect() > 1.5 && Form::GameGear.aspect() > 1.5);
        assert!(Form::Psp.aspect() > Form::Advance.aspect() && Form::Lynx.aspect() > Form::Psp.aspect() * 0.85);
        // every shipped handheld has a body of its own
        let mut seen: Vec<Form> = vec![];
        for id in ["gb", "gbc", "gba", "nds", "psp", "gg", "lynx", "wswan", "ngpc", "pokemini"] {
            let Piece::Handheld(f) = piece_for(id) else { panic!("{id}") };
            assert!(!seen.contains(&f), "{id} shares a body");
            seen.push(f);
        }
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
