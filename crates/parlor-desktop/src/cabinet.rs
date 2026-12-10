// SPDX-License-Identifier: AGPL-3.0-or-later
//! The library wall's signature piece, ported from `CabinetView` in `Apple/Parlor/Sources/Design/Cabinet.swift`: a real-proportioned
//! upright cabinet. Backlit marquee, black bezel around the cover, a plain control panel with one stick and two buttons, a coin door
//! with two lit slots, and the system colour as thin side art. One flat colour per part; `lit` (hover or focus) adds the only glow.
//! The design grid is 100 wide by 168 tall; `rect` must have that aspect.
use crate::theme::*;
use crate::ui_kit::{cover_tile, vgradient};
use eframe::egui::{pos2, vec2, Align2, Color32, CornerRadius, FontId, Painter, Rect, Shape, Stroke, StrokeKind, TextureId};

pub const ASPECT: f32 = 100.0 / 168.0;

pub fn paint_cabinet(p: &Painter, rect: Rect, color: Color32, label: &str, cover: Option<(TextureId, [f32; 2])>, title: &str, lit: bool) {
    let u = rect.width() / 100.0;
    let at = |x: f32, y: f32| pos2(rect.left() + x * u, rect.top() + y * u);
    let rr = |r: f32| CornerRadius::same((r * u).round().clamp(0.0, 255.0) as u8);
    // A soft glow when lit: a few faint, growing outlines.
    if lit {
        for (grow, a) in [(6.0, 0.10), (3.5, 0.16), (1.5, 0.28)] {
            p.rect_filled(rect.expand(grow * u * 0.5), rr(5.0 + grow * 0.5), alpha(color, a));
        }
    }
    // body and side art
    p.rect_filled(rect, rr(5.0), Color32::from_rgb(0x07, 0x06, 0x0F));
    for x in [0.0, 97.0] {
        p.rect_filled(Rect::from_min_size(at(x, 14.0), vec2(3.0 * u, 150.0 * u)), 0.0, alpha(color, 0.85));
    }
    p.rect_stroke(rect, rr(5.0), Stroke::new((u * 0.5).max(0.75), alpha(LINE, 0.7)), StrokeKind::Inside);

    // marquee: backlit, the system name in tracked caps
    let marquee = Rect::from_min_size(at(10.0, 6.0), vec2(80.0 * u, 13.0 * u));
    vgradient(p, marquee, alpha(color, 0.95), alpha(color, 0.60));
    p.text(marquee.center(), Align2::CENTER_CENTER, label.to_uppercase(), FontId::proportional((6.6 * u).max(6.0)), alpha(INK, 0.85));

    // bezel and screen
    p.rect_filled(Rect::from_min_size(at(8.0, 23.0), vec2(84.0 * u, 72.0 * u)), rr(3.0), Color32::BLACK);
    let screen = Rect::from_min_size(at(12.0, 27.0), vec2(76.0 * u, 64.0 * u));
    cover_tile(p, screen, cover, title, color, 1.5 * u, false);
    // glare across the top-left of the glass
    {
        use eframe::egui::{epaint::Vertex, Mesh};
        let mut m = Mesh::default();
        let c0 = alpha(Color32::WHITE, 0.14);
        let c1 = alpha(Color32::WHITE, 0.0);
        for (pos, c) in [(screen.left_top(), c0), (screen.right_top(), c1), (screen.right_bottom(), c1), (screen.left_bottom(), c1)] {
            m.vertices.push(Vertex { pos, uv: eframe::egui::epaint::WHITE_UV, color: c });
        }
        m.indices.extend([0, 1, 2, 0, 2, 3]);
        p.add(Shape::mesh(m));
    }

    // control panel: angled, one stick, two buttons
    let panel = Rect::from_min_size(at(6.0, 100.0), vec2(88.0 * u, 17.0 * u));
    p.add(Shape::convex_polygon(
        vec![pos2(panel.left() + panel.width() * 0.05, panel.top()), pos2(panel.right() - panel.width() * 0.05, panel.top()), panel.right_bottom(), panel.left_bottom()],
        BOOTH_HI,
        Stroke::NONE,
    ));
    p.circle_filled(at(50.0 - 24.0, 107.0 + 2.5), 2.5 * u, alpha(CREAM, 0.85));
    p.circle_filled(at(50.0 + 14.0, 108.0 + 2.25), 2.25 * u, alpha(PINK, 0.9));
    p.circle_filled(at(50.0 + 25.0, 108.0 + 2.25), 2.25 * u, alpha(CREAM, 0.85));

    // coin door: two slots with a small red lamp each
    p.rect_filled(Rect::from_min_size(at(33.0, 128.0), vec2(34.0 * u, 26.0 * u)), rr(2.0), BOOTH);
    for dx in [-4.8f32, 4.8] {
        let cx = 50.0 + dx;
        p.circle_filled(at(cx, 134.0 + 1.3), 1.3 * u, alpha(RED, 0.9));
        p.rect_filled(Rect::from_min_size(at(cx - 1.0, 134.0 + 2.6 + 2.0), vec2(2.0 * u, 8.0 * u)), rr(0.5), Color32::BLACK);
    }
}

/// The contact shadow under a cabinet so it sits on the wall's floor.
pub fn floor_shadow(p: &Painter, center: eframe::egui::Pos2, width: f32) {
    p.add(Shape::ellipse_filled(center, vec2(width * 0.42, 4.5), Color32::from_black_alpha(80)));
}

#[cfg(test)]
mod tests {
    #[test]
    fn the_design_grid_is_100_by_168() {
        assert!((super::ASPECT - 100.0 / 168.0).abs() < 1e-6);
    }

    /// Handhelds stand in the cabinet's cell, so no form may be taller than the cabinet is.
    #[test]
    fn no_handheld_is_taller_than_the_cabinet_cell() {
        for f in crate::handheld::Form::ALL {
            assert!(f.width_fraction() / f.aspect() <= 1.0 / super::ASPECT, "{f:?}");
        }
    }
}
