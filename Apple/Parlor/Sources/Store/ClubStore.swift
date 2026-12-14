// SPDX-License-Identifier: AGPL-3.0-or-later
//
// ClubStore: StoreKit 2 for Neon Club (monthly, yearly, lifetime), the Player Won / Ultimate benefit, and the "installed before the
// club existed" check. The decisions live in Core/ClubPolicy.swift; this file only gathers the facts and publishes them.
// Fails OPEN: anything that cannot be verified never locks a player out of a feature they already had.
//
import Foundation
import Observation
import StoreKit

enum ClubProductID {
    static let monthly = "com.blainemiller.parlor.club.monthly"
    static let yearly = "com.blainemiller.parlor.club.yearly"
    static let lifetime = "com.blainemiller.parlor.club.lifetime"
    static let all = [monthly, yearly, lifetime]
}

/// Where the facts come from. Nothing here touches UI state, so it is callable from default arguments.
struct ClubBridge: Sendable {
    static let shared = ClubBridge()

    /// A verified, unrevoked club purchase (a live subscription or the lifetime).
    func ownsClub() async -> Bool {
        for await result in Transaction.currentEntitlements {
            if case .verified(let tx) = result, tx.revocationDate == nil, ClubProductID.all.contains(tx.productID) { return true }
        }
        return false
    }

    /// Player Won / Ultimate carry the club benefits (SuiteAccess `grants(.neonClub)`).
    func suiteGrants() async -> Bool { await SuiteBridge.shared.grantsNeonClub() }

    func products() async -> [Product] {
        ((try? await Product.products(for: ClubProductID.all)) ?? []).sorted { $0.price < $1.price }
    }

    func buy(_ product: Product) async throws -> Bool {
        if case .success(.verified(let tx)) = try await product.purchase() { await tx.finish(); return true }
        return false
    }

    func sync() async { try? await AppStore.sync() }

    /// The first install's version and how this build was installed; nil when the App Store cannot be asked (offline, unverified).
    func appInstall() async -> (version: String?, environment: ClubEnvironment)? {
        guard let result = try? await AppTransaction.shared, case .verified(let tx) = result else { return nil }
        let env: ClubEnvironment
        switch tx.environment {
        case .production: env = .production
        case .sandbox: env = .sandbox
        default: env = .xcode
        }
        return (tx.originalAppVersion, env)
    }
}

/// One plan as the screen shows it. Built from the StoreKit product (the only source of prices), or supplied by a capture.
struct ClubPlan: Identifiable, Equatable {
    let id: String
    let price: Decimal
    let displayPrice: String
}

/// A plain, thread-safe mirror of "is every club feature open", for code that is not on the main actor (capture, the emulation
/// session). `ClubStore` keeps it current. Starts open: until the answer is known, nobody is locked.
enum ClubAccess {
    nonisolated(unsafe) static var isOpen = true
}

@Observable
@MainActor
final class ClubStore {
    static let shared = ClubStore()

    private(set) var isMember: Bool
    private(set) var grandfather: Grandfather
    private(set) var products: [Product] = []
    private(set) var isWorking = false
    var message: String?
    /// App Review screenshots and previews only: the simulator has no StoreKit products, so a capture sets what the screen shows.
    var captureOpen: Bool? { didSet { publish() } }
    var capturePlans: [ClubPlan] = []
    /// What the screen offers: the StoreKit products, or (capture rig only) the plans it was handed.
    var plans: [ClubPlan] { products.isEmpty ? capturePlans : products.map { ClubPlan(id: $0.id, price: $0.price, displayPrice: $0.displayPrice) } }

    /// Every club feature is available: a member (own purchase, Player Won, Ultimate) or a grandfathered install.
    var isOpen: Bool { captureOpen ?? ClubPolicy.isOpen(member: isMember, grandfather: grandfather) }
    /// Shown as "Yours, thanks for being early" when the only reason everything is open is the install date.
    var isEarlySupporter: Bool { !isMember && grandfather == .yes }

    func allows(_ feature: ClubFeature) -> Bool { isOpen }
    func canSaveSlot(_ n: Int, existing: Set<Int>) -> Bool { ClubPolicy.canSaveSlot(n, existing: existing, open: isOpen) }

    @ObservationIgnored private let bridge: ClubBridge
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let memory: ClaimBacking
    @ObservationIgnored private let ownsClub: () async -> Bool
    @ObservationIgnored private let suiteGrants: () async -> Bool
    @ObservationIgnored private let loadProducts: () async -> [Product]
    @ObservationIgnored private let appInstall: () async -> (version: String?, environment: ClubEnvironment)?
    @ObservationIgnored private let cutoff: String?
    @ObservationIgnored private static let memberKey = "parlor.club.member"
    @ObservationIgnored private var updates: Task<Void, Never>?

    /// `cutoff` is the first build number (iOS, tvOS) or version (macOS) that has the club, set per platform in Info.plist
    /// (`ParlorClubGrandfatherBelow`). Empty or missing means "not configured": nobody is locked.
    init(bridge: ClubBridge = .shared,
         defaults: UserDefaults = .standard,
         memory: ClaimBacking = KeychainClaimBacking(service: "com.blainemiller.parlor.club.grandfather"),
         cutoff: String? = Bundle.main.object(forInfoDictionaryKey: "ParlorClubGrandfatherBelow") as? String,
         ownsClub: (() async -> Bool)? = nil,
         suiteGrants: (() async -> Bool)? = nil,
         products: (() async -> [Product])? = nil,
         appInstall: (() async -> (version: String?, environment: ClubEnvironment)?)? = nil) {
        self.bridge = bridge
        self.defaults = defaults
        self.memory = memory
        self.cutoff = cutoff
        self.ownsClub = ownsClub ?? { await bridge.ownsClub() }
        self.suiteGrants = suiteGrants ?? { await bridge.suiteGrants() }
        self.loadProducts = products ?? { await bridge.products() }
        self.appInstall = appInstall ?? { await bridge.appInstall() }
        isMember = defaults.bool(forKey: Self.memberKey)
        // The last verified answer is remembered so the app starts right offline; nothing remembered means unknown (open).
        grandfather = memory.read().flatMap { Grandfather(stored: $0) } ?? .unknown
        publish()
    }

    private func publish() { ClubAccess.isOpen = isOpen }

    func start() {
        guard updates == nil else { return }
        updates = Task { [weak self] in
            for await result in Transaction.updates {
                if case .verified(let tx) = result { await tx.finish() }
                await self?.refresh()
            }
        }
        Task { await refresh() }
    }

    func refresh() async {
        let member = await ownsClub() ? true : await suiteGrants()
        isMember = member
        defaults.set(member, forKey: Self.memberKey)
        if let install = await appInstall() {
            let g = ClubPolicy.grandfather(originalVersion: install.version, cutoff: cutoff, environment: install.environment)
            // A verified "yes" is sticky: unknown never replaces it, and a TestFlight/Xcode build (which can never grandfather) never downgrades it.
            let keepYes = grandfather == .yes && (g == .unknown || install.environment != .production)
            if g != .unknown, !keepYes {
                grandfather = g
                memory.write(g.stored)
            }
        }
        publish()
        if products.isEmpty { products = await loadProducts() }
    }

    func buy(_ product: Product) async {
        isWorking = true; defer { isWorking = false }
        do { if try await bridge.buy(product) { await refresh() } } catch { message = error.localizedDescription }
    }

    func buy(planID: String) async {
        guard let product = products.first(where: { $0.id == planID }) else { return }
        await buy(product)
    }

    func restore() async {
        isWorking = true; defer { isWorking = false }
        await bridge.sync()
        await refresh()
        if !isMember { message = "No earlier purchase was found for this Apple Account." }
    }
}

extension Grandfather {
    fileprivate init?(stored: String) {
        switch stored { case "yes": self = .yes; case "no": self = .no; case "unknown": self = .unknown; default: return nil }
    }
    fileprivate var stored: String { switch self { case .yes: "yes"; case .no: "no"; case .unknown: "unknown" } }
}
