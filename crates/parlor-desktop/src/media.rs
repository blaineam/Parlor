// SPDX-License-Identifier: AGPL-3.0-or-later
//! A game's media drawn as an original object: era-accurate proportion from `data/system-looks.json`, the system's colour story
//! and material, and the game's own cover printed on the label (docs/SYSTEMS-UX.md). Cartridges, cards, discs and caddies; the
//! outlines are the traced vertex tables in `media_geom.rs`. No logos, no lettering from anyone else, no console silhouettes.
use crate::looks::{Kind, Look};
use crate::media_geom;
use crate::theme::{alpha, hex, tone};
use eframe::egui::{epaint::Vertex, pos2, vec2, Color32, FontId, Mesh, Painter, Pos2, Rect, Shape, Stroke, TextureId};

type V = (f32, f32, f32);

/// Rounds each vertex with its radius (a quadratic curve through the corner) and returns the closed outline.
fn rounded(points: &[(Pos2, f32)]) -> Vec<Pos2> {
    let n = points.len();
    let mut out = Vec::with_capacity(n * 6);
    for i in 0..n {
        let (p1, r) = points[i];
        let p0 = points[(i + n - 1) % n].0;
        let p2 = points[(i + 1) % n].0;
        let (a, b) = (p0 - p1, p2 - p1);
        let (la, lb) = (a.length().max(1e-4), b.length().max(1e-4));
        let d = r.min(la * 0.5).min(lb * 0.5);
        if d < 0.35 {
            out.push(p1);
            continue;
        }
        let (s, e) = (p1 + a / la * d, p1 + b / lb * d);
        for k in 0..=5 {
            let t = k as f32 / 5.0;
            let q = (1.0 - t) * (1.0 - t) * s.to_vec2() + 2.0 * (1.0 - t) * t * p1.to_vec2() + t * t * e.to_vec2();
            out.push(q.to_pos2());
        }
    }
    out
}

fn area(p: &[Pos2]) -> f32 {
    (0..p.len()).map(|i| p[i].x * p[(i + 1) % p.len()].y - p[(i + 1) % p.len()].x * p[i].y).sum::<f32>() * 0.5
}

fn in_tri(p: Pos2, a: Pos2, b: Pos2, c: Pos2) -> bool {
    let s = |p1: Pos2, p2: Pos2, p3: Pos2| (p1.x - p3.x) * (p2.y - p3.y) - (p2.x - p3.x) * (p1.y - p3.y);
    let (d1, d2, d3) = (s(p, a, b), s(p, b, c), s(p, c, a));
    !((d1 < 0.0 || d2 < 0.0 || d3 < 0.0) && (d1 > 0.0 || d2 > 0.0 || d3 > 0.0))
}

/// Ear clipping for a simple (possibly concave) polygon.
fn triangulate(poly: &[Pos2]) -> Vec<[usize; 3]> {
    let n = poly.len();
    let mut idx: Vec<usize> = (0..n).collect();
    if area(poly) < 0.0 {
        idx.reverse();
    }
    let mut tris = vec![];
    let mut guard = 0;
    while idx.len() > 3 && guard < 4000 {
        guard += 1;
        let m = idx.len();
        let mut clipped = false;
        for i in 0..m {
            let (ia, ib, ic) = (idx[(i + m - 1) % m], idx[i], idx[(i + 1) % m]);
            let (a, b, c) = (poly[ia], poly[ib], poly[ic]);
            if (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x) < -1e-6 {
                continue; // reflex (collinear points are clipped as flat triangles)
            }
            if idx.iter().any(|&k| k != ia && k != ib && k != ic && in_tri(poly[k], a, b, c)) {
                continue;
            }
            tris.push([ia, ib, ic]);
            idx.remove(i);
            clipped = true;
            break;
        }
        if !clipped {
            break;
        }
    }
    if idx.len() == 3 {
        tris.push([idx[0], idx[1], idx[2]]);
    }
    tris
}

/// Fills a polygon with a vertical three-stop gradient (top, middle, bottom).
fn fill_gradient(p: &Painter, poly: &[Pos2], rect: Rect, top: Color32, mid: Color32, bottom: Color32) {
    let mut mesh = Mesh::default();
    for &q in poly {
        let t = ((q.y - rect.top()) / rect.height().max(1.0)).clamp(0.0, 1.0);
        let c = if t < 0.5 { lerp(top, mid, t * 2.0) } else { lerp(mid, bottom, (t - 0.5) * 2.0) };
        mesh.vertices.push(Vertex { pos: q, uv: eframe::egui::epaint::WHITE_UV, color: c });
    }
    for t in triangulate(poly) {
        mesh.indices.extend(t.iter().map(|&i| i as u32));
    }
    p.add(Shape::mesh(mesh));
}

fn lerp(a: Color32, b: Color32, t: f32) -> Color32 {
    let m = |x: u8, y: u8| (x as f32 + (y as f32 - x as f32) * t) as u8;
    Color32::from_rgba_unmultiplied(m(a.r(), b.r()), m(a.g(), b.g()), m(a.b(), b.b()), m(a.a(), b.a()))
}

/// The body outline in the rect: the named silhouette, else a rounded polygon with the shoulders and one cut corner.
pub fn body_outline(look: &Look, r: Rect) -> Vec<Pos2> {
    let spec = &look.media;
    if let Some(o) = spec.outline.as_deref() {
        if let (Some(vs), Some((w, h))) = (media_geom::vertices(o), media_geom::size_mm(o)) {
            let (sx, sy) = (r.width() / w, r.height() / h);
            let pts: Vec<(Pos2, f32)> = vs.iter().map(|&(x, y, rad): &V| (pos2(r.left() + x * sx, r.top() + y * sy), rad * sx.min(sy))).collect();
            return rounded(&pts);
        }
    }
    let (w, h) = (r.width(), r.height());
    let (s, n) = (spec.shoulder * w, 0.17 * w.min(h));
    let mut pts: Vec<Pos2> = vec![];
    match spec.notch.as_str() {
        "topLeft" => pts.extend([pos2(0.0, n), pos2(n, 0.0)]),
        _ if s > 0.0 => pts.extend([pos2(0.0, s), pos2(s, 0.0)]),
        _ => pts.push(pos2(0.0, 0.0)),
    }
    match spec.notch.as_str() {
        "topRight" => pts.extend([pos2(w - n, 0.0), pos2(w, n)]),
        _ if s > 0.0 => pts.extend([pos2(w - s, 0.0), pos2(w, s)]),
        _ => pts.push(pos2(w, 0.0)),
    }
    pts.extend([pos2(w, h), pos2(0.0, h)]);
    let rad = w.min(h) * 0.05;
    rounded(&pts.iter().map(|p| (r.min + p.to_vec2(), rad)).collect::<Vec<_>>())
}

fn label_radius(outline: Option<&str>, w: f32) -> f32 {
    w * match outline {
        Some("snes") | Some("n64") => 0.03,
        Some("sms") | Some("pce") | Some("lynx") | Some("ds") => 0.025,
        Some("gg") => 0.05,
        Some(_) => 0.015,
        None => 0.02,
    }
}

/// Draws a cover (or a generated label) into `rect`, cropped to fill.
fn paint_cover(p: &Painter, rect: Rect, cover: Option<(TextureId, [f32; 2])>, title: &str, look: &Look, round: bool) {
    let plate = hex(&look.shell.plate);
    if round {
        // A circular label: a triangle fan with the cover's uv.
        let c = rect.center();
        let rad = rect.width().min(rect.height()) * 0.5;
        match cover {
            Some((tex, _)) => {
                let mut m = Mesh::with_texture(tex);
                m.vertices.push(Vertex { pos: c, uv: pos2(0.5, 0.5), color: Color32::WHITE });
                for i in 0..=40 {
                    let a = i as f32 / 40.0 * std::f32::consts::TAU;
                    let (dx, dy) = (a.cos(), a.sin());
                    m.vertices.push(Vertex { pos: c + vec2(dx, dy) * rad, uv: pos2(0.5 + dx * 0.5, 0.5 + dy * 0.5), color: Color32::WHITE });
                }
                for i in 1..=40u32 {
                    m.indices.extend([0, i, i + 1]);
                }
                p.add(Shape::mesh(m));
            }
            None => {
                p.circle_filled(c, rad, plate);
                generated(p, rect, title, look, true);
            }
        }
        return;
    }
    p.rect_filled(rect, 0.0, plate);
    match cover {
        Some((tex, size)) => {
            let (ra, rb) = (size[0] / size[1].max(1.0), rect.width() / rect.height().max(1.0));
            let uv = if ra > rb {
                let w = rb / ra;
                Rect::from_min_max(pos2((1.0 - w) * 0.5, 0.0), pos2((1.0 + w) * 0.5, 1.0))
            } else {
                let h = ra / rb;
                Rect::from_min_max(pos2(0.0, (1.0 - h) * 0.5), pos2(1.0, (1.0 + h) * 0.5))
            };
            p.image(tex, rect, uv, Color32::WHITE);
        }
        None => generated(p, rect, title, look, false),
    }
}

/// Original label art for a game without a cover: the system's plate colour, a hash-seeded arrangement of simple shapes and the
/// title. Hues skip yellow and gold.
fn generated(p: &Painter, rect: Rect, title: &str, look: &Look, round: bool) {
    const HUES: [f32; 11] = [0.00, 0.03, 0.55, 0.60, 0.66, 0.74, 0.82, 0.90, 0.47, 0.34, 0.27];
    let mut h: u32 = 5381;
    for b in title.bytes() {
        h = h.wrapping_mul(33).wrapping_add(b as u32);
    }
    let hsv = |hue: f32, s: f32, v: f32| -> Color32 { eframe::egui::ecolor::Hsva::new(hue, s, v, 1.0).into() };
    let a = hsv(HUES[(h % 11) as usize], 0.55, 0.85);
    let b = hsv(HUES[((h >> 5) % 11) as usize], 0.45, 0.55);
    let (ox, oy) = (((h >> 9) % 40) as f32 / 100.0, ((h >> 13) % 40) as f32 / 100.0);
    let p = p.with_clip_rect(rect);
    let plate = hex(&look.shell.plate);
    if !round {
        let mut m = Mesh::default();
        for (pos, c) in [(rect.left_top(), b), (rect.right_top(), b), (rect.right_bottom(), plate), (rect.left_bottom(), plate)] {
            m.vertices.push(Vertex { pos, uv: eframe::egui::epaint::WHITE_UV, color: c });
        }
        m.indices.extend([0, 1, 2, 0, 2, 3]);
        p.add(Shape::mesh(m));
    }
    let (w, ht) = (rect.width(), rect.height());
    p.circle_filled(rect.min + vec2(w * (0.3 + ox), ht * (0.28 + oy * 0.3)), w.min(ht) * 0.21, a);
    let y = rect.top() + ht * (0.5 + oy * 0.3);
    p.add(Shape::convex_polygon(
        vec![pos2(rect.left(), y + w * 0.1), pos2(rect.right(), y - w * 0.2), pos2(rect.right(), y - w * 0.2 + ht * 0.12), pos2(rect.left(), y + w * 0.1 + ht * 0.12)],
        alpha(a, 0.45),
        Stroke::NONE,
    ));
    if !title.is_empty() && !round && ht > 28.0 {
        let font = FontId::proportional((ht * 0.15).clamp(7.0, 16.0));
        let galley = p.layout(title.to_string(), font, hex(&look.shell.ink), w * 0.88);
        let pos = pos2(rect.center().x - galley.size().x * 0.5, rect.bottom() - galley.size().y - ht * 0.06);
        p.galley(pos + vec2(0.0, 1.0), galley.clone(), Color32::BLACK);
        p.galley(pos, galley, hex(&look.shell.ink));
    }
}

fn contains_hole(p: &Painter, c: Pos2, r: f32, hole: f32, color: Color32) {
    p.circle_filled(c, r * hole, color);
}

/// Paints the media object for `look` filling `rect` (the caller picks a rect with the right aspect: see `size_for`).
pub fn paint_media(p: &Painter, rect: Rect, look: &Look, cover: Option<(TextureId, [f32; 2])>, title: &str) {
    let body = hex(&look.shell.body);
    let shade = hex(&look.shell.shade);
    match look.media.kind {
        Kind::Disc => paint_disc(p, rect, look, cover, title),
        Kind::Caddy => {
            let r = rect;
            let outline = body_outline(look, r);
            // soft shadow
            let sh: Vec<Pos2> = outline.iter().map(|q| *q + vec2(0.0, r.width() * 0.025)).collect();
            p.add(Shape::convex_polygon(sh, Color32::from_black_alpha(70), Stroke::NONE));
            fill_gradient(p, &outline, r, tone(body, 0.12), body, tone(body, -0.15));
            let c = r.center();
            let d = r.width() * 0.86;
            p.circle_filled(c, d * 0.5, Color32::from_black_alpha(140));
            let disc_look = look_as_disc(look);
            paint_disc(p, Rect::from_center_size(c, vec2(r.width() * 0.80, r.width() * 0.80)), &disc_look, cover, title);
            p.circle_stroke(c, d * 0.5, Stroke::new((r.width() * 0.012).max(1.0), alpha(Color32::WHITE, 0.3)));
            p.add(Shape::closed_line(outline, Stroke::new((r.width() * 0.01).max(1.0), shade)));
        }
        Kind::Cart | Kind::Card => paint_cart(p, rect, look, cover, title, body, shade),
    }
}

fn look_as_disc(look: &Look) -> Look {
    let mut d = look.clone();
    d.media.kind = Kind::Disc;
    d.media.label = [0.14, 0.14, 0.72, 0.72];
    d.shell.body = "#C9CDD6".into();
    d.shell.shade = "#7C8392".into();
    d.shell.material = "metal".into();
    d
}

fn paint_cart(p: &Painter, rect: Rect, look: &Look, cover: Option<(TextureId, [f32; 2])>, title: &str, body: Color32, shade: Color32) {
    let spec = &look.media;
    let (w, h) = (rect.width(), rect.height());
    let outline = body_outline(look, rect);
    // shadow
    let sh: Vec<Pos2> = outline.iter().map(|q| *q + vec2(0.0, w * 0.03)).collect();
    p.add(Shape::convex_polygon(sh, Color32::from_black_alpha(80), Stroke::NONE));
    fill_gradient(p, &outline, rect, tone(body, 0.12), body, tone(body, -0.14));
    // material sheen over the upper half
    let clipped = p.with_clip_rect(rect);
    match look.shell.material.as_str() {
        "gloss" | "translucent" => {
            let a = if look.shell.material == "gloss" { 0.20 } else { 0.14 };
            let mut m = Mesh::default();
            for (pos, c) in [(rect.left_top(), alpha(Color32::WHITE, a)), (rect.right_top(), alpha(Color32::WHITE, a)), (rect.right_center(), alpha(Color32::WHITE, 0.0)), (rect.left_center(), alpha(Color32::WHITE, 0.0))] {
                m.vertices.push(Vertex { pos, uv: eframe::egui::epaint::WHITE_UV, color: c });
            }
            m.indices.extend([0, 1, 2, 0, 2, 3]);
            clipped.add(Shape::mesh(m));
        }
        _ => {}
    }
    // grip texture: ridges, a lip band or side grooves, in the same shade as the shell edge
    let line = Stroke::new((h * 0.012).max(1.0), alpha(shade, 0.95));
    match spec.grip.as_str() {
        "ridges" => {
            for i in 0..5 {
                let y = rect.top() + h * (0.075 + 0.036 * i as f32);
                clipped.line_segment([pos2(rect.left() + w * 0.12, y), pos2(rect.right() - w * 0.12, y)], line);
            }
        }
        "lip" => {
            clipped.rect_filled(Rect::from_min_size(rect.min, vec2(w, h * 0.11)), 0.0, alpha(shade, 0.55));
        }
        "grooves" => {
            for x in [rect.left() + w * 0.06, rect.right() - w * 0.06] {
                clipped.line_segment([pos2(x, rect.top() + h * 0.5), pos2(x, rect.bottom() - h * 0.1)], Stroke::new((w * 0.03).max(1.5), alpha(shade, 0.9)));
            }
        }
        _ => {}
    }
    if spec.outline.is_none() {
        // the neutral card shows its edge connector
        clipped.rect_filled(Rect::from_min_max(pos2(rect.left(), rect.bottom() - h * 0.075), rect.right_bottom()), 0.0, Color32::from_black_alpha(130));
    }
    // label
    let l = spec.label;
    let lr = Rect::from_min_size(rect.min + vec2(w * l[0], h * l[1]), vec2(w * l[2], h * l[3]));
    let rad = label_radius(spec.outline.as_deref(), w);
    paint_cover(p, lr, cover, title, look, false);
    p.rect_stroke(lr, rad, Stroke::new((w * 0.008).max(1.0), Color32::from_black_alpha(100)), eframe::egui::StrokeKind::Inside);
    // moulded edge: a lit rim along the top, a shaded one along the bottom
    p.add(Shape::closed_line(outline.clone(), Stroke::new((w * 0.016).max(1.0), alpha(Color32::WHITE, 0.16))));
    p.add(Shape::closed_line(outline, Stroke::new((w * 0.008).max(1.0), shade)));
}

fn paint_disc(p: &Painter, rect: Rect, look: &Look, cover: Option<(TextureId, [f32; 2])>, title: &str) {
    let c = rect.center();
    let d = rect.width().min(rect.height());
    let r = d * 0.5;
    let body = hex(&look.shell.body);
    let shade = hex(&look.shell.shade);
    p.circle_filled(c + vec2(0.0, d * 0.025), r, Color32::from_black_alpha(80));
    // an angular sweep (alternating light and shade), drawn as a fan of wedges
    let stops = [body, tone(body, 0.55), body, shade, body, tone(body, 0.45), body];
    let seg = 56;
    let mut m = Mesh::default();
    m.vertices.push(Vertex { pos: c, uv: eframe::egui::epaint::WHITE_UV, color: body });
    for i in 0..=seg {
        let t = i as f32 / seg as f32;
        let a = t * std::f32::consts::TAU;
        let f = t * (stops.len() - 1) as f32;
        let (i0, fr) = (f.floor() as usize, f.fract());
        let col = lerp(stops[i0], stops[(i0 + 1).min(stops.len() - 1)], fr);
        m.vertices.push(Vertex { pos: c + vec2(a.cos(), a.sin()) * r, uv: eframe::egui::epaint::WHITE_UV, color: col });
    }
    for i in 1..=seg as u32 {
        m.indices.extend([0, i, i + 1]);
    }
    p.add(Shape::mesh(m));
    p.circle_stroke(c, r, Stroke::new((d * 0.008).max(1.0), shade));
    for i in 0..5 {
        p.circle_stroke(c, r * (0.97 - 0.024 * i as f32), Stroke::new(0.6, alpha(Color32::WHITE, 0.07)));
    }
    let l = look.media.label;
    let ld = d * l[2];
    let label = Rect::from_center_size(c, vec2(ld, ld));
    paint_cover(p, label, cover, title, look, true);
    contains_hole(p, c, ld * 0.5, 0.0625 / l[2] * 2.0 * 0.5, Color32::from_rgb(0x0B, 0x0A, 0x1A));
    // clear stacking ring around the hub and a bevelled rim
    p.circle_stroke(c, d * 0.135, Stroke::new((d * 0.012).max(1.0), alpha(Color32::WHITE, 0.35)));
    p.circle_stroke(c, r * 0.985, Stroke::new((d * 0.014).max(1.0), alpha(Color32::WHITE, 0.22)));
}

/// The size of a media object on a shelf with the given height of one cartridge: era-accurate proportion and relative size.
pub fn size_for(look: &Look, unit: f32) -> egui_vec {
    let s = look.media.size;
    let (aspect, h) = if look.media.kind == Kind::Disc || look.media.kind == Kind::Caddy { (1.0, unit * s) } else { (look.media.aspect, unit * s) };
    // keep wide objects inside a sensible width
    let w = (h * aspect).min(unit * 1.45);
    vec2(w, w / aspect)
}

#[allow(non_camel_case_types)]
pub type egui_vec = eframe::egui::Vec2;

/// A flat, single-tone silhouette that reads at 20 px (chips, sidebar): the same outline data, one colour, a plate for the label.
pub fn paint_icon(p: &Painter, center: Pos2, size: f32, look: &Look, tint: Color32) {
    let spec = &look.media;
    let plate = tone(tint, -0.55);
    match spec.kind {
        Kind::Disc => {
            p.circle_filled(center, size * 0.5, tint);
            p.circle_filled(center, size * 0.14, plate);
            p.circle_stroke(center, size * 0.31, Stroke::new(size * 0.07, plate));
        }
        _ => {
            let aspect = if spec.kind == Kind::Caddy { 1.0 } else { spec.aspect };
            let (w, h) = if aspect >= 1.0 { (size, size / aspect) } else { (size * aspect, size) };
            let r = Rect::from_center_size(center, vec2(w, h));
            let o = body_outline(look, r);
            fill_gradient(p, &o, r, tint, tint, tint);
            if spec.kind == Kind::Caddy {
                p.circle_filled(center, size * 0.33, plate);
                p.circle_filled(center, size * 0.1, tint);
            } else {
                let l = spec.label;
                let lr = Rect::from_min_size(r.min + vec2(w * l[0], h * l[1]), vec2(w * l[2], h * l[3]));
                p.rect_filled(lr, size * 0.05, plate);
                if spec.grip == "ridges" {
                    for i in 0..2 {
                        let y = r.top() + h * (0.10 + 0.08 * i as f32);
                        p.line_segment([pos2(r.left() + w * 0.2, y), pos2(r.right() - w * 0.2, y)], Stroke::new(1.0, plate));
                    }
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn every_outline_triangulates_to_its_area() {
        for l in crate::looks::all() {
            let r = Rect::from_min_size(pos2(0.0, 0.0), vec2(200.0 * l.media.aspect.min(1.0), 200.0 / l.media.aspect.max(1.0)));
            let o = body_outline(l, r);
            assert!(o.len() >= 4, "{}", l.id);
            let tris = triangulate(&o);
            assert_eq!(tris.len(), o.len() - 2, "{} triangulates fully", l.id);
            let a: f32 = tris.iter().map(|t| area(&[o[t[0]], o[t[1]], o[t[2]]]).abs()).sum();
            assert!((a - area(&o).abs()).abs() < area(&o).abs() * 0.01, "{} area", l.id);
        }
    }
    #[test]
    fn sizes_keep_the_media_proportion() {
        let nes = crate::looks::look("nes");
        let s = size_for(nes, 120.0);
        assert!((s.x / s.y - nes.media.aspect).abs() < 0.01);
    }
}
