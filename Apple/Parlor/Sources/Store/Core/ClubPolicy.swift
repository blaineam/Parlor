// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Neon Club: which features are club-only. Everyone is treated the same; there is no install-date exemption. Pure Foundation so the logic tests compile it.
// The free player stays good: playing, every core, controls and remapping, netplay, achievements, iCloud sync, Short rewind and
// every existing save stay free for everyone, forever. Picture scaling, filter and crop are club options; the free picture is
// the aspect-correct fit with the default filter and no crop.
//
import Foundation

/// What the club adds. Everything else in Parlor is free and is never asked about here.
enum ClubFeature: String, CaseIterable, Sendable {
    case customization   // skin maker, custom/imported skins, colour packs, shells, overlays, CRT/LCD looks and sliders, themes
    case cheats          // entering, managing and applying cheat codes
    case capture         // screenshots, GIF/recording, stream, commentary, sharing captures
    case longRewind      // the "Long" rewind level and the 60 second jump
    case pictureControls // picture scaling, filter and crop choices (free: aspect-correct fit, default filter, automatic crop)
    case saveSlots       // manual save-state slots beyond the free cap
}

enum ClubPolicy {
    /// Manual save slots per game for a non-member. The automatic resume / quick-save slot is not counted.
    static let freeManualSlots = 3
    /// Manual slots per game for the club.
    static let memberManualSlots = 12

    /// Open = every feature usable: a member (own purchase, Player Won or Ultimate). Nobody is exempt by install date.
    static func isOpen(member: Bool) -> Bool { member }

    /// Creating slot `n` is refused only past the cap. Loading, overwriting and deleting an existing slot always work.
    static func canSaveSlot(_ n: Int, existing: Set<Int>, open: Bool) -> Bool {
        open || existing.contains(n) || existing.count < freeManualSlots
    }

    /// Long rewind and the 60 s jump are club; Short, Off and the 10/30 s jumps are free.
    static func requiresClub(rewindLevelIsLong: Bool) -> Bool { rewindLevelIsLong }
    static func requiresClub(rewindJumpSeconds: Int) -> Bool { rewindJumpSeconds >= 60 }
}

/// A game session long enough to count as playing, for the club offer (PlansOffer).
enum PlaySession {
    static let minimum: TimeInterval = 300
    static func counts(from start: Date, to end: Date) -> Bool { end.timeIntervalSince(start) >= minimum }
}
