// SPDX-License-Identifier: AGPL-3.0-or-later
#if os(iOS)
import SwiftUI

/// Simple per-system on-screen controls. Skin support (Delta-format import) replaces this in a later phase.
struct TouchOverlay: View {
    let input: InputManager
    let system: GameSystem?

    private var faceButtons: [(String, Int)] {
        switch system?.id {
        case "snes": [("Y", Pad.y), ("X", Pad.x), ("B", Pad.b), ("A", Pad.a)]
        case "psx": [("□", Pad.y), ("△", Pad.x), ("✕", Pad.b), ("○", Pad.a)]
        case "pce": [("II", Pad.b), ("I", Pad.a)]
        case "atari2600", "atari7800": [("1", Pad.b), ("2", Pad.a)]
        default: [("B", Pad.b), ("A", Pad.a)]
        }
    }
    private var hasShoulders: Bool { ["snes", "gba", "psx"].contains(system?.id ?? "") }

    var body: some View {
        VStack(spacing: 10) {
            if hasShoulders {
                HStack { PadKey(label: "L", id: Pad.l, input: input, wide: true); Spacer(); PadKey(label: "R", id: Pad.r, input: input, wide: true) }
            }
            HStack(alignment: .center) {
                VStack(spacing: 4) {
                    PadKey(label: "▲", id: Pad.up, input: input)
                    HStack(spacing: 4) {
                        PadKey(label: "◀", id: Pad.left, input: input)
                        Color.clear.frame(width: 50, height: 50)
                        PadKey(label: "▶", id: Pad.right, input: input)
                    }
                    PadKey(label: "▼", id: Pad.down, input: input)
                }
                Spacer()
                VStack(spacing: 14) {
                    HStack(spacing: 10) {
                        PadKey(label: "Select", id: Pad.select, input: input, wide: true)
                        PadKey(label: "Start", id: Pad.start, input: input, wide: true)
                    }
                    HStack(spacing: 12) {
                        ForEach(faceButtons, id: \.1) { PadKey(label: $0.0, id: $0.1, input: input, round: true) }
                    }
                }
            }
        }
        .padding(.horizontal, 20)
    }
}

struct PadKey: View {
    let label: String
    let id: Int
    let input: InputManager
    var wide = false
    var round = false
    @State private var down = false

    var body: some View {
        Text(label)
            .font(wide ? .caption.bold() : .title3.bold())
            .frame(width: wide ? 66 : 50, height: wide ? 32 : 50)
            .background(down ? Color.accentColor.opacity(0.75) : Color.white.opacity(0.13), in: round ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 12, style: .continuous)))
            .contentShape(Rectangle())
            .accessibilityLabel(label)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in if !down { down = true; input.setTouch(button: id, pressed: true); UIImpactFeedbackGenerator(style: .light).impactOccurred() } }
                .onEnded { _ in down = false; input.setTouch(button: id, pressed: false) })
    }
}
#endif
