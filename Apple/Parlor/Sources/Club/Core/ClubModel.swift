// SPDX-License-Identifier: AGPL-3.0-or-later
// Neon Club entitlement model (docs/NEON-CLUB.md). Pure Foundation: no StoreKit, no UI, no network. Built by `swift test`
// (Package.swift, target ParlorClubCore) and by the app. Nothing here touches games, ROMs or any server.
import Foundation

/// What a membership unlocks. New things only; see `FreeCapability` for what must never be gated.
public enum ClubFeature: String, CaseIterable, Sendable {
    case cosmeticExtras
    case cloudLibrary
}

/// Everything that is free today and must stay free for non-members on every platform, tvOS included.
/// A test asserts each one is allowed with no membership and that the sync core never references the club.
public enum FreeCapability: String, CaseIterable, Sendable {
    case allCoresAndSystems
    case shippedSkinsThemesIcons
    case importedAndMadeSkins
    case librarySync
    case saveAndStateSync
    case gameAndDiscFileSync          // CKAsset parts through the user's own iCloud
    case onDemandDownload
    case continuePlayingAcrossDevices
    case tvStandalone                  // Apple TV receives its games from iPhone/Mac with no club
    case mirrorFolderSync
    case netplayAndRemoteSeat
    case achievementsCheatsCapture
}

public enum ClubPlan: String, CaseIterable, Sendable, Codable {
    case monthly, yearly, lifetime
    public var productID: String { "com.blainemiller.parlor.club.\(rawValue)" }
    public var isSubscription: Bool { self != .lifetime }
    public init?(productID: String) {
        guard let p = ClubPlan.allCases.first(where: { $0.productID == productID }) else { return nil }
        self = p
    }
    public static var subscriptionGroupName: String { "Neon Club" }
}

public enum ClubSource: String, Sendable, Codable { case none, appStore, playBilling, license }

/// A platform-neutral, already verified purchase record. Adapters (StoreKit, Play Billing, license tokens) build these.
public struct ClubTransaction: Equatable, Sendable {
    public var productID: String
    public var purchaseDate: Date
    public var expirationDate: Date?
    public var revocationDate: Date?
    public init(productID: String, purchaseDate: Date, expirationDate: Date? = nil, revocationDate: Date? = nil) {
        self.productID = productID; self.purchaseDate = purchaseDate
        self.expirationDate = expirationDate; self.revocationDate = revocationDate
    }
}

public enum ClubState: Equatable, Sendable, Codable {
    case none
    case member(plan: ClubPlan, expires: Date?)
    public var isMember: Bool { if case .member = self { return true } else { return false } }
}

public enum ClubResolver {
    /// Lifetime beats everything and never expires. Otherwise the subscription with the latest expiry wins.
    /// Unknown products, revoked and expired records are ignored.
    public static func resolve(_ transactions: [ClubTransaction], now: Date) -> ClubState {
        var best: (plan: ClubPlan, expires: Date?)?
        for t in transactions {
            guard let plan = ClubPlan(productID: t.productID), t.revocationDate == nil else { continue }
            if plan == .lifetime { return .member(plan: .lifetime, expires: nil) }
            guard let exp = t.expirationDate, exp > now else { continue }
            if best == nil || exp > (best?.expires ?? .distantPast) { best = (plan, exp) }
        }
        if let b = best { return .member(plan: b.plan, expires: b.expires) }
        return .none
    }
}

public struct ClubEntitlement: Equatable, Sendable, Codable {
    public var state: ClubState
    public var source: ClubSource
    public var verifiedAt: Date
    public init(state: ClubState = .none, source: ClubSource = .none, verifiedAt: Date = .distantPast) {
        self.state = state; self.source = source; self.verifiedAt = verifiedAt
    }
    public static let none = ClubEntitlement()

    /// The entitlement as of `now`: a cached subscription is honoured until its own expiry date and no longer.
    public func effective(at now: Date) -> ClubEntitlement {
        if case .member(_, let exp?) = state, exp <= now { return ClubEntitlement(state: .none, source: source, verifiedAt: verifiedAt) }
        return self
    }
}

public enum ClubGate {
    public static func allows(_ feature: ClubFeature, _ e: ClubEntitlement, now: Date = Date()) -> Bool {
        e.effective(at: now).state.isMember
    }
    /// Free capabilities are never gated, by anything.
    public static func allows(_ capability: FreeCapability, _ e: ClubEntitlement, now: Date = Date()) -> Bool { true }

    /// Club cosmetics are recognised by id prefix; anything else is free forever and never passes through the gate.
    public static let cosmeticPrefix = "club."
    public static func isClubCosmetic(id: String) -> Bool { id.hasPrefix(cosmeticPrefix) }
    /// Whether the item may be applied now. Lapsed members keep the item and their choice; it just is not applied.
    public static func canApplyCosmetic(id: String, _ e: ClubEntitlement, now: Date = Date()) -> Bool {
        !isClubCosmetic(id: id) || allows(.cosmeticExtras, e, now: now)
    }
}

/// The platform seam: StoreKit 2 on Apple (`ClubStore`), Play Billing on Android, a signed-token hook on desktop.
public protocol EntitlementProvider: Sendable {
    func currentEntitlement() async -> ClubEntitlement
}

/// Last verified entitlement kept on the device so the app works offline.
public struct ClubCache {
    public static let key = "club.entitlement.v1"
    let defaults: UserDefaults
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    public func load() -> ClubEntitlement {
        guard let d = defaults.data(forKey: Self.key), let e = try? JSONDecoder().decode(ClubEntitlement.self, from: d) else { return .none }
        return e
    }
    public func save(_ e: ClubEntitlement) {
        if let d = try? JSONEncoder().encode(e) { defaults.set(d, forKey: Self.key) }
    }
    public func clear() { defaults.removeObject(forKey: Self.key) }
}

/// Release gate (docs/NEON-CLUB.md): the club storefront stays hidden in release builds until steps 3 and 4 ship.
public enum ClubRelease {
    public static let isOpen = false
    public static func storefrontVisible(debug: Bool, arguments: [String]) -> Bool {
        isOpen || debug || arguments.contains("--club")
    }
}

/// Links every paywall carries.
public enum ClubLinks {
    public static let privacy = URL(string: "https://wemiller.com/privacy/")!
    public static let terms = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
    public static let manageApple = URL(string: "https://apps.apple.com/account/subscriptions")!
}
