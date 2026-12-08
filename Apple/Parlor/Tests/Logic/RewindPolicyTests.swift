// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest

final class RewindPolicyTests: XCTestCase {
    typealias P = RewindPolicy

    // MARK: guards

    func testPlainSingleplayerIsAllowed() {
        XCTAssertNil(P.blocked(.init()))
    }

    func testHardcoreNetplayRemoteSeatAndStateLoadBlockRewind() {
        XCTAssertEqual(P.blocked(.init(hardcore: true)), .hardcore)
        XCTAssertEqual(P.blocked(.init(netplay: true)), .netplay)
        XCTAssertEqual(P.blocked(.init(remoteSeatHost: true)), .remoteSeat)
        XCTAssertEqual(P.blocked(.init(loadingState: true)), .loadingState)
        XCTAssertEqual(P.blocked(.init(level: .off)), .off)
        // Netplay wins, so the reason shown is the one the pause menu cannot change.
        XCTAssertEqual(P.blocked(.init(netplay: true, remoteSeatHost: true, hardcore: true, loadingState: true, level: .off)), .netplay)
        XCTAssertEqual(P.blocked(.init(hardcore: true, level: .off)), .hardcore)
        for b in [P.Blocked.netplay, .remoteSeat, .hardcore, .loadingState, .off] { XCTAssertFalse(b.message.isEmpty) }
    }

    // MARK: per-system plan

    func testCheapSystemsDefaultToOnWithAStatePerFrame() {
        for sys in ["nes", "snes", "genesis", "sms", "sg1000", "gg", "atari2600", "atari800", "atari7800", "atari5200", "lynx", "gb", "gbc", "gba", "pce", "chip8", "uzebox", "supergrafx", "ngpc", "wswan", "vb", "pokemini", "parlor"] {
            XCTAssertEqual(P.profile(system: sys).defaultLevel, .short, sys)
            let plan = P.plan(system: sys, level: .short, fps: 60, stateBytes: 1_100_000, tier: .baseline)
            XCTAssertEqual(plan?.fineInterval, 1, sys)
            XCTAssertEqual(plan?.coarseInterval, 120, sys)          // a keyframe every 2 s
            XCTAssertEqual(plan?.fineMaxFrames, 30 * 60, sys)       // Short: hold to rewind reaches 30 s
            XCTAssertEqual(plan?.coarseMaxFrames, 300 * 60, sys)    // Short: Back reaches 5 min
            XCTAssertEqual(plan?.budgetBytes, 32 << 20, sys)
        }
    }

    func testHeavySystemsAreOptInAndSkipFramesOrJumpOnly() {
        XCTAssertEqual(P.profile(system: "psx").defaultLevel, .short)
        let ps1 = P.plan(system: "psx", level: .short, fps: 60, stateBytes: 4_500_000, tier: .baseline)
        XCTAssertEqual(ps1?.fineInterval, 6)
        XCTAssertEqual(ps1?.holdAvailable, true)
        for sys in ["nds", "n64", "psp", "jaguar"] {
            XCTAssertEqual(P.profile(system: sys).defaultLevel, .off, sys)
            let plan = P.plan(system: sys, level: .short, fps: 60, stateBytes: 16_000_000, tier: .high)
            XCTAssertEqual(plan?.fineInterval, 0, sys)
            XCTAssertEqual(plan?.holdAvailable, false, sys)
            XCTAssertEqual(plan?.jumpAvailable, true, sys)
        }
    }

    func testBudgetGrowsForBigStatesAndGivesUpPastTheCap() {
        // DS (about 19 MB): four states' worth, more than the Short budget, less than the cap.
        let ds = P.plan(system: "nds", level: .short, fps: 60, stateBytes: 19_000_000, tier: .baseline)
        XCTAssertEqual(ds?.budgetBytes, 76_000_000)
        // PSP states run to ~100 MB: no rewind rather than gigabytes.
        XCTAssertNil(P.plan(system: "psp", level: .long, fps: 60, stateBytes: 100_000_000, tier: .baseline))
        XCTAssertNil(P.plan(system: "psp", level: .long, fps: 60, stateBytes: 100_000_000, tier: .high))
        // Long on a bigger device gets more memory than Short on a smaller one.
        XCTAssertGreaterThan(P.budget(.long, tier: .high), P.budget(.short, tier: .baseline))
        XCTAssertLessThanOrEqual(P.budget(.long, tier: .high), P.budgetCap(tier: .high))
        XCTAssertLessThanOrEqual(P.budget(.long, tier: .baseline), P.budgetCap(tier: .baseline))
    }

    func testOffAndBadInputsGiveNoPlan() {
        XCTAssertNil(P.plan(system: "nes", level: .off, fps: 60, stateBytes: 1000, tier: .high))
        XCTAssertNil(P.plan(system: "nes", level: .short, fps: 60, stateBytes: 0, tier: .high))
        XCTAssertNil(P.plan(system: "nes", level: .short, fps: 0, stateBytes: 1000, tier: .high))
    }

    func testLongReachesFurtherThanShort() {
        let s = P.windows(.short), l = P.windows(.long)
        XCTAssertGreaterThan(l.hold, s.hold)
        XCTAssertGreaterThan(l.jump, s.jump)
        XCTAssertEqual(P.windows(.off).jump, 0)
    }

    func testSavedLevelWinsOverTheSystemDefault() {
        let d = UserDefaults(suiteName: "RewindPolicyTests.\(UUID().uuidString)")!
        XCTAssertEqual(P.level(system: "nes", defaults: d), .short)
        XCTAssertEqual(P.level(system: "nds", defaults: d), .off)
        P.setLevel(.long, system: "nds", defaults: d)
        P.setLevel(.off, system: "nes", defaults: d)
        XCTAssertEqual(P.level(system: "nds", defaults: d), .long)
        XCTAssertEqual(P.level(system: "nes", defaults: d), .off)
        d.set("garbage", forKey: P.levelKeyPrefix + "gb")
        XCTAssertEqual(P.level(system: "gb", defaults: d), .short)
    }

    // MARK: jump back

    func testJumpStepIsTenThirtyOrSixtyAndDefaultsToThirty() {
        XCTAssertEqual(RewindJumpStep.allCases.map(\.rawValue), [10, 30, 60])
        let old = UserDefaults.standard.object(forKey: P.jumpKey)
        defer { UserDefaults.standard.set(old, forKey: P.jumpKey) }
        UserDefaults.standard.removeObject(forKey: P.jumpKey)
        XCTAssertEqual(P.jumpSeconds, 30)
        P.jumpSeconds = 60
        XCTAssertEqual(P.jumpSeconds, 60)
        P.jumpSeconds = 45          // not a choice: back to the default
        XCTAssertEqual(P.jumpSeconds, 30)
    }

    func testJumpFramesAndMessages() {
        XCTAssertEqual(P.jumpFrames(seconds: 30, fps: 60), 1800)
        XCTAssertEqual(P.jumpFrames(seconds: 10, fps: 59.7275), 597)
        XCTAssertEqual(P.jumpTitle(seconds: 30), "Back 30 s")
        XCTAssertEqual(P.jumpedMessage(requestedSeconds: 30, jumpedFrames: 1800, fps: 60), "Back 30 s")
        XCTAssertEqual(P.jumpedMessage(requestedSeconds: 30, jumpedFrames: 1860, fps: 60), "Back 30 s")   // landed a keyframe early
        XCTAssertEqual(P.jumpedMessage(requestedSeconds: 30, jumpedFrames: 720, fps: 60), "Back 12 s (start of history)")
        XCTAssertEqual(P.jumpedMessage(requestedSeconds: 30, jumpedFrames: 0, fps: 60), "Nothing earlier to go back to")
    }

    func testHoldRewindStepsFasterThanPlayOnlyWhenEveryFrameIsKept() {
        XCTAssertEqual(P.stepsPerTick(fineEvery: 1), 2)
        XCTAssertEqual(P.stepsPerTick(fineEvery: 6), 1)
    }

    // MARK: hotkeys that reach it

    func testControllerChordsReachRewindAndJumpBack() {
        var e = HotkeyEngine()
        // Select + L1 holds rewind.
        var o = e.evaluate(pressed: [.select, .l1])
        XCTAssertTrue(o.held.contains(.rewind))
        XCTAssertTrue(o.suppressed.contains(.l1), "the chord never reaches the game")
        o = e.evaluate(pressed: [])
        XCTAssertFalse(o.held.contains(.rewind), "release stops it")
        // Select + D-pad down fires jumpBack once, not every poll while held.
        o = e.evaluate(pressed: [.select, .dpadDown])
        XCTAssertEqual(o.fired, [.jumpBack])
        o = e.evaluate(pressed: [.select, .dpadDown])
        XCTAssertEqual(o.fired, [])
        XCTAssertFalse(HotkeyAction.jumpBack.isHold)
        XCTAssertTrue(HotkeyAction.rewind.isHold)
    }

    func testSavedHotkeyLayoutsGainJumpBackWhenItsButtonIsFree() {
        var old = HotkeyConfig.standard
        old.chords[PhysicalButton.dpadDown.rawValue] = nil
        old.addNewDefaultChords()
        XCTAssertEqual(old.chords[PhysicalButton.dpadDown.rawValue], .jumpBack)
        // The player put something else on that button: left alone.
        var custom = HotkeyConfig.standard
        custom.chords[PhysicalButton.dpadDown.rawValue] = .screenshot
        custom.addNewDefaultChords()
        XCTAssertEqual(custom.chords[PhysicalButton.dpadDown.rawValue], .screenshot)
        // The player moved jumpBack elsewhere: not added a second time.
        var moved = HotkeyConfig.standard
        moved.chords[PhysicalButton.dpadDown.rawValue] = nil
        moved.chords[PhysicalButton.r3.rawValue] = .jumpBack
        moved.addNewDefaultChords()
        XCTAssertNil(moved.chords[PhysicalButton.dpadDown.rawValue])
    }

    func testKeyboardAndSkinsKnowTheAction() {
        XCTAssertEqual(KeyboardDefaults.hotkeys["backspace"], .rewind)
        XCTAssertEqual(KeyboardDefaults.hotkeys["b"], .jumpBack)
        XCTAssertEqual(SkinInput(name: "jumpBack"), .action(.jumpBack))
        XCTAssertEqual(SkinInput(name: "rewind"), .action(.rewind))
    }
}
