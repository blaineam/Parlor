// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

struct ContentView: View {
    @State private var session = EmulatorSession()
    @State private var renderer: GameRenderer?

    var body: some View {
        ZStack {
            Color(red: 0.04, green: 0.04, blue: 0.06).ignoresSafeArea()
            VStack(spacing: 0) {
                MetalGameView { view in
                    let r = session.attach(view: view)
                    renderer = r
                    return r
                }
                .aspectRatio(160.0 / 144.0, contentMode: .fit)
                .padding(.top, 8)
                HStack {
                    Text(session.status).font(.caption)
                    Spacer()
                    Text(String(format: "%.0f fps · state %d B", session.fps, session.stateSize)).font(.caption.monospacedDigit())
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal)
                Spacer(minLength: 0)
                #if os(iOS)
                TouchControls(input: session.input)
                    .padding(.bottom, 12)
                #endif
                HStack(spacing: 16) {
                    Button("Save state") { session.saveState() }
                    Button("Load state") { session.loadState() }
                    Toggle("CRT", isOn: $session.scanlines).toggleStyle(.button)
                }
                .buttonStyle(.bordered)
                .padding(.bottom, 8)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            // Wait a tick so the MTKView exists before the first frame.
            DispatchQueue.main.async { session.start(romName: "tobutobugirl") }
        }
    }
}

#if os(iOS)
struct TouchControls: View {
    let input: InputManager

    var body: some View {
        HStack(alignment: .center) {
            VStack(spacing: 4) {
                PadButton(label: "▲", id: RETRO_DEVICE_ID_JOYPAD_UP, input: input)
                HStack(spacing: 4) {
                    PadButton(label: "◀", id: RETRO_DEVICE_ID_JOYPAD_LEFT, input: input)
                    Color.clear.frame(width: 52, height: 52)
                    PadButton(label: "▶", id: RETRO_DEVICE_ID_JOYPAD_RIGHT, input: input)
                }
                PadButton(label: "▼", id: RETRO_DEVICE_ID_JOYPAD_DOWN, input: input)
            }
            Spacer()
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    PadButton(label: "Select", id: RETRO_DEVICE_ID_JOYPAD_SELECT, input: input, small: true)
                    PadButton(label: "Start", id: RETRO_DEVICE_ID_JOYPAD_START, input: input, small: true)
                }
                HStack(spacing: 14) {
                    PadButton(label: "B", id: RETRO_DEVICE_ID_JOYPAD_B, input: input, round: true)
                    PadButton(label: "A", id: RETRO_DEVICE_ID_JOYPAD_A, input: input, round: true)
                }
            }
        }
        .padding(.horizontal, 24)
    }
}

struct PadButton: View {
    let label: String
    let id: Int32
    let input: InputManager
    var small = false
    var round = false
    @State private var down = false

    var body: some View {
        Text(label)
            .font(small ? .caption.bold() : .title3.bold())
            .frame(width: small ? 64 : 52, height: small ? 30 : 52)
            .background(down ? Color.accentColor.opacity(0.7) : Color.white.opacity(0.14), in: round ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 12)))
            .accessibilityLabel(label)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in if !down { down = true; input.setTouch(button: Int(id), pressed: true) } }
                .onEnded { _ in down = false; input.setTouch(button: Int(id), pressed: false) })
    }
}
#endif
