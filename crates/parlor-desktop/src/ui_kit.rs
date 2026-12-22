// SPDX-License-Identifier: AGPL-3.0-or-later
//! Drawing helpers the screens share, matching the Apple app's components (`Backdrop.swift`, `Components.swift`,
//! `Systems/SystemComponents.swift`): the room's backdrop, round icon buttons with vector glyphs (no icon font to ship or to miss a
//! glyph in), chips, the era strip, cover tiles and sidebar rows. Everything is painted, so it looks the same on every platform and
//! every language; labelled widgets report their name to the screen reader through `widget_info`.
use crate::looks::{Era, Look};
use crate::media;
use crate::theme::*;
use eframe::egui::{
    self,
    epaint::{Mesh, RectShape, Vertex},
    pos2, vec2, Align2, Color32, CornerRadius, FontId, Painter, Pos2, Rect, Response, RichText, Sense, Shape, Stroke, StrokeKind, TextureId, Ui,
};

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Glyph {
    Plus,
    Gear,
    Gift,
    PersonPlus,
    Wall,
    Grid,
    List,
    Shelf,
    Search,
    Clear,
    Info,
    Chevron,
    Back,
    Sidebar,
    Play,
    Clock,
    Heart,
    Library,
}

/// One vector glyph in a `s`-sized box centred on `c`.
pub fn paint_glyph(p: &Painter, c: Pos2, s: f32, g: Glyph, col: Color32) {
    let w = (s * 0.09).max(1.4);
    let st = Stroke::new(w, col);
    let at = |x: f32, y: f32| pos2(c.x + x * s, c.y + y * s);
    let boxr = |x: f32, y: f32, ww: f32, hh: f32| Rect::from_center_size(at(x, y), vec2(ww * s, hh * s));
    match g {
        Glyph::Plus => {
            p.line_segment([at(-0.27, 0.0), at(0.27, 0.0)], st);
            p.line_segment([at(0.0, -0.27), at(0.0, 0.27)], st);
        }
        Glyph::Gear => {
            p.circle_stroke(c, 0.26 * s, st);
            p.circle_stroke(c, 0.09 * s, st);
            for i in 0..8 {
                let a = i as f32 * std::f32::consts::TAU / 8.0;
                let d = vec2(a.cos(), a.sin());
                p.line_segment([c + d * 0.31 * s, c + d * 0.44 * s], Stroke::new(w * 1.7, col));
            }
        }
        Glyph::Gift => {
            p.rect_stroke(boxr(0.0, -0.13, 0.64, 0.17), 2.0, st, StrokeKind::Middle);
            p.rect_stroke(boxr(0.0, 0.17, 0.54, 0.34), 2.0, st, StrokeKind::Middle);
            p.line_segment([at(0.0, -0.21), at(0.0, 0.34)], st);
            p.circle_stroke(at(-0.1, -0.27), 0.08 * s, st);
            p.circle_stroke(at(0.1, -0.27), 0.08 * s, st);
        }
        Glyph::PersonPlus => {
            p.circle_stroke(at(-0.1, -0.16), 0.13 * s, st);
            let arc: Vec<Pos2> = (0..=12)
                .map(|i| {
                    let a = i as f32 / 12.0 * std::f32::consts::PI;
                    at(-0.1 + 0.27 * a.cos(), 0.34 - 0.27 * a.sin())
                })
                .collect();
            p.add(Shape::line(arc, st));
            p.line_segment([at(0.2, -0.02), at(0.42, -0.02)], st);
            p.line_segment([at(0.31, -0.13), at(0.31, 0.09)], st);
        }
        Glyph::Wall => {
            for row in 0..2 {
                for col_i in 0..3 {
                    p.rect_filled(boxr(-0.26 + col_i as f32 * 0.26, -0.15 + row as f32 * 0.3, 0.2, 0.24), 1.5, col);
                }
            }
        }
        Glyph::Grid => {
            for row in 0..2 {
                for col_i in 0..2 {
                    p.rect_filled(boxr(-0.17 + col_i as f32 * 0.34, -0.17 + row as f32 * 0.34, 0.27, 0.27), 2.0, col);
                }
            }
        }
        Glyph::List => {
            for i in 0..3 {
                let y = -0.24 + i as f32 * 0.24;
                p.circle_filled(at(-0.28, y), 0.04 * s, col);
                p.line_segment([at(-0.14, y), at(0.3, y)], st);
            }
        }
        Glyph::Shelf => {
            for (x, h) in [(-0.22, 0.46), (0.0, 0.6), (0.22, 0.5)] {
                p.rect_stroke(boxr(x, 0.34 - h / 2.0, 0.15, h), 1.5, st, StrokeKind::Middle);
            }
            p.line_segment([at(-0.36, 0.34), at(0.36, 0.34)], st);
        }
        Glyph::Search => {
            p.circle_stroke(at(-0.07, -0.07), 0.2 * s, st);
            p.line_segment([at(0.08, 0.08), at(0.31, 0.31)], Stroke::new(w * 1.3, col));
        }
        Glyph::Clear => {
            p.circle_filled(c, 0.4 * s, alpha(col, 0.85));
            let k = Stroke::new(w, INK);
            p.line_segment([at(-0.13, -0.13), at(0.13, 0.13)], k);
            p.line_segment([at(-0.13, 0.13), at(0.13, -0.13)], k);
        }
        Glyph::Info => {
            p.circle_stroke(c, 0.4 * s, st);
            p.circle_filled(at(0.0, -0.16), 0.035 * s + 0.6, col);
            p.line_segment([at(0.0, -0.05), at(0.0, 0.2)], st);
        }
        Glyph::Chevron => {
            p.add(Shape::line(vec![at(-0.08, -0.2), at(0.12, 0.0), at(-0.08, 0.2)], st));
        }
        Glyph::Back => {
            p.add(Shape::line(vec![at(0.08, -0.2), at(-0.12, 0.0), at(0.08, 0.2)], st));
        }
        Glyph::Sidebar => {
            p.rect_stroke(boxr(0.0, 0.0, 0.8, 0.6), 3.0, st, StrokeKind::Middle);
            p.line_segment([at(-0.12, -0.3), at(-0.12, 0.3)], st);
        }
        Glyph::Play => {
            p.add(Shape::convex_polygon(vec![at(-0.14, -0.22), at(0.24, 0.0), at(-0.14, 0.22)], col, Stroke::NONE));
        }
        Glyph::Clock => {
            p.circle_stroke(c, 0.36 * s, st);
            p.add(Shape::line(vec![at(0.0, -0.2), at(0.0, 0.0), at(0.14, 0.1)], st));
        }
        Glyph::Heart => {
            let pts: Vec<Pos2> = (0..=40)
                .map(|i| {
                    let t = i as f32 / 40.0 * std::f32::consts::TAU;
                    let x = 16.0 * t.sin().powi(3);
                    let y = 13.0 * t.cos() - 5.0 * (2.0 * t).cos() - 2.0 * (3.0 * t).cos() - (4.0 * t).cos();
                    at(x / 38.0, -y / 38.0 - 0.02)
                })
                .collect();
            p.add(Shape::convex_polygon(pts, col, Stroke::NONE));
        }
        Glyph::Library => {
            p.rect_filled(boxr(-0.18, -0.18, 0.28, 0.28), 2.0, col);
            p.rect_filled(boxr(0.18, -0.18, 0.28, 0.28), 2.0, col);
            p.rect_filled(boxr(-0.18, 0.18, 0.28, 0.28), 2.0, col);
            p.rect_filled(boxr(0.18, 0.18, 0.28, 0.28), 2.0, col);
        }
    }
}

fn quad(p: &Painter, r: Rect, tl: Color32, tr: Color32, br: Color32, bl: Color32) {
    let mut m = Mesh::default();
    for (pos, c) in [(r.left_top(), tl), (r.right_top(), tr), (r.right_bottom(), br), (r.left_bottom(), bl)] {
        m.vertices.push(Vertex { pos, uv: egui::epaint::WHITE_UV, color: c });
    }
    m.indices.extend([0, 1, 2, 0, 2, 3]);
    p.add(Shape::mesh(m));
}

/// A gradient quad: left colour to right colour.
pub fn hgradient(p: &Painter, r: Rect, left: Color32, right: Color32) {
    quad(p, r, left, right, right, left);
}

/// A flat round icon (no fill until hovered): the info button on a shelf header.
pub fn flat_icon(ui: &mut Ui, g: Glyph, label: &str, size: f32) -> Response {
    let (rect, resp) = ui.allocate_exact_size(vec2(size + 12.0, size + 12.0), Sense::click());
    resp.widget_info(|| egui::WidgetInfo::labeled(egui::Role::Button, true, label));
    if ui.is_rect_visible(rect) {
        let hot = resp.hovered() || resp.has_focus();
        if hot {
            ui.painter().circle_filled(rect.center(), rect.width() * 0.5, alpha(BOOTH_HI, 0.9));
        }
        paint_glyph(ui.painter(), rect.center(), size, g, if hot { CREAM } else { TEXT_MUTED });
    }
    resp.on_hover_text(label).on_hover_cursor(egui::CursorIcon::PointingHand)
}

/// A gradient quad: top colour to bottom colour.
pub fn vgradient(p: &Painter, r: Rect, top: Color32, bottom: Color32) {
    quad(p, r, top, top, bottom, bottom);
}

/// The room at night: the navy floor with one faint pool of `tint` light from above (Backdrop.swift).
pub fn paint_backdrop(p: &Painter, rect: Rect, tint: Color32) {
    let p = p.with_clip_rect(rect);
    vgradient(&p, rect, NAVY, INK);
    let c = pos2(rect.center().x, rect.top());
    let radius = 420.0f32;
    let mut m = Mesh::default();
    m.vertices.push(Vertex { pos: c, uv: egui::epaint::WHITE_UV, color: alpha(tint, 0.10) });
    let n = 48u32;
    for i in 0..=n {
        let a = i as f32 / n as f32 * std::f32::consts::TAU;
        m.vertices.push(Vertex { pos: c + vec2(a.cos(), a.sin()) * radius, uv: egui::epaint::WHITE_UV, color: alpha(tint, 0.0) });
    }
    for i in 1..=n {
        m.indices.extend([0, i, i + 1]);
    }
    p.add(Shape::mesh(m));
}

/// The round icon button of the header: a glyph in a dark circle, cyan ring on hover, pink when `on`.
pub fn icon_button(ui: &mut Ui, g: Glyph, label: &str, on: bool) -> Response {
    let (rect, resp) = ui.allocate_exact_size(vec2(38.0, 38.0), Sense::click());
    resp.widget_info(|| egui::WidgetInfo::labeled(egui::Role::Button, true, label));
    if ui.is_rect_visible(rect) {
        let p = ui.painter();
        let hot = resp.hovered() || resp.has_focus();
        let fill = if on { alpha(PINK, 0.22) } else if hot { BOOTH_HI } else { BOOTH };
        let stroke = if on { Stroke::new(1.5, PINK) } else if hot { Stroke::new(1.0, CYAN) } else { Stroke::new(1.0, alpha(LINE, 0.9)) };
        p.circle_filled(rect.center(), 19.0, fill);
        p.circle_stroke(rect.center(), 18.5, stroke);
        paint_glyph(p, rect.center(), 19.0, g, CREAM);
    }
    resp.on_hover_text(label).on_hover_cursor(egui::CursorIcon::PointingHand)
}

pub enum ChipIcon<'a> {
    None,
    Dot(Color32),
    Media(&'a Look, Color32),
}

/// A filter chip: capsule, optional dot or media icon, label; selected = pink tint and ring (NeonChip / SystemChip).
pub fn chip(ui: &mut Ui, label: &str, icon: ChipIcon, on: bool) -> Response {
    let col = if on { CREAM } else { TEXT_MUTED };
    let galley = ui.painter().layout_no_wrap(label.to_string(), FontId::proportional(14.0), col);
    let icon_w = match icon {
        ChipIcon::None => 0.0,
        ChipIcon::Dot(_) => 15.0,
        ChipIcon::Media(..) => 25.0,
    };
    let (rect, resp) = ui.allocate_exact_size(vec2(14.0 + icon_w + galley.size().x + 14.0, 34.0), Sense::click());
    resp.widget_info(|| egui::WidgetInfo::selected(egui::Role::Button, true, on, label));
    if ui.is_rect_visible(rect) {
        let t = ui.ctx().animate_bool_responsive(resp.id, on);
        let p = ui.painter();
        let r = CornerRadius::same(17);
        p.rect_filled(rect, r, if resp.hovered() { BOOTH_HI } else { BOOTH });
        if t > 0.0 {
            p.rect_filled(rect, r, alpha(PINK, 0.22 * t));
            p.rect_stroke(rect, r, Stroke::new(1.5, alpha(PINK, t)), StrokeKind::Inside);
        } else if resp.hovered() {
            p.rect_stroke(rect, r, Stroke::new(1.0, alpha(CYAN, 0.8)), StrokeKind::Inside);
        }
        let mut x = rect.left() + 14.0;
        match icon {
            ChipIcon::None => {}
            ChipIcon::Dot(c) => {
                p.circle_filled(pos2(x + 3.5, rect.center().y), 3.5, c);
                x += 15.0;
            }
            ChipIcon::Media(look, tint) => {
                media::paint_icon(p, pos2(x + 9.0, rect.center().y), 18.0, look, tint);
                x += 25.0;
            }
        }
        p.galley(pos2(x, rect.center().y - galley.size().y * 0.5), galley, col);
    }
    resp.on_hover_cursor(egui::CursorIcon::PointingHand)
}

/// The timeline filter: a rule with a dot per era and "All"; only eras present are shown (EraStrip).
pub fn era_strip(ui: &mut Ui, selection: &mut Option<Era>, available: &[Era]) -> bool {
    let mut changed = false;
    let items: Vec<(Option<Era>, String)> = std::iter::once((None, crate::i18n::tr("All").to_string())).chain(available.iter().map(|e| (Some(*e), e.title().to_string()))).collect();
    let n = items.len() as f32;
    let w = ui.available_width().min(760.0);
    ui.horizontal(|ui| {
        ui.spacing_mut().item_spacing.x = 0.0;
        for (era, title) in items {
            let on = *selection == era;
            let (rect, resp) = ui.allocate_exact_size(vec2(w / n, 46.0), Sense::click());
            let label = match era {
                Some(_) => crate::i18n::fill("{era} era", &[("era", &title)]),
                None => crate::i18n::tr("All eras").to_string(),
            };
            resp.widget_info(|| egui::WidgetInfo::selected(egui::Role::Button, true, on, label.clone()));
            let t = ui.ctx().animate_bool_responsive(resp.id, on);
            if ui.is_rect_visible(rect) {
                let p = ui.painter();
                let y = rect.top() + 14.0;
                p.line_segment([pos2(rect.left(), y), pos2(rect.right(), y)], Stroke::new(2.0, LINE));
                let r = 3.5 + 1.5 * t;
                p.circle_filled(pos2(rect.center().x, y), r, if on { PINK } else if resp.hovered() { CYAN } else { LINE });
                p.text(pos2(rect.center().x, y + 14.0), Align2::CENTER_TOP, &title, FontId::proportional(12.5), if on { CREAM } else { TEXT_MUTED });
            }
            if resp.on_hover_cursor(egui::CursorIcon::PointingHand).clicked() {
                *selection = era;
                changed = true;
            }
        }
    });
    changed
}

fn mix(a: Color32, b: Color32, t: f32) -> Color32 {
    let m = |x: u8, y: u8| (x as f32 + (y as f32 - x as f32) * t).round() as u8;
    Color32::from_rgb(m(a.r(), b.r()), m(a.g(), b.g()), m(a.b(), b.b()))
}

/// A cover as a rounded tile (CoverView): the picture cropped to fill, or with `whole` shown entire and standing on the bottom edge;
/// with no picture a calm generated label (the system's tint fading to ink, the title).
pub fn cover_tile(p: &Painter, rect: Rect, cover: Option<(TextureId, [f32; 2])>, title: &str, accent: Color32, radius: f32, whole: bool) {
    let r = CornerRadius::same(radius.round().clamp(0.0, 255.0) as u8);
    match cover {
        Some((tex, size)) => {
            let (iw, ih) = (size[0].max(1.0), size[1].max(1.0));
            let (dest, uv) = if whole {
                let s = (rect.width() / iw).min(rect.height() / ih);
                let d = vec2(iw * s, ih * s);
                (Rect::from_min_size(pos2(rect.center().x - d.x * 0.5, rect.bottom() - d.y), d), Rect::from_min_max(pos2(0.0, 0.0), pos2(1.0, 1.0)))
            } else {
                let (ra, rb) = (iw / ih, rect.width() / rect.height().max(1.0));
                let uv = if ra > rb {
                    let w = rb / ra;
                    Rect::from_min_max(pos2((1.0 - w) * 0.5, 0.0), pos2((1.0 + w) * 0.5, 1.0))
                } else {
                    let h = ra / rb;
                    Rect::from_min_max(pos2(0.0, (1.0 - h) * 0.5), pos2(1.0, (1.0 + h) * 0.5))
                };
                (rect, uv)
            };
            p.add(RectShape::filled(dest, r, Color32::WHITE).with_texture(tex, uv));
            p.rect_stroke(dest, r, Stroke::new(1.0, alpha(Color32::WHITE, 0.10)), StrokeKind::Inside);
        }
        None => {
            p.rect_filled(rect, r, mix(INK, accent, 0.30));
            p.rect_stroke(rect, r, Stroke::new(1.0, alpha(Color32::WHITE, 0.10)), StrokeKind::Inside);
            let pp = p.with_clip_rect(rect.shrink(4.0));
            let size = (rect.width() * 0.13).clamp(11.0, 17.0);
            let galley = pp.layout(title.to_string(), FontId::proportional(size), CREAM, rect.width() - 16.0);
            let pos = pos2(rect.center().x - galley.size().x * 0.5, rect.center().y - galley.size().y * 0.5);
            pp.galley(pos, galley, CREAM);
        }
    }
}

pub enum SideIcon<'a> {
    Glyph(Glyph, Color32),
    Media(&'a Look, Color32),
    Dot(Color32),
}

/// A sidebar row: icon, name, count (the Mac and iPad sidebar).
pub fn side_row(ui: &mut Ui, icon: SideIcon, label: &str, count: Option<usize>, on: bool) -> Response {
    let (rect, resp) = ui.allocate_exact_size(vec2(ui.available_width(), 36.0), Sense::click());
    resp.widget_info(|| egui::WidgetInfo::selected(egui::Role::Button, true, on, label));
    if ui.is_rect_visible(rect) {
        let t = ui.ctx().animate_bool_responsive(resp.id, on);
        let p = ui.painter();
        let r = CornerRadius::same(R_SMALL);
        if t > 0.0 {
            p.rect_filled(rect, r, alpha(PINK, 0.20 * t));
        } else if resp.hovered() {
            p.rect_filled(rect, r, alpha(BOOTH_HI, 0.8));
        }
        let c = pos2(rect.left() + 20.0, rect.center().y);
        match icon {
            SideIcon::Glyph(g, col) => paint_glyph(p, c, 18.0, g, col),
            SideIcon::Media(look, tint) => media::paint_icon(p, c, 20.0, look, tint),
            SideIcon::Dot(col) => {
                p.circle_filled(c, 4.5, col);
            }
        }
        let max_w = rect.width() - 38.0 - if count.is_some() { 40.0 } else { 8.0 };
        let mut job = egui::text::LayoutJob::simple_singleline(label.to_string(), FontId::proportional(14.5), if on { CREAM } else { Color32::from_rgb(0xE6, 0xE1, 0xF4) });
        job.wrap = egui::text::TextWrapping { max_width: max_w, max_rows: 1, break_anywhere: true, overflow_character: Some('\u{2026}') };
        let name = p.layout_job(job);
        p.galley(pos2(rect.left() + 38.0, rect.center().y - name.size().y * 0.5), name, CREAM);
        if let Some(n) = count {
            p.text(pos2(rect.right() - 10.0, rect.center().y), Align2::RIGHT_CENTER, n.to_string(), FontId::monospace(12.5), TEXT_MUTED);
        }
    }
    resp.on_hover_cursor(egui::CursorIcon::PointingHand)
}

/// A centred sheet in Parlor's rounded style over a dimmed screen: no title bar, the title is drawn by `sheet_title`.
pub fn sheet_window<'a>(ctx: &egui::Context, title: &'a str) -> egui::Window<'a> {
    ctx.layer_painter(egui::LayerId::new(egui::Order::Background, egui::Id::NULL.with("sheet-scrim"))).rect_filled(ctx.content_rect(), 0.0, alpha(Color32::BLACK, 0.5));
    let frame = egui::Frame::window(&ctx.global_style()).corner_radius(CornerRadius::same(24)).inner_margin(egui::Margin::symmetric(22, 16));
    egui::Window::new(title).id(egui::Id::NULL.with("sheet").with(title)).title_bar(false).frame(frame).collapsible(false).resizable(false).anchor(Align2::CENTER_CENTER, vec2(0.0, 0.0))
}

pub fn sheet_title(ui: &mut Ui, title: &str) {
    ui.label(RichText::new(title).size(21.0).strong().color(CREAM));
    ui.add_space(6.0);
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::looks;

    fn frame(ctx: &egui::Context, w: f32, f: impl FnMut(&mut Ui)) {
        let input = egui::RawInput { screen_rect: Some(Rect::from_min_size(pos2(0.0, 0.0), vec2(w, 700.0))), ..Default::default() };
        let mut out = ctx.run_ui(input, f);
        out.textures_delta.clear();
    }

    #[test]
    fn every_widget_draws_without_panicking_at_phone_and_desktop_widths() {
        let ctx = egui::Context::default();
        crate::theme::install(&ctx, None);
        let nes = looks::look("nes");
        for w in [360.0f32, 1100.0] {
            for _ in 0..2 {
                frame(&ctx, w, |ui| {
                    paint_backdrop(ui.painter(), ui.max_rect(), PINK);
                    for g in [Glyph::Plus, Glyph::Gear, Glyph::Gift, Glyph::PersonPlus, Glyph::Wall, Glyph::Grid, Glyph::List, Glyph::Shelf, Glyph::Search, Glyph::Clear, Glyph::Info, Glyph::Chevron, Glyph::Back, Glyph::Sidebar, Glyph::Play, Glyph::Clock, Glyph::Heart, Glyph::Library] {
                        icon_button(ui, g, "x", false);
                        flat_icon(ui, g, "x", 18.0);
                    }
                    chip(ui, "All", ChipIcon::None, true);
                    chip(ui, "Arcade", ChipIcon::Dot(PINK), false);
                    chip(ui, "NES", ChipIcon::Media(nes, CYAN), false);
                    let mut sel = None;
                    era_strip(ui, &mut sel, &[Era::Bit8, Era::Handheld]);
                    side_row(ui, SideIcon::Media(nes, CYAN), "Nintendo", Some(12), true);
                    side_row(ui, SideIcon::Glyph(Glyph::Gear, VIOLET), "Settings", None, false);
                    let (r, _) = ui.allocate_exact_size(vec2(120.0, 120.0), Sense::hover());
                    cover_tile(ui.painter(), r, None, "A long title that wraps over several lines", PINK, 12.0, false);
                    crate::cabinet::paint_cabinet(ui.painter(), Rect::from_min_size(pos2(10.0, 10.0), vec2(120.0, 120.0 / crate::cabinet::ASPECT)), PINK, "NES", None, "Title", true);
                });
            }
        }
    }

    #[test]
    fn the_era_strip_lists_all_then_only_the_eras_given() {
        let ctx = egui::Context::default();
        crate::theme::install(&ctx, None);
        let mut sel = Some(Era::Bit16);
        frame(&ctx, 900.0, |ui| {
            let before = sel;
            assert!(!era_strip(ui, &mut sel, &[Era::Bit8, Era::Bit16]));
            assert_eq!(sel, before, "drawing alone never changes the choice");
        });
    }
}
