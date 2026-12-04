// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest

final class CoreOptionsTests: XCTestCase {
    private var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    /// What `ph_options_json` returns for a v2 core with categories, a restart-labelled option and a core-hidden one.
    private let v2 = """
    {"format":"v2","dynamic":true,
     "categories":[{"key":"video","desc":"Video","info":"Picture options."},{"key":"system","desc":"System","info":""}],
     "options":[
      {"key":"core_scale","desc":"Internal Scale","info":"How many times bigger than the console's own picture.","category":"video","default":"2x","value":"2x","visible":true,"apply":"unknown",
       "values":[{"value":"1x","label":"Native"},{"value":"2x","label":"2x"},{"value":"4x","label":"4x"}]},
      {"key":"core_filter","desc":"Smoothing","info":"","category":"video","default":"disabled","value":"disabled","visible":true,"apply":"live",
       "values":[{"value":"disabled","label":"disabled"},{"value":"enabled","label":"enabled"}]},
      {"key":"core_model","desc":"Console Model (Restart)","info":"","category":"system","default":"auto","value":"auto","visible":true,"apply":"unknown",
       "values":[{"value":"auto","label":"Auto"},{"value":"a","label":"A"}]},
      {"key":"core_secret","desc":"Hidden by the core","info":"","category":"system","default":"x","value":"x","visible":false,"apply":"unknown","values":[{"value":"x","label":"x"}]},
      {"key":"core_loose","desc":"Loose option","info":"Needs a restart to apply.","category":"","default":"a","value":"a","visible":true,"apply":"unknown","values":[{"value":"a","label":"a"},{"value":"b","label":"b"}]},
      {"key":"broken_no_values","desc":"Broken","info":"","category":"","default":"a","value":"a","visible":true,"apply":"unknown","values":[]}
     ]}
    """

    private func catalog() throws -> CoreOptionCatalog { try XCTUnwrap(CoreOptionCatalog.parse(Data(v2.utf8))) }

    private func isolatedDefaults() -> UserDefaults {
        let name = "parlor.coreopts.tests.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        addTeardownBlock { d.removePersistentDomain(forName: name) }
        return d
    }

    // MARK: parsing

    func testParsesCategoriesLabelsAndSkipsMalformedOptions() throws {
        let c = try catalog()
        XCTAssertEqual(c.format, "v2"); XCTAssertTrue(c.dynamic)
        XCTAssertEqual(c.categories.map(\.title), ["Video", "System"])
        XCTAssertEqual(c.options.map(\.key), ["core_scale", "core_filter", "core_model", "core_secret", "core_loose"], "an option without values is dropped")
        XCTAssertEqual(c.option("core_scale")?.label(for: "1x"), "Native")
        XCTAssertEqual(c.option("core_scale")?.defaultValue, "2x")
    }

    func testRestartIsStrippedFromTheTitleAndHintedFromTheText() throws {
        let c = try catalog()
        XCTAssertEqual(c.option("core_model")?.title, "Console Model")
        XCTAssertTrue(c.option("core_model")!.needsRestart, "the core's own (Restart) marker")
        XCTAssertTrue(c.option("core_loose")!.needsRestart, "the note says restart")
        XCTAssertFalse(c.option("core_scale")!.needsRestart)
        // What was seen on a running core beats the text.
        XCTAssertFalse(c.option("core_filter")!.needsRestart)
        var seen = c.option("core_model")!; seen.apply = .live
        XCTAssertFalse(seen.needsRestart)
        var other = c.option("core_scale")!; other.apply = .restart
        XCTAssertTrue(other.needsRestart)
    }

    func testToggleDetection() throws {
        let c = try catalog()
        XCTAssertEqual(c.option("core_filter")?.toggleValues?.on, "enabled")
        XCTAssertNil(c.option("core_scale")?.toggleValues, "three choices is a picker")
        XCTAssertNil(c.option("core_model")?.toggleValues, "two choices that are not off/on is a picker")
        // Order in the core does not matter, and ON/OFF, True/False spell the same thing.
        let j = #"{"options":[{"key":"k","desc":"d","default":"True","values":[{"value":"True"},{"value":"False"}]}]}"#
        let t = try XCTUnwrap(CoreOptionCatalog.parse(Data(j.utf8))).options[0].toggleValues
        XCTAssertEqual(t?.on, "True"); XCTAssertEqual(t?.off, "False")
    }

    func testV0StyleCatalogWithNoCategoriesIsOneFlatGroup() throws {
        let j = #"{"format":"v0","dynamic":false,"categories":[],"options":[{"key":"a","desc":"Alpha","info":"","category":"","default":"x","value":"x","visible":true,"apply":"unknown","values":[{"value":"x","label":"x"},{"value":"y","label":"y"}]}]}"#
        let c = try XCTUnwrap(CoreOptionCatalog.parse(Data(j.utf8)))
        let g = c.groups(c.shown(core: "any"))
        XCTAssertEqual(g.count, 1); XCTAssertEqual(g[0].title, "")
    }

    func testGroupsFollowTheCoresCategoryOrderWithLooseOptionsFirst() throws {
        let c = try catalog()
        let g = c.groups(c.shown(core: "somecore"))
        XCTAssertEqual(g.map(\.title), ["General", "Video", "System"])
        XCTAssertEqual(g[0].options.map(\.key), ["core_loose"])
        XCTAssertEqual(g[2].options.map(\.key), ["core_model"], "the core-hidden option is not shown")
    }

    func testSearchMatchesLabelNoteAndKey() throws {
        let c = try catalog()
        XCTAssertEqual(c.shown(core: "x", query: "smooth").map(\.key), ["core_filter"])
        XCTAssertEqual(c.shown(core: "x", query: "BIGGER").map(\.key), ["core_scale"])
        XCTAssertEqual(c.shown(core: "x", query: "core_loose").map(\.key), ["core_loose"])
        XCTAssertTrue(c.shown(core: "x", query: "nothing like it").isEmpty)
    }

    func testLearnedApplyStateFillsInOnlyWhereUnknown() throws {
        let c = try catalog().merging(learned: ["core_scale": .restart, "core_filter": .restart])
        XCTAssertEqual(c.option("core_scale")?.apply, .restart)
        XCTAssertEqual(c.option("core_filter")?.apply, .live, "what the running core reported is kept")
    }

    // MARK: deny list

    func testDenyListHidesWhatBreaksParlorsAssumptions() throws {
        func denied(_ core: String, _ key: String, cat: String = "") -> CoreOptionPolicy.Reason? { CoreOptionPolicy.denial(core: core, key: key, category: cat) }
        XCTAssertEqual(denied("mupen64plus_next", "mupen64plus-rdp-plugin"), .renderPath)
        XCTAssertEqual(denied("mupen64plus_next", "mupen64plus-angrylion-sync", cat: "angrylion"), .renderPath)
        XCTAssertEqual(denied("mupen64plus_next", "mupen64plus-cpucore"), .jit)
        XCTAssertEqual(denied("ppsspp", "ppsspp_cpu_core"), .jit)
        XCTAssertEqual(denied("ppsspp", "ppsspp_backend"), .renderPath)
        XCTAssertEqual(denied("ppsspp", "ppsspp_enable_wlan", cat: "network"), .onlineOwned)
        XCTAssertEqual(denied("ppsspp", "ppsspp_port_offset", cat: "network"), .network)
        XCTAssertEqual(denied("melonds", "melonds_console_mode"), .bios)
        XCTAssertEqual(denied("melonds", "melonds_screen_layout"), .parlorOwned)
        XCTAssertEqual(denied("pcsx_rearmed", "pcsx_rearmed_bios"), .bios)
        // Rules are per core and per key: the same word in another core stays visible.
        XCTAssertNil(denied("mgba", "mupen64plus-cpucore"))
        XCTAssertNil(denied("mupen64plus_next", "mupen64plus-43screensize"))
        XCTAssertNil(denied("ppsspp", "ppsspp_internal_resolution"))
        XCTAssertNil(denied("mgba", "mgba_color_correction"))
        // Anything shaped like a renderer or dynarec switch is hidden in cores nobody has reviewed yet.
        XCTAssertEqual(denied("future_core", "future_opengl_renderer"), .renderPath)
        XCTAssertEqual(denied("future_core", "future_cpu_dynarec"), .jit)
        XCTAssertEqual(denied("future_core", "future_cpu_drc"), .jit)
        XCTAssertNil(denied("melonds", "melonds_threaded_renderer"), "software threading is not a graphics choice")
    }

    func testEveryRuleHasAReasonAndAppearsInTheDocs() throws {
        let docs = try String(contentsOf: root.appendingPathComponent("docs/CORE-QA.md"), encoding: .utf8)
        XCTAssertTrue(docs.contains("Core settings: allow and deny"))
        for r in CoreOptionPolicy.rules {
            XCTAssertFalse(r.reason.rawValue.isEmpty)
            for k in r.keys { XCTAssertTrue(docs.contains("`\(k)`"), "docs/CORE-QA.md is missing the deny rule for \(k)") }
            for c in r.categories { XCTAssertTrue(docs.contains("category `\(c)`"), "docs/CORE-QA.md is missing the deny rule for category \(c)") }
        }
    }

    /// A typo in a rule would silently hide nothing: every denied key must exist in the built core (skipped without cores).
    func testDeniedKeysExistInTheBuiltCores() throws {
        var checked = 0
        for r in CoreOptionPolicy.rules {
            let url = root.appendingPathComponent("build/cores/macosx/\(r.core)_libretro.dylib")
            guard let bin = try? Data(contentsOf: url, options: .mappedIfSafe) else { continue }
            for k in r.keys { XCTAssertNotNil(bin.range(of: Data((k + "\0").utf8)), "\(r.core): unknown option key \(k)"); checked += 1 }
        }
        if checked == 0 { throw XCTSkip("no macOS cores built in this checkout") }
    }

    func testDeniedShownOptionsAreFiltered() throws {
        let j = #"{"format":"v1","options":[{"key":"ppsspp_cpu_core","desc":"CPU Core","default":"IR JIT","values":[{"value":"IR JIT"},{"value":"JIT"}]},{"key":"ppsspp_internal_resolution","desc":"Rendering Resolution","default":"480x272","values":[{"value":"480x272"},{"value":"960x544"}]}]}"#
        let c = try XCTUnwrap(CoreOptionCatalog.parse(Data(j.utf8)))
        XCTAssertEqual(c.shown(core: "ppsspp").map(\.key), ["ppsspp_internal_resolution"])
        XCTAssertEqual(c.shown(core: "mgba").count, 2, "the rule belongs to ppsspp only")
    }

    // MARK: resolution and persistence

    func testResolutionOrderCoreDefaultParlorDefaultUserGame() {
        let store = CoreOptionStore(defaults: isolatedDefaults())
        let core = "mupen64plus_next", game = "G1"
        let res = "mupen64plus-43screensize", unknown = "mupen64plus-Framerate"
        // Nothing chosen: Parlor's defaults only; an option Parlor has no opinion on is absent, so the core's own default applies.
        var r = store.resolved(core: core, tier: .baseline, game: game)
        XCTAssertEqual(r[res], "320x240"); XCTAssertEqual(store.source(of: res, core: core, tier: .baseline), .parlorDefault)
        XCTAssertNil(r["mupen64plus-MultiSampling"]); XCTAssertEqual(store.source(of: "mupen64plus-MultiSampling", core: core, tier: .baseline), .coreDefault)
        XCTAssertEqual(r[unknown], "Original")
        // Core-wide user value beats Parlor's default (and the tier).
        store.setUser(core: core, key: res, value: "960x720")
        for t in [CoreDefaults.Tier.baseline, .high] { XCTAssertEqual(store.resolved(core: core, tier: t)[res], "960x720") }
        XCTAssertEqual(store.source(of: res, core: core, tier: .high), .changed)
        // A game's own value beats the core-wide one, for that game only.
        store.setGame(game: game, core: core, key: res, value: "640x480")
        r = store.resolved(core: core, tier: .high, game: game)
        XCTAssertEqual(r[res], "640x480"); XCTAssertEqual(store.source(of: res, core: core, tier: .high, game: game), .changedForGame)
        XCTAssertEqual(store.resolved(core: core, tier: .high, game: "G2")[res], "960x720")
        XCTAssertEqual(store.resolved(core: core, tier: .high)[res], "960x720")
        // Removing the game value falls back to the user's, removing that falls back to Parlor's.
        store.clearGame(game: game, core: core, key: res)
        XCTAssertEqual(store.resolved(core: core, tier: .high, game: game)[res], "960x720")
        store.clearUser(core: core, key: res)
        XCTAssertEqual(store.resolved(core: core, tier: .baseline, game: game)[res], "320x240")
        XCTAssertEqual(store.resolved(core: core, tier: .high, game: game)[res], "640x480", "high tier default")
    }

    /// The user's explicit choice is kept even when it equals today's default, so a later change of Parlor's default cannot move it.
    func testAChoiceEqualToTheDefaultIsStillStored() {
        let store = CoreOptionStore(defaults: isolatedDefaults())
        let key = "mupen64plus-Framerate", parlor = CoreDefaults.options(core: "mupen64plus_next", tier: .baseline)[key]!
        store.setUser(core: "mupen64plus_next", key: key, value: parlor)
        XCTAssertEqual(store.userValues(core: "mupen64plus_next"), [key: parlor])
        XCTAssertEqual(store.source(of: key, core: "mupen64plus_next", tier: .baseline), .changed)
        // Only the user's choices are stored: never a snapshot of Parlor's defaults.
        XCTAssertEqual(store.userValues(core: "ppsspp"), [:])
    }

    func testSavedValuesSurviveAFreshStoreAndUseTheSyncedKeyPrefix() throws {
        let d = isolatedDefaults()
        CoreOptionStore(defaults: d).setUser(core: "mgba", key: "mgba_color_correction", value: "GBA")
        CoreOptionStore(defaults: d).setGame(game: "G9", core: "mgba", key: "mgba_frameskip", value: "auto")
        let again = CoreOptionStore(defaults: d)
        XCTAssertEqual(again.userValues(core: "mgba"), ["mgba_color_correction": "GBA"])
        XCTAssertEqual(again.gameValues(game: "G9", core: "mgba"), ["mgba_frameskip": "auto"])
        // `display.` is the prefix the settings sync (cloud and mirror folder) already carries.
        XCTAssertEqual(CoreOptionStore.coreKey("mgba"), "display.coreopts.mgba")
        XCTAssertEqual(CoreOptionStore.gameKey("G9"), "display.coreopts.game.G9")
        XCTAssertNotNil(d.data(forKey: "display.coreopts.mgba")); XCTAssertNotNil(d.data(forKey: "display.coreopts.game.G9"))
        XCTAssertTrue(CoreOptionStore.coreKey("mgba").hasPrefix("display."))
        // Emptying the last value removes the key, so nothing stale syncs.
        again.clearUser(core: "mgba", key: "mgba_color_correction")
        XCTAssertNil(d.data(forKey: "display.coreopts.mgba"))
        again.clearAllGame(game: "G9")
        XCTAssertNil(d.data(forKey: "display.coreopts.game.G9"))
    }

    func testGameValuesBelongToTheCoreTheyWereMadeFor() {
        let store = CoreOptionStore(defaults: isolatedDefaults())
        store.setGame(game: "G", core: "mgba", key: "mgba_frameskip", value: "auto")
        XCTAssertEqual(store.gameValues(game: "G", core: "mgba").count, 1)
        XCTAssertEqual(store.gameValues(game: "G", core: "gearsystem"), [:], "a fallback core has other keys")
        XCTAssertFalse(store.hasGameValues(game: "G", core: "gearsystem"))
        store.setGame(game: "G", core: "gearsystem", key: "x", value: "y")
        XCTAssertEqual(store.gameValues(game: "G", core: "mgba"), [:], "the game moved to another core: old values are not mixed in")
    }

    func testASavedValueForAnOptionThatLaterBecameDeniedNeverReachesTheCore() {
        let store = CoreOptionStore(defaults: isolatedDefaults())
        store.setUser(core: "ppsspp", key: "ppsspp_cpu_core", value: "JIT")
        store.setUser(core: "ppsspp", key: "ppsspp_internal_resolution", value: "960x544")
        let r = store.resolved(core: "ppsspp", tier: .baseline)
        XCTAssertEqual(r["ppsspp_cpu_core"], "IR JIT", "Parlor's own value, not the stale one")
        XCTAssertEqual(r["ppsspp_internal_resolution"], "960x544")
    }

    func testEffectiveValueFallsBackToTheCoresDefault() throws {
        let store = CoreOptionStore(defaults: isolatedDefaults())
        let c = try catalog()
        let e = store.effective(c.option("core_scale")!, core: "somecore", tier: .baseline)
        XCTAssertEqual(e.value, "2x"); XCTAssertEqual(e.source, .coreDefault)
        store.setUser(core: "somecore", key: "core_scale", value: "4x")
        XCTAssertEqual(store.effective(c.option("core_scale")!, core: "somecore", tier: .baseline).value, "4x")
    }

    // MARK: cache

    func testCatalogCacheRoundTripKeepsWhatWasLearned() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("coreopts-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        XCTAssertNil(CoreOptionCache.load(core: "x", in: dir))
        CoreOptionCache.save(Data(v2.utf8), core: "x", in: dir)
        var running = try catalog()
        running.options[0].apply = .restart
        CoreOptionCache.learn(running, core: "x", in: dir)
        let loaded = try XCTUnwrap(CoreOptionCache.load(core: "x", in: dir))
        XCTAssertEqual(loaded.options.count, 5)
        XCTAssertEqual(loaded.option("core_scale")?.apply, .restart, "learned in a game, known before the next one starts")
        XCTAssertEqual(loaded.option("core_filter")?.apply, .live)
    }
}
