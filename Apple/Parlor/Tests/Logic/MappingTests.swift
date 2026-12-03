// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest

final class MappingTests: XCTestCase {
    func testStandardMapIsPositional() {
        let m = ButtonMap.standard
        XCTAssertEqual(m.mask(pressed: [.south]), PadID.b.bit)
        XCTAssertEqual(m.mask(pressed: [.east, .north]), PadID.a.bit | PadID.x.bit)
        XCTAssertEqual(m.mask(pressed: [.stickLeft]), PadID.left.bit)
        XCTAssertEqual(m.mask(pressed: [.home]), 0)
    }

    func testPadIDsMatchLibretro() {
        XCTAssertEqual(PadID.a.rawValue, 8); XCTAssertEqual(PadID.start.rawValue, 3); XCTAssertEqual(PadID.r3.rawValue, 15)
    }

    func testLayeredOverrides() {
        let s = BindingStore(store: MemoryStore())
        var model = BindingOverride(); model.set(.south, to: .a); model.set(.east, to: nil)
        s.save(model, scope: .controllerModel("Pad"))
        var sys = BindingOverride(); sys.set(.south, to: .y)
        s.save(sys, scope: .system(model: "Pad", system: "snes"))
        var game = BindingOverride(); game.set(.north, to: .start)
        s.save(game, scope: .game(model: "Pad", game: "g1"))

        let plain = s.resolve(model: "Pad", system: nil, game: nil)
        XCTAssertEqual(plain.pad(for: .south), .a); XCTAssertNil(plain.pad(for: .east))
        let snes = s.resolve(model: "Pad", system: "snes", game: nil)
        XCTAssertEqual(snes.pad(for: .south), .y)
        XCTAssertEqual(s.resolve(model: "Pad", system: "nes", game: nil).pad(for: .south), .a, "system override is scoped")
        let g = s.resolve(model: "Pad", system: "snes", game: "g1")
        XCTAssertEqual(g.pad(for: .north), .start); XCTAssertEqual(g.pad(for: .south), .y)
        XCTAssertEqual(s.resolve(model: "Other", system: "snes", game: "g1").pad(for: .south), .b, "other models untouched")
    }

    func testOverrideRoundTripsThroughJSONIncludingUnbound() throws {
        var o = BindingOverride(); o.set(.l1, to: .r2); o.set(.r1, to: nil)
        let back = try JSONDecoder().decode(BindingOverride.self, from: JSONEncoder().encode(o))
        XCTAssertEqual(back, o)
        let m = back.apply(to: .standard)
        XCTAssertEqual(m.pad(for: .l1), .r2); XCTAssertNil(m.pad(for: .r1))
        o.clear(.l1); o.clear(.r1); XCTAssertTrue(o.isEmpty)
    }

    func testButtonMapCodable() throws {
        let back = try JSONDecoder().decode(ButtonMap.self, from: JSONEncoder().encode(ButtonMap.standard))
        XCTAssertEqual(back, .standard)
    }

    // MARK: hotkeys

    func testChordFiresOnceAndSuppressesButtons() {
        var e = HotkeyEngine()
        var o = e.evaluate(pressed: [.select])
        XCTAssertTrue(o.fired.isEmpty); XCTAssertTrue(o.suppressed.isEmpty, "select alone still reaches the game")
        o = e.evaluate(pressed: [.select, .r2])
        XCTAssertEqual(o.fired, [.saveState]); XCTAssertEqual(o.suppressed, [.select, .r2])
        o = e.evaluate(pressed: [.select, .r2])
        XCTAssertTrue(o.fired.isEmpty, "held chord does not repeat")
        o = e.evaluate(pressed: [.r2])
        XCTAssertEqual(o.suppressed, [.r2], "releasing the modifier first does not leak the chord button to the game")
        o = e.evaluate(pressed: [])
        XCTAssertTrue(o.suppressed.isEmpty)
    }

    func testHoldActionsStayHeld() {
        var e = HotkeyEngine()
        var o = e.evaluate(pressed: [.select, .r1])
        XCTAssertEqual(o.held, [.fastForward])
        o = e.evaluate(pressed: [.select, .r1]); XCTAssertEqual(o.held, [.fastForward])
        o = e.evaluate(pressed: [.select]); XCTAssertTrue(o.held.isEmpty)
    }

    func testHomeOpensMenuOnPressEdge() {
        var e = HotkeyEngine()
        XCTAssertEqual(e.evaluate(pressed: [.home]).fired, [.menu])
        XCTAssertTrue(e.evaluate(pressed: [.home]).fired.isEmpty)
        XCTAssertEqual(e.evaluate(pressed: []).fired, [])
        XCTAssertEqual(e.evaluate(pressed: [.home]).fired, [.menu])
    }

    func testNoModifierMeansNoChords() {
        var cfg = HotkeyConfig.standard; cfg.modifier = nil
        var e = HotkeyEngine(config: cfg)
        XCTAssertTrue(e.evaluate(pressed: [.select, .r2]).fired.isEmpty)
    }

    func testDefaultChordsAreUnique() {
        let cfg = HotkeyConfig.standard
        XCTAssertEqual(Set(cfg.chords.values).count, cfg.chords.count)
        XCTAssertFalse(cfg.chords.keys.contains(cfg.modifier!.rawValue))
    }

    // MARK: ports

    func testEightControllersGetEightPorts() {
        var a = PortAssigner()
        for i in 0..<10 { a.connect("pad\(i)") }
        XCTAssertEqual(a.slots.compactMap { $0 }.count, 8)
        XCTAssertEqual(a.slot(of: "pad0"), 0); XCTAssertEqual(a.slot(of: "pad7"), 7)
        XCTAssertNil(a.slot(of: "pad8"), "ninth controller waits")
    }

    func testHotPlugReturnsToPreferredSlot() {
        var a = PortAssigner()
        a.connect("A"); a.connect("B"); a.connect("C")
        a.disconnect("B")
        a.connect("D")             // takes the freed slot 1 by lowest-free rule... but B prefers it
        XCTAssertEqual(a.slot(of: "D"), 1)
        a.connect("B")
        XCTAssertEqual(a.slot(of: "B"), 3, "slot 1 is taken, B goes to the next free slot")
        a.disconnect("D"); a.disconnect("B"); a.connect("B")
        XCTAssertEqual(a.slot(of: "B"), 3)
    }

    func testAssignSwaps() {
        var a = PortAssigner()
        a.connect("A"); a.connect("B")
        a.assign("A", to: 1)
        XCTAssertEqual(a.slot(of: "A"), 1); XCTAssertEqual(a.slot(of: "B"), 0)
        a.assign("B", to: 5)
        XCTAssertEqual(a.slot(of: "B"), 5); XCTAssertNil(a.slots[0])
    }

    func testAssignerCodable() throws {
        var a = PortAssigner(); a.connect("A"); a.connect("B")
        XCTAssertEqual(try JSONDecoder().decode(PortAssigner.self, from: JSONEncoder().encode(a)), a)
    }

    func testKeyboardDefaultsCoverCoreButtons() {
        let pads = Set(KeyboardDefaults.pad.values)
        for p in [PadID.a, .b, .x, .y, .l, .r, .start, .select, .up, .down, .left, .right] { XCTAssertTrue(pads.contains(p), "\(p)") }
        XCTAssertEqual(KeyboardDefaults.hotkeys["escape"], .menu)
    }
}
