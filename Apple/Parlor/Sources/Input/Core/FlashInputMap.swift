// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// How a RetroPad (a controller, or the Flash skin's buttons) becomes the keyboard and mouse a Flash movie expects.
/// Pure, so it is unit-tested without a web view.
///
/// Key mode: the D-pad and left stick are the direction keys; A is Space, B is X, X is Z, Y is C, Start is Enter and Select
/// is Escape. The right stick always moves a mouse pointer, and R (or R2) clicks.
/// Pointer mode (L toggles it): the D-pad and left stick move the pointer instead, and A clicks too.
enum FlashInputMap {
    /// Which keys the directions send. Games differ: some read the arrows, some W A S D. Both is the default; a game that
    /// reads one pair simply ignores the other.
    enum DirectionKeys: String, CaseIterable, Identifiable, Sendable {
        case arrows = "Arrow keys", wasd = "W A S D", both = "Both"
        var id: String { rawValue }
    }

    struct Output: Equatable, Sendable {
        /// `KeyboardEvent.code` values held right now.
        var keys: Set<String> = []
        /// Pointer velocity this instant, in pictures per second (1 = the full width or height in a second).
        var pointerX = 0.0, pointerY = 0.0
        var click = false
    }

    /// The most the pointer travels, in pictures per second, with the stick fully over.
    static let pointerSpeed = 0.9
    /// Fixed speed of the D-pad as a pointer.
    static let dpadPointerSpeed = 0.5
    /// Stick travel (0...1) under which it is at rest.
    static let deadzone = 0.18
    /// Stick travel over which it counts as a direction key.
    static let keyThreshold = 0.5

    /// - Parameters:
    ///   - mask: RetroPad bits (`PadID.bit`).
    ///   - lx, ly, rx, ry: libretro sticks, -32768...32767, y positive downward.
    static func map(mask: UInt16, lx: Int16 = 0, ly: Int16 = 0, rx: Int16 = 0, ry: Int16 = 0, pointerMode: Bool, directions: DirectionKeys = .both) -> Output {
        func down(_ p: PadID) -> Bool { mask & p.bit != 0 }
        func unit(_ v: Int16) -> Double { max(-1, min(1, Double(v) / 32767)) }
        var out = Output()

        let sx = unit(lx), sy = unit(ly)
        if !pointerMode {
            let left = down(.left) || sx < -keyThreshold, right = down(.right) || sx > keyThreshold
            let up = down(.up) || sy < -keyThreshold, bottom = down(.down) || sy > keyThreshold
            if left && !right { out.keys.formUnion(codes(.left, directions)) }
            if right && !left { out.keys.formUnion(codes(.right, directions)) }
            if up && !bottom { out.keys.formUnion(codes(.up, directions)) }
            if bottom && !up { out.keys.formUnion(codes(.down, directions)) }
        }

        // Pointer: the right stick always; the D-pad and left stick too in pointer mode.
        var vx = 0.0, vy = 0.0
        func addStick(_ x: Double, _ y: Double) {
            let m = hypot(x, y)
            guard m > deadzone else { return }
            let scaled = min(1, (m - deadzone) / (1 - deadzone))
            let speed = scaled * scaled * pointerSpeed   // a curve: fine near rest, quick at the edge
            vx += x / m * speed; vy += y / m * speed
        }
        addStick(unit(rx), unit(ry))
        if pointerMode {
            addStick(sx, sy)
            if down(.left) { vx -= dpadPointerSpeed }
            if down(.right) { vx += dpadPointerSpeed }
            if down(.up) { vy -= dpadPointerSpeed }
            if down(.down) { vy += dpadPointerSpeed }
        }
        out.pointerX = max(-pointerSpeed, min(pointerSpeed, vx))
        out.pointerY = max(-pointerSpeed, min(pointerSpeed, vy))

        // Buttons.
        if pointerMode {
            out.click = down(.a) || down(.r) || down(.r2)
        } else {
            out.click = down(.r) || down(.r2)
            if down(.a) { out.keys.insert("Space") }
        }
        if down(.b) { out.keys.insert("KeyX") }
        if down(.x) { out.keys.insert("KeyZ") }
        if down(.y) { out.keys.insert("KeyC") }
        if down(.start) { out.keys.insert("Enter") }
        if down(.select) { out.keys.insert("Escape") }
        if down(.l2) { out.keys.insert("ShiftLeft") }
        return out
    }

    private static func codes(_ d: PadID, _ keys: DirectionKeys) -> Set<String> {
        let arrow: String, letter: String
        switch d {
        case .left: arrow = "ArrowLeft"; letter = "KeyA"
        case .right: arrow = "ArrowRight"; letter = "KeyD"
        case .up: arrow = "ArrowUp"; letter = "KeyW"
        default: arrow = "ArrowDown"; letter = "KeyS"
        }
        switch keys { case .arrows: return [arrow]; case .wasd: return [letter]; case .both: return [arrow, letter] }
    }

    /// Moves a pointer position (0...1 across the picture) by `velocity` (pictures per second) for `dt` seconds, kept inside the picture.
    static func advance(x: Double, y: Double, vx: Double, vy: Double, dt: Double) -> (x: Double, y: Double) {
        (max(0, min(1, x + vx * dt)), max(0, min(1, y + vy * dt)))
    }
}
