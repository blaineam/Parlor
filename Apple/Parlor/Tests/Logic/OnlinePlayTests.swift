// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest

final class OnlinePlayTests: XCTestCase {
    private var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }
    private func store() -> OnlineStore {
        let name = "parlor.online.tests.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        addTeardownBlock { d.removePersistentDomain(forName: name) }
        return OnlineStore(defaults: d)
    }

    // MARK: off by default, and never without the notice

    func testEverythingIsOffByDefault() {
        let s = store()
        for sys in OnlineSystem.allCases {
            XCTAssertFalse(s.profile(sys).enabled)
            XCTAssertFalse(s.isActive(sys, coreInstalled: true))
        }
        XCTAssertFalse(s.noticeAccepted)
        XCTAssertEqual(s.nickname, "")
        // Parlor's own defaults for the core are off too, even where the core itself is on (melonDS DS defaults to Indirect Wi-Fi).
        XCTAssertEqual(CoreDefaults.options(core: "ppsspp", tier: .high)["ppsspp_enable_wlan"], "disabled")
        XCTAssertEqual(CoreDefaults.options(core: "ppsspp", tier: .baseline)["ppsspp_enable_builtin_pro_ad_hoc_server"], "disabled")
        XCTAssertEqual(CoreDefaults.options(core: "ppsspp", tier: .baseline)["ppsspp_enable_upnp"], "disabled")
        XCTAssertEqual(CoreDefaults.options(core: "melonds_ds", tier: .high)["melonds_network_mode"], "disabled")
    }

    func testTheSwitchAloneDoesNothingWithoutTheNotice() {
        let s = store()
        s.setEnabled(.psp, true)
        XCTAssertTrue(s.profile(.psp).enabled)
        XCTAssertFalse(s.isActive(.psp, coreInstalled: true), "the switch without the privacy notice must not connect")
        let launch = OnlineOptions.launch(core: "ppsspp", active: s.isActive(.psp, coreInstalled: true), profile: s.profile(.psp), nickname: "Ada", resolvedIPv4: nil)
        XCTAssertEqual(launch.options["ppsspp_enable_wlan"], "disabled")
        XCTAssertNil(launch.nickname, "no nickname leaves the device while it is off")
        s.acceptNotice()
        XCTAssertTrue(s.isActive(.psp, coreInstalled: true))
        XCTAssertFalse(s.isActive(.psp, coreInstalled: false), "no core installed, nothing to turn on")
        XCTAssertFalse(s.isActive(.nds, coreInstalled: true), "per system")
    }

    func testChoicesAreLocalToThisDeviceNotSynced() {
        let s = store()
        s.setEnabled(.psp, true); s.acceptNotice(); s.setNickname("Ada"); s.setCustom(.psp, "play.example.org")
        let keys = s.defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix("online.") }
        XCTAssertFalse(keys.isEmpty)
        XCTAssertTrue(keys.allSatisfy { !$0.hasPrefix(CoreOptionStore.prefix) && !$0.hasPrefix("display.") }, "display.* keys ride along with iCloud sync")
    }

    // MARK: option mapping

    private func psp(_ id: String, custom: String = "", nick: String = "", ip: String? = nil) -> OnlineLaunch {
        OnlineOptions.launch(core: "ppsspp", active: true, profile: OnlineProfile(enabled: true, serverID: id, customHost: custom), nickname: nick, resolvedIPv4: ip)
    }

    func testPSPPresetTheCoreKnowsUsesItsOwnListEntry() {
        let l = psp("socom", nick: "Ada")
        XCTAssertEqual(l.options["ppsspp_enable_wlan"], "enabled")
        XCTAssertEqual(l.options["ppsspp_change_pro_ad_hoc_server_address"], "socom.cc")
        XCTAssertEqual(l.options["ppsspp_enable_builtin_pro_ad_hoc_server"], "disabled", "Parlor never starts a server")
        XCTAssertEqual(l.options["ppsspp_enable_upnp"], "disabled", "no router port-mapping")
        XCTAssertEqual(l.nickname, "Ada")
        XCTAssertNil(l.problem)
    }

    func testPSPOtherServersGoThroughTheCoresIPAddressDigits() throws {
        let l = psp("mgn", ip: "45.76.246.196")
        XCTAssertEqual(l.options["ppsspp_change_pro_ad_hoc_server_address"], "IP address")
        let digits = OnlineOptions.pspDigitKeys.map { l.options[$0] ?? "?" }.joined()
        XCTAssertEqual(digits, "045076246196")
        XCTAssertEqual(OnlineOptions.pspDigitKeys.count, 12)
        XCTAssertEqual(OnlineOptions.pspDigits("1.2.3.4")?.joined(), "001002003004")
        XCTAssertNil(OnlineOptions.pspDigits("1.2.3"))
        XCTAssertNil(OnlineOptions.pspDigits("256.1.1.1"))
        // A typed-in IP needs no lookup.
        let direct = psp(OnlineServer.customID, custom: "203.0.113.7")
        XCTAssertEqual(OnlineOptions.pspDigitKeys.map { direct.options[$0] ?? "?" }.joined(), "203000113007")
        XCTAssertNil(OnlineOptions.hostNeedingLookup(OnlineProfile(enabled: true, serverID: OnlineServer.customID, customHost: "203.0.113.7")))
        XCTAssertEqual(OnlineOptions.hostNeedingLookup(OnlineProfile(enabled: true, serverID: "mgn")), "psp.mgn.pub")
        XCTAssertNil(OnlineOptions.hostNeedingLookup(OnlineProfile(enabled: true, serverID: "socom")))
    }

    func testAHostThatCannotBeFoundLeavesNetworkingOffAndSaysSo() {
        let l = psp("mgn", ip: nil)
        XCTAssertEqual(l.options["ppsspp_enable_wlan"], "disabled")
        XCTAssertNotNil(l.problem)
        XCTAssertTrue(l.problem!.contains("psp.mgn.pub"))
        XCTAssertNil(l.nickname)
        let bad = psp(OnlineServer.customID, custom: "not a host")
        XCTAssertEqual(bad.options["ppsspp_enable_wlan"], "disabled")
        XCTAssertNotNil(bad.problem)
    }

    func testDSMapsToTheMelonDSDSKeys() {
        let l = OnlineOptions.launch(core: "melonds_ds", active: true, profile: OnlineProfile(enabled: true, serverID: "kaeru"), nickname: "", resolvedIPv4: nil)
        XCTAssertEqual(l.options["melonds_network_mode"], "indirect")
        XCTAssertEqual(l.options["melonds_firmware_wfc_dns"], "178.62.43.212")
        let c = OnlineOptions.launch(core: "melonds_ds", active: true, profile: OnlineProfile(enabled: true, serverID: OnlineServer.customID, customHost: "203.0.113.7"), nickname: "", resolvedIPv4: nil)
        XCTAssertEqual(c.options["melonds_firmware_wfc_dns"], "203.0.113.7")
        let off = OnlineOptions.launch(core: "melonds_ds", active: false, profile: OnlineProfile(enabled: true, serverID: "kaeru"), nickname: "x", resolvedIPv4: nil)
        XCTAssertEqual(off.options, ["melonds_network_mode": "disabled"])
    }

    func testTheBundledDSCoreHasNoOnlineOptionsAndNothingIsSentToIt() {
        // melonDS 0.9.3 (libretro) has no Wi-Fi: no option, no nickname, no change. Online play is simply not available for it.
        XCTAssertNil(OnlineSystem.system(forCore: "melonds"))
        let l = OnlineOptions.launch(core: "melonds", active: true, profile: OnlineProfile(enabled: true, serverID: "kaeru"), nickname: "Ada", resolvedIPv4: nil)
        XCTAssertEqual(l, OnlineLaunch())
    }

    func testMergeLetsOnlinePlayOwnItsKeysAndOnlyThose() {
        let settings = ["ppsspp_internal_resolution": "960x544", "ppsspp_enable_wlan": "enabled", "ppsspp_change_pro_ad_hoc_server_address": "myneighborsushicat.com"]
        let off = OnlineOptions.launch(core: "ppsspp", active: false, profile: OnlineProfile(enabled: true, serverID: "socom"), nickname: "", resolvedIPv4: nil)
        let merged = OnlineOptions.merge(settings: settings, online: off, core: "ppsspp")
        XCTAssertEqual(merged["ppsspp_enable_wlan"], "disabled", "a stray stored value cannot turn networking on")
        XCTAssertNil(merged["ppsspp_change_pro_ad_hoc_server_address"])
        XCTAssertEqual(merged["ppsspp_internal_resolution"], "960x544")
        XCTAssertEqual(OnlineOptions.merge(settings: settings, online: OnlineLaunch(), core: "mgba"), settings)
    }

    func testStoredNetworkValuesNeverSurviveCoreSettingsResolution() {
        let name = "parlor.online.tests.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        defer { d.removePersistentDomain(forName: name) }
        let cs = CoreOptionStore(defaults: d)
        cs.setUser(core: "ppsspp", key: "ppsspp_enable_wlan", value: "enabled")
        cs.setGame(game: "G", core: "ppsspp", key: "ppsspp_enable_upnp", value: "enabled")
        cs.setUser(core: "ppsspp", key: "ppsspp_internal_resolution", value: "960x544")
        let r = cs.resolved(core: "ppsspp", tier: .high, game: "G")
        XCTAssertEqual(r["ppsspp_enable_wlan"], "disabled", "Parlor's default stands; the stored value is dropped")
        XCTAssertEqual(r["ppsspp_enable_upnp"], "disabled")
        XCTAssertEqual(r["ppsspp_internal_resolution"], "960x544")
    }

    // MARK: the deny list

    func testOnlyTheNeededNetworkOptionsAreOnlineOwnedAndTheRestStayDenied() {
        func denied(_ key: String) -> CoreOptionPolicy.Reason? { CoreOptionPolicy.denial(core: "ppsspp", key: key, category: "network") }
        for k in ["ppsspp_enable_wlan", "ppsspp_change_pro_ad_hoc_server_address", "ppsspp_pro_ad_hoc_server_address01", "ppsspp_pro_ad_hoc_server_address12"] {
            XCTAssertEqual(denied(k), .onlineOwned, k)
        }
        for k in ["ppsspp_enable_builtin_pro_ad_hoc_server", "ppsspp_enable_upnp", "ppsspp_upnp_use_original_port", "ppsspp_port_offset", "ppsspp_change_mac_address01", "ppsspp_wlan_channel", "ppsspp_minimum_timeout"] {
            XCTAssertEqual(denied(k), .network, k)
        }
        XCTAssertEqual(CoreOptionPolicy.denial(core: "melonds_ds", key: "melonds_network_mode"), .onlineOwned)
        XCTAssertEqual(CoreOptionPolicy.denial(core: "melonds_ds", key: "melonds_firmware_wfc_dns"), .onlineOwned)
        XCTAssertEqual(CoreOptionPolicy.denial(core: "melonds_ds", key: "melonds_direct_network_interface", category: "network"), .network)
        XCTAssertEqual(CoreOptionPolicy.denial(core: "melonds_ds", key: "melonds_mac_address_mode"), .network)
        // Every key Online play sets is covered by a rule, so the generic Core settings screen can never offer a second way to turn it on.
        for k in OnlineOptions.owned(core: "ppsspp") { XCTAssertNotNil(CoreOptionPolicy.denial(core: "ppsspp", key: k), k) }
        for k in OnlineOptions.owned(core: "melonds_ds") { XCTAssertNotNil(CoreOptionPolicy.denial(core: "melonds_ds", key: k), k) }
    }

    func testOnlineDocsExistAndNameEveryServerSource() throws {
        let docs = try String(contentsOf: root.appendingPathComponent("docs/ONLINE.md"), encoding: .utf8)
        for s in OnlineCatalog.psp + OnlineCatalog.nds {
            XCTAssertTrue(docs.contains(s.host), "docs/ONLINE.md is missing \(s.host)")
            XCTAssertTrue(docs.contains(s.source), "docs/ONLINE.md is missing the source \(s.source)")
        }
        XCTAssertTrue(docs.contains(OnlineCatalog.reviewed), "docs/ONLINE.md should carry the review date")
        let asc = try String(contentsOf: root.appendingPathComponent("docs/ASC-NOTES.md"), encoding: .utf8)
        XCTAssertTrue(asc.contains("Online play"))
    }

    // MARK: typed input

    func testHostInputIsCheckedBeforeAnythingUsesIt() {
        func check(_ s: String) -> (String?, OnlineHostInput.Problem?) { let r = OnlineHostInput.check(s); return (r.host, r.problem) }
        XCTAssertEqual(check("  Play.Example.ORG ").0, "play.example.org")
        XCTAssertEqual(check("203.0.113.7").0, "203.0.113.7")
        XCTAssertEqual(check("").1, .empty)
        XCTAssertEqual(check("https://x.org").1, .hasScheme)
        XCTAssertEqual(check("x.org:27312").1, .hasPort)
        XCTAssertEqual(check("a b.org").1, .hasSpaces)
        XCTAssertEqual(check("::1").1, .ipv6)
        XCTAssertEqual(check("[2001:db8::1]").1, .ipv6)
        XCTAssertEqual(check("999.1.1.1").1, .notAHost)
        XCTAssertEqual(check("0.0.0.0").1, .notAHost)
        XCTAssertEqual(check("224.0.0.1").1, .notAHost)
        XCTAssertEqual(check("nodots").1, .notAHost)
        XCTAssertEqual(check("-bad.example.org").1, .notAHost)
        XCTAssertEqual(check("under_score.org").1, .notAHost)
        // Local-network addresses are allowed, with a warning (the system asks permission).
        let lan = OnlineHostInput.check("192.168.1.20")
        XCTAssertEqual(lan.host, "192.168.1.20"); XCTAssertEqual(lan.problem, .privateAddress("192.168.1.20")); XCTAssertFalse(lan.problem!.blocking)
        XCTAssertEqual(OnlineHostInput.check("localhost").host, "localhost")
    }

    func testNicknameIsCleaned() {
        XCTAssertEqual(OnlineStore.cleanNickname("  Ada_01  "), "Ada_01")
        XCTAssertEqual(OnlineStore.cleanNickname("a<b>c"), "abc")
        XCTAssertEqual(OnlineStore.cleanNickname("abcdefghijklmnop"), "abcdefghij")
        XCTAssertEqual(OnlineStore.cleanNickname("\u{1F600}"), "")
        XCTAssertEqual(OnlineStore.cleanNickname("caf\u{e9}"), "caf")
    }

    // MARK: lists and hints

    func testEveryServerIsWellFormedWithASource() {
        for sys in OnlineSystem.allCases {
            let list = OnlineCatalog.servers(sys)
            XCTAssertFalse(list.isEmpty)
            XCTAssertEqual(Set(list.map(\.id)).count, list.count, "unique ids")
            for s in list {
                XCTAssertNotNil(OnlineHostInput.normalized(s.host), s.host)
                XCTAssertTrue(s.source.hasPrefix("https://"), s.source)
                XCTAssertNotEqual(s.id, OnlineServer.customID)
                if sys == .nds { XCTAssertNotNil(OnlineHostInput.ipv4Octets(s.host), "DNS servers are addresses") }
            }
        }
        XCTAssertEqual(OnlineCatalog.psp.first?.corePreset, "socom.cc")
    }

    func testUnknownStoredServerFallsBackToTheFirstPreset() {
        let s = store()
        s.defaults.set("gone-server", forKey: "online.psp.server")
        XCTAssertEqual(s.profile(.psp).serverID, OnlineCatalog.defaultServer(.psp).id)
        s.setServer(.psp, OnlineServer.customID)
        XCTAssertEqual(s.profile(.psp).serverID, OnlineServer.customID)
    }

    func testGameHints() {
        XCTAssertNotNil(OnlineGameHints.hint(system: .psp, title: "Monster Hunter Portable 3rd"))
        XCTAssertNotNil(OnlineGameHints.hint(system: .nds, title: "Mario Kart DS"))
        XCTAssertNil(OnlineGameHints.hint(system: .psp, title: "Mario Kart DS"))
        XCTAssertNil(OnlineGameHints.hint(system: .nds, title: "Some Homebrew"))
    }

    // MARK: probes

    func testDNSQueryAndAnswerParsing() {
        let q = OnlineDNS.query()
        XCTAssertEqual(Array(q.prefix(2)), [0x50, 0x41])
        XCTAssertEqual(q.count, 12 + (1 + 3) + (1 + 12) + (1 + 3) + 1 + 4)   // header + "nas" "nintendowifi" "net" + root + type/class
        // An answer as a real server sends it: header, the question, one A record with a compression pointer to the name.
        var r = Data([0x50, 0x41, 0x81, 0x80, 0, 1, 0, 1, 0, 0, 0, 0])
        r.append(q.dropFirst(12))
        r.append(contentsOf: [0xC0, 0x0C, 0, 1, 0, 1, 0, 0, 0, 60, 0, 4, 205, 166, 76, 53])
        XCTAssertEqual(OnlineDNS.parseA(r), ["205.166.76.53"])
        // No answer section, wrong id, error code and truncated data are not "answers".
        var empty = r; empty[7] = 0; empty = empty.prefix(q.count)
        XCTAssertEqual(OnlineDNS.parseA(empty), [])
        var wrongID = r; wrongID[0] = 0
        XCTAssertNil(OnlineDNS.parseA(wrongID))
        var nx = r; nx[3] = 0x83
        XCTAssertNil(OnlineDNS.parseA(nx))
        XCTAssertNil(OnlineDNS.parseA(Data([1, 2, 3])))
        XCTAssertNil(OnlineDNS.parseA(Data()))
    }

    func testIPv4LiteralsResolveWithoutTheNetwork() {
        XCTAssertEqual(OnlineResolve.ipv4("203.0.113.7"), "203.0.113.7")
        XCTAssertEqual(OnlineResolve.ipv4("127.0.0.1"), "127.0.0.1")
    }

    func testDSCustomServerMustBeAnIPv4Number() {
        let l = OnlineOptions.launch(core: "melonds_ds", active: true, profile: OnlineProfile(enabled: true, serverID: OnlineServer.customID, customHost: "wfc.example.org"), nickname: "Ada", resolvedIPv4: nil)
        XCTAssertEqual(l.options, ["melonds_network_mode": "disabled"])
        XCTAssertNotNil(l.problem)
        XCTAssertNil(l.nickname)
    }
}
