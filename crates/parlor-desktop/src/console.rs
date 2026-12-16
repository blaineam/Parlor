// SPDX-License-Identifier: AGPL-3.0-or-later
//! The wall's piece for every non-handheld system, ported from `Apple/Parlor/Sources/Design/Console.swift` and `Core/WallPiece.swift`
//! (PR #88): a small TV carrying the cover, the console in its own recognisable shape, and its controller on the floor with a cable to
//! the front port. Painter code in the same 100 x 168 design grid as the cabinet and the handhelds, so a set is correct at any size;
//! one flat colour per part with a soft bevel; the shell colours come from `data/system-looks.json`; `lit` adds the only glow.
//! Original shapes: no logos, no maker's wordmark, no copied trade dress.
use crate::grid::{self, quad, G};
use crate::handheld::cover_glass;
use crate::looks::{self, Era, Kind};
use crate::theme::*;
use eframe::egui::{pos2, vec2, Color32, Painter, Rect, TextureId};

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

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Tv {
    /// Small chunky tube with side knobs and a rabbit-ear antenna.
    Tube8,
    /// Bigger tube with a speaker strip.
    Tube16,
    /// Late-90s flat-faced set.
    Slim,
    /// A computer monitor on a stand (web games).
    Monitor,
    /// No TV: the console is its own screen (the Virtual Boy visor).
    None,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Pad {
    Rect,
    Snes,
    Trident,
    Grips,
    Boomerang,
    Stick,
    Keypad,
    Tentacle,
    Visor,
    Mouse,
    None,
}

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

/// Vertical budget of a set on the wall cell (design grid, 168 tall): pad zone at the bottom, console above, TV on top.
pub const CELL_HEIGHT: f32 = 168.0;
pub const PAD_ZONE: f32 = 28.0;
pub const ANTENNA: f32 = 14.0;
/// The pad's box in the grid.
pub const PAD_W: f32 = 46.0;
pub const PAD_H: f32 = 24.0;
const PAD_Y: f32 = 142.0;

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

    /// Height of the console body itself in the 100-wide grid.
    pub fn height(self) -> f32 {
        match self {
            Form::FrontLoader | Form::DiscDeck | Form::RoundTop | Form::WideSlab => 36.0,
            Form::SoftBox => 32.0,
            Form::TripleLobe | Form::WoodSide | Form::Winged | Form::CircuitBoard => 38.0,
            Form::Wedge | Form::BlackSlab => 34.0,
            Form::CompactBox => 30.0,
            Form::KeyboardComputer | Form::HexBoard => 44.0,
            Form::Card => 28.0,
            Form::Tower => 40.0,
            Form::Visor => 112.0,
            Form::Browser => 22.0,
        }
    }

    pub fn tv(self) -> Tv {
        match self {
            Form::FrontLoader | Form::CompactBox | Form::WoodSide | Form::KeyboardComputer | Form::HexBoard | Form::CircuitBoard | Form::WideSlab | Form::BlackSlab | Form::Wedge => Tv::Tube8,
            Form::SoftBox | Form::RoundTop | Form::Card | Form::Tower => Tv::Tube16,
            Form::TripleLobe | Form::DiscDeck | Form::Winged => Tv::Slim,
            Form::Visor => Tv::None,
            Form::Browser => Tv::Monitor,
        }
    }

    pub fn pad(self) -> Pad {
        match self {
            Form::FrontLoader | Form::Wedge | Form::CompactBox | Form::Card | Form::Tower => Pad::Rect,
            Form::SoftBox | Form::CircuitBoard => Pad::Snes,
            Form::TripleLobe => Pad::Trident,
            Form::DiscDeck => Pad::Grips,
            Form::RoundTop => Pad::Boomerang,
            Form::WoodSide | Form::BlackSlab | Form::KeyboardComputer => Pad::Stick,
            Form::WideSlab => Pad::Keypad,
            Form::Winged => Pad::Tentacle,
            Form::Visor => Pad::Visor,
            Form::HexBoard => Pad::None,
            Form::Browser => Pad::Mouse,
        }
    }

    /// Where the pad's cable meets the console's front edge (x in the grid).
    pub fn port_x(self) -> f32 {
        match self {
            Form::FrontLoader | Form::DiscDeck => 16.0,
            Form::SoftBox => 24.0,
            Form::TripleLobe | Form::RoundTop => 22.0,
            Form::Wedge => 66.0,
            Form::CompactBox | Form::WideSlab | Form::CircuitBoard => 20.0,
            Form::BlackSlab => 18.0,
            _ => 40.0,
        }
    }

    /// Total height the set takes, top of antenna to bottom of pad.
    pub fn total_height(self) -> f32 {
        let pad = if self.pad() == Pad::None { 4.0 } else { PAD_ZONE };
        let tv = if self.tv() == Tv::None { 0.0 } else { tv_height(self.tv()) - 1.0 + headroom(self.tv()) };
        pad + self.height() + tv
    }
}

pub fn tv_height(s: Tv) -> f32 {
    match s {
        Tv::Tube8 | Tv::Tube16 => 72.0,
        Tv::Slim => 78.0,
        Tv::Monitor => 82.0,
        Tv::None => 0.0,
    }
}
/// Space above the TV that the antenna takes.
pub fn headroom(s: Tv) -> f32 {
    if s == Tv::Tube8 {
        ANTENNA
    } else {
        0.0
    }
}

/// `x, y, w, h` of the glass and of the picture on it, relative to the TV body (below its headroom).
pub struct TvGeom {
    pub glass: [f32; 4],
    pub screen: [f32; 4],
    pub screen_radius: f32,
}
pub fn tv_geom(s: Tv) -> Option<TvGeom> {
    Some(match s {
        Tv::Tube8 => TvGeom { glass: [5.0, 5.0, 76.0, 62.0], screen: [8.0, 8.0, 70.0, 56.0], screen_radius: 4.0 },
        Tv::Tube16 => TvGeom { glass: [5.0, 4.0, 90.0, 57.0], screen: [10.0, 8.0, 80.0, 49.0], screen_radius: 5.0 },
        Tv::Slim => TvGeom { glass: [3.0, 3.0, 94.0, 56.0], screen: [6.0, 6.0, 88.0, 50.0], screen_radius: 2.0 },
        Tv::Monitor => TvGeom { glass: [3.0, 3.0, 94.0, 62.0], screen: [6.0, 12.0, 88.0, 50.0], screen_radius: 2.0 },
        Tv::None => return None,
    })
}
/// The Virtual Boy's cover sits behind its eye shield, in console coordinates.
pub const VISOR_SCREEN: [f32; 4] = [12.0, 11.0, 76.0, 44.0];

/// Where each part of a set lands, in grid units relative to the set's origin. Pure data, so tests can check the geometry.
#[derive(Debug, Clone, PartialEq)]
pub struct Layout {
    pub console_top: f32,
    pub console_bottom: f32,
    /// The whole TV including the antenna headroom: `[0, y, 100, h]`.
    pub tv: Option<[f32; 4]>,
    /// The picture: where the cover (and so the emulator frame) goes.
    pub screen: [f32; 4],
    pub screen_radius: f32,
    pub console: [f32; 4],
    pub pad: Option<[f32; 4]>,
    pub pad_x: f32,
}

pub fn layout(form: Form) -> Layout {
    let has_pad = form.pad() != Pad::None;
    let console_bottom = if has_pad { 140.0 } else { 164.0 };
    let console_top = console_bottom - form.height();
    let tv_style = form.tv();
    let head = headroom(tv_style);
    let tv_y = console_top + 1.0 - tv_height(tv_style) - head;
    let (tv, screen, screen_radius) = match tv_geom(tv_style) {
        Some(t) => (Some([0.0, tv_y, 100.0, tv_height(tv_style) + head]), [t.screen[0], tv_y + head + t.screen[1], t.screen[2], t.screen[3]], t.screen_radius),
        None => (None, [VISOR_SCREEN[0], console_top + VISOR_SCREEN[1], VISOR_SCREEN[2], VISOR_SCREEN[3]], 14.0),
    };
    let pad_x = if form.port_x() < 50.0 { 6.0 } else { 48.0 };
    Layout { console_top, console_bottom, tv, screen, screen_radius, console: [0.0, console_top, 100.0, form.height()], pad: has_pad.then_some([pad_x, PAD_Y, PAD_W, PAD_H]), pad_x }
}

fn rect_in(o: eframe::egui::Pos2, u: f32, r: &[f32; 4]) -> Rect {
    Rect::from_min_size(pos2(o.x + r[0] * u, o.y + r[1] * u), vec2(r[2] * u, r[3] * u))
}

/// Where the cover lands for `form` in a wall cell whose top-left is `cell.min`: the picture rectangle.
pub fn screen_rect(form: Form, cell: Rect) -> Rect {
    rect_in(cell.min, cell.width() / 100.0, &layout(form).screen)
}

/// Paints a console set inside `cell` (a wall cell with the cabinet's aspect). Returns the set's bounds for the focus ring.
#[allow(clippy::too_many_arguments)]
pub fn paint_set(p: &Painter, cell: Rect, form: Form, look: &looks::Look, accent: Color32, cover: Option<(TextureId, [f32; 2])>, title: &str, lit: bool) -> Rect {
    let u = cell.width() / 100.0;
    let g = G::new(p, cell.min, u);
    let l = layout(form);
    let shade = hex(&look.shell.shade);
    let ink = hex(&look.shell.ink);
    let tv_style = form.tv();
    let head = headroom(tv_style);
    let top = l.tv.map(|t| t[1]).unwrap_or(l.console_top);
    let bounds = Rect::from_min_max(g.at(0.0, top.max(0.0)), g.at(100.0, if l.pad.is_some() { PAD_Y + PAD_H } else { 164.0 }));
    if lit {
        if let Some(tv) = l.tv {
            grid::glow(p, rect_in(cell.min, u, &[0.0, tv[1] + head, 100.0, tv[3] - head]), 8.0, accent, u);
        }
        grid::glow(p, rect_in(cell.min, u, &l.console), 6.0, accent, u);
    }
    if let Some(tv) = l.tv {
        let tg = G::new(p, pos2(cell.min.x, cell.min.y + tv[1] * u), u);
        paint_tv(&tg, tv_style, shade, ink, accent);
        let t = tv_geom(tv_style).expect("a tv has a screen");
        cover_glass(&g, rect_in(cell.min, u, &l.screen), t.screen_radius, cover, title, accent);
    }
    let cg = G::new(p, pos2(cell.min.x, cell.min.y + l.console_top * u), u);
    paint_console(&cg, form, look, accent);
    if form == Form::Visor {
        // the cover behind the red-tinted eye shield
        cover_glass(&g, rect_in(cell.min, u, &l.screen), 14.0, cover, title, accent);
        p.rect_filled(rect_in(cell.min, u, &l.screen), eframe::egui::CornerRadius::same((14.0 * u).round().clamp(0.0, 255.0) as u8), alpha(accent, 0.16));
    }
    if let Some(pr) = l.pad {
        let port = (form.port_x(), l.console_bottom - 2.0);
        let end = (l.pad_x + 23.0, 145.0);
        g.path(&quad(port, ((form.port_x() + l.pad_x + 23.0) / 2.0, 160.0), end, 14), alpha(shade, 0.9), 1.1);
        let pg = G::new(p, pos2(cell.min.x + pr[0] * u, cell.min.y + pr[1] * u), u);
        paint_pad(&pg, form.pad(), look, accent);
    }
    bounds
}

/// The set: casing, glass and details around the picture. `g` is placed at the TV's top (antenna included).
fn paint_tv(g: &G, style: Tv, shade: Color32, ink: Color32, accent: Color32) {
    let head = headroom(style);
    let casing = hex("#23252F");
    let glass = hex("#07060F");
    let gray = hex("#3A3D4A");
    let knob = hex("#555968");
    let blk = |a: f32| alpha(Color32::BLACK, a);
    let wht = |a: f32| alpha(Color32::WHITE, a);
    if style == Tv::Tube8 {
        // rabbit ears
        g.path(&[(46.0, 14.0), (26.0, 1.0)], shade, 1.1);
        g.path(&[(54.0, 14.0), (74.0, 1.0)], shade, 1.1);
        g.dot(26.0, 1.5, 1.5, alpha(ink, 0.8));
        g.dot(74.0, 1.5, 1.5, alpha(ink, 0.8));
        g.bx(40.0, 11.0, 20.0, 4.0, 2.0, casing);
    }
    let y = head;
    match style {
        Tv::Tube8 => {
            g.bx(0.0, y, 100.0, 72.0, 9.0, casing);
            g.sheen(0.0, y, 100.0, 72.0, 9.0);
            g.bx(5.0, y + 5.0, 76.0, 62.0, 7.0, glass);
            for ky in [17.0, 31.0] {
                g.dot(91.0, y + ky, 4.6, gray);
                g.dot(91.0, y + ky, 3.4, knob);
                g.bx(90.4, y + ky - 3.4, 1.2, 3.4, 0.5, wht(0.7));
            }
            for i in 0..4 {
                g.bx(85.0, y + 46.0 + i as f32 * 4.4, 12.0, 1.4, 0.7, blk(0.45));
            }
            g.dot(91.0, y + 63.0, 1.2, accent);
        }
        Tv::Tube16 => {
            g.bx(0.0, 0.0, 100.0, 72.0, 11.0, casing);
            g.sheen(0.0, 0.0, 100.0, 72.0, 11.0);
            g.bx(5.0, 4.0, 90.0, 57.0, 9.0, glass);
            for i in 0..8 {
                g.bx(10.0 + i as f32 * 3.4, 64.0, 1.5, 5.0, 0.7, blk(0.5));
            }
            g.dot(78.0, 66.5, 2.3, knob);
            g.dot(87.0, 66.5, 2.3, knob);
            g.dot(50.0, 66.5, 1.1, accent);
        }
        Tv::Slim => {
            g.bx(0.0, 0.0, 100.0, 67.0, 6.0, hex("#1E2028"));
            g.sheen(0.0, 0.0, 100.0, 67.0, 6.0);
            g.bx(3.0, 3.0, 94.0, 56.0, 3.0, glass);
            g.bx(3.0, 61.0, 94.0, 1.0, 0.0, alpha(accent, 0.7));
            g.dot(92.0, 64.2, 1.0, accent);
            g.bx(40.0, 67.0, 20.0, 5.0, 1.0, hex("#15161C"));
            g.bx(27.0, 72.0, 46.0, 5.0, 2.5, hex("#2A2C36"));
        }
        Tv::Monitor => {
            g.bx(0.0, 0.0, 100.0, 68.0, 6.0, hex("#1E2028"));
            g.sheen(0.0, 0.0, 100.0, 68.0, 6.0);
            g.bx(3.0, 3.0, 94.0, 62.0, 3.0, glass);
            g.bx(3.0, 3.0, 94.0, 7.0, 3.0, hex("#2E3140"));
            g.dot(8.0, 6.5, 1.3, accent);
            g.dot(12.5, 6.5, 1.3, wht(0.6));
            g.dot(17.0, 6.5, 1.3, wht(0.35));
            g.bx(26.0, 4.8, 60.0, 3.4, 1.7, blk(0.4));
            g.bx(43.0, 68.0, 14.0, 8.0, 1.0, hex("#15161C"));
            g.bx(28.0, 76.0, 44.0, 5.0, 2.5, hex("#2A2C36"));
        }
        Tv::None => {}
    }
}

fn paint_console(g: &G, form: Form, look: &looks::Look, accent: Color32) {
    let body = hex(&look.shell.body);
    let shade = hex(&look.shell.shade);
    let plate = hex(&look.shell.plate);
    let ink = hex(&look.shell.ink);
    let slot = alpha(Color32::BLACK, 0.8);
    let blk = |a: f32| alpha(Color32::BLACK, a);
    let wht = |a: f32| alpha(Color32::WHITE, a);
    let ac = |a: f32| alpha(accent, a);
    let ik = |a: f32| alpha(ink, a);
    match form {
        Form::FrontLoader => {
            g.bx(0.0, 0.0, 100.0, 36.0, 3.0, body);
            g.sheen(0.0, 0.0, 100.0, 36.0, 3.0);
            g.bx(0.0, 0.0, 100.0, 5.0, 3.0, shade);
            g.bx(14.0, 8.0, 72.0, 17.0, 2.0, plate);
            g.bx(14.0, 8.0, 72.0, 1.4, 0.0, wht(0.12));
            g.bx(18.0, 16.5, 64.0, 3.0, 1.0, slot);
            g.bx(14.0, 26.5, 72.0, 1.2, 0.0, blk(0.3));
            g.bx(7.0, 28.5, 12.0, 5.0, 1.2, slot);
            g.bx(23.0, 28.5, 12.0, 5.0, 1.2, slot);
            g.bx(66.0, 28.5, 9.0, 4.6, 1.5, ac(0.9));
            g.bx(78.0, 28.5, 9.0, 4.6, 1.5, shade);
            g.dot(60.0, 31.0, 1.3, RED);
        }
        Form::SoftBox => {
            g.bx(0.0, 0.0, 100.0, 32.0, 9.0, body);
            g.sheen(0.0, 0.0, 100.0, 32.0, 9.0);
            g.bx(22.0, 3.0, 56.0, 14.0, 5.0, shade);
            g.bx(28.0, 6.0, 44.0, 7.0, 2.0, slot);
            g.bx(28.0, 14.0, 44.0, 1.4, 0.7, ac(0.85));
            g.bx(10.0, 21.0, 11.0, 5.5, 1.5, slot);
            g.bx(25.0, 21.0, 11.0, 5.5, 1.5, slot);
            g.bx(60.0, 20.5, 9.0, 6.5, 3.0, shade);
            g.bx(72.0, 20.5, 9.0, 6.5, 3.0, shade);
            g.bx(84.0, 20.5, 9.0, 6.5, 3.0, ac(0.9));
        }
        Form::TripleLobe => {
            g.bx(0.0, 9.0, 36.0, 29.0, 9.0, body);
            g.bx(64.0, 9.0, 36.0, 29.0, 9.0, body);
            g.bx(24.0, 0.0, 52.0, 38.0, 8.0, body);
            g.sheen(0.0, 9.0, 36.0, 29.0, 9.0);
            g.sheen(64.0, 9.0, 36.0, 29.0, 9.0);
            g.sheen(24.0, 0.0, 52.0, 38.0, 8.0);
            g.bx(36.0, 4.0, 28.0, 8.0, 2.0, slot);
            g.bx(36.0, 12.0, 28.0, 1.2, 0.0, wht(0.15));
            g.dot(50.0, 23.0, 6.0, shade);
            g.dot(50.0, 23.0, 3.6, plate);
            g.ring(50.0, 23.0, 6.0, ac(0.8), 0.8);
            for x in [11.0, 25.0, 64.0, 78.0] {
                g.bx(x, 28.0, 11.0, 6.0, 1.4, slot);
            }
        }
        Form::DiscDeck => {
            g.bx(0.0, 11.0, 100.0, 25.0, 3.0, body);
            g.sheen(0.0, 11.0, 100.0, 25.0, 3.0);
            let lid = [(5.0, 0.0), (95.0, 0.0), (100.0, 13.0), (0.0, 13.0)];
            g.poly(&lid, body);
            g.poly(&lid, wht(0.14));
            g.p.add(eframe::egui::Shape::ellipse_filled(g.at(50.0, 6.5), vec2(23.0 * g.u, 5.0 * g.u), shade));
            g.p.add(eframe::egui::Shape::ellipse_filled(g.at(50.0, 6.5), vec2(11.0 * g.u, 2.8 * g.u), slot));
            g.dot(50.0, 6.5, 1.5, ik(0.8));
            g.bx(0.0, 13.0, 100.0, 1.2, 0.0, blk(0.3));
            for (x, w) in [(8.0, 8.0), (19.0, 8.0), (32.0, 6.0), (41.0, 6.0)] {
                g.bx(x, 21.0, w, 4.4, 1.2, slot);
            }
            g.dot(72.0, 23.2, 2.8, shade);
            g.dot(81.0, 23.2, 2.8, shade);
            g.dot(90.0, 23.2, 2.8, ac(0.9));
        }
        Form::RoundTop => {
            g.bx(0.0, 7.0, 100.0, 29.0, 10.0, body);
            g.bx(12.0, 0.0, 76.0, 20.0, 10.0, body);
            g.sheen(0.0, 7.0, 100.0, 29.0, 10.0);
            g.dot(50.0, 12.0, 12.0, shade);
            g.ring(50.0, 12.0, 12.0, ac(0.85), 1.0);
            g.bx(31.0, 7.0, 38.0, 7.0, 2.0, slot);
            g.bx(9.0, 25.0, 10.0, 5.5, 1.4, slot);
            g.bx(23.0, 25.0, 10.0, 5.5, 1.4, slot);
            g.bx(66.0, 22.0, 20.0, 3.0, 1.5, slot);
            g.bx(72.0, 21.2, 5.0, 4.6, 1.0, ik(0.85));
            g.bx(66.0, 29.0, 20.0, 2.6, 1.3, slot);
            g.bx(78.0, 28.4, 4.0, 3.8, 1.0, ik(0.85));
            g.bx(10.0, 33.0, 80.0, 1.2, 0.6, ac(0.8));
        }
        Form::Wedge => {
            g.poly(&[(0.0, 34.0), (0.0, 15.0), (14.0, 0.0), (86.0, 0.0), (100.0, 15.0), (100.0, 34.0)], body);
            g.poly(&[(14.0, 0.0), (86.0, 0.0), (95.0, 10.0), (5.0, 10.0)], wht(0.12));
            g.bx(0.0, 15.0, 100.0, 3.0, 0.0, ac(0.9));
            g.bx(26.0, 2.5, 48.0, 5.0, 2.0, slot);
            g.bx(8.0, 23.0, 30.0, 3.2, 1.0, slot);
            g.bx(60.0, 22.0, 9.0, 5.5, 1.4, slot);
            g.bx(73.0, 22.0, 9.0, 5.5, 1.4, slot);
            g.dot(90.0, 24.5, 2.6, RED);
            g.bx(0.0, 31.0, 100.0, 3.0, 1.0, blk(0.22));
        }
        Form::CompactBox => {
            g.bx(4.0, 0.0, 92.0, 30.0, 5.0, body);
            g.sheen(4.0, 0.0, 92.0, 30.0, 5.0);
            g.bx(10.0, 5.0, 32.0, 10.0, 2.0, shade);
            g.bx(50.0, 5.0, 38.0, 5.0, 2.0, slot);
            g.bx(12.0, 19.0, 10.0, 6.0, 1.4, slot);
            g.bx(26.0, 19.0, 10.0, 6.0, 1.4, slot);
            g.bx(62.0, 16.0, 5.0, 10.0, 1.0, ac(0.9));
            g.bx(70.0, 16.0, 5.0, 10.0, 1.0, ac(0.6));
            g.bx(78.0, 16.0, 5.0, 10.0, 1.0, ac(0.35));
        }
        Form::WoodSide => {
            g.bx(0.0, 0.0, 100.0, 38.0, 3.0, body);
            g.sheen(0.0, 0.0, 100.0, 38.0, 3.0);
            g.bx(0.0, 0.0, 100.0, 13.0, 3.0, shade);
            for i in 0..5 {
                g.bx(5.0, 2.0 + i as f32 * 2.2, 48.0, 0.9, 0.4, blk(0.5));
            }
            for i in 0..6 {
                g.bx(60.0 + i as f32 * 6.0, 3.0, 4.0, 7.0, 1.0, if i % 2 == 0 { ik(0.85) } else { slot });
            }
            g.bx(5.0, 15.0, 90.0, 19.0, 2.0, plate);
            for i in 0..3 {
                g.bx(8.0, 19.0 + i as f32 * 4.6, 84.0, 0.8, 0.4, blk(0.25));
            }
            g.bx(5.0, 15.0, 90.0, 1.2, 0.0, wht(0.15));
        }
        Form::WideSlab => {
            g.bx(0.0, 0.0, 100.0, 36.0, 4.0, body);
            g.sheen(0.0, 0.0, 100.0, 36.0, 4.0);
            g.bx(0.0, 0.0, 100.0, 12.0, 4.0, shade);
            g.bx(20.0, 3.0, 60.0, 6.0, 2.0, slot);
            g.bx(0.0, 16.0, 100.0, 2.5, 0.0, ac(0.9));
            for x in [8.0, 24.0, 64.0, 80.0] {
                g.bx(x, 24.0, 12.0, 6.0, 1.4, slot);
            }
            g.dot(50.0, 27.0, 2.6, RED);
        }
        Form::KeyboardComputer => {
            g.poly(&[(0.0, 44.0), (0.0, 10.0), (6.0, 0.0), (94.0, 0.0), (100.0, 10.0), (100.0, 44.0)], body);
            g.poly(&[(6.0, 0.0), (94.0, 0.0), (100.0, 10.0), (0.0, 10.0)], wht(0.1));
            g.bx(8.0, 3.0, 84.0, 9.0, 2.0, shade);
            g.bx(30.0, 5.2, 40.0, 4.6, 1.5, slot);
            for i in 0..42 {
                g.bx(8.0 + (i % 14) as f32 * 6.1, 15.0 + (i / 14) as f32 * 5.2, 5.0, 4.0, 0.8, if i == 0 || i == 13 { ac(0.9) } else { ik(0.85) });
            }
            g.bx(24.0, 30.6, 52.0, 4.0, 0.8, ik(0.85));
            g.bx(0.0, 40.0, 100.0, 2.0, 0.0, ac(0.85));
        }
        Form::BlackSlab => {
            g.bx(0.0, 0.0, 100.0, 34.0, 3.0, body);
            g.sheen(0.0, 0.0, 100.0, 34.0, 3.0);
            g.bx(0.0, 0.0, 100.0, 2.4, 1.0, wht(0.55));
            g.bx(22.0, 6.0, 56.0, 6.0, 2.0, slot);
            g.bx(4.0, 16.0, 92.0, 14.0, 2.0, plate);
            for i in 0..4 {
                g.bx(10.0 + i as f32 * 9.0, 19.0, 6.0, 8.0, 1.2, if i == 0 { ac(0.9) } else { ik(0.8) });
            }
            g.bx(60.0, 19.5, 11.0, 7.0, 1.4, slot);
            g.bx(75.0, 19.5, 11.0, 7.0, 1.4, slot);
            g.bx(4.0, 31.0, 92.0, 1.2, 0.0, ac(0.85));
        }
        Form::Card => {
            g.bx(14.0, 0.0, 72.0, 28.0, 7.0, body);
            g.sheen(14.0, 0.0, 72.0, 28.0, 7.0);
            g.bx(24.0, 5.0, 52.0, 3.6, 1.6, slot);
            g.bx(20.0, 12.0, 60.0, 11.0, 3.0, shade);
            g.bx(26.0, 16.0, 28.0, 2.0, 1.0, ac(0.9));
            g.bx(62.0, 15.5, 12.0, 4.0, 1.2, slot);
            g.dot(80.0, 17.5, 1.3, RED);
            g.bx(18.0, 26.0, 10.0, 2.0, 1.0, blk(0.5));
            g.bx(72.0, 26.0, 10.0, 2.0, 1.0, blk(0.5));
        }
        Form::Tower => {
            g.bx(8.0, 0.0, 84.0, 40.0, 8.0, body);
            g.sheen(8.0, 0.0, 84.0, 40.0, 8.0);
            g.bx(14.0, 2.0, 72.0, 3.0, 1.5, wht(0.16));
            for i in 0..3 {
                g.bx(18.0, 7.0 + i as f32 * 3.2, 64.0, 1.2, 0.6, blk(0.5));
            }
            g.bx(28.0, 18.0, 44.0, 5.0, 2.0, slot);
            g.bx(18.0, 27.0, 64.0, 2.0, 1.0, ac(0.9));
            g.bx(16.0, 32.0, 11.0, 5.0, 1.4, slot);
            g.bx(30.0, 32.0, 11.0, 5.0, 1.4, slot);
            g.dot(80.0, 34.5, 2.2, RED);
        }
        Form::Winged => {
            g.bx(0.0, 6.0, 34.0, 32.0, 16.0, body);
            g.bx(66.0, 6.0, 34.0, 32.0, 16.0, body);
            g.bx(22.0, 0.0, 56.0, 38.0, 9.0, body);
            g.sheen(0.0, 6.0, 34.0, 32.0, 16.0);
            g.sheen(66.0, 6.0, 34.0, 32.0, 16.0);
            g.sheen(22.0, 0.0, 56.0, 38.0, 9.0);
            g.dot(50.0, 20.0, 12.0, shade);
            g.ring(50.0, 20.0, 12.0, ac(0.9), 1.1);
            g.dot(50.0, 20.0, 5.0, plate);
            g.bx(38.0, 3.0, 24.0, 4.5, 2.0, slot);
            g.bx(36.0, 32.0, 8.0, 4.0, 1.2, slot);
            g.bx(56.0, 32.0, 8.0, 4.0, 1.2, slot);
        }
        Form::Visor => {
            // the housing, the eye shield (the cover is laid over it) and a tripod stand
            g.poly(&[(44.0, 88.0), (50.0, 88.0), (24.0, 112.0), (10.0, 112.0)], shade);
            g.poly(&[(50.0, 88.0), (56.0, 88.0), (90.0, 112.0), (76.0, 112.0)], shade);
            g.bx(44.0, 62.0, 12.0, 28.0, 2.0, shade);
            g.bx(2.0, 0.0, 96.0, 68.0, 26.0, body);
            g.sheen(2.0, 0.0, 96.0, 68.0, 26.0);
            g.bx(9.0, 8.0, 82.0, 52.0, 20.0, hex("#07060F"));
            g.bx(0.0, 22.0, 5.0, 26.0, 2.0, shade);
            g.bx(95.0, 22.0, 5.0, 26.0, 2.0, shade);
            g.dot(50.0, 88.0, 4.5, plate);
            g.ring(50.0, 88.0, 4.5, ac(0.8), 0.8);
        }
        Form::HexBoard => {
            g.bx(10.0, 0.0, 80.0, 44.0, 3.0, body);
            g.sheen(10.0, 0.0, 80.0, 44.0, 3.0);
            for i in 0..16 {
                g.bx(16.0 + (i % 4) as f32 * 8.4, 5.0 + (i / 4) as f32 * 8.4, 7.0, 7.0, 1.4, if i % 5 == 0 { ac(0.9) } else { ik(0.88) });
            }
            g.bx(56.0, 6.0, 12.0, 14.0, 1.5, slot);
            g.bx(71.0, 6.0, 12.0, 14.0, 1.5, slot);
            g.bx(59.0, 12.0, 6.0, 1.6, 0.5, accent);
            g.bx(74.0, 12.0, 6.0, 1.6, 0.5, accent);
            for i in 0..8 {
                g.bx(56.0 + i as f32 * 3.4, 27.0, 2.0, 6.0, 0.8, ik(0.85));
            }
            g.dot(60.0, 38.5, 1.3, RED);
        }
        Form::CircuitBoard => {
            g.bx(0.0, 0.0, 100.0, 38.0, 3.0, body);
            g.sheen(0.0, 0.0, 100.0, 38.0, 3.0);
            for i in 0..5 {
                g.bx(6.0, 5.0 + i as f32 * 5.0, 88.0 - i as f32 * 6.0, 0.8, 0.4, ac(0.35));
            }
            g.bx(40.0, 9.0, 22.0, 14.0, 1.0, slot);
            g.bx(68.0, 11.0, 14.0, 10.0, 1.0, slot);
            for i in 0..6 {
                g.bx(42.0 + i as f32 * 3.4, 7.2, 1.4, 1.8, 0.0, ik(0.8));
                g.bx(42.0 + i as f32 * 3.4, 23.0, 1.4, 1.8, 0.0, ik(0.8));
            }
            g.bx(28.0, 13.0, 7.0, 3.0, 1.0, ik(0.8));
            g.bx(8.0, 6.0, 6.0, 18.0, 0.8, slot);
            g.bx(10.0, 28.0, 14.0, 7.0, 1.0, ik(0.75));
            g.bx(12.0, 30.0, 10.0, 3.0, 0.5, slot);
            g.bx(28.0, 28.0, 14.0, 7.0, 1.0, ik(0.75));
            g.bx(30.0, 30.0, 10.0, 3.0, 0.5, slot);
            g.bx(66.0, 28.0, 24.0, 6.0, 1.0, ik(0.7));
            g.bx(70.0, 26.5, 14.0, 8.0, 1.0, ac(0.9));
            g.dot(90.0, 8.0, 2.4, ik(0.8));
        }
        Form::Browser => {
            g.bx(2.0, 0.0, 96.0, 22.0, 3.0, body);
            g.sheen(2.0, 0.0, 96.0, 22.0, 3.0);
            for i in 0..32 {
                g.bx(5.0 + (i % 16) as f32 * 5.6, 2.5 + (i / 16) as f32 * 5.4, 4.6, 4.2, 0.8, if i == 0 { ac(0.9) } else { ik(0.75) });
            }
            g.bx(26.0, 13.6, 48.0, 4.2, 0.8, ik(0.75));
        }
    }
}

/// The controller on the floor in front of the console: 46 x 24 grid units, `g` placed at its top-left.
fn paint_pad(g: &G, style: Pad, look: &looks::Look, accent: Color32) {
    let body = hex(&look.shell.body);
    let shade = hex(&look.shell.shade);
    let ink = hex(&look.shell.ink);
    let dark = alpha(INK, 0.9);
    let ac = |a: f32| alpha(accent, a);
    let ik = |a: f32| alpha(ink, a);
    let wht = |a: f32| alpha(Color32::WHITE, a);
    match style {
        Pad::Rect => {
            g.bx(0.0, 3.0, 44.0, 19.0, 2.0, body);
            g.sheen(0.0, 3.0, 44.0, 19.0, 2.0);
            g.bx(3.0, 5.5, 38.0, 14.0, 1.5, dark);
            g.cross(11.0, 12.5, 4.6, ik(0.85));
            g.bx(18.5, 14.5, 5.0, 2.0, 1.0, ik(0.6));
            g.bx(25.0, 14.5, 5.0, 2.0, 1.0, ik(0.6));
            g.dot(33.0, 13.5, 3.2, ac(0.95));
            g.dot(39.2, 13.5, 3.2, ac(0.7));
        }
        Pad::Snes => {
            g.bx(0.0, 4.0, 44.0, 16.0, 8.0, body);
            g.bx(0.0, 2.0, 16.0, 20.0, 8.0, body);
            g.bx(28.0, 2.0, 16.0, 20.0, 8.0, body);
            g.sheen(0.0, 2.0, 44.0, 20.0, 8.0);
            g.cross(9.0, 12.0, 4.2, dark);
            g.dot(35.0, 8.4, 2.3, ac(0.95));
            g.dot(31.2, 12.0, 2.3, ac(0.7));
            g.dot(38.8, 12.0, 2.3, ac(0.7));
            g.dot(35.0, 15.6, 2.3, ac(0.95));
            g.bx(18.0, 14.0, 5.0, 1.8, 0.9, shade);
            g.bx(24.5, 14.0, 5.0, 1.8, 0.9, shade);
        }
        Pad::Trident => {
            g.bx(1.0, 5.0, 13.0, 19.0, 5.0, body);
            g.bx(30.0, 5.0, 13.0, 19.0, 5.0, body);
            g.bx(17.0, 0.0, 10.0, 24.0, 4.0, body);
            g.sheen(1.0, 0.0, 42.0, 24.0, 5.0);
            g.cross(7.5, 11.0, 3.6, dark);
            g.dot(22.0, 8.0, 2.8, dark);
            g.ring(22.0, 8.0, 2.8, ik(0.5), 0.5);
            g.dot(34.0, 15.0, 2.4, ac(0.95));
            g.dot(38.5, 12.0, 1.5, ac(0.7));
            g.dot(36.0, 8.5, 1.5, ac(0.7));
            g.dot(40.0, 16.5, 1.5, ac(0.7));
            g.dot(22.0, 16.0, 1.3, RED);
        }
        Pad::Grips => {
            g.bx(2.0, 10.0, 14.0, 14.0, 7.0, body);
            g.bx(28.0, 10.0, 14.0, 14.0, 7.0, body);
            g.bx(0.0, 2.0, 44.0, 14.0, 7.0, body);
            g.sheen(0.0, 2.0, 44.0, 22.0, 7.0);
            g.cross(9.0, 9.0, 3.6, dark);
            g.dot(35.0, 5.3, 1.9, ac(0.95));
            g.dot(32.0, 8.5, 1.9, ac(0.7));
            g.dot(38.0, 8.5, 1.9, ac(0.7));
            g.dot(35.0, 11.7, 1.9, ac(0.95));
            g.dot(18.0, 14.5, 2.6, dark);
            g.dot(26.0, 14.5, 2.6, dark);
            g.bx(19.5, 7.0, 3.0, 1.4, 0.7, shade);
            g.bx(23.5, 7.0, 3.0, 1.4, 0.7, shade);
        }
        Pad::Boomerang => {
            g.bx(0.0, 5.0, 44.0, 14.0, 7.0, body);
            g.bx(0.0, 4.0, 14.0, 19.0, 7.0, body);
            g.bx(30.0, 4.0, 14.0, 19.0, 7.0, body);
            g.sheen(0.0, 4.0, 44.0, 19.0, 7.0);
            g.cross(8.0, 12.0, 3.8, dark);
            g.dot(30.0, 14.0, 2.3, ac(0.95));
            g.dot(35.5, 11.5, 2.3, ac(0.8));
            g.dot(41.0, 14.0, 2.3, ac(0.65));
            g.bx(18.0, 8.0, 8.0, 2.0, 1.0, shade);
        }
        Pad::Stick => {
            g.bx(4.0, 13.0, 38.0, 9.0, 2.0, body);
            g.sheen(4.0, 13.0, 38.0, 9.0, 2.0);
            g.bx(4.0, 13.0, 38.0, 1.8, 0.9, wht(0.15));
            g.dot(10.0, 17.5, 2.3, RED);
            g.bx(21.0, 4.0, 3.0, 10.0, 1.0, ik(0.7));
            g.dot(22.5, 4.0, 3.4, dark);
            g.dot(21.7, 3.2, 1.1, wht(0.35));
        }
        Pad::Keypad => {
            g.bx(0.0, 2.0, 44.0, 20.0, 3.0, body);
            g.sheen(0.0, 2.0, 44.0, 20.0, 3.0);
            for i in 0..12 {
                g.bx(4.0 + (i % 3) as f32 * 4.2, 4.5 + (i / 3) as f32 * 4.0, 3.4, 3.0, 0.6, dark);
            }
            g.dot(27.0, 12.0, 4.8, shade);
            g.dot(27.0, 12.0, 3.4, dark);
            g.dot(38.5, 8.0, 2.2, ac(0.95));
            g.dot(38.5, 16.0, 2.2, ac(0.95));
        }
        Pad::Tentacle => {
            g.bx(0.0, 2.0, 44.0, 20.0, 5.0, body);
            g.sheen(0.0, 2.0, 44.0, 20.0, 5.0);
            g.cross(7.5, 9.0, 3.6, dark);
            for i in 0..12 {
                g.bx(14.5 + (i % 3) as f32 * 4.6, 5.0 + (i / 3) as f32 * 3.7, 3.8, 2.8, 0.5, dark);
            }
            g.dot(37.5, 6.5, 2.2, ac(0.95));
            g.dot(37.5, 11.5, 2.2, ac(0.8));
            g.dot(37.5, 16.5, 2.2, ac(0.65));
        }
        Pad::Visor => {
            g.bx(17.0, 0.0, 10.0, 6.0, 2.0, shade);
            g.bx(0.0, 5.0, 44.0, 13.0, 6.0, body);
            g.sheen(0.0, 5.0, 44.0, 13.0, 6.0);
            g.cross(9.0, 11.5, 3.4, alpha(INK, 0.95));
            g.cross(35.0, 11.5, 3.4, alpha(INK, 0.95));
            g.dot(20.0, 9.5, 1.8, ac(0.95));
            g.dot(24.5, 13.5, 1.8, ac(0.7));
        }
        Pad::Mouse => {
            g.bx(13.0, 0.0, 18.0, 24.0, 9.0, body);
            g.sheen(13.0, 0.0, 18.0, 24.0, 9.0);
            g.bx(13.0, 10.0, 18.0, 0.8, 0.0, alpha(Color32::BLACK, 0.3));
            g.bx(21.0, 3.5, 2.0, 5.0, 1.0, ik(0.7));
            g.dot(22.0, 16.0, 1.4, ac(0.9));
        }
        Pad::None => {}
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::HashSet;

    fn inside(o: &[f32; 4], i: &[f32; 4]) -> bool {
        let e = 1e-3;
        i[0] >= o[0] - e && i[1] >= o[1] - e && i[0] + i[2] <= o[0] + o[2] + e && i[1] + i[3] <= o[1] + o[3] + e
    }
    fn hits(a: &[f32; 4], b: &[f32; 4]) -> bool {
        a[0] < b[0] + b[2] && b[0] < a[0] + a[2] && a[1] < b[1] + b[3] && b[1] < a[1] + a[3]
    }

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

    /// A console set stands inside the wall cell: never taller than the cabinet's 168 units, the pad fits under the console, and the
    /// cable lands on the console's front edge.
    #[test]
    fn console_sets_fit_the_wall_cell() {
        assert!((CELL_HEIGHT - 100.0 / crate::cabinet::ASPECT).abs() < 0.01);
        for f in ALL {
            assert!(f.total_height() <= CELL_HEIGHT - 2.0, "{f:?} {}", f.total_height());
            assert!(f.port_x() > 0.0 && f.port_x() < 100.0);
            assert!(f.height() > 15.0);
            assert_eq!(f.pad() == Pad::None, f == Form::HexBoard, "{f:?}");
            assert_eq!(f.tv() == Tv::None, f == Form::Visor, "{f:?}");
            let l = layout(f);
            let cell = [0.0, 0.0, 100.0, CELL_HEIGHT];
            assert!(inside(&cell, &l.console), "{f:?} console");
            if let Some(tv) = l.tv {
                assert!(tv[1] >= -1e-3, "{f:?} tv top {}", tv[1]);
                assert!(inside(&cell, &tv), "{f:?} tv");
            }
            if let Some(p) = l.pad {
                assert!(inside(&cell, &p), "{f:?} pad");
                assert!(!hits(&p, &l.console), "{f:?} pad on the console");
            }
        }
    }

    /// The picture (where the cover, and so the emulator frame, goes) sits on the glass with a margin of bezel, never over the casing,
    /// knobs or speaker strip, and never over the console below.
    #[test]
    fn the_picture_never_overlaps_the_chrome() {
        for f in ALL {
            let l = layout(f);
            match tv_geom(f.tv()) {
                Some(t) => {
                    let tv = l.tv.unwrap();
                    let head = headroom(f.tv());
                    let abs = |r: [f32; 4]| [r[0], tv[1] + head + r[1], r[2], r[3]];
                    let (glass, screen) = (abs(t.glass), abs(t.screen));
                    assert_eq!(screen, l.screen, "{f:?}");
                    assert!(inside(&tv, &glass) && inside(&glass, &screen), "{f:?}");
                    assert!(screen[0] - glass[0] >= 1.0 && screen[1] - glass[1] >= 1.0, "{f:?} bezel margin");
                    assert!(glass[0] + glass[2] - (screen[0] + screen[2]) >= 1.0, "{f:?} right margin");
                    assert!(glass[1] + glass[3] - (screen[1] + screen[3]) >= 1.0, "{f:?} bottom margin");
                    assert!(screen[1] + screen[3] <= l.console_top, "{f:?} picture over the console");
                    for chrome in tv_chrome(f.tv()) {
                        assert!(!hits(&abs(chrome), &screen), "{f:?} {chrome:?} on the picture");
                    }
                    assert!(screen[2] / screen[3] >= 1.2, "{f:?} a landscape picture");
                }
                None => {
                    assert_eq!(f, Form::Visor);
                    assert!(inside(&l.console, &l.screen));
                }
            }
        }
    }

    /// The set scales: every part moves and grows with the cell, so the same drawing is right at any window size.
    #[test]
    fn the_picture_scales_with_the_cell() {
        for f in ALL {
            let l = layout(f);
            let small = screen_rect(f, Rect::from_min_size(pos2(5.0, 7.0), vec2(80.0, 80.0 * 1.68)));
            let big = screen_rect(f, Rect::from_min_size(pos2(40.0, 50.0), vec2(320.0, 320.0 * 1.68)));
            assert!((big.width() / small.width() - 4.0).abs() < 1e-3, "{f:?}");
            assert!((big.height() / small.height() - 4.0).abs() < 1e-3, "{f:?}");
            assert!((small.width() - l.screen[2] * 0.8).abs() < 1e-3);
            assert!(big.min.x >= 40.0 && big.max.x <= 360.0 && big.max.y <= 50.0 + 320.0 * 1.68 + 1e-2, "{f:?}");
        }
    }

    /// Details on the TV body (relative to the TV below its antenna headroom) that must stay off the picture.
    fn tv_chrome(s: Tv) -> Vec<[f32; 4]> {
        match s {
            Tv::Tube8 => vec![[86.4, 12.4, 9.2, 9.2], [86.4, 26.4, 9.2, 9.2], [85.0, 46.0, 12.0, 17.6]],
            Tv::Tube16 => vec![[10.0, 64.0, 25.3, 5.0], [75.7, 64.2, 13.6, 4.6]],
            Tv::Slim => vec![[3.0, 61.0, 94.0, 1.0]],
            Tv::Monitor => vec![[3.0, 3.0, 94.0, 7.0]],
            Tv::None => vec![],
        }
    }
}
