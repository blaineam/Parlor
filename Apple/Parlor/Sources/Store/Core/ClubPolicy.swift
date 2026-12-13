// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Neon Club: which features are club-only for NEW installs, and who keeps everything. Pure Foundation so the logic tests compile it.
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

/// How the app was installed, which decides whether "installed before the cutoff" can be trusted.
enum ClubEnvironment: Sendable { case production, sandbox, xcode }

enum Grandfather: Equatable, Sendable {
    case yes       // first installed before the club existed: keeps everything
    case no
    case unknown   // could not be verified (offline, no cutoff configured): never locks anyone
}

enum ClubPolicy {
    /// Manual save slots per game for a non-member. The automatic resume / quick-save slot is not counted.
    static let freeManualSlots = 3
    /// Manual slots per game for the club (and early installs).
    static let memberManualSlots = 12

    /// `originalVersion` is `AppTransaction.originalAppVersion` (iOS/tvOS: the build number of the first install; macOS: the app
    /// version). `cutoff` is the first build number (iOS/tvOS) or version (macOS) that has the club. Sandbox and Xcode builds
    /// never grandfather; anything that cannot be checked is `.unknown`, which the caller treats as open.
    static func grandfather(originalVersion: String?, cutoff: String?, environment: ClubEnvironment) -> Grandfather {
        if environment != .production { return .no }
        guard let original = originalVersion, let cut = cutoff, !cut.isEmpty,
              let a = components(original), let b = components(cut) else { return .unknown }
        return compare(a, b) < 0 ? .yes : .no
    }

    /// Open = every feature usable: a member (own purchase or Suite) or a grandfathered install. Unknown never locks.
    static func isOpen(member: Bool, grandfather: Grandfather) -> Bool { member || grandfather != .no }

    /// Creating slot `n` is refused only past the cap. Loading, overwriting and deleting an existing slot always work.
    static func canSaveSlot(_ n: Int, existing: Set<Int>, open: Bool) -> Bool {
        open || existing.contains(n) || existing.count < freeManualSlots
    }

    /// Long rewind and the 60 s jump are club; Short, Off and the 10/30 s jumps are free.
    static func requiresClub(rewindLevelIsLong: Bool) -> Bool { rewindLevelIsLong }
    static func requiresClub(rewindJumpSeconds: Int) -> Bool { rewindJumpSeconds >= 60 }

    // MARK: version compare

    private static func components(_ s: String) -> [Int]? {
        let parts = s.split(separator: ".").map { Int($0) }
        guard !parts.isEmpty, !parts.contains(where: { $0 == nil }) else { return nil }
        return parts.compactMap { $0 }
    }
    private static func compare(_ a: [Int], _ b: [Int]) -> Int {
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x < y ? -1 : 1 }
        }
        return 0
    }
}
