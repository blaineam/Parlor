// SPDX-License-Identifier: AGPL-3.0-or-later
//! The wall's drawn pieces. For every non-handheld system that is a television of the right years carrying the cover, the console itself
//! and its controller, cable and all; the handhelds (`handheld.rs`) are painted here too. The drawings are data in the cabinet's
//! 100 x 168 grid, made by `scripts/console-art/gen.py` (shapes measured from real hardware, sources in `docs/CONSOLE-SHAPES.md`) and shared with the Apple app
//! through `data/console-art.json`. Shapes, layouts and colours follow the real machines; there are no logos and no wordmarks.
use crate::grid::{white, CLEAR, G};
use crate::theme::alpha;
use crate::looks::{self, Era, Kind};
use crate::ui_kit::cover_tile;
use eframe::egui::{
    epaint::{Vertex, WHITE_UV},
    pos2, vec2, Color32, CornerRadius, Mesh, Painter, Pos2, Rect, Shape, Stroke, TextureId,
};
use std::{collections::HashMap, sync::OnceLock};

const JSON: &str = include_str!("../../../data/console-art.json");

/// One console body per real console family.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Form {
    /// Grey top-loader box: a hinged front door, two pad ports, power and reset.
    FrontLoader,
    /// Soft rounded box with a recessed slot, three buttons and two ports.
    SoftBox,
    /// Three-lobed wedge with a top cartridge slot and four front ports.
    TripleLobe,
    /// Slab with a round disc lid on top and ports and buttons down the front.
    DiscDeck,
    /// Black round-shouldered box with a ring round the slot, sliders and two ports.
    RoundTop,
    /// Chamfered black wedge with a top slot, a card slot and a colour band.
    Wedge,
    /// Small boxy console with two port bays and a slot.
    CompactBox,
    /// Black body with a ridged top, a panel front and a row of switches.
    WoodSide,
    /// Wide slab, a big top slot, four ports in a row.
    WideSlab,
    /// A computer: slot bay above a full key grid.
    KeyboardComputer,
    /// Black slab with thin silver trim, a panel and four switches.
    BlackSlab,
    /// Tiny pale box with a card slot, small footprint.
    Card,
    /// Chunky glossy black tower with vent lines.
    Tower,
    /// Black body with a lobe at each end and a round centre.
    Winged,
    /// A visor on a tripod stand.
    Visor,
    /// A hobbyist's keypad board.
    HexBoard,
    /// An open circuit board with chips and two ports.
    CircuitBoard,
    /// A keyboard under a monitor window.
    Browser,
}

#[cfg(test)]
pub const ALL: [Form; 18] = [
    Form::FrontLoader,
    Form::SoftBox,
    Form::TripleLobe,
    Form::DiscDeck,
    Form::RoundTop,
    Form::Wedge,
    Form::CompactBox,
    Form::WoodSide,
    Form::WideSlab,
    Form::KeyboardComputer,
    Form::BlackSlab,
    Form::Card,
    Form::Tower,
    Form::Winged,
    Form::Visor,
    Form::HexBoard,
    Form::CircuitBoard,
    Form::Browser,
];

impl Form {
    /// Explicit shapes for every shipped system; anything new falls back by media (a disc: the deck) or era.
    pub fn of(look: &looks::Look) -> Form {
        match look.id.as_str() {
            "nes" => Form::FrontLoader,
            "snes" => Form::SoftBox,
            "n64" => Form::TripleLobe,
            "psx" => Form::DiscDeck,
            "genesis" => Form::RoundTop,
            "sms" => Form::Wedge,
            "sg1000" => Form::CompactBox,
            "atari2600" => Form::WoodSide,
            "atari5200" => Form::WideSlab,
            "atari800" => Form::KeyboardComputer,
            "atari7800" => Form::BlackSlab,
            "pce" => Form::Card,
            "supergrafx" => Form::Tower,
            "jaguar" => Form::Winged,
            "vb" => Form::Visor,
            "chip8" => Form::HexBoard,
            "uzebox" => Form::CircuitBoard,
            "flash" => Form::Browser,
            _ => {
                if look.era == Era::Web {
                    Form::Browser
                } else if look.media.kind == Kind::Disc {
                    Form::DiscDeck
                } else if look.era == Era::Bit8 {
                    Form::FrontLoader
                } else {
                    Form::SoftBox
                }
            }
        }
    }

    /// The system whose drawing this body uses in `data/console-art.json`.
    pub fn art_id(self) -> &'static str {
        match self {
            Form::FrontLoader => "nes",
            Form::SoftBox => "snes",
            Form::TripleLobe => "n64",
            Form::DiscDeck => "psx",
            Form::RoundTop => "genesis",
            Form::Wedge => "sms",
            Form::CompactBox => "sg1000",
            Form::WoodSide => "atari2600",
            Form::WideSlab => "atari5200",
            Form::KeyboardComputer => "atari800",
            Form::BlackSlab => "atari7800",
            Form::Card => "pce",
            Form::Tower => "supergrafx",
            Form::Winged => "jaguar",
            Form::Visor => "vb",
            Form::HexBoard => "chip8",
            Form::CircuitBoard => "uzebox",
            Form::Browser => "flash",
        }
    }
}

/// One outline of a part, flattened to points in the grid.
struct Outline {
    pts: Vec<(f32, f32)>,
    closed: bool,
    convex: bool,
    /// Triangles for a filled outline that is concave or shaded.
    tris: Vec<[u32; 3]>,
}

struct Part {
    outlines: Vec<Outline>,
    top: Color32,
    /// The lower end of a top-to-bottom gradient; None for a flat fill or a stroke.
    bottom: Option<Color32>,
    /// A stroke this wide (grid units); None for a fill.
    stroke: Option<f32>,
    y0: f32,
    y1: f32,
}

/// One piece: two layers of plain paths with the picture between them.
pub struct Art {
    back: Vec<Part>,
    front: Vec<Part>,
    /// `x, y, w, h` of the picture in the grid.
    pub screen: [f32; 4],
    pub radius: f32,
}

impl Art {
    /// `x0, y0, x1, y1` of everything drawn.
    pub fn extent(&self) -> [f32; 4] {
        [&self.back, &self.front].into_iter().filter_map(|l| extent(l)).reduce(|a, b| [a[0].min(b[0]), a[1].min(b[1]), a[2].max(b[2]), a[3].max(b[3])]).unwrap_or_default()
    }
    pub fn width(&self) -> f32 {
        self.extent()[2] - self.extent()[0]
    }
}

fn arts() -> &'static HashMap<String, Art> {
    static A: OnceLock<HashMap<String, Art>> = OnceLock::new();
    A.get_or_init(|| parse(JSON).expect("data/console-art.json parses"))
}

/// The drawing of a console or handheld by its `art_id`.
pub fn art(id: &str) -> &'static Art {
    &arts()[id]
}

fn parse(json: &str) -> Option<HashMap<String, Art>> {
    let doc: serde_json::Value = serde_json::from_str(json).ok()?;
    doc.as_object()?
        .iter()
        .map(|(id, d)| {
            let s: Vec<f32> = d["screen"].as_array()?.iter().filter_map(|v| v.as_f64().map(|v| v as f32)).collect();
            let layer = |k: &str| -> Option<Vec<Part>> { d[k].as_array()?.iter().map(part).collect() };
            Some((id.clone(), Art { back: layer("back")?, front: layer("front")?, screen: s.try_into().ok()?, radius: d["radius"].as_f64()? as f32 }))
        })
        .collect()
}

/// `[path, colour]`, `[path, top, bottom]` or, with a number last, `[path, colour, line width]`.
fn part(v: &serde_json::Value) -> Option<Part> {
    let stroke = v.get(2).and_then(|w| w.as_f64()).map(|w| w as f32);
    let bottom = v.get(2).and_then(|c| c.as_str()).map(rgba);
    let mut outlines = flatten(v.get(0)?.as_str()?);
    if stroke.is_none() {
        for o in &mut outlines {
            o.convex = is_convex(&o.pts);
            if bottom.is_some() || !o.convex {
                o.tris = triangulate(&o.pts);
            }
        }
    }
    let ys = || outlines.iter().flat_map(|o| o.pts.iter().map(|p| p.1));
    let (y0, y1) = (ys().fold(f32::MAX, f32::min), ys().fold(f32::MIN, f32::max));
    Some(Part { top: rgba(v.get(1)?.as_str()?), bottom, stroke, y0, y1, outlines })
}

/// `#RRGGBB` or `#RRGGBBAA`.
fn rgba(s: &str) -> Color32 {
    let v = u32::from_str_radix(s.trim_start_matches('#'), 16).unwrap_or(0);
    let v = if s.len() > 7 { v } else { v << 8 | 255 };
    Color32::from_rgba_unmultiplied((v >> 24) as u8, (v >> 16) as u8, (v >> 8) as u8, v as u8)
}

/// Absolute `M`, `L`, `C`, `Z`, and `E cx cy rx ry` for an upright ellipse, as points.
fn flatten(d: &str) -> Vec<Outline> {
    let mut out: Vec<Outline> = Vec::new();
    let open = |pts| Outline { pts, closed: false, convex: false, tris: Vec::new() };
    let mut rest = d;
    while let Some(cmd) = rest.chars().next() {
        let end = rest[1..].find(|c: char| c.is_ascii_alphabetic()).map_or(rest.len(), |i| i + 1);
        let n: Vec<f32> = rest[1..end].split(' ').filter_map(|t| t.parse().ok()).collect();
        rest = &rest[end..];
        match (cmd, n.as_slice()) {
            ('M', &[x, y]) => out.push(open(vec![(x, y)])),
            ('L', &[x, y]) => {
                if let Some(o) = out.last_mut() {
                    o.pts.push((x, y));
                }
            }
            ('C', &[ax, ay, bx, by, x, y]) => {
                if let Some(o) = out.last_mut() {
                    let (px, py) = *o.pts.last().unwrap_or(&(x, y));
                    let steps = if (x - px).abs() + (y - py).abs() > 6.0 { 12 } else { 6 };
                    for i in 1..=steps {
                        let t = i as f32 / steps as f32;
                        let k = 1.0 - t;
                        let f = |a: f32, b: f32, c: f32, e: f32| k * k * k * a + 3.0 * k * k * t * b + 3.0 * k * t * t * c + t * t * t * e;
                        o.pts.push((f(px, ax, bx, x), f(py, ay, by, y)));
                    }
                }
            }
            ('E', &[cx, cy, rx, ry]) => {
                let n = if rx.max(ry) < 1.0 { 12 } else { 32 };
                let mut o = open(
                    (0..n)
                        .map(|i| {
                            let a = std::f32::consts::TAU * i as f32 / n as f32;
                            (cx + rx * a.cos(), cy + ry * a.sin())
                        })
                        .collect(),
                );
                o.closed = true;
                out.push(o);
            }
            ('Z', _) => {
                if let Some(o) = out.last_mut() {
                    o.closed = true;
                }
            }
            _ => {}
        }
    }
    for o in &mut out {
        o.pts.dedup_by(|a, b| (a.0 - b.0).abs() < 1e-3 && (a.1 - b.1).abs() < 1e-3);
        if o.closed && o.pts.len() > 3 {
            let (a, b) = (o.pts[0], o.pts[o.pts.len() - 1]);
            if (a.0 - b.0).abs() < 1e-3 && (a.1 - b.1).abs() < 1e-3 {
                o.pts.pop();
            }
        }
    }
    out
}

fn turn(a: (f32, f32), b: (f32, f32), c: (f32, f32)) -> f32 {
    (b.0 - a.0) * (c.1 - b.1) - (b.1 - a.1) * (c.0 - b.0)
}

fn is_convex(p: &[(f32, f32)]) -> bool {
    let n = p.len();
    let t = |i: usize| turn(p[i], p[(i + 1) % n], p[(i + 2) % n]);
    n < 4 || (0..n).all(|i| t(i) >= -1e-4) || (0..n).all(|i| t(i) <= 1e-4)
}

/// Ear clipping: the drawings are simple outlines of at most a couple of hundred points, cut once when the art is first used.
fn triangulate(p: &[(f32, f32)]) -> Vec<[u32; 3]> {
    let mut idx: Vec<usize> = (0..p.len()).collect();
    let area: f32 = (0..p.len())
        .map(|i| {
            let (a, b) = (p[i], p[(i + 1) % p.len()]);
            a.0 * b.1 - b.0 * a.1
        })
        .sum();
    if area < 0.0 {
        idx.reverse();
    }
    let mut out = Vec::new();
    while idx.len() > 3 {
        let n = idx.len();
        let ear = (0..n).find(|&i| {
            let (a, b, c) = (p[idx[(i + n - 1) % n]], p[idx[i]], p[idx[(i + 1) % n]]);
            turn(a, b, c) > 1e-7
                && !idx.iter().any(|&k| {
                    let q = p[k];
                    q != a && q != b && q != c && turn(a, b, q) >= 0.0 && turn(b, c, q) >= 0.0 && turn(c, a, q) >= 0.0
                })
        });
        // Only straight or doubled points left: drop one, it covers nothing.
        let i = ear.unwrap_or_else(|| (0..n).min_by(|&i, &j| flatness(p, &idx, i).total_cmp(&flatness(p, &idx, j))).unwrap_or(0));
        if ear.is_some() {
            out.push([idx[(i + n - 1) % n] as u32, idx[i] as u32, idx[(i + 1) % n] as u32]);
        }
        idx.remove(i);
    }
    if idx.len() == 3 {
        out.push([idx[0] as u32, idx[1] as u32, idx[2] as u32]);
    }
    out
}

fn flatness(p: &[(f32, f32)], idx: &[usize], i: usize) -> f32 {
    let n = idx.len();
    turn(p[idx[(i + n - 1) % n]], p[idx[i]], p[idx[(i + 1) % n]]).abs()
}

fn paint_layer(g: &G, parts: &[Part]) {
    for part in parts {
        for o in &part.outlines {
            let pts: Vec<Pos2> = o.pts.iter().map(|&(x, y)| g.at(x, y)).collect();
            if let Some(w) = part.stroke {
                // Thin outlines fade out rather than swallow a small tile.
                let st = Stroke::new((w * g.u).max(0.4), part.top);
                g.p.add(if o.closed { Shape::closed_line(pts, st) } else { Shape::line(pts, st) });
            } else if o.tris.is_empty() {
                g.p.add(Shape::convex_polygon(pts, part.top, Stroke::NONE));
            } else {
                let mut m = Mesh::default();
                let span = (part.y1 - part.y0).max(1e-3);
                for (q, &(_, y)) in pts.iter().zip(&o.pts) {
                    let color = part.bottom.map_or(part.top, |b| part.top.lerp_to_gamma(b, ((y - part.y0) / span).clamp(0.0, 1.0)));
                    m.vertices.push(Vertex { pos: *q, uv: WHITE_UV, color });
                }
                m.indices = o.tris.iter().flatten().copied().collect();
                g.p.add(Shape::mesh(m));
                if part.bottom.is_none() && part.top.a() == 255 {
                    g.p.add(Shape::closed_line(pts, Stroke::new(0.6, part.top)));
                }
            }
        }
    }
}

/// `x0, y0, x1, y1` of a layer.
fn extent(parts: &[Part]) -> Option<[f32; 4]> {
    extent_of(parts.iter().flat_map(|p| &p.outlines).flat_map(|o| &o.pts))
}

fn extent_of<'a>(pts: impl IntoIterator<Item = &'a (f32, f32)>) -> Option<[f32; 4]> {
    let mut b: Option<[f32; 4]> = None;
    for &(x, y) in pts {
        let q = b.get_or_insert([x, y, x, y]);
        *q = [q[0].min(x), q[1].min(y), q[2].max(x), q[3].max(y)];
    }
    b
}

/// Where the cover lands in a wall cell whose top-left is `cell.min`: the picture rectangle.
pub fn screen_rect(art: &Art, cell: Rect) -> Rect {
    let (u, s) = (cell.width() / 100.0, art.screen);
    Rect::from_min_size(pos2(cell.min.x + s[0] * u, cell.min.y + s[1] * u), vec2(s[2] * u, s[3] * u))
}

/// Paints a console set or a handheld inside `cell` (a wall cell with the cabinet's aspect). Returns its bounds for the focus ring.
pub fn paint_art(p: &Painter, cell: Rect, a: &Art, accent: Color32, cover: Option<(TextureId, [f32; 2])>, title: &str, lit: bool) -> Rect {
    let g = G::new(p, cell.min, cell.width() / 100.0);
    if lit {
        // The glow follows the machine: faint, growing outlines of its big parts, painted under them.
        let big = |o: &&Outline| extent_of(&o.pts).is_some_and(|b| (b[2] - b[0]) * (b[3] - b[1]) > 250.0);
        for o in [&a.back, &a.front].into_iter().flatten().filter(|q| q.stroke.is_none() && q.top.a() == 255).flat_map(|q| &q.outlines).filter(big) {
            let pts: Vec<Pos2> = o.pts.iter().map(|&(x, y)| g.at(x, y)).collect();
            for (w, k) in [(9.0, 0.05), (5.5, 0.08), (2.5, 0.16)] {
                p.add(Shape::closed_line(pts.clone(), Stroke::new(w * g.u, alpha(accent, k))));
            }
        }
    }
    paint_layer(&g, &a.back);
    let screen = screen_rect(a, cell);
    p.rect_filled(screen, CornerRadius::same((a.radius * g.u).round().clamp(0.0, 255.0) as u8), Color32::BLACK);
    cover_tile(p, screen, cover, title, accent, a.radius * g.u, false);
    g.gradient(screen, [a.radius; 4], &[(0.0, white(0.14)), (0.55, CLEAR)]);
    paint_layer(&g, &a.front);
    let [x0, y0, x1, y1] = a.extent();
    Rect::from_min_max(g.at(x0, y0), g.at(x1, y1))
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::HashSet;

    /// Each shipped console gets its own body: no two systems share a silhouette.
    #[test]
    fn every_shipped_console_has_its_own_body() {
        let consoles: Vec<_> = looks::all().iter().filter(|l| l.era != Era::Handheld).collect();
        let forms: Vec<Form> = consoles.iter().map(|l| Form::of(l)).collect();
        let set: HashSet<Form> = forms.iter().copied().collect();
        assert_eq!(set.len(), forms.len(), "every console has a body of its own");
        assert_eq!(set.len(), ALL.len(), "all 18 forms are used");
        let by = |id: &str| Form::of(looks::all().iter().find(|l| l.id == id).unwrap());
        assert_eq!(by("nes"), Form::FrontLoader);
        assert_eq!(by("n64"), Form::TripleLobe);
        assert_eq!(by("vb"), Form::Visor);
        assert_eq!(by("flash"), Form::Browser);
        assert_eq!(by("atari800"), Form::KeyboardComputer);
    }

    #[test]
    fn new_systems_fall_back_by_media_and_era_never_to_the_cabinet() {
        let mut disc = looks::look("psx").clone();
        disc.id = "newdisc".into();
        assert_eq!(Form::of(&disc), Form::DiscDeck);
        let mut web = looks::look("flash").clone();
        web.id = "newweb".into();
        assert_eq!(Form::of(&web), Form::Browser);
        let mut old = looks::look("nes").clone();
        old.id = "newcart".into();
        assert_eq!(Form::of(&old), Form::FrontLoader);
    }

    /// Every body has a drawing (and every drawing a body) that stands in the wall cell, on the floor line, with the picture inside it.
    #[test]
    fn the_drawings_fit_the_wall_cell() {
        let ids: HashSet<&str> = ALL.iter().map(|f| f.art_id()).chain(crate::handheld::Form::ALL.iter().map(|f| f.art_id())).collect();
        assert_eq!(ids, arts().keys().map(String::as_str).collect());
        assert!((168.0 - 100.0 / crate::cabinet::ASPECT).abs() < 0.01);
        for (f, a) in arts() {
            let all = a.extent();
            assert!(all[0] >= -1.0 && all[1] >= -1.0 && all[2] <= 101.0 && all[3] <= 169.0, "{f:?} {all:?}");
            assert!(all[3] >= 160.0, "{f:?} floats at {}", all[3]);
            let s = a.screen;
            assert!(s[0] >= 0.0 && s[1] >= 0.0 && s[0] + s[2] <= 100.0 && s[1] + s[3] <= 168.0, "{f:?}");
            assert!(s[2] / s[3] >= 1.0, "{f:?} an upright picture");
        }
    }

    /// Nothing solid in the front layer covers the picture: only the light on the glass does.
    #[test]
    fn the_picture_stays_clear() {
        for (f, a) in arts() {
            let s = a.screen;
            for q in &a.front {
                let e = extent(std::slice::from_ref(q)).unwrap();
                let over = e[0] < s[0] + s[2] && s[0] < e[2] && e[1] < s[1] + s[3] - 0.4 && s[1] + 0.4 < e[3];
                assert!(!over || q.top.a() < 90, "{f:?} {e:?} on the picture {s:?}");
            }
        }
    }

    /// The triangles of every filled outline cover exactly its area, so no part is drawn with a hole or a spill.
    #[test]
    fn outlines_are_cut_into_their_own_area() {
        let area = |p: &[(f32, f32)]| (0..p.len()).map(|i| p[i].0 * p[(i + 1) % p.len()].1 - p[(i + 1) % p.len()].0 * p[i].1).sum::<f32>().abs() / 2.0;
        for (f, a) in arts() {
            for o in a.back.iter().chain(&a.front).flat_map(|q| &q.outlines).filter(|o| !o.tris.is_empty()) {
                let cut: f32 = o.tris.iter().map(|t| area(&t.map(|i| o.pts[i as usize]))).sum();
                let whole = area(&o.pts);
                assert!((cut - whole).abs() <= whole * 0.02 + 0.02, "{f:?} {cut} of {whole}");
            }
        }
    }

    /// The set scales: the picture moves and grows with the cell, so the same drawing is right at any window size.
    #[test]
    fn the_picture_scales_with_the_cell() {
        for (f, a) in arts() {
            let small = screen_rect(a, Rect::from_min_size(pos2(5.0, 7.0), vec2(80.0, 80.0 * 1.68)));
            let big = screen_rect(a, Rect::from_min_size(pos2(40.0, 50.0), vec2(320.0, 320.0 * 1.68)));
            assert!((big.width() / small.width() - 4.0).abs() < 1e-3, "{f:?}");
            assert!((small.width() - a.screen[2] * 0.8).abs() < 1e-3);
            assert!(big.min.x >= 40.0 && big.max.x <= 360.0 && big.max.y <= 50.0 + 320.0 * 1.68 + 1e-2, "{f:?}");
        }
    }
}
