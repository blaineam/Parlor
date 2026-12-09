// SPDX-License-Identifier: AGPL-3.0-or-later
//! The picture itself: one frame drawn with the player's chosen filter (sharp, CRT glow, LCD grid), shared by the game window and
//! by the settings preview so both show exactly the same thing, plus the test card the preview draws (Apple's `PictureSample`).
use crate::prefs::Filter;
use crate::shader::Chain;
use eframe::egui::{self, Color32, CornerRadius, Painter, Rect, Stroke};

/// Draws `tex` (`tex_size` pixels) over `r` with `filter`. CRT and LCD are a real shader pass over the picture; the stripes and lines
/// are the fallback when it cannot be built.
pub fn paint(painter: &Painter, shader: &Chain, r: Rect, tex: egui::TextureId, tex_size: [f32; 2], filter: Filter) {
    let (tex_w, tex_h) = (tex_size[0], tex_size[1]);
    painter.image(t.id(), r, Rect::from_min_max(egui::pos2(0.0, 0.0), egui::pos2(1.0, 1.0)), Color32::WHITE);
    let size = r.size();
    let (sx, sy) = (size.x / tex_w, size.y / tex_h);
    // CRT and LCD are a real shader pass over the picture; the stripes and lines below are the fallback when it cannot be built.
    let shaded = filter != Filter::Sharp && !shader.failed();
    if shaded {
        painter.add(shader.callback(r, t.id(), [tex_w, tex_h], if filter == Filter::Crt { 0 } else { 1 }));
    }
    match filter {
        _ if shaded => {}
        Filter::Crt if sy >= 2.0 && tex_h <= 600.0 => {
            for y in 0..tex_h as u32 {
                let top = r.min.y + y as f32 * sy + sy * 0.62;
                painter.rect_filled(Rect::from_min_max(egui::pos2(r.min.x, top), egui::pos2(r.max.x, top + sy * 0.38)), 0.0, Color32::from_black_alpha(70));
            }
            // a soft vignette
            for k in 0..6 {
                let a = 22 - k * 3;
                painter.rect_stroke(r.shrink(k as f32 * size.y * 0.012), CornerRadius::same(18), Stroke::new(size.y * 0.02, Color32::from_black_alpha(a as u8)), egui::StrokeKind::Inside);
            }
        }
        Filter::Lcd if sx >= 3.0 && sy >= 3.0 && tex_w + tex_h <= 1400.0 => {
            let c = Color32::from_black_alpha(46);
            for x in 1..tex_w as u32 {
                let px = r.min.x + x as f32 * sx;
                painter.line_segment([egui::pos2(px, r.min.y), egui::pos2(px, r.max.y)], Stroke::new(1.0, c));
            }
            for y in 1..tex_h as u32 {
                let py = r.min.y + y as f32 * sy;
                painter.line_segment([egui::pos2(r.min.x, py), egui::pos2(r.max.x, py)], Stroke::new(1.0, c));
            }
        }
        _ => {}
    }
}

/// A test card: colour bars, a grey ramp, fine lines and a checker (they show scanlines, the LCD grid and scaling), a circle and a
/// pixel sprite. RGBA, `w` x `h`. No yellow.
pub fn test_card(w: usize, h: usize) -> Vec<u8> {
    let mut px = vec![0u8; w * h * 4];
    let mut put = |x: usize, y: usize, c: [u8; 3]| {
        if x < w && y < h {
            let i = (y * w + x) * 4;
            px[i..i + 4].copy_from_slice(&[c[0], c[1], c[2], 255]);
        }
    };
    let bars: [[u8; 3]; 7] = [[235, 235, 235], [40, 200, 220], [60, 200, 90], [210, 60, 200], [220, 50, 60], [60, 80, 220], [16, 16, 24]];
    let bar_h = h * 5 / 12;
    for y in 0..h {
        for x in 0..w {
            let c = if y < bar_h {
                bars[(x * 7 / w).min(6)]
            } else if y < bar_h + h / 12 {
                let v = (x * 255 / w.max(1)) as u8;
                [v, v, v]
            } else if y < h * 3 / 4 {
                // fine lines on the left half, a checker on the right
                if x < w / 2 {
                    if (y / 2) % 2 == 0 { [210, 210, 225] } else { [20, 20, 40] }
                } else if ((x / 8) + (y / 8)) % 2 == 0 {
                    [200, 200, 215]
                } else {
                    [24, 24, 48]
                }
            } else {
                [22, 24, 52]
            };
            put(x, y, c);
        }
    }
    // a circle
    let (cx, cy, rad) = (w as f32 * 0.5, h as f32 * 0.86, h as f32 * 0.1);
    for y in 0..h {
        for x in 0..w {
            let d = ((x as f32 - cx).powi(2) + (y as f32 - cy).powi(2)).sqrt();
            if (d - rad).abs() < 1.2 {
                put(x, y, [255, 90, 170]);
            }
        }
    }
    // a small sprite, so single pixels are visible
    let sprite = ["..XXXX..", ".XXXXXX.", "XX.XX.XX", "XXXXXXXX", ".X.XX.X.", "X......X"];
    for (j, row) in sprite.iter().enumerate() {
        for (i, c) in row.chars().enumerate() {
            if c == 'X' {
                put(w / 8 + i, h * 4 / 5 + j, [90, 230, 140]);
            }
        }
    }
    px
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_test_card_is_opaque_and_has_no_yellow() {
        let px = test_card(256, 224);
        assert_eq!(px.len(), 256 * 224 * 4);
        assert!(px.chunks_exact(4).all(|p| p[3] == 255));
        // yellow: red and green both high with blue low
        assert!(!px.chunks_exact(4).any(|p| p[0] > 180 && p[1] > 160 && p[2] < 90));
    }

    #[test]
    fn the_test_card_has_variety_for_scanlines_to_show() {
        let px = test_card(160, 144);
        let distinct: std::collections::HashSet<[u8; 3]> = px.chunks_exact(4).map(|p| [p[0], p[1], p[2]]).collect();
        assert!(distinct.len() > 20);
    }
}
