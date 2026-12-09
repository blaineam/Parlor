// SPDX-License-Identifier: AGPL-3.0-or-later
//! The neon-parlor look (docs/BRAND.md, `Apple/Parlor/Sources/Design/Palette.swift`): deep navy night, three elevations, neon as state
//! (pink = brand and selected, cyan = focus, mint = ready, red = destructive), warm white text. No yellow, gold or amber anywhere.
use eframe::egui::{self, epaint::Shadow, Color32, CornerRadius, FontData, FontDefinitions, FontFamily, FontId, Stroke};
use std::sync::Arc;

pub const INK: Color32 = Color32::from_rgb(0x0B, 0x0A, 0x1A);
pub const NAVY: Color32 = Color32::from_rgb(0x10, 0x0E, 0x26);
pub const BOOTH: Color32 = Color32::from_rgb(0x1A, 0x17, 0x38);
pub const BOOTH_HI: Color32 = Color32::from_rgb(0x26, 0x22, 0x50);
pub const LINE: Color32 = Color32::from_rgb(0x37, 0x33, 0x6A);
pub const PINK: Color32 = Color32::from_rgb(0xFF, 0x4D, 0x9D);
pub const CYAN: Color32 = Color32::from_rgb(0x2E, 0xE6, 0xFF);
pub const RED: Color32 = Color32::from_rgb(0xFF, 0x3B, 0x4E);
pub const MINT: Color32 = Color32::from_rgb(0x3D, 0xFF, 0xB0);
pub const VIOLET: Color32 = Color32::from_rgb(0x9A, 0x6B, 0xFF);
#[allow(dead_code)]
pub const SKY: Color32 = Color32::from_rgb(0x4D, 0xB8, 0xFF);
pub const LILAC: Color32 = Color32::from_rgb(0xD9, 0xC9, 0xFF);
pub const CREAM: Color32 = Color32::from_rgb(0xFF, 0xF3, 0xEA);
pub const TEXT_MUTED: Color32 = Color32::from_rgb(0xB4, 0xAB, 0xDC);
pub const TEXT_FAINT: Color32 = Color32::from_rgb(0x94, 0x89, 0xC8);
pub const R_SMALL: u8 = 10;
pub const R_CARD: u8 = 16;

pub fn hex(s: &str) -> Color32 {
    let v = u32::from_str_radix(s.trim_start_matches('#'), 16).unwrap_or(0);
    Color32::from_rgb((v >> 16) as u8, (v >> 8) as u8, v as u8)
}

/// Blend toward white (t > 0) or black (t < 0).
pub fn tone(c: Color32, t: f32) -> Color32 {
    let target = if t >= 0.0 { 255.0 } else { 0.0 };
    let m = |v: u8| (v as f32 + (target - v as f32) * t.abs()).round().clamp(0.0, 255.0) as u8;
    Color32::from_rgba_unmultiplied(m(c.r()), m(c.g()), m(c.b()), c.a())
}

pub fn alpha(c: Color32, a: f32) -> Color32 {
    Color32::from_rgba_unmultiplied(c.r(), c.g(), c.b(), (a * 255.0).clamp(0.0, 255.0) as u8)
}

/// The brush-script wordmark family (Yellowtail, Apache-2.0, subset to ASCII; licence in Apple/Parlor/Resources/Fonts).
pub const WORDMARK: &str = "wordmark";

pub fn install(ctx: &egui::Context, extra: Option<FontDefinitions>) {
    let mut fonts = extra.unwrap_or_else(FontDefinitions::default);
    fonts.font_data.insert(
        WORDMARK.into(),
        Arc::new(FontData::from_static(include_bytes!("../../../Apple/Parlor/Resources/Fonts/Yellowtail-Subset.ttf"))),
    );
    fonts.families.insert(FontFamily::Name(WORDMARK.into()), vec![WORDMARK.into()]);
    ctx.set_fonts(fonts);

    let mut v = egui::Visuals::dark();
    v.panel_fill = NAVY;
    v.window_fill = BOOTH;
    v.extreme_bg_color = INK;
    v.faint_bg_color = BOOTH;
    v.override_text_color = Some(CREAM);
    v.hyperlink_color = CYAN;
    v.selection.bg_fill = alpha(PINK, 0.45);
    v.selection.stroke = Stroke::new(1.0, PINK);
    v.window_stroke = Stroke::new(1.0, LINE);
    v.window_corner_radius = CornerRadius::same(R_CARD);
    v.menu_corner_radius = CornerRadius::same(R_SMALL);
    v.window_shadow = Shadow { offset: [0, 8], blur: 28, spread: 0, color: Color32::from_black_alpha(160) };
    v.popup_shadow = v.window_shadow;
    let w = &mut v.widgets;
    for (wd, bg) in [(&mut w.inactive, BOOTH), (&mut w.hovered, BOOTH_HI), (&mut w.active, BOOTH_HI), (&mut w.open, BOOTH_HI)] {
        wd.bg_fill = bg;
        wd.weak_bg_fill = bg;
        wd.corner_radius = CornerRadius::same(R_SMALL);
        wd.fg_stroke = Stroke::new(1.0, CREAM);
        wd.bg_stroke = Stroke::new(1.0, LINE);
    }
    w.hovered.bg_stroke = Stroke::new(1.0, CYAN);
    w.active.bg_stroke = Stroke::new(1.5, PINK);
    w.noninteractive.bg_stroke = Stroke::new(1.0, LINE);
    w.noninteractive.fg_stroke = Stroke::new(1.0, CREAM);
    // Parlor is always the dark neon room, whatever the system theme says (a light Windows used to turn the chrome white).
    ctx.options_mut(|o| o.theme_preference = egui::ThemePreference::Dark);
    ctx.set_visuals_of(egui::Theme::Dark, v.clone());
    ctx.set_visuals_of(egui::Theme::Light, v);
    ctx.all_styles_mut(|s| {
        s.spacing.item_spacing = egui::vec2(10.0, 8.0);
        s.spacing.scroll = egui::style::ScrollStyle::floating();
        s.spacing.scroll.bar_width = 6.0;
        s.spacing.scroll.floating_width = 4.0;
        s.spacing.scroll.floating_allocated_width = 0.0;
        s.spacing.button_padding = egui::vec2(14.0, 7.0);
        s.spacing.interact_size.y = 30.0;
        s.text_styles.insert(egui::TextStyle::Heading, FontId::proportional(22.0));
        s.text_styles.insert(egui::TextStyle::Body, FontId::proportional(15.0));
        s.text_styles.insert(egui::TextStyle::Button, FontId::proportional(15.0));
        s.text_styles.insert(egui::TextStyle::Small, FontId::proportional(12.5));
        s.text_styles.insert(egui::TextStyle::Monospace, FontId::monospace(13.0));
    });
}

/// Neon lettering: the tube colour with a soft glow (two faint offset copies) and a near-white core.
pub fn neon_text(ui: &mut egui::Ui, text: &str, size: f32, color: Color32) -> egui::Response {
    let font = FontId::new(size, FontFamily::Name(WORDMARK.into()));
    let galley = ui.painter().layout_no_wrap(text.to_string(), font.clone(), color);
    let (rect, resp) = ui.allocate_exact_size(galley.size() + egui::vec2(12.0, 6.0), egui::Sense::hover());
    let pos = rect.min + egui::vec2(6.0, 3.0);
    if ui.is_rect_visible(rect) {
        let p = ui.painter();
        for (d, a) in [(3.0f32, 0.07f32), (2.0, 0.10), (1.0, 0.16)] {
            for off in [egui::vec2(d, 0.0), egui::vec2(-d, 0.0), egui::vec2(0.0, d), egui::vec2(0.0, -d)] {
                p.galley_with_override_text_color(pos + off, galley.clone(), alpha(color, a));
            }
        }
        p.galley_with_override_text_color(pos, galley, color);
        let core = p.layout_no_wrap(text.to_string(), font, alpha(Color32::WHITE, 0.30));
        p.galley_with_override_text_color(pos, core, alpha(Color32::WHITE, 0.30));
    }
    resp
}

/// The pink pill used for the one primary action on a screen.
pub fn primary_button(text: impl Into<String>) -> egui::Button<'static> {
    egui::Button::new(egui::RichText::new(text.into()).color(INK).strong()).fill(PINK).corner_radius(CornerRadius::same(R_SMALL))
}

/// Small tracked caps for section labels.
pub fn label_caps(ui: &mut egui::Ui, text: &str) {
    ui.label(egui::RichText::new(text.to_uppercase()).size(11.5).color(TEXT_FAINT).strong());
}

#[cfg(test)]
mod tests {
    use super::*;
    fn hue(c: Color32) -> Option<f32> {
        let (r, g, b) = (c.r() as f32 / 255.0, c.g() as f32 / 255.0, c.b() as f32 / 255.0);
        let (mx, mn) = (r.max(g).max(b), r.min(g).min(b));
        if mx - mn < 0.12 {
            return None;
        }
        let h = if mx == r { 60.0 * (((g - b) / (mx - mn)) % 6.0) } else if mx == g { 60.0 * ((b - r) / (mx - mn) + 2.0) } else { 60.0 * ((r - g) / (mx - mn) + 4.0) };
        Some((h + 360.0) % 360.0)
    }
    #[test]
    fn the_palette_has_no_yellow_gold_or_amber() {
        for c in [PINK, CYAN, RED, MINT, VIOLET, SKY, LILAC, CREAM, TEXT_MUTED, TEXT_FAINT, LINE, BOOTH, BOOTH_HI, NAVY, INK] {
            if let Some(h) = hue(c) {
                assert!(!(35.0..=75.0).contains(&h), "{c:?} hue {h}");
            }
        }
    }
    #[test]
    fn tone_moves_toward_white_and_black() {
        assert_eq!(tone(Color32::from_rgb(100, 100, 100), 1.0), Color32::from_rgb(255, 255, 255));
        assert_eq!(tone(Color32::from_rgb(100, 100, 100), -1.0), Color32::from_rgb(0, 0, 0));
        assert_eq!(hex("#FF4D9D"), PINK);
    }
}
