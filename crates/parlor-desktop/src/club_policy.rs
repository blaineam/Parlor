// SPDX-License-Identifier: AGPL-3.0-or-later
//! What the Neon Club adds on Windows and Linux, and what a player without it gets: the same split as the Apple app's
//! `ClubPolicy.swift` (a test reads that file, so the two cannot drift apart). Pure decisions, no window and no disk.
//!
//! The limits hold in **every** build, whatever `licence::RELEASE_OPEN` says. The switch only decides whether a club feature is shown
//! with a lock (`Access::Locked`, the club sheet can be opened and a licence bought) or is simply not there (`Access::Absent`).
//! So no build, finished or not, gives a club feature away. A saved choice (a CRT look, long rewind, slot 4) is never deleted: it is
//! not used until the player is a member, and used again when they are.
use crate::emu::RewindLevel;
use crate::prefs::{Filter, Prefs};

/// Manual save slots per game without the club (`ClubPolicy.freeManualSlots`). The automatic resume state is not counted.
pub const FREE_SLOTS: u8 = 3;
/// Manual slots per game for a member (`ClubPolicy.memberManualSlots`).
pub const MEMBER_SLOTS: u8 = 12;
/// The longest "go back" step that is free, in seconds.
pub const FREE_JUMP: u32 = 30;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Access {
    /// The club is not on sale in this build: the feature is not shown at all.
    Absent,
    /// Shown with a lock; choosing it opens the club sheet.
    Locked,
    /// A member uses it.
    Open,
}

/// `on_sale` is the release switch, `member` a verified licence. A closed build honours no licence.
pub fn access(on_sale: bool, member: bool) -> Access {
    match (on_sale, member) {
        (false, _) => Access::Absent,
        (true, false) => Access::Locked,
        (true, true) => Access::Open,
    }
}

/// Creating slot `n` is refused only past the free count. Overwriting (and loading) a slot that exists always works.
pub fn can_save_slot(n: u8, existing: &[u8], open: bool) -> bool {
    open || existing.contains(&n) || existing.len() < FREE_SLOTS as usize
}

/// The slots the player can pick: a member's twelve, or the free three and every slot that already holds a save.
pub fn slots(existing: &[u8], open: bool) -> Vec<u8> {
    (1..=MEMBER_SLOTS).filter(|n| open || *n <= FREE_SLOTS || existing.contains(n)).collect()
}

/// The slot after (or before) `cur` in `avail`; a slot that is no longer there starts at the first one.
pub fn step_slot(avail: &[u8], cur: u8, d: i32) -> u8 {
    match avail.iter().position(|n| *n == cur) {
        Some(i) => avail[(i as i32 + d).rem_euclid(avail.len() as i32) as usize],
        None => avail.first().copied().unwrap_or(1),
    }
}

/// Long rewind history is club; without it a saved "long" plays as short.
pub fn rewind_level(saved: RewindLevel, open: bool) -> RewindLevel {
    if saved == RewindLevel::Long && !open { RewindLevel::Short } else { saved }
}

/// The 60 second jump is club; without it a saved 60 goes back 30.
pub fn jump_secs(saved: u32, open: bool) -> u32 {
    if open { saved } else { saved.min(FREE_JUMP) }
}

/// The free picture is sharp pixels; the CRT and LCD looks are club.
pub fn filter(saved: Filter, open: bool) -> Filter {
    if open { saved } else { Filter::Sharp }
}

/// The free picture is the whole picture as large as fits; choosing whole-number sizes is club.
pub fn whole_number_scaling(p: &Prefs, open: bool) -> bool {
    open && p.integer_scale
}

#[cfg(test)]
mod tests {
    use super::*;

    const SWIFT: &str = include_str!("../../../Apple/Parlor/Sources/Store/Core/ClubPolicy.swift");

    #[test]
    fn the_limits_are_the_apple_apps() {
        let line = |l: String| SWIFT.lines().any(|x| x.trim() == l); // whole lines, whatever a checkout did to the line ends
        assert!(line(format!("static let freeManualSlots = {FREE_SLOTS}")));
        assert!(line(format!("static let memberManualSlots = {MEMBER_SLOTS}")));
        assert!(SWIFT.contains("rewindJumpSeconds >= 60"), "Apple's 60 s rule changed: check FREE_JUMP");
        assert!(SWIFT.contains("open || existing.contains(n) || existing.count < freeManualSlots"), "Apple's slot rule changed: check can_save_slot");
    }

    #[test]
    fn a_closed_build_shows_nothing_and_honours_no_licence() {
        assert_eq!(access(false, false), Access::Absent);
        assert_eq!(access(false, true), Access::Absent);
        assert_eq!(access(true, false), Access::Locked);
        assert_eq!(access(true, true), Access::Open);
    }

    #[test]
    fn a_fourth_slot_needs_the_club_and_an_existing_one_never_does() {
        // The same cases as Apple's ClubPolicyTests.
        assert!(can_save_slot(4, &[1, 2], false));
        assert!(!can_save_slot(4, &[1, 2, 3], false));
        assert!(can_save_slot(2, &[1, 2, 3], false));
        assert!(can_save_slot(7, &[1, 2, 3, 4, 5, 6], true));
        assert!(can_save_slot(5, &[1, 2, 3, 4, 5], false));
    }

    #[test]
    fn a_slot_4_save_from_an_older_version_can_still_be_picked() {
        assert_eq!(slots(&[], false), [1, 2, 3]);
        assert_eq!(slots(&[1, 4], false), [1, 2, 3, 4]);
        assert_eq!(slots(&[2, 9], false), [1, 2, 3, 9], "a lapsed member keeps every slot that holds a save");
        assert_eq!(slots(&[], true).len(), 12);
        assert_eq!(step_slot(&[1, 2, 3], 3, 1), 1);
        assert_eq!(step_slot(&[1, 2, 3, 9], 3, 1), 9);
        assert_eq!(step_slot(&[1, 2, 3], 1, -1), 3);
        assert_eq!(step_slot(&[1, 2, 3], 4, 1), 1, "a slot that is no longer offered goes to the first");
    }

    #[test]
    fn a_free_player_gets_short_rewind_and_30_seconds_whatever_was_saved() {
        assert_eq!(rewind_level(RewindLevel::Long, false), RewindLevel::Short);
        assert_eq!(rewind_level(RewindLevel::Off, false), RewindLevel::Off);
        assert_eq!(rewind_level(RewindLevel::Long, true), RewindLevel::Long);
        for (saved, free) in [(10, 10), (30, 30), (60, 30), (600, 30)] {
            assert_eq!(jump_secs(saved, false), free);
            assert_eq!(jump_secs(saved, true), saved);
        }
    }

    #[test]
    fn a_free_player_gets_the_sharp_fitted_picture_whatever_was_saved() {
        let p = Prefs { integer_scale: true, filter: Filter::Crt, ..Default::default() };
        for f in Filter::ALL {
            assert_eq!(filter(f, false), Filter::Sharp);
            assert_eq!(filter(f, true), f);
        }
        assert!(!whole_number_scaling(&p, false));
        assert!(whole_number_scaling(&p, true));
        assert!(!whole_number_scaling(&Prefs::default(), true), "the picture starts as Apple's: the whole picture, as large as fits");
    }
}
