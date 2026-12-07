// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// The player's rumble choices.
struct RumbleSettings: Codable, Equatable, Sendable {
    var controllers = true
    var strength: Double = 1
    /// iPhone: shake the phone itself when playing with the on-screen controls.
    var device = true
}

/// libretro asks for a "strong" (low frequency) and a "weak" (high frequency) motor, 0...0xffff each.
enum RumbleMix {
    struct Motors: Equatable, Sendable {
        var left: Float = 0
        var right: Float = 0
        var isStill: Bool { left <= 0 && right <= 0 }
    }

    static func unpack(_ v: UInt32) -> (strong: UInt16, weak: UInt16) { (UInt16(truncatingIfNeeded: v >> 16), UInt16(truncatingIfNeeded: v)) }

    /// Two handles: strong in the left, weak in the right, the way most dual-motor pads are built.
    static func twoMotors(strong: UInt16, weak: UInt16, strength: Double) -> Motors {
        let k = Float(max(0, min(1, strength)))
        return Motors(left: Float(strong) / 65535 * k, right: Float(weak) / 65535 * k)
    }

    /// One actuator (a phone, or a pad that reports no separate handles): the weak motor counts for less.
    static func oneMotor(strong: UInt16, weak: UInt16, strength: Double) -> Float {
        let m = twoMotors(strong: strong, weak: weak, strength: strength)
        return max(m.left, m.right * 0.6)
    }

    enum Target: Equatable { case controller, device, nothing }

    /// Where a core port's rumble goes. The device only stands in for player 1 when nothing else plays there.
    static func target(port: Int, settings: RumbleSettings, controllerOnPort: Bool, controllerCanRumble: Bool, deviceCanRumble: Bool) -> Target {
        if controllerOnPort { return settings.controllers && controllerCanRumble ? .controller : .nothing }
        return port == 0 && settings.device && deviceCanRumble ? .device : .nothing
    }
}
