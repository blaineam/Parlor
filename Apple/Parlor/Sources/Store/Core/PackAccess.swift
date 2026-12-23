// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The rules, with no StoreKit in them so they can be tested exactly. A pack is unlocked by any ONE of:
//   - buying it (non-consumable, family shareable),
//   - the player's one free pack of choice (a one-time claim, never changed),
//   - an active Player Won (or Ultimate) subscription, which covers every pack while it lasts.
// Nothing here ever removes a free feature, and nothing is checked for a game joiner: skins are per-device presentation,
// never sent to friends or netplay, so there is nothing to gate when someone joins.
//
import Foundation

struct PackEntitlements: Equatable, Sendable {
    var purchased: Set<PackID> = []
    var freeClaim: PackID?
    /// Cached answer from the shared Miller Suite package: a Player Won / Ultimate subscription is active.
    var suiteCovers = false
    /// Cached answer: the player is a Neon Club member (own club purchase). Members get every pack, like Player Won.
    var clubCovers = false

    /// Whether anything was ever bought. The free pack everyone may claim is not a purchase.
    var isPaid: Bool { !purchased.isEmpty || suiteCovers || clubCovers }

    enum Source: Equatable, Sendable { case suite, club, purchased, freeClaim }

    func source(of pack: PackID) -> Source? {
        if purchased.contains(pack) { return .purchased }   // an owned pack stays owned after a subscription lapses
        if freeClaim == pack { return .freeClaim }
        if clubCovers { return .club }
        if suiteCovers { return .suite }
        return nil
    }
    func isUnlocked(_ pack: PackID) -> Bool { source(of: pack) != nil }

    /// Whether a skin may be used: free skins always, pack skins when their pack is unlocked.
    func allowsSkin(id: String) -> Bool {
        guard let pack = PackCatalog.pack(forSkinID: id) else { return true }
        return isUnlocked(pack)
    }

    /// The skin choice to actually use. A saved pack skin that is locked (refund, lapsed subscription, entitlement not yet
    /// confirmed) resolves to nil, which means "Automatic", WITHOUT touching the saved choice, so it returns when unlocked.
    func effectiveSkinID(saved: String?) -> String? {
        guard let saved else { return nil }
        return allowsSkin(id: saved) ? saved : nil
    }

    /// Whether the free claim is still available.
    var canClaimFree: Bool { freeClaim == nil }
}

/// A place the free claim is remembered (keychain, iCloud key-value store). Tests use memory.
protocol ClaimBacking {
    func read() -> String?
    func write(_ value: String)
}

/// The one free pack: written once to two places so it survives reinstall and follows the player's devices, then never changed.
struct FreePackClaim {
    let primary: ClaimBacking     // keychain: survives reinstall
    let secondary: ClaimBacking   // iCloud key-value store: follows the Apple Account across devices

    /// The claimed pack. If only one place has it (new device, wiped keychain) the other is repaired. If they disagree the
    /// keychain wins and nothing is overwritten, so the claim never changes after the first write.
    func current() -> PackID? {
        let a = primary.read().flatMap(PackID.init(rawValue:))
        let b = secondary.read().flatMap(PackID.init(rawValue:))
        switch (a, b) {
        case (let a?, nil): secondary.write(a.rawValue); return a
        case (nil, let b?): primary.write(b.rawValue); return b
        case (let a?, _): return a
        case (nil, nil): return nil
        }
    }

    /// Claims `pack` if nothing was claimed yet. Returns false (and changes nothing) when a claim already exists.
    @discardableResult
    func claim(_ pack: PackID) -> Bool {
        guard current() == nil else { return false }
        primary.write(pack.rawValue)
        secondary.write(pack.rawValue)
        return true
    }
}
