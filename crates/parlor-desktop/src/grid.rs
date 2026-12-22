// SPDX-License-Identifier: AGPL-3.0-or-later
//! Drawing helpers for the wall pieces (handhelds and console sets), the egui counterpart of `G` in
//! `Apple/Parlor/Sources/Design/Console.swift`. Everything is placed in a 100-wide design grid: `origin` is the grid's top-left on
//! screen and `u` is one grid unit in points, so a piece is correct at any size. Flat parts, one colour each, a soft bevel.
use crate::theme::alpha;
use eframe::egui::{epaint::Vertex, pos2, Color32, CornerRadius, Mesh, Painter, Pos2, Rect, Shape};

pub struct G<'a> {
    pub p: &'a Painter,
    pub o: Pos2,
    pub u: f32,
}

/// A gradient stop: position 0..1 down the shape and a premultiplied RGBA colour.
pub type Stop = (f32, [f32; 4]);

/// White at `a` opacity, premultiplied.
pub fn white(a: f32) -> [f32; 4] {
    [255.0 * a, 255.0 * a, 255.0 * a, 255.0 * a]
}
pub const CLEAR: [f32; 4] = [0.0; 4];

fn stop_color(stops: &[Stop], t: f32) -> Color32 {
    let t = t.clamp(0.0, 1.0);
    let mut prev = stops[0];
    let mut c = stops[0].1;
    if t > stops[0].0 {
        for s in &stops[1..] {
            if t <= s.0 {
                let k = if s.0 > prev.0 { (t - prev.0) / (s.0 - prev.0) } else { 1.0 };
                c = [0, 1, 2, 3].map(|i| prev.1[i] + (s.1[i] - prev.1[i]) * k);
                break;
            }
            prev = *s;
            c = s.1;
        }
    }
    Color32::from_rgba_premultiplied(c[0].round() as u8, c[1].round() as u8, c[2].round() as u8, c[3].round() as u8)
}

/// How far the rounded top or bottom corners pull the edge in at height `y` (0 in the straight part).
fn inset(y: f32, top: f32, bottom: f32, rt: f32, rb: f32) -> f32 {
    let mut d: f32 = 0.0;
    if rt > 0.0 && y < top + rt {
        let dy = top + rt - y;
        d = d.max(rt - (rt * rt - dy * dy).max(0.0).sqrt());
    }
    if rb > 0.0 && y > bottom - rb {
        let dy = y - (bottom - rb);
        d = d.max(rb - (rb * rb - dy * dy).max(0.0).sqrt());
    }
    d
}

impl<'a> G<'a> {
    pub fn new(p: &'a Painter, o: Pos2, u: f32) -> Self {
        G { p, o, u }
    }
    pub fn at(&self, x: f32, y: f32) -> Pos2 {
        pos2(self.o.x + x * self.u, self.o.y + y * self.u)
    }
    /// A vertical gradient clipped to a rounded rectangle (per-corner radii in grid units).
    pub fn gradient(&self, r: Rect, radii: [f32; 4], stops: &[Stop]) {
        let c = radii.map(|v| (v * self.u).clamp(0.0, (r.width().min(r.height()) * 0.5).max(0.0)));
        let bands = 14;
        let mut m = Mesh::default();
        for i in 0..=bands {
            let t = i as f32 / bands as f32;
            let y = r.top() + r.height() * t;
            let dl = inset(y, r.top(), r.bottom(), c[0], c[3]);
            let dr = inset(y, r.top(), r.bottom(), c[1], c[2]);
            let col = stop_color(stops, t);
            m.vertices.push(Vertex { pos: pos2(r.left() + dl, y), uv: eframe::egui::epaint::WHITE_UV, color: col });
            m.vertices.push(Vertex { pos: pos2(r.right() - dr, y), uv: eframe::egui::epaint::WHITE_UV, color: col });
            if i > 0 {
                let k = (i * 2) as u32;
                m.indices.extend([k - 2, k - 1, k, k - 1, k + 1, k]);
            }
        }
        self.p.add(Shape::mesh(m));
    }
}

/// The glow of a lit piece: a few faint, growing outlines under the part (as on the cabinet).
pub fn glow(p: &Painter, r: Rect, radius: f32, color: Color32, u: f32) {
    for (grow, a) in [(6.0, 0.10), (3.5, 0.16), (1.5, 0.28)] {
        p.rect_filled(r.expand(grow * u * 0.5), CornerRadius::same(((radius + grow * 0.5) * u).round().clamp(0.0, 255.0) as u8), alpha(color, a));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn gradient_stops_interpolate() {
        let sheen = [(0.0, white(0.14)), (0.5, CLEAR), (1.0, [0.0, 0.0, 0.0, 45.9])];
        let a = stop_color(&sheen, 0.0);
        let mid = stop_color(&sheen, 0.5);
        let b = stop_color(&sheen, 1.0);
        assert!(a.a() > 30 && mid.a() == 0 && b.a() > 40);
    }
}
