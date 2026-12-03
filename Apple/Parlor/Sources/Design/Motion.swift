// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

/// Motion rules
/// 1. Nothing animates on its own. Light is static (no flicker, no pulsing).
/// 2. Interaction uses one spring (`Motion.press`) and matched geometry for selection; with Reduce Motion, a 0.15 s fade.
enum Motion {
    static let press: Animation = .spring(response: 0.25, dampingFraction: 0.7)
    static let appear: Animation = .easeOut(duration: 0.25)
    static func state(_ reduce: Bool) -> Animation? { reduce ? .easeInOut(duration: 0.15) : .spring(response: 0.35, dampingFraction: 0.85) }
}

