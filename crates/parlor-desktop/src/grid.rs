// SPDX-License-Identifier: AGPL-3.0-or-later
//! Drawing helpers for the wall pieces (handhelds and console sets), the egui counterpart of `G` in
//! `Apple/Parlor/Sources/Design/Console.swift`. Everything is placed in a 100-wide design grid: `origin` is the grid's top-left on
//! screen and `u` is one grid unit in points, so a piece is correct at any size. Flat parts, one colour each, a soft bevel.
use crate::theme::alpha;
use eframe::egui::{epaint::Vertex, pos2, vec2, Color32, CornerRadius, Mesh, Painter, Pos2, Rect, Shape, Stroke, StrokeKind};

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
/// Black at `a` opacity, premultiplied.
pub fn black(a: f32) -> [f32; 4] {
    [0.0, 0.0, 0.0, 255.0 * a]
}
pub const CLEAR: [f32; 4] = [0.0; 4];

/// The soft top-to-bottom shading over a moulded part (`G.sheen`).
pub const SHEEN: [Stop; 3] = [(0.0, [35.7, 35.7, 35.7, 35.7]), (0.5, CLEAR), (1.0, [0.0, 0.0, 0.0, 45.9])];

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

/// The outline of a rounded rectangle with a radius per corner (top-left, top-right, bottom-right, bottom-left), clockwise.
pub fn round_pts(r: Rect, c: [f32; 4]) -> Vec<Pos2> {
    let m = (r.width().min(r.height()) * 0.5).max(0.0);
    let c = c.map(|v| v.clamp(0.0, m));
    let mut v = Vec::with_capacity(32);
    let arcs = [
        (pos2(r.left() + c[0], r.top() + c[0]), c[0], std::f32::consts::PI),
        (pos2(r.right() - c[1], r.top() + c[1]), c[1], std::f32::consts::PI * 1.5),
        (pos2(r.right() - c[2], r.bottom() - c[2]), c[2], 0.0),
        (pos2(r.left() + c[3], r.bottom() - c[3]), c[3], std::f32::consts::PI * 0.5),
    ];
    for (ctr, rad, a0) in arcs {
        let n = if rad < 0.75 { 1 } else { 6 };
        for i in 0..=n {
            let a = a0 + std::f32::consts::FRAC_PI_2 * i as f32 / n as f32;
            v.push(ctr + vec2(a.cos(), a.sin()) * rad);
        }
    }
    v
}

fn rotate(pts: &mut [Pos2], about: Pos2, deg: f32) {
    let (s, c) = deg.to_radians().sin_cos();
    for q in pts {
        let d = *q - about;
        *q = about + vec2(d.x * c - d.y * s, d.x * s + d.y * c);
    }
}

impl<'a> G<'a> {
    pub fn new(p: &'a Painter, o: Pos2, u: f32) -> Self {
        G { p, o, u }
    }
    pub fn at(&self, x: f32, y: f32) -> Pos2 {
        pos2(self.o.x + x * self.u, self.o.y + y * self.u)
    }
    pub fn rect(&self, x: f32, y: f32, w: f32, h: f32) -> Rect {
        Rect::from_min_size(self.at(x, y), vec2(w * self.u, h * self.u))
    }
    pub fn rect_of(&self, r: &[f32; 4]) -> Rect {
        self.rect(r[0], r[1], r[2], r[3])
    }
    fn cr(&self, r: f32) -> CornerRadius {
        CornerRadius::same((r * self.u).round().clamp(0.0, 255.0) as u8)
    }
    /// A rounded box.
    pub fn bx(&self, x: f32, y: f32, w: f32, h: f32, r: f32, fill: Color32) {
        self.p.rect_filled(self.rect(x, y, w, h), self.cr(r), fill);
    }
    pub fn dot(&self, cx: f32, cy: f32, r: f32, fill: Color32) {
        self.p.circle_filled(self.at(cx, cy), r * self.u, fill);
    }
    pub fn ring(&self, cx: f32, cy: f32, r: f32, stroke: Color32, lw: f32) {
        self.p.circle_stroke(self.at(cx, cy), (r - lw * 0.5).max(0.0) * self.u, Stroke::new((lw * self.u).max(0.5), stroke));
    }
    pub fn poly(&self, pts: &[(f32, f32)], fill: Color32) {
        self.p.add(Shape::convex_polygon(pts.iter().map(|&(x, y)| self.at(x, y)).collect(), fill, Stroke::NONE));
    }
    /// A line of segments through grid points, round-ended.
    pub fn path(&self, pts: &[(f32, f32)], color: Color32, lw: f32) {
        self.p.add(Shape::line(pts.iter().map(|&(x, y)| self.at(x, y)).collect(), Stroke::new((lw * self.u).max(0.8), color)));
    }
    /// A rounded polygon with its own radius per corner, optionally rotated `deg` clockwise about its centre.
    pub fn rrect(&self, r: Rect, radii: [f32; 4], deg: f32, fill: Color32, stroke: Stroke) {
        let mut pts = round_pts(r, radii.map(|v| v * self.u));
        if deg != 0.0 {
            rotate(&mut pts, r.center(), deg);
        }
        self.p.add(Shape::convex_polygon(pts, fill, stroke));
    }
    /// A capsule (pill) centred on a grid point.
    pub fn pill(&self, cx: f32, cy: f32, w: f32, h: f32, deg: f32, fill: Color32, stroke: Stroke) {
        let r = Rect::from_center_size(self.at(cx, cy), vec2(w * self.u, h * self.u));
        self.rrect(r, [h * 0.5; 4], deg, fill, stroke);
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
    /// `G.sheen`: soft shading over a moulded part.
    pub fn sheen(&self, x: f32, y: f32, w: f32, h: f32, r: f32) {
        self.gradient(self.rect(x, y, w, h), [r; 4], &SHEEN);
    }
    pub fn cross(&self, cx: f32, cy: f32, arm: f32, fill: Color32) {
        self.bx(cx - arm, cy - arm * 0.39, arm * 2.0, arm * 0.78, 0.8, fill);
        self.bx(cx - arm * 0.39, cy - arm, arm * 0.78, arm * 2.0, 0.8, fill);
    }
    pub fn edge(&self) -> f32 {
        (0.4 * self.u).max(0.5)
    }
}

/// Points of a quadratic curve, for a controller cable.
pub fn quad(a: (f32, f32), c: (f32, f32), b: (f32, f32), n: usize) -> Vec<(f32, f32)> {
    (0..=n)
        .map(|i| {
            let t = i as f32 / n as f32;
            let k = 1.0 - t;
            (k * k * a.0 + 2.0 * k * t * c.0 + t * t * b.0, k * k * a.1 + 2.0 * k * t * c.1 + t * t * b.1)
        })
        .collect()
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
    fn round_outline_stays_in_its_rect() {
        let r = Rect::from_min_size(pos2(10.0, 20.0), vec2(40.0, 30.0));
        for c in [[0.0; 4], [5.0, 5.0, 20.0, 5.0], [100.0; 4]] {
            for q in round_pts(r, c) {
                assert!(r.expand(0.01).contains(q), "{c:?} {q:?}");
            }
        }
    }

    #[test]
    fn gradient_stops_interpolate() {
        let a = stop_color(&SHEEN, 0.0);
        let mid = stop_color(&SHEEN, 0.5);
        let b = stop_color(&SHEEN, 1.0);
        assert!(a.a() > 30 && mid.a() == 0 && b.a() > 40);
    }

    #[test]
    fn cable_curve_ends_where_asked() {
        let q = quad((16.0, 138.0), (30.0, 160.0), (29.0, 145.0), 8);
        assert_eq!(q.first(), Some(&(16.0, 138.0)));
        let l = q.last().unwrap();
        assert!((l.0 - 29.0).abs() < 1e-4 && (l.1 - 145.0).abs() < 1e-4);
    }
}
