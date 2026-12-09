// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest

final class ControllerAndTouchTests: XCTestCase {
    private func layout(_ skinID: String, _ o: SkinOrientation = .portrait, _ d: SkinDevice = .phone) -> SkinLayout {
        BuiltInSkins.skin(id: skinID)!.layout(device: d, orientation: o)!
    }
    private func resolved(_ l: SkinLayout) -> [SkinLayout.ResolvedControl] {
        l.resolve(in: SkinGeometry(layout: l, container: CGSize(width: l.mappingSize.w, height: l.mappingSize.h), safeInsets: .zero))
    }
    private func pads(_ l: SkinLayout) -> Set<PadID> {
        Set(l.controls.flatMap(\.inputs).compactMap { i -> PadID? in if case .pad(let p) = i { p } else { nil } })
    }

    // MARK: Every launch system has a skin with the buttons it needs

    func testEverySystemHasASkinWithItsButtons() {
        let need: [String: Set<PadID>] = [
            "nes": [.a, .b, .start, .select], "snes": [.a, .b, .x, .y, .l, .r, .start, .select],
            "n64": [.b, .y, .l, .r, .l2, .start], "psx": [.a, .b, .x, .y, .l, .r, .l2, .r2, .start, .select],
            "psp": [.a, .b, .x, .y, .l, .r, .start, .select], "genesis": [.a, .b, .y, .start],
            "sms": [.a, .b, .start], "sg1000": [.a, .b, .start], "gg": [.a, .b, .start], "atari2600": [.b, .start, .select],
            "atari7800": [.a, .b, .start, .select], "atari5200": [.a, .b, .start, .select], "uzebox": [.a, .b, .x, .y, .l, .r, .start, .select], "chip8": [.a, .b, .x, .y, .l, .r, .l2, .r2, .l3, .r3, .start, .select], "atari800": [.b, .start, .select], "lynx": [.a, .b, .l, .r, .start], "gb": [.a, .b, .start, .select],
            "gbc": [.a, .b, .start, .select], "gba": [.a, .b, .l, .r, .start, .select], "nds": [.a, .b, .x, .y, .l, .r, .start, .select],
            "pce": [.a, .b, .start, .select], "supergrafx": [.a, .b, .start, .select],
            "ngpc": [.a, .b, .start], "wswan": [.a, .b, .start, .select], "pokemini": [.a, .b, .l, .r, .select],
            "vb": [.a, .b, .l, .r, .l2, .l3, .r2, .r3, .start, .select], "jaguar": [.a, .b, .y, .l, .r, .l2, .r2, .start, .select], "flash": [.a, .b, .x, .y, .l, .r, .start, .select],
        ]
        let registry = Set(SystemRegistry.systems.map(\.id))
        XCTAssertTrue(registry.isSubset(of: Set(need.keys)), "a system without an entry here has no skin check: \(registry.subtracting(need.keys))")
        for (sys, buttons) in need {
            let skins = BuiltInSkins.skins(for: sys)
            XCTAssertGreaterThanOrEqual(skins.count, 3, sys)
            for s in skins {
                XCTAssertEqual(s.layouts.count, 4, s.id)
                for l in s.layouts {
                    XCTAssertTrue(pads(l).isSuperset(of: buttons), "\(s.id) \(l.device) \(l.orientation) lacks \(buttons.subtracting(pads(l)))")
                }
            }
        }
    }

    func testGenesisHasThreeAndSixButtonSkinsAndN64HasStickAndC() {
        let g = BuiltInSkins.skins(for: "genesis").map(\.id)
        XCTAssertTrue(g.contains("parlor.slate.genesis3") && g.contains("parlor.slate.genesis6"))
        XCTAssertEqual(BuiltInSkins.defaultSkin(for: "genesis")?.id, "parlor.classic.genesis6")
        XCTAssertTrue(g.contains("parlor.classic.genesis3"))
        let six = pads(layout("parlor.slate.genesis6")), three = pads(layout("parlor.slate.genesis3"))
        XCTAssertTrue(six.isSuperset(of: [.y, .b, .a, .l, .x, .r]), "A B C X Y Z")
        XCTAssertFalse(three.contains(.x) || three.contains(.l))
        let n = layout("parlor.slate.n64", .landscape)
        let lstick = n.controls.first { $0.id == "lstick" }!, c = n.controls.first { $0.id == "rstick" }!
        XCTAssertFalse(lstick.mapsToDpad, "N64 stick is analog only")
        XCTAssertTrue(c.rightStick); XCTAssertEqual(c.style.label, "C")
        XCTAssertTrue(n.controls.contains { $0.style.label == "Z" })
    }

    func testNoSkinPutsControlsOverTheScreenInPortrait() {
        for s in BuiltInSkins.all {
            for l in s.layouts where l.orientation == .portrait {
                let scr = l.screens[0].frame.cg
                for c in l.controls where c.id != "menu" && c.id != "ff" {
                    XCTAssertFalse(c.frame.cg.intersects(scr), "\(s.id) \(l.device) \(c.id) overlaps the picture")
                }
            }
        }
    }

    // MARK: Controller coverage

    func testExtendedPadHidesWhatItHasKeepsWhatItLacks() {
        let l = layout("parlor.slate.dualStick")
        let all = resolved(l)
        let full = PadCapabilities.extended(hasSelect: true, hasStickClicks: true).remaining(all)
        // Everything a full pad does is gone; only menu and fast-forward (touch-only actions) stay.
        XCTAssertEqual(Set(full.map(\.control.id)), ["menu", "ff"])
        let noSelect = PadCapabilities.extended(hasSelect: false, hasStickClicks: true).remaining(all)
        XCTAssertEqual(Set(noSelect.map(\.control.id)), ["menu", "ff", "select"])
        XCTAssertEqual(noSelect.map(\.index), Array(0..<noSelect.count), "re-indexed so the router addresses them by position")
    }

    func testPartialPadKeepsMissingShoulders() {
        var p = PadCapabilities(buttons: [.a, .b, .x, .y, .up, .down, .left, .right, .start, .select])
        p.leftStick = false; p.rightStick = false
        let rest = Set(p.remaining(resolved(layout("parlor.slate.dualStick"))).map(\.control.id))
        XCTAssertTrue(rest.isSuperset(of: ["l", "r", "l2", "r2", "lstick", "rstick"]))
        XCTAssertFalse(rest.contains("a") || rest.contains("dpad") || rest.contains("start"))
    }

    func testPadWithoutDpadKeepsIt() {
        let p = PadCapabilities(buttons: [.a, .b, .start, .select])
        XCTAssertTrue(p.remaining(resolved(layout("parlor.slate.twoButton"))).contains { $0.control.kind == .dpad })
    }

    func testHideWithControllerIsOnByDefaultAndCanBeTurnedOff() {
        XCTAssertTrue(TouchSettings().hideWithController)
        let off = TouchOverrides(hideWithController: false).applying(to: TouchSettings())
        XCTAssertFalse(off.hideWithController)
    }

    // MARK: Release is deterministic

    private func button(_ i: Int, _ pad: PadID, _ r: CGRect) -> SkinLayout.ResolvedControl {
        let c = SkinControl(id: "b\(i)", inputs: [.pad(pad)], frame: SkinRect(r), shape: .rect)
        return .init(index: i, control: c, frame: r, hitFrame: r)
    }

    func testTrackerDropsEndedAndCancelledTouches() {
        var t = TouchTracker<String>()
        t.begin(["a", "b"])
        XCTAssertEqual(t.snapshot { _ in .zero }.count, 2)
        t.end(["a"])
        XCTAssertEqual(t.count, 1)
        // A touch whose end event never arrived but that reports no location is dropped for good.
        let gone = t.snapshot { _ in nil }
        XCTAssertTrue(gone.isEmpty); XCTAssertTrue(t.isEmpty)
        t.begin(["c"]); t.reset()
        XCTAssertTrue(t.snapshot { _ in .zero }.isEmpty)
    }

    func testTrackerIdsAreStableAndNotReused() {
        var t = TouchTracker<String>()
        t.begin(["a"])
        let first = t.snapshot { _ in CGPoint(x: 1, y: 1) }.keys.first!
        t.begin(["a"])   // a repeat begin must not renumber a live touch
        XCTAssertEqual(t.snapshot { _ in .zero }.keys.first, first)
        t.end(["a"]); t.begin(["a"])
        XCTAssertNotEqual(t.snapshot { _ in .zero }.keys.first, first)
    }

    func testReleaseAfterCancelLeavesNothingPressed() {
        let r = TouchRouter(); r.setControls([button(0, .a, CGRect(x: 0, y: 0, width: 50, height: 50))])
        var t = TouchTracker<String>()
        t.begin(["f"])
        XCTAssertEqual(r.update(touches: t.snapshot { _ in CGPoint(x: 10, y: 10) }).mask, PadID.a.bit)
        // The system cancels the touch (call, alert, edge gesture): the next snapshot has no finger, so nothing is held.
        let out = r.update(touches: t.snapshot { _ in nil })
        XCTAssertEqual(out, TouchOutput())
    }

    func testReleaseAllClearsCapturedStickAndSliding() {
        let stick = SkinControl(id: "s", kind: .stick, frame: SkinRect(x: 0, y: 0, w: 100, h: 100), shape: .circle, rightStick: false)
        let sc = SkinLayout.ResolvedControl(index: 0, control: stick, frame: CGRect(x: 0, y: 0, width: 100, height: 100), hitFrame: CGRect(x: 0, y: 0, width: 100, height: 100))
        let r = TouchRouter(); r.setControls([sc, button(1, .a, CGRect(x: 200, y: 0, width: 50, height: 50))])
        _ = r.update(touches: [1: CGPoint(x: 90, y: 50)])
        // The finger drags far outside the base: the stick stays captured...
        XCTAssertNotEqual(r.update(touches: [1: CGPoint(x: 400, y: 50)]).lx, 0)
        // ...and a forced release forgets it, so a finger that is still down is a fresh touch with nothing captured.
        r.releaseAll()
        let after = r.update(touches: [1: CGPoint(x: 400, y: 50)])
        XCTAssertEqual(after, TouchOutput())
    }

    func testFingerLeavingButtonReleasesIt() {
        let r = TouchRouter(); r.setControls([button(0, .a, CGRect(x: 0, y: 0, width: 50, height: 50))])
        r.settings.slide = false   // captured to the button
        XCTAssertEqual(r.update(touches: [1: CGPoint(x: 10, y: 10)]).mask, PadID.a.bit)
        XCTAssertEqual(r.update(touches: [1: CGPoint(x: 120, y: 10)]).mask, 0, "dragging off a captured button releases it")
        XCTAssertEqual(r.update(touches: [1: CGPoint(x: 10, y: 10)]).mask, PadID.a.bit, "and dragging back presses again")
    }

    func testTwoFingersOneLiftsOtherStaysDown() {
        let r = TouchRouter(); r.setControls([button(0, .a, CGRect(x: 0, y: 0, width: 50, height: 50)), button(1, .b, CGRect(x: 100, y: 0, width: 50, height: 50))])
        _ = r.update(touches: [1: CGPoint(x: 10, y: 10), 2: CGPoint(x: 110, y: 10)])
        XCTAssertEqual(r.update(touches: [2: CGPoint(x: 110, y: 10)]).mask, PadID.b.bit)
        XCTAssertEqual(r.update(touches: [:]).mask, 0)
    }
}
