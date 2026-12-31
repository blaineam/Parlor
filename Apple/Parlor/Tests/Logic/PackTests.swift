// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest

private final class MemoryClaim: ClaimBacking {
    var value: String?
    init(_ v: String? = nil) { value = v }
    func read() -> String? { value }
    func write(_ v: String) { value = v }
}

final class PackTests: XCTestCase {
    // MARK: Catalog

    func testProductIDsAreStableAndDistinctFromTheClub() {
        XCTAssertEqual(PackID.tubes.productID, "com.blainemiller.parlor.pack.tubes")
        XCTAssertEqual(PackID.daylight.productID, "com.blainemiller.parlor.pack.daylight")
        XCTAssertEqual(PackID.pocket.productID, "com.blainemiller.parlor.pack.pocket")
        XCTAssertEqual(Set(PackCatalog.productIDs).count, PackID.allCases.count)
        for id in PackCatalog.productIDs {
            XCTAssertFalse(id.contains(".club."), "Neon Club ids are separate")
            XCTAssertFalse(id.contains(".suite."), "Player Won ids are separate")
            XCTAssertEqual(PackCatalog.pack(forProductID: id)?.productID, id)
        }
        XCTAssertNil(PackCatalog.pack(forProductID: "com.blainemiller.parlor.club.lifetime"))
        XCTAssertNil(PackCatalog.pack(forProductID: "com.blainemiller.parlor.pack.nope"))
    }

    func testEveryPackPaletteBelongsToExactlyOnePack() {
        let keys = BuiltInSkins.packPalettes.map(\.key)
        XCTAssertEqual(Set(keys).count, keys.count, "palette keys are unique")
        let claimed = PackID.allCases.flatMap(\.paletteKeys)
        XCTAssertEqual(Set(claimed), Set(keys), "every sold palette is in a pack and every pack key is a palette")
        XCTAssertEqual(claimed.count, Set(claimed).count, "no palette in two packs")
        for pack in PackID.allCases { XCTAssertEqual(pack.paletteKeys.count, 4, pack.rawValue) }
    }

    func testPaletteKeysDoNotCollideWithFreeOnes() {
        let free = Set(BuiltInSkins.palettes.map(\.key))
        XCTAssertTrue(free.isDisjoint(with: BuiltInSkins.packPalettes.map(\.key)))
        let names = BuiltInSkins.allPalettes.map(\.name)
        XCTAssertEqual(Set(names).count, names.count)
    }

    func testNothingThatShippedFreeIsInAPack() {
        // Core stays free: every classic skin, every free palette and every user/imported skin is ungated.
        for skin in BuiltInSkins.all where PackCatalog.pack(forSkinID: skin.id) == nil {
            XCTAssertTrue(PackEntitlements().allowsSkin(id: skin.id), skin.id)
        }
        for p in BuiltInSkins.palettes {
            for f in BuiltInSkins.Family.allCases { XCTAssertNil(PackCatalog.pack(forSkinID: "parlor.\(p.key).\(f.rawValue)")) }
        }
        for c in BuiltInSkins.Classic.allCases { XCTAssertNil(PackCatalog.pack(forSkinID: c.id), c.id) }
        for id in ["user.abc123", "imported.foo", "parlor", "parlor.slate", "none", ""] { XCTAssertNil(PackCatalog.pack(forSkinID: id), id) }
        XCTAssertTrue(PackEntitlements().allowsSkin(id: "user.abc123"))
    }

    func testPackSkinsExistForEveryFamilyAndResolveToLayouts() {
        for pack in PackID.allCases {
            for key in pack.paletteKeys {
                for f in BuiltInSkins.Family.allCases {
                    let id = "parlor.\(key).\(f.rawValue)"
                    XCTAssertEqual(PackCatalog.pack(forSkinID: id), pack, id)
                    XCTAssertNotNil(BuiltInSkins.skin(id: id), id)
                    XCTAssertNotNil(BuiltInSkins.layout(skinID: id, width: 390, height: 844, unit: 1, orientation: .portrait), id)
                }
            }
        }
    }

    func testAutomaticSkinNeverComesFromAPack() {
        for system in ["nes", "snes", "gb", "gba", "psx", "genesis", "n64", "flash"] {
            let first = BuiltInSkins.defaultSkin(for: system)
            XCTAssertNotNil(first, system)
            XCTAssertNil(PackCatalog.pack(forSkinID: first?.id ?? ""), "\(system): Automatic must be free")
        }
    }

    func testPackPalettesAreReadable() {
        func lum(_ hex: String) -> Double {
            let c = RGBA(hex: hex)!
            func f(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * f(c.r) + 0.7152 * f(c.g) + 0.0722 * f(c.b)
        }
        for p in BuiltInSkins.packPalettes {
            let a = lum(p.text), b = lum(p.background)
            let ratio = (max(a, b) + 0.05) / (min(a, b) + 0.05)
            XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(p.name) text on background \(ratio)")
        }
    }

    // MARK: Rules

    func testSourcesAndPriority() {
        var e = PackEntitlements()
        XCTAssertFalse(e.isUnlocked(.tubes))
        e.freeClaim = .daylight
        XCTAssertEqual(e.source(of: .daylight), .freeClaim)
        XCTAssertNil(e.source(of: .tubes))
        e.purchased = [.tubes, .daylight]
        XCTAssertEqual(e.source(of: .tubes), .purchased)
        XCTAssertEqual(e.source(of: .daylight), .purchased, "owning beats the claim label")
        XCTAssertNil(e.source(of: .pocket))
        e.suiteCovers = true
        XCTAssertEqual(e.source(of: .pocket), .suite)
        for p in PackID.allCases { XCTAssertTrue(e.isUnlocked(p)) }
    }

    func testPlayerWonUnlocksEverythingWhileSubscribedAndLapsesCleanly() {
        var e = PackEntitlements(purchased: [.tubes], freeClaim: .pocket, suiteCovers: true)
        for p in PackID.allCases { XCTAssertTrue(e.isUnlocked(p)) }
        e.suiteCovers = false   // the subscription ended
        XCTAssertTrue(e.isUnlocked(.tubes), "bought stays")
        XCTAssertTrue(e.isUnlocked(.pocket), "the free pack stays")
        XCTAssertFalse(e.isUnlocked(.daylight), "only the subscription-only pack locks again")
    }

    func testLockedSavedSkinFallsBackWithoutLosingTheChoice() {
        let saved = "parlor.cherry.fourButton"
        var e = PackEntitlements()
        XCTAssertNil(e.effectiveSkinID(saved: saved), "locked resolves to Automatic")
        XCTAssertEqual(e.effectiveSkinID(saved: "parlor.slate.fourButton"), "parlor.slate.fourButton")
        XCTAssertEqual(e.effectiveSkinID(saved: "user.mine"), "user.mine")
        XCTAssertNil(e.effectiveSkinID(saved: nil))
        e.purchased = [.tubes]
        XCTAssertEqual(e.effectiveSkinID(saved: saved), saved, "the saved choice returns once unlocked")
    }

    func testNoGateForAnyoneJoiningAGame() {
        // Skins are per-device presentation: nothing about a pack is sent to friends or netplay, so a joiner never needs one.
        // The API has no join or guest entry point by design; this pins the only gate (a skin id) to local presentation.
        let e = PackEntitlements()
        XCTAssertTrue(e.allowsSkin(id: "parlor.slate.twoButton"))
        XCTAssertEqual(Set(PackID.allCases.map(\.rawValue)), ["tubes", "daylight", "pocket"])
    }

    // MARK: Free claim

    func testFreeClaimIsOneTimeAndFinal() {
        let k = MemoryClaim(), c = MemoryClaim()
        let claim = FreePackClaim(primary: k, secondary: c)
        XCTAssertNil(claim.current())
        XCTAssertTrue(claim.claim(.pocket))
        XCTAssertFalse(claim.claim(.tubes), "a second claim is refused")
        XCTAssertEqual(claim.current(), .pocket)
        XCTAssertEqual(k.value, "pocket"); XCTAssertEqual(c.value, "pocket", "written to both places")
    }

    func testFreeClaimSurvivesReinstallAndSyncs() {
        // Reinstall: keychain survives, iCloud may be empty. New device: iCloud has it, keychain empty.
        let k1 = MemoryClaim("tubes"), c1 = MemoryClaim()
        XCTAssertEqual(FreePackClaim(primary: k1, secondary: c1).current(), .tubes)
        XCTAssertEqual(c1.value, "tubes", "iCloud store repaired")
        let k2 = MemoryClaim(), c2 = MemoryClaim("daylight")
        XCTAssertEqual(FreePackClaim(primary: k2, secondary: c2).current(), .daylight)
        XCTAssertEqual(k2.value, "daylight", "keychain repaired")
    }

    func testFreeClaimNeverChangesWhenPlacesDisagree() {
        let k = MemoryClaim("tubes"), c = MemoryClaim("pocket")
        let claim = FreePackClaim(primary: k, secondary: c)
        XCTAssertEqual(claim.current(), .tubes)
        XCTAssertEqual(c.value, "pocket", "nothing is overwritten")
        XCTAssertFalse(claim.claim(.daylight))
        XCTAssertEqual(k.value, "tubes")
    }

    func testGarbageClaimValuesAreIgnored() {
        let claim = FreePackClaim(primary: MemoryClaim("gold"), secondary: MemoryClaim(""))
        XCTAssertNil(claim.current())
        XCTAssertTrue(claim.claim(.tubes))
    }
}

final class PackCopyTests: XCTestCase {
    /// The optional-support note must exist in all nine store locales (Sources/Sync/App/Localizable.xcstrings), with the approved ending.
    func testSupportNoteHasNineLocales() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Sync/App/Localizable.xcstrings")
        guard let data = try? Data(contentsOf: url) else { throw XCTSkip("catalog not on this machine") }
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try XCTUnwrap(root["strings"] as? [String: Any])
        let note = try XCTUnwrap(strings["pack.supportNote"] as? [String: Any])
        let locs = try XCTUnwrap(note["localizations"] as? [String: Any])
        XCTAssertEqual(Set(locs.keys), ["en", "de", "es", "fr", "it", "ja", "ko", "pt-BR", "zh-Hans"])
        for (loc, v) in locs {
            let value = ((v as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String ?? ""
            XCTAssertGreaterThan(value.count, 60, loc)
            XCTAssertTrue(value.contains("24"), loc)
            if loc == "en" { XCTAssertTrue(value.hasSuffix("the app keeps working either way."), value) }
        }
    }

    func testClubMembersGetEveryPackAndOwnedPacksStayOwned() {
        var e = PackEntitlements(purchased: [.tubes], freeClaim: nil, suiteCovers: false, clubCovers: true)
        XCTAssertEqual(e.source(of: .tubes), .purchased)
        XCTAssertEqual(e.source(of: .daylight), .club)
        e.clubCovers = false   // the membership ended
        XCTAssertNotNil(e.source(of: .tubes), "a bought pack survives a lapsed membership")
        XCTAssertNil(e.source(of: .daylight))
    }

    /// Who is never offered the club: anyone who bought a pack, the club or the Suite. The free pack is not a purchase.
    func testAnyPurchaseCountsAsPaid() {
        XCTAssertFalse(PackEntitlements().isPaid)
        XCTAssertFalse(PackEntitlements(freeClaim: .pocket).isPaid)
        XCTAssertTrue(PackEntitlements(purchased: [.tubes]).isPaid)
        XCTAssertTrue(PackEntitlements(suiteCovers: true).isPaid)
        XCTAssertTrue(PackEntitlements(clubCovers: true).isPaid)
    }

    func testOnlyARealSessionCountsTowardTheOffer() {
        let start = Date(timeIntervalSince1970: 0)
        XCTAssertFalse(PlaySession.counts(from: start, to: start.addingTimeInterval(299)))
        XCTAssertTrue(PlaySession.counts(from: start, to: start.addingTimeInterval(300)))
    }
}
