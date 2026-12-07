// SPDX-License-Identifier: AGPL-3.0-or-later
#if !os(tvOS)
import GameController
import SwiftUI

/// Keys for each of the four players a keyboard can hold.
struct KeyboardSettingsView: View {
    @State private var hub = ControllerHub.shared
    @State private var seat = 0
    @State private var listening: PadID?

    var body: some View {
        List {
            ParlorSection(title: "Player", tint: Palette.cyan) {
                Picker("Player", selection: $seat) {
                    ForEach(0..<KeyboardLayout.players, id: \.self) { Text("Player \($0 + 1)").tag($0) }
                }
                .pickerStyle(.segmented)
            } footer: { Text(GCKeyboard.coalesced == nil ? "No keyboard is connected." : "Key names follow a US keyboard.") }

            ParlorSection(title: "Keys", tint: Palette.pink) {
                ForEach(PadID.allCases, id: \.self) { p in
                    Button { listening == p ? stopListening() : listen(for: p) } label: {
                        ParlorRow(title: p.title, tint: Palette.pink, value: listening == p ? "Press a key" : names(p))
                    }
                    .parlorRows()
                }
            } footer: { Text("Choose a button, then press its key. Esc cancels and always opens the menu in a game.") }

            ParlorSection(title: "Layouts", tint: Palette.violet) {
                if seat > 0 {
                    Button { stopListening(); hub.keyboard.use(KeyboardLayout.secondPlayerPreset, seat: seat) } label: {
                        ParlorRow(title: "Use the IJKL layout", subtitle: "IJKL to move, . and / for B and A, ; and ' for Y and X", symbol: "keyboard", tint: Palette.violet)
                    }.parlorRows()
                    Button(role: .destructive) { stopListening(); hub.keyboard.clear(seat: seat) } label: { ParlorRow(title: "Remove this player's keys", symbol: "xmark.circle", tint: Palette.red) }.parlorRows()
                }
                Button(role: .destructive) { stopListening(); hub.keyboard = .standard } label: { ParlorRow(title: "Reset keyboard", symbol: "arrow.counterclockwise", tint: Palette.red) }.parlorRows()
            } footer: { Text("F5 saves, F7 loads, F6 and F4 change slot, Tab fast-forwards, F toggles it, Backspace rewinds, B jumps back. A key given to a button stops being a shortcut.") }
        }
        .parlorList()
        .parlorScreen(tint: Palette.violet, floor: false)
        .navigationTitle("Keyboard")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .onChange(of: seat) { _, _ in stopListening() }
        .onDisappear { stopListening() }
    }

    private func names(_ p: PadID) -> String {
        let keys = hub.keyboard.keys(seat: seat, pad: p)
        return keys.isEmpty ? "None" : keys.map(KeyNames.name).joined(separator: ", ")
    }

    private func listen(for p: PadID) {
        guard let input = GCKeyboard.coalesced?.keyboardInput else { return }
        listening = p
        let seat = seat
        input.keyChangedHandler = { _, _, code, pressed in
            guard pressed else { return }
            DispatchQueue.main.async {
                guard listening == p else { return }
                hub.keyboard.assign(key: Int(code.rawValue), to: p, seat: seat)
                stopListening()
            }
        }
    }

    private func stopListening() {
        listening = nil
        GCKeyboard.coalesced?.keyboardInput?.keyChangedHandler = nil
    }
}
#endif
