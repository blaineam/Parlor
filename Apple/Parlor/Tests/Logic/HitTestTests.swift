// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest

final class HitTestTests: XCTestCase {
    private func button(_ i: Int, _ pad: PadID, _ r: CGRect, shape: ControlShape = .rect, ext: CGFloat = 0) -> SkinLayout.ResolvedControl {
        var c = SkinControl(id: "b\(i)", inputs: [.pad(pad)], frame: SkinRect(r), shape: shape)
        c.hitExtend = SkinInsets(top: ext, left: ext, bottom: ext, right: ext)
        return .init(index: i, control: c, frame: r, hitFrame: r.insetBy(dx: -ext, dy: -ext))
    }
    private func router(_ cs: [SkinLayout.ResolvedControl], slide: Bool = true) -> TouchRouter {
        let r = TouchRouter(); r.settings.slide = slide; r.setControls(cs); return r
    }

    func testSingleButtonPressAndRelease() {
        let r = router([button(0, .a, CGRect(x: 0, y: 0, width: 50, height: 50))])
        XCTAssertEqual(r.update(touches: [1: CGPoint(x: 25, y: 25)]).mask, PadID.a.bit)
        XCTAssertEqual(r.update(touches: [:]).mask, 0)
    }

    func testMultiTouchChordsDifferentButtons() {
        let r = router([button(0, .a, CGRect(x: 0, y: 0, width: 50, height: 50)), button(1, .b, CGRect(x: 100, y: 0, width: 50, height: 50))])
        let o = r.update(touches: [1: CGPoint(x: 10, y: 10), 2: CGPoint(x: 110, y: 10)])
        XCTAssertEqual(o.mask, PadID.a.bit | PadID.b.bit)
        XCTAssertEqual(o.pressedControls, [0, 1])
    }

    func testSlidingMovesPressToNewButton() {
        let r = router([button(0, .a, CGRect(x: 0, y: 0, width: 50, height: 50)), button(1, .b, CGRect(x: 60, y: 0, width: 50, height: 50))])
        _ = r.update(touches: [1: CGPoint(x: 10, y: 10)])
        let o = r.update(touches: [1: CGPoint(x: 70, y: 10)])
        XCTAssertEqual(o.mask, PadID.b.bit)
        XCTAssertEqual(r.update(touches: [1: CGPoint(x: 55, y: 10)]).mask, 0, "gap between buttons presses nothing")
    }

    func testSlidingDisabledCapturesToFirstButton() {
        let r = router([button(0, .a, CGRect(x: 0, y: 0, width: 50, height: 50)), button(1, .b, CGRect(x: 60, y: 0, width: 50, height: 50))], slide: false)
        _ = r.update(touches: [1: CGPoint(x: 10, y: 10)])
        XCTAssertEqual(r.update(touches: [1: CGPoint(x: 70, y: 10)]).mask, 0, "captured touch released the first button and does not press the second")
        XCTAssertEqual(r.update(touches: [1: CGPoint(x: 20, y: 10)]).mask, PadID.a.bit, "returning re-presses")
    }

    func testCircleShapeCornersMiss() {
        let r = router([button(0, .a, CGRect(x: 0, y: 0, width: 100, height: 100), shape: .circle)])
        XCTAssertEqual(r.update(touches: [1: CGPoint(x: 3, y: 3)]).mask, 0)
        XCTAssertEqual(r.update(touches: [1: CGPoint(x: 50, y: 50)]).mask, PadID.a.bit)
    }

    func testCapsuleEnds() {
        let rect = CGRect(x: 0, y: 0, width: 100, height: 40)
        XCTAssertTrue(TouchRouter.contains(rect, shape: .capsule, CGPoint(x: 50, y: 20)))
        XCTAssertTrue(TouchRouter.contains(rect, shape: .capsule, CGPoint(x: 5, y: 20)))
        XCTAssertFalse(TouchRouter.contains(rect, shape: .capsule, CGPoint(x: 1, y: 1)))
    }

    func testExtendedHitAreaAndNearestWinsOnOverlap() {
        let r = router([button(0, .a, CGRect(x: 0, y: 0, width: 50, height: 50), ext: 10), button(1, .b, CGRect(x: 55, y: 0, width: 50, height: 50), ext: 10)])
        XCTAssertEqual(r.update(touches: [1: CGPoint(x: 53, y: 25)]).mask, PadID.b.bit, "53 is in both extended areas; closer to B's centre")
        XCTAssertEqual(r.update(touches: [1: CGPoint(x: -11, y: 25)]).mask, 0)
        XCTAssertEqual(r.update(touches: [1: CGPoint(x: -8, y: 25)]).mask, PadID.a.bit, "extension reaches outside the frame")
    }

    func testDpadEightWayAndDeadZone() {
        let f = CGRect(x: 0, y: 0, width: 100, height: 100)
        func dirs(_ x: CGFloat, _ y: CGFloat) -> Set<PadID> { Set(TouchRouter.dpadDirections(at: CGPoint(x: x, y: y), in: f, deadZone: 0.2)) }
        XCTAssertEqual(dirs(50, 50), [])
        XCTAssertEqual(dirs(55, 52), [], "inside dead zone")
        XCTAssertEqual(dirs(90, 50), [.right])
        XCTAssertEqual(dirs(10, 50), [.left])
        XCTAssertEqual(dirs(50, 5), [.up])
        XCTAssertEqual(dirs(50, 95), [.down])
        XCTAssertEqual(dirs(90, 90), [.right, .down])
        XCTAssertEqual(dirs(10, 10), [.left, .up])
    }

    func testStickCaptureDeadZoneAndClamp() {
        var c = SkinControl(id: "s", kind: .stick, frame: SkinRect(x: 0, y: 0, w: 100, h: 100), shape: .circle)
        c.mapsToDpad = true
        let f = CGRect(x: 0, y: 0, width: 100, height: 100)
        let r = router([.init(index: 0, control: c, frame: f, hitFrame: f)])
        XCTAssertEqual(r.update(touches: [1: CGPoint(x: 52, y: 50)]).lx, 0, "dead zone")
        // Dragging far outside the base keeps controlling the stick because it captured on touch-down.
        let o = r.update(touches: [1: CGPoint(x: 400, y: 50)])
        XCTAssertEqual(o.lx, 32767)
        XCTAssertTrue(o.mask & PadID.right.bit != 0)
        XCTAssertEqual(o.ly, 0)
    }

    func testStickRescalesOutDeadZone() {
        let f = CGRect(x: 0, y: 0, width: 100, height: 100)
        let v = TouchRouter.stickVector(at: CGPoint(x: 50 + 50 * 0.59, y: 50), in: f, deadZone: 0.18)
        XCTAssertEqual(v.x, (0.59 - 0.18) / 0.82, accuracy: 0.001)
    }

    func testActionsFromTouchButtons() {
        var c = SkinControl(id: "m", inputs: [.action(.menu)], frame: SkinRect(x: 0, y: 0, w: 40, h: 40))
        c.shape = .rect
        let r = router([.init(index: 0, control: c, frame: CGRect(x: 0, y: 0, width: 40, height: 40), hitFrame: CGRect(x: 0, y: 0, width: 40, height: 40))])
        let o = r.update(touches: [1: CGPoint(x: 5, y: 5)])
        XCTAssertEqual(o.actions, [.menu]); XCTAssertEqual(o.mask, 0)
    }

    func testSettingsOverridePrecedence() {
        let g = TouchOverrides(opacity: 0.5, haptics: false, skinID: "g")
        let s = TouchOverrides(opacity: 0.6, scale: 1.2, skinID: "s")
        let game = TouchOverrides(opacity: 0.9)
        let r = TouchOverrides.resolve(global: g, system: s, game: game)
        XCTAssertEqual(r.settings.opacity, 0.9); XCTAssertEqual(r.settings.scale, 1.2); XCTAssertFalse(r.settings.haptics)
        XCTAssertEqual(r.skinID, "s")
        XCTAssertEqual(TouchOverrides.resolve(global: nil, system: nil, game: nil).settings, TouchSettings())
    }
}
