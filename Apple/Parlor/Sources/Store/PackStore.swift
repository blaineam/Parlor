// SPDX-License-Identifier: AGPL-3.0-or-later
//
// PackStore: StoreKit 2 for the three one-time packs, the one free claim, and the Player Won bridge. The decisions
// live in PackAccess.swift; this file only gathers the facts and publishes them.
//
import Foundation
import Observation
import StoreKit
import MillerSuite
#if canImport(Security)
import Security
#endif

/// Where purchase facts come from, so tests can drive the store without an App Store.
protocol PackPurchaseSource {
    func purchasedPacks() async -> Set<PackID>
    func products() async -> [PackID: Product]
    func purchase(_ pack: PackID) async throws -> Bool
    func sync() async
}

struct StoreKitPackSource: PackPurchaseSource {
    func purchasedPacks() async -> Set<PackID> {
        var out: Set<PackID> = []
        for await result in Transaction.currentEntitlements {
            if case .verified(let tx) = result, tx.revocationDate == nil, let pack = PackCatalog.pack(forProductID: tx.productID) { out.insert(pack) }
        }
        return out
    }

    func products() async -> [PackID: Product] {
        let found = (try? await Product.products(for: PackCatalog.productIDs)) ?? []
        return Dictionary(uniqueKeysWithValues: found.compactMap { p in PackCatalog.pack(forProductID: p.id).map { ($0, p) } })
    }

    func purchase(_ pack: PackID) async throws -> Bool {
        guard let product = await products()[pack] else { return false }
        switch try await product.purchase() {
        case .success(.verified(let tx)): await tx.finish(); return true
        default: return false
        }
    }

    func sync() async { try? await AppStore.sync() }
}

/// Keychain and iCloud key-value storage for the free claim.
struct KeychainClaimBacking: ClaimBacking {
    var service = "com.blainemiller.parlor.freepack"
    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "claim"]
    }
    func read() -> String? {
        var q = query; q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    func write(_ value: String) {
        let data = Data(value.utf8)
        if SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary) == errSecSuccess { return }
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }
}

struct KVSClaimBacking: ClaimBacking {
    static let key = "parlor.freepack.claim"
    func read() -> String? { NSUbiquitousKeyValueStore.default.string(forKey: Self.key) }
    func write(_ value: String) {
        NSUbiquitousKeyValueStore.default.set(value, forKey: Self.key)
        NSUbiquitousKeyValueStore.default.synchronize()
    }
}

/// Player Won (and Ultimate) through the shared Miller Suite package. The package's actor is asked off the UI thread and the
/// answer is cached into a Bool, which is all the rest of the app ever reads.
final class SuiteBridge: @unchecked Sendable {
    static let shared = SuiteBridge()
    let access: SuiteAccess?

    /// The keychain group the iOS entitlements share with the sibling apps (team 8ZVSPZYSVF). Mac and Apple TV keep their own item.
    static let sharedKeychainGroup: String? = {
        #if os(iOS) && !targetEnvironment(simulator)
        return "8ZVSPZYSVF.com.blainemiller.suite"
        #else
        return nil
        #endif
    }()

    init() {
        // The verifier needs Apple Root CA G3 (public; bundled, checked against its published fingerprint by the package script).
        // Missing means no subscription is ever honoured: it fails closed, it never fails open.
        guard let url = Bundle.main.url(forResource: "AppleRootCA-G3", withExtension: "cer"), let der = try? Data(contentsOf: url) else {
            access = nil
            return
        }
        // One rule for every app (MillerSuite): sandbox purchases count only in a build installed with a sandbox receipt
        // (TestFlight, App Review), so a Suite bought in another app's TestFlight build unlocks this one too.
        let environments = SuiteEnvironment.forThisBuild
        // The app list is private to the owner: the registry is bundled at build time and is never committed. A build without it
        // (public CI, a contributor's checkout) has no Player Won and sells nothing; the packs themselves still work.
        guard let regURL = Bundle.main.url(forResource: "miller-suite-registry", withExtension: "json"),
              let regData = try? Data(contentsOf: regURL), let catalog = try? SuiteCatalog(registryJSON: regData) else {
            access = nil
            return
        }
        let verifier = SuiteVerifier(trust: AppleChainTrust(rootCertificateDER: der),
                                     allowedBundleIDs: catalog.sellingBundleIDs, acceptedEnvironments: environments)
        // This app's own keychain item caches the verified entitlement for offline launches. Sharing it with the sibling
        // apps needs the `com.blainemiller.suite` keychain group and iCloud container added to the entitlements at release
        // time (see docs/PACKS.md); until then a subscription bought in another app is picked up once it is bought or restored here.
        access = SuiteAccess(verifier: verifier, stores: [KeychainEntitlementStore(accessGroup: Self.sharedKeychainGroup, service: "com.blainemiller.suite.entitlement")],
                             own: StoreKitSuiteSource(bundleID: PackCatalog.bundleID), catalog: catalog)
    }

    func covers() async -> Bool {
        guard let access else { return false }
        await access.refresh()
        return await access.covers(bundleID: PackCatalog.bundleID)
    }

    /// The Player Won / Ultimate subscriptions this app sells (`SuiteProductID.sellable(in: .game)`), cheapest first. Empty until they exist in
    /// App Store Connect, or when the verifier is unavailable (nothing is offered that could not be honoured).
    func sellableProducts() async -> [Product] {
        guard access != nil else { return [] }
        let ids = StoreKitSuiteSource.productIDs(bundleID: PackCatalog.bundleID, family: .game)
        return ((try? await Product.products(for: ids)) ?? []).sorted { $0.price < $1.price }
    }

    /// Whether Player Won also carries the Neon Club benefits (the club's own UI reads this; it is not built here).
    func grantsNeonClub() async -> Bool { await access?.grants(.neonClub) ?? false }
}

@Observable
@MainActor
final class PackStore {
    static let shared = PackStore()

    private(set) var entitlements: PackEntitlements
    private(set) var products: [PackID: Product] = [:]
    private(set) var suiteProducts: [Product] = []
    private(set) var grantsNeonClub = false
    private(set) var isWorking = false
    var message: String?
    /// App Review screenshots only (PackScreenshotTests): the simulator has no StoreKit products, so the capture sets the prices the store will show.
    var capturePrices: [PackID: String] = [:]

    /// The price on the buy button: the App Store's own text, or the capture rig's.
    func priceText(_ pack: PackID) -> String? { products[pack]?.displayPrice ?? capturePrices[pack] }

    @ObservationIgnored private let source: PackPurchaseSource
    @ObservationIgnored private let claim: FreePackClaim
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let suiteCovers: () async -> Bool
    @ObservationIgnored private let loadSuiteProducts: () async -> [Product]
    @ObservationIgnored private let grantsClub: () async -> Bool
    @ObservationIgnored private let clubCovers: () async -> Bool
    @ObservationIgnored private static let suiteCacheKey = "parlor.packs.suiteCovers"
    @ObservationIgnored private static let clubCacheKey = "parlor.packs.clubCovers"
    @ObservationIgnored private static let ownedCacheKey = "parlor.packs.owned"
    @ObservationIgnored private var updates: Task<Void, Never>?

    /// Last verified answers are cached so the app starts unlocked offline; every launch and foreground re-checks.
    init(source: PackPurchaseSource = StoreKitPackSource(),
         claim: FreePackClaim = FreePackClaim(primary: KeychainClaimBacking(), secondary: KVSClaimBacking()),
         defaults: UserDefaults = .standard,
         suiteCovers: @escaping () async -> Bool = { await SuiteBridge.shared.covers() },
         suiteProducts: @escaping () async -> [Product] = { await SuiteBridge.shared.sellableProducts() },
         grantsClub: @escaping () async -> Bool = { await SuiteBridge.shared.grantsNeonClub() },
         clubCovers: @escaping () async -> Bool = { await ClubBridge.shared.ownsClub() }) {
        self.source = source
        self.claim = claim
        self.defaults = defaults
        self.suiteCovers = suiteCovers
        self.loadSuiteProducts = suiteProducts
        self.grantsClub = grantsClub
        self.clubCovers = clubCovers
        var e = PackEntitlements()
        e.purchased = Set((defaults.stringArray(forKey: Self.ownedCacheKey) ?? []).compactMap(PackID.init(rawValue:)))
        e.suiteCovers = defaults.bool(forKey: Self.suiteCacheKey)
        e.clubCovers = defaults.bool(forKey: Self.clubCacheKey)
        e.freeClaim = claim.current()
        entitlements = e
    }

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
        var e = entitlements
        e.purchased = await source.purchasedPacks()
        e.freeClaim = claim.current()
        e.suiteCovers = await suiteCovers()
        e.clubCovers = await clubCovers()
        apply(e)
        if products.isEmpty { products = await source.products() }
        if suiteProducts.isEmpty { suiteProducts = await loadSuiteProducts() }
        grantsNeonClub = await grantsClub()
    }

    func buy(_ pack: PackID) async {
        isWorking = true; defer { isWorking = false }
        do {
            if try await source.purchase(pack) { await refresh() }
        } catch { message = error.localizedDescription }
    }

    func buySuite(_ product: Product) async {
        isWorking = true; defer { isWorking = false }
        do {
            if case .success(.verified(let tx)) = try await product.purchase() { await tx.finish(); await refresh() }
        } catch { message = error.localizedDescription }
    }

    /// The one free pack. Once made it is final.
    func claimFree(_ pack: PackID) {
        guard claim.claim(pack) else { return }
        var e = entitlements
        e.freeClaim = pack
        apply(e)
    }

    func restore() async {
        isWorking = true; defer { isWorking = false }
        await source.sync()
        await refresh()
        if entitlements.purchased.isEmpty && !entitlements.suiteCovers {
            message = "No earlier purchase was found for this Apple Account."
        }
    }

    private func apply(_ e: PackEntitlements) {
        entitlements = e
        defaults.set(e.purchased.map(\.rawValue).sorted(), forKey: Self.ownedCacheKey)
        defaults.set(e.suiteCovers, forKey: Self.suiteCacheKey)
        defaults.set(e.clubCovers, forKey: Self.clubCacheKey)
    }
}
