// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

/// Motion rules
/// 1. Nothing animates continuously. Glow is static; the only ambient motion is a rare (every 7-14 s), 0.3 s tube flicker on 1-2 signs per screen.
/// 2. With Reduce Motion on, flicker, springs and parallax are off; state changes use a 0.15 s fade.
/// 3. Interaction feedback (press, focus) uses one spring, `Motion.press`.
enum Motion {
    static let press: Animation = .spring(response: 0.25, dampingFraction: 0.7)
    static let appear: Animation = .easeOut(duration: 0.25)
    static func state(_ reduce: Bool) -> Animation? { reduce ? .easeInOut(duration: 0.15) : .spring(response: 0.35, dampingFraction: 0.85) }
}

/// Every so often dims a neon sign for an instant, like a tired tube. Cheap: one timer-driven state flip, no per-frame work.
struct NeonFlicker: ViewModifier {
    var enabled = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("ui.flicker") private var userFlicker = true
    @State private var dim = false

    func body(content: Content) -> some View {
        content
            .opacity(dim ? 0.55 : 1)
            .task(id: enabled && !reduceMotion && userFlicker) {
                guard enabled, !reduceMotion, userFlicker else { dim = false; return }
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: UInt64.random(in: 7_000_000_000...14_000_000_000))
                    for pause in [0.05, 0.08, 0.05, 0.12] {
                        dim.toggle()
                        try? await Task.sleep(nanoseconds: UInt64(pause * 1_000_000_000))
                    }
                    dim = false
                }
            }
    }
}
extension View { func neonFlicker(_ on: Bool = true) -> some View { modifier(NeonFlicker(enabled: on)) } }
