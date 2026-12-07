// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

enum Remap {
    /// "Press the button you want for A": what has to change when `pressed` should now do `target`.
    /// The button that used to do `target` takes over what `pressed` did, so nothing is lost. A spare button (a paddle, say) takes
    /// `target` without disturbing the rest. Stick directions are left alone: they follow the D-pad on their own.
    static func assign(_ target: PadID, to pressed: PhysicalButton, in map: ButtonMap, available: Set<PhysicalButton>) -> [PhysicalButton: PadID] {
        let before = map.pad(for: pressed)
        var changes: [PhysicalButton: PadID] = [pressed: target]
        if let before, before != target {
            for b in PhysicalButton.allCases where b != pressed && available.contains(b) && !b.isStickDirection && map.pad(for: b) == target {
                changes[b] = before
            }
        }
        return changes
    }
}

/// Waits for one fresh press: whatever is already held when listening starts is ignored until it is let go.
struct PressCapture: Equatable, Sendable {
    private var ignoring: Set<PhysicalButton>?

    mutating func feed(_ pressed: Set<PhysicalButton>) -> PhysicalButton? {
        let buttons = pressed.filter { !$0.isStickDirection }
        guard let held = ignoring else { ignoring = buttons; return nil }
        ignoring = held.intersection(buttons)
        return PhysicalButton.allCases.first { buttons.contains($0) && !held.contains($0) }
    }
}
