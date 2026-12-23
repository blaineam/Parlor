// SPDX-License-Identifier: AGPL-3.0-or-later
//! The wall's handhelds, and which piece a system gets. Systems whose era is `Handheld` are drawn as that handheld; every other system is
//! a console set (`console.rs`) and only the Parlor Arcade shelf keeps the arcade cabinet. The drawings are data in the cabinet's
//! 100 x 168 grid, made by `scripts/console-art/gen.py` from measurements of the real machines (`docs/CONSOLE-SHAPES.md`) and shared with
//! the Apple app through `data/console-art.json`: no raster assets, no logos. Every body stands on the bottom edge of the cell, so wall
//! rows stay aligned.
use crate::looks::{self, Era};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Form {
    /// Upright brick, screen over a d-pad and two round buttons in a tilted well, slanted start/select, six speaker slits.
    GameBoy,
    /// Smaller and rounder than the brick, a dark curved lens round the screen, a round dotted speaker.
    GameBoyColor,
    /// Wide, pale grips, a screen between the controls, start and select under the d-pad.
    Advance,
    /// Two screens on a hinge (DS family).
    Clamshell,
    /// Very wide, one big wide screen, four split keys over a nub on the left, four symbol buttons on the right.
    Psp,
    /// Wide, a tapered lens between a round pad and two buttons, a start button above them.
    GameGear,
    /// Widest and shallowest, bulged grips, two pairs of buttons with the speaker between them.
    Lynx,
    /// Landscape, two diamonds of keys on the left, two buttons low on the right.
    WonderSwan,
    /// Landscape, near-square screen, a dished clicky stick, two buttons and an option button.
    PocketColor,
    /// Small and squat, an oval lens, a big cross, two buttons and a C button.
    Mini,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Piece {
    /// The Parlor Arcade shelf, and ids the table does not know.
    Cabinet,
    Handheld(Form),
    Console(crate::console::Form),
}

impl Form {
    #[cfg(test)]
    pub const ALL: [Form; 10] = [Form::GameBoy, Form::GameBoyColor, Form::Advance, Form::Clamshell, Form::Psp, Form::GameGear, Form::Lynx, Form::WonderSwan, Form::PocketColor, Form::Mini];

    /// The system whose drawing this body uses in `data/console-art.json`.
    pub fn art_id(self) -> &'static str {
        match self {
            Form::GameBoy => "gb",
            Form::GameBoyColor => "gbc",
            Form::Advance => "gba",
            Form::Clamshell => "nds",
            Form::Psp => "psp",
            Form::GameGear => "gg",
            Form::Lynx => "lynx",
            Form::WonderSwan => "wswan",
            Form::PocketColor => "ngpc",
            Form::Mini => "pokemini",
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

/// What the wall draws for a system: a handheld for the handheld era, a console set for every other system in the table, and the
/// arcade cabinet only for the Parlor Arcade shelf (the fallback look is not a system) and ids the table does not know.
pub fn piece_for(system_id: &str) -> Piece {
    match looks::all().iter().find(|l| l.id == system_id) {
        Some(l) if l.era == Era::Handheld => Piece::Handheld(Form::of(l)),
        Some(l) => Piece::Console(crate::console::Form::of(l)),
        None => Piece::Cabinet,
    }
}

/// The empty space, in grid units, above a system's piece in the wall cell.
pub fn headroom(system_id: &str) -> f32 {
    let id = match piece_for(system_id) {
        Piece::Cabinet => return 0.0,
        Piece::Handheld(f) => f.art_id(),
        Piece::Console(f) => f.art_id(),
    };
    (crate::console::art(id).extent()[1] - 1.0).max(0.0)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::console::{self, Art};
    use std::collections::HashSet;

    fn art(f: Form) -> &'static Art {
        console::art(f.art_id())
    }
    /// Width over height of the drawn body.
    fn aspect(f: Form) -> f32 {
        let [x0, y0, x1, y1] = art(f).extent();
        (x1 - x0) / (y1 - y0)
    }

    /// A wall piece for every system: a handheld for the handheld era, a console set for the rest, the cabinet only for the
    /// Arcade shelf and unknown ids.
    #[test]
    fn wall_piece_follows_era() {
        for l in looks::all() {
            let want = if l.era == Era::Handheld { Piece::Handheld(Form::of(l)) } else { Piece::Console(console::Form::of(l)) };
            assert_eq!(piece_for(&l.id), want, "{}", l.id);
            assert_ne!(piece_for(&l.id), Piece::Cabinet, "{} is a real system", l.id);
        }
        assert_eq!(piece_for("nes"), Piece::Console(console::Form::FrontLoader));
        assert_eq!(piece_for("psx"), Piece::Console(console::Form::DiscDeck));
        assert_eq!(piece_for("parlor"), Piece::Cabinet);
        assert_eq!(piece_for("no-such-system"), Piece::Cabinet);
    }

    #[test]
    fn every_registry_system_has_a_frame() {
        for s in parlor_import::systems() {
            assert_ne!(piece_for(&s.id), Piece::Cabinet, "{}", s.id);
        }
    }

    #[test]
    fn small_machines_leave_headroom_and_a_cabinet_leaves_none() {
        assert_eq!(headroom("parlor"), 0.0);
        assert!(headroom("psp") > headroom("gb") && headroom("gb") > headroom("n64"));
    }

    #[test]
    fn forms_match_the_real_proportions() {
        let ids = ["gb", "gbc", "gba", "nds", "psp", "gg", "lynx", "wswan", "ngpc", "pokemini"];
        let forms: HashSet<Form> = ids.iter().map(|id| if let Piece::Handheld(f) = piece_for(id) { f } else { panic!("{id}") }).collect();
        assert_eq!(forms.len(), Form::ALL.len(), "every shipped handheld has a body of its own");
        for (id, f) in ids.iter().zip(Form::ALL) {
            assert_eq!(f.art_id(), *id);
        }
        assert!(aspect(Form::GameBoy) < 1.0 && aspect(Form::GameBoyColor) < aspect(Form::GameBoy));
        assert!(aspect(Form::PocketColor) > 1.5 && aspect(Form::Advance) > 1.5);
        assert!(aspect(Form::Psp) > aspect(Form::Advance) && aspect(Form::Lynx) > aspect(Form::GameGear));
        assert!(Form::ALL.iter().all(|f| *f == Form::Mini || art(*f).width() > art(Form::Mini).width()), "the Mini is the smallest");
        // the pictures have the real screens' shapes
        for (f, w, h) in [(Form::GameBoy, 160.0, 144.0), (Form::Advance, 240.0, 160.0), (Form::Clamshell, 256.0, 192.0), (Form::Psp, 480.0, 272.0), (Form::Lynx, 160.0, 102.0)] {
            let s = art(f).screen;
            assert!((s[2] / s[3] - w / h).abs() < 0.1, "{f:?} {}", s[2] / s[3]);
        }
    }
}
