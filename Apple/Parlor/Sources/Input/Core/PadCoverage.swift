// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// What a physical controller can send, in RetroPad terms. Decides which on-screen controls are redundant while it is connected.
struct PadCapabilities: Equatable, Sendable {
    var buttons: Set<PadID>
    var leftStick = true
    var rightStick = true

    /// A full extended gamepad (D-pad, face buttons, L1/R1/L2/R2, two sticks, Menu = Start). Select and the stick clicks vary by model.
    static func extended(hasSelect: Bool, hasStickClicks: Bool) -> PadCapabilities {
        var b: Set<PadID> = [.a, .b, .x, .y, .l, .r, .l2, .r2, .up, .down, .left, .right, .start]
        if hasSelect { b.insert(.select) }
        if hasStickClicks { b.formUnion([.l3, .r3]) }
        return PadCapabilities(buttons: b)
    }

    /// A controller with only some of the extended layout: what its buttons reach under `map`.
    static func reduced(available: Set<PhysicalButton>, map: ButtonMap, leftStick: Bool, rightStick: Bool) -> PadCapabilities {
        PadCapabilities(buttons: Set(available.compactMap { map.pad(for: $0) }), leftStick: leftStick, rightStick: rightStick)
    }

    /// True when the controller does everything this control does, so drawing it only costs picture area.
    func covers(_ c: SkinControl) -> Bool {
        switch c.kind {
        case .dpad: return [PadID.up, .down, .left, .right].allSatisfy(buttons.contains)
        case .stick: return c.rightStick ? rightStick : leftStick
        case .button:
            var any = false
            for i in c.inputs {
                switch i {
                case .action: return false          // menu, fast-forward and friends have no pad button of their own
                case .pad(let p): if !buttons.contains(p) { return false }; any = true
                }
            }
            return any
        }
    }

    /// The controls the controller cannot replace, re-indexed from 0 (the router and renderer address controls by array position).
    func remaining(_ controls: [SkinLayout.ResolvedControl]) -> [SkinLayout.ResolvedControl] {
        controls.filter { !covers($0.control) }.enumerated().map { i, c in
            var c = c; c.index = i; return c
        }
    }
}
