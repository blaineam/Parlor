// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest

final class ControllerSupportTests: XCTestCase {
    // MARK: sticks and triggers

    func testDeadZoneSwallowsDriftAndKeepsFullTravel() {
        let t = PadTuning(stickDeadZone: 0.2)
        XCTAssertEqual(t.stick(x: 0.15, y: -0.1).x, 0)
        XCTAssertEqual(t.stick(x: 0.15, y: -0.1).y, 0)
        XCTAssertEqual(t.stick(x: 1, y: 0).x, 1, accuracy: 0.0001)
        XCTAssertEqual(t.stick(x: 0.6, y: 0).x, 0.5, accuracy: 0.0001)
        XCTAssertEqual(t.stick(x: 0, y: -0.6).y, -0.5, accuracy: 0.0001)
        let corner = t.stick(x: 1, y: 1)
        XCTAssertLessThanOrEqual(corner.x, 1); XCTAssertLessThanOrEqual(corner.y, 1)
        XCTAssertEqual(PadTuning(stickDeadZone: 0).stick(x: 0.05, y: 0).x, 0.05, accuracy: 0.0001)
    }

    func testTriggerPoint() {
        XCTAssertTrue(PadTuning.standard.trigger(value: 0.01, systemPressed: true), "0 leaves it to the system")
        XCTAssertFalse(PadTuning.standard.trigger(value: 0.99, systemPressed: false))
        let half = PadTuning(triggerPoint: 0.5)
        XCTAssertFalse(half.trigger(value: 0.4, systemPressed: true))
        XCTAssertTrue(half.trigger(value: 0.5, systemPressed: false))
    }

    func testOnlyChangedTuningsAreStored() {
        var all = PadTunings()
        all.set(PadTuning(stickDeadZone: 0.2), model: "Pad")
        XCTAssertEqual(all.tuning(model: "Pad").stickDeadZone, 0.2)
        XCTAssertEqual(all.tuning(model: "Other"), .standard)
        all.set(.standard, model: "Pad")
        XCTAssertTrue(all.models.isEmpty)
    }

    // MARK: which controller is which

    func testUnpluggingTheFirstOfTwoTwinsKeepsTheSecondsName() {
        let both = ControllerRoster.keys(previous: [:], current: [(id: 1, model: "Pad"), (id: 2, model: "Pad")])
        XCTAssertEqual(both, [1: "Pad#0", 2: "Pad#1"])
        let one = ControllerRoster.keys(previous: both, current: [(id: 2, model: "Pad")])
        XCTAssertEqual(one, [2: "Pad#1"])
        let back = ControllerRoster.keys(previous: one, current: [(id: 3, model: "Pad"), (id: 2, model: "Pad")])
        XCTAssertEqual(back, [3: "Pad#0", 2: "Pad#1"])
        // And the player seats follow.
        var seats = PortAssigner()
        seats.connect("Pad#0"); seats.connect("Pad#1"); seats.disconnect("Pad#0")
        XCTAssertEqual(seats.slot(of: "Pad#1"), 1)
    }

    func testWhatCountsAsASmallPad() {
        XCTAssertTrue(ControllerRoster.playsReduced(hasDpad: true, faceButtons: 2, isRemote: false))
        XCTAssertFalse(ControllerRoster.playsReduced(hasDpad: true, faceButtons: 2, isRemote: true))
        XCTAssertFalse(ControllerRoster.playsReduced(hasDpad: true, faceButtons: 1, isRemote: false))
        XCTAssertFalse(ControllerRoster.playsReduced(hasDpad: false, faceButtons: 4, isRemote: false))
    }

    func testSmallPadGetsAOnItsSecondButtonAndKeepsWhatItLacksOnScreen() {
        let small: Set<PhysicalButton> = [.south, .west, .dpadUp, .dpadDown, .dpadLeft, .dpadRight, .start]
        let map = ButtonMap.base(available: small)
        XCTAssertEqual(map.pad(for: .south), .b)
        XCTAssertEqual(map.pad(for: .west), .a)
        XCTAssertEqual(ButtonMap.base(available: PhysicalButton.basic).pad(for: .west), .y)
        XCTAssertEqual(ButtonMap.base(available: nil), .standard)
        let caps = PadCapabilities.reduced(available: small, map: map, leftStick: false, rightStick: false)
        XCTAssertTrue(caps.buttons.isSuperset(of: [.a, .b, .start, .up, .left]))
        XCTAssertFalse(caps.buttons.contains(.select) || caps.buttons.contains(.l))
        // The player's own choices still win over the small-pad default.
        let store = BindingStore(store: MemoryStore())
        var o = BindingOverride(); o.set(.west, to: .y)
        store.save(o, scope: .controllerModel("Small"))
        XCTAssertEqual(store.resolve(model: "Small", system: nil, game: nil, available: small).pad(for: .west), .y)
    }

    func testExtraButtonsDoNothingUntilGivenSomethingToDo() {
        for b in PhysicalButton.allCases where b.isExtra {
            XCTAssertNil(ButtonMap.standard.pad(for: b), b.rawValue)
            XCTAssertTrue(PhysicalButton.remappable.contains(b))
            XCTAssertFalse(PhysicalButton.basic.contains(b))
        }
        var config = HotkeyConfig.standard
        config.chords[PhysicalButton.paddle1.rawValue] = .screenshot
        var engine = HotkeyEngine(config: config)
        XCTAssertEqual(engine.evaluate(pressed: [.select, .paddle1]).fired, [.screenshot])
    }

    // MARK: remap by pressing

    func testPressingAnotherButtonSwapsTheTwo() {
        let c = Remap.assign(.a, to: .south, in: .standard, available: PhysicalButton.basic)
        XCTAssertEqual(c, [.south: .a, .east: .b])
    }

    func testPressingASpareButtonLeavesTheRestAlone() {
        let c = Remap.assign(.a, to: .paddle2, in: .standard, available: PhysicalButton.basic.union([.paddle2]))
        XCTAssertEqual(c, [.paddle2: .a])
    }

    func testRemapLeavesStickDirectionsAndOwnChoiceAlone() {
        XCTAssertEqual(Remap.assign(.up, to: .north, in: .standard, available: PhysicalButton.basic), [.north: .up, .dpadUp: .x])
        XCTAssertEqual(Remap.assign(.a, to: .east, in: .standard, available: PhysicalButton.basic), [.east: .a])
    }

    func testCaptureIgnoresWhatIsAlreadyHeldAndStickDrift() {
        var c = PressCapture()
        XCTAssertNil(c.feed([.south]), "held when listening started")
        XCTAssertNil(c.feed([.south, .stickLeft]))
        XCTAssertNil(c.feed([]))
        XCTAssertEqual(c.feed([.south]), .south, "pressed again after letting go")
        var d = PressCapture()
        XCTAssertNil(d.feed([]))
        XCTAssertEqual(d.feed([.touchpad]), .touchpad)
    }

    // MARK: keyboard

    func testStandardKeyboardMatchesTheOldFixedLayout() {
        let k = KeyboardLayout.standard
        XCTAssertEqual(k.seats.count, KeyboardLayout.players)
        for (name, pad) in KeyboardDefaults.pad {
            let code = KeyNames.defaultCodes[name]
            XCTAssertNotNil(code, name)
            XCTAssertEqual(k.mask(seat: 0, down: [code ?? -1]), pad.bit, name)
        }
        XCTAssertEqual(k.hotkeys().count, KeyboardDefaults.hotkeys.count)
        XCTAssertTrue(k.seats[1].isEmpty)
        XCTAssertEqual(KeyNames.name(27), "X"); XCTAssertEqual(KeyNames.name(62), "F5"); XCTAssertEqual(KeyNames.name(82), "Up arrow")
        XCTAssertEqual(KeyNames.name(998), "Key 998")
    }

    func testAssigningAKeyMovesItAndReplacesTheOldKey() {
        var k = KeyboardLayout.standard
        XCTAssertTrue(k.assign(key: 27, to: .b, seat: 1), "X moves to player 2's B")
        XCTAssertEqual(k.mask(seat: 0, down: [27]), 0)
        XCTAssertEqual(k.mask(seat: 1, down: [27]), PadID.b.bit)
        XCTAssertTrue(k.assign(key: 44, to: .b, seat: 1))
        XCTAssertEqual(k.keys(seat: 1, pad: .b), [44])
        XCTAssertFalse(k.assign(key: KeyNames.escape, to: .a, seat: 0))
        XCTAssertFalse(k.assign(key: 44, to: .a, seat: 9))
    }

    func testAKeyUsedAsAButtonStopsBeingAShortcut() {
        var k = KeyboardLayout.standard
        let tab = KeyNames.defaultCodes["tab"]!
        XCTAssertNotNil(k.hotkeys()[tab])
        k.assign(key: tab, to: .select, seat: 0)
        XCTAssertNil(k.hotkeys()[tab])
        XCTAssertEqual(k.hotkeys()[KeyNames.escape], .menu)
    }

    func testSecondPlayerPresetDoesNotCollideAndSurvivesSaving() throws {
        var k = KeyboardLayout.standard
        k.use(KeyboardLayout.secondPlayerPreset, seat: 1)
        XCTAssertTrue(Set(k.seats[0].keys).isDisjoint(with: k.seats[1].keys))
        XCTAssertEqual(k.seats[0].count, KeyboardLayout.standard.seats[0].count, "player 1 loses nothing")
        XCTAssertEqual(k.hotkeys().count, KeyboardDefaults.hotkeys.count)
        let back = try JSONDecoder().decode(KeyboardLayout.self, from: JSONEncoder().encode(k))
        XCTAssertEqual(back, k)
        k.clear(seat: 1)
        XCTAssertTrue(k.seats[1].isEmpty)
    }

    // MARK: rumble

    func testRumbleMix() {
        let v = RumbleMix.unpack(0xFFFF_8000)
        XCTAssertEqual(v.strong, 0xFFFF); XCTAssertEqual(v.weak, 0x8000)
        let two = RumbleMix.twoMotors(strong: 0xFFFF, weak: 0, strength: 0.5)
        XCTAssertEqual(two.left, 0.5, accuracy: 0.001); XCTAssertEqual(two.right, 0)
        XCTAssertEqual(RumbleMix.oneMotor(strong: 0, weak: 0xFFFF, strength: 1), 0.6, accuracy: 0.001)
        XCTAssertTrue(RumbleMix.twoMotors(strong: 0, weak: 0, strength: 1).isStill)
        XCTAssertEqual(RumbleMix.oneMotor(strong: 0xFFFF, weak: 0, strength: 7), 1)
    }

    func testRumbleGoesToTheControllerElseThePhoneForPlayerOneOnly() {
        let s = RumbleSettings()
        func t(_ port: Int, _ settings: RumbleSettings = RumbleSettings(), pad: Bool, can: Bool = true, phone: Bool = true) -> RumbleMix.Target {
            RumbleMix.target(port: port, settings: settings, controllerOnPort: pad, controllerCanRumble: can, deviceCanRumble: phone)
        }
        XCTAssertEqual(t(0, s, pad: true), .controller)
        XCTAssertEqual(t(0, s, pad: true, can: false), .nothing, "a pad without motors does not buzz the phone on the table")
        XCTAssertEqual(t(0, s, pad: false), .device)
        XCTAssertEqual(t(1, s, pad: false), .nothing)
        XCTAssertEqual(t(0, s, pad: false, phone: false), .nothing)
        XCTAssertEqual(t(0, RumbleSettings(device: false), pad: false), .nothing)
        XCTAssertEqual(t(2, RumbleSettings(controllers: false), pad: true), .nothing)
    }

    // MARK: PlayStation pad and battery

    func testPadKindChoice() {
        var c = PadKindChoices()
        XCTAssertEqual(c.kind(system: "psx", game: "g"), .standard)
        c.systems["psx"] = .dualShock
        XCTAssertEqual(c.kind(system: "psx", game: "g"), .dualShock)
        c.games["g"] = .standard
        XCTAssertEqual(c.kind(system: "psx", game: "g"), .standard)
        let types: [(name: String, id: UInt32)] = [("standard", 1), ("dualshock", 517)]
        XCTAssertEqual(PadKindChoices.device(for: .dualShock, in: types), 517)
        XCTAssertEqual(PadKindChoices.device(for: .standard, in: types), 1)
        XCTAssertNil(PadKindChoices.device(for: .dualShock, in: []))
    }

    func testBatteryText() {
        XCTAssertEqual(BatteryText.text(level: 0.8, charging: false, full: false, unknown: false), "80%")
        XCTAssertEqual(BatteryText.text(level: 0.5, charging: true, full: false, unknown: false), "50%, charging")
        XCTAssertEqual(BatteryText.text(level: 1, charging: false, full: true, unknown: false), "Full")
        XCTAssertNil(BatteryText.text(level: 0, charging: false, full: false, unknown: true))
        XCTAssertEqual(BatteryText.symbol(level: 0.5, charging: false), "battery.50percent")
    }
}
