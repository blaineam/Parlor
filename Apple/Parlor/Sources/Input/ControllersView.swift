// SPDX-License-Identifier: AGPL-3.0-or-later
import Combine
import SwiftUI

/// Player assignment, controllers, rumble, hotkeys and the keyboard.
struct ControllersView: View {
    let systemID: String?
    let gameID: String?
    @State private var hub = ControllerHub.shared
    private let tick = Timer.publish(every: 15, on: .main, in: .common).autoconnect()

    var body: some View {
        List {
            #if os(tvOS)
            SiriRemoteHintSection()
            #endif
            ParlorSection(title: "Players", tint: Palette.cyan) {
                ForEach(0..<ControllerHub.maxPorts, id: \.self) { port in
                    let current = hub.controllers.first { $0.port == port }
                    Picker("Player \(port + 1)", selection: Binding(
                        get: { current?.key ?? "" },
                        set: { if !$0.isEmpty { hub.assign(controller: $0, toPort: port) } })) {
                        if current == nil { Text("Empty").tag("") }
                        ForEach(hub.controllers) { Text($0.name).tag($0.key) }
                    }
                    .disabled(hub.controllers.isEmpty)
                }
            } footer: {
                Text(hub.controllers.isEmpty ? "No controllers connected. Pair one in system settings; up to 8 work at once. Touch controls and the keyboard play as Player 1."
                                              : "Pick a controller for each player. Choosing one that's already in use swaps the two.")
            }
            ParlorSection("Buttons and sticks", tint: Palette.pink) {
                ForEach(hub.controllers) { c in
                    NavigationLink { RemapView(controllerKey: c.key, systemID: systemID, gameID: gameID) } label: {
                        ParlorRow(title: c.name, subtitle: details(c), glyph: "glyph-controller", tint: Palette.pink, value: c.port.map { "Player \($0 + 1)" } ?? "")
                    }
                }
                if hub.controllers.isEmpty { EmptyState(glyph: "glyph-controller", title: "No controllers yet", message: "Pair one in system settings. Touch controls and the keyboard play as Player 1.", tint: Palette.cyan) }
            }
            RumbleSection(hub: hub)
            if systemID == nil || systemID == "psx" { PadKindSection(hub: hub, gameID: systemID == "psx" ? gameID : nil) }
            HotkeySection(hub: hub)
            #if !os(tvOS)
            ParlorSection("Keyboard", tint: Palette.violet) {
                NavigationLink { KeyboardSettingsView() } label: {
                    ParlorRow(title: "Keyboard keys", subtitle: "Change keys, or put up to four players on one keyboard", symbol: "keyboard", tint: Palette.violet)
                }
            }
            #endif
        }
        .parlorList().toggleStyle(.parlor)
        .parlorScreen(tint: Palette.cyan, floor: false)
        .navigationTitle("Controllers")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .onAppear { hub.refreshDetails() }
        .onReceive(tick) { _ in hub.refreshDetails() }
    }

    private func details(_ c: ControllerHub.Info) -> String? {
        var parts: [String] = []
        if !c.isExtended { parts.append("Small pad") }
        if let b = c.batteryText { parts.append("Battery \(b)") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

private struct RumbleSection: View {
    @Bindable var hub: ControllerHub

    var body: some View {
        ParlorSection(title: "Rumble", tint: Palette.violet) {
            Toggle("Controller rumble", isOn: $hub.rumble.controllers)
            if RumbleDriver.deviceCanRumble { Toggle("Rumble this iPhone when playing by touch", isOn: $hub.rumble.device) }
            Picker("Strength", selection: Binding(get: { Int((hub.rumble.strength * 4).rounded()) }, set: { hub.rumble.strength = Double($0) / 4 })) {
                ForEach(1...4, id: \.self) { Text("\($0 * 25)%").tag($0) }
            }
        } footer: {
            Text("For games that rumble, on controllers that let apps drive their motors. Nintendo 64 games also need the Rumble Pak chosen in Core settings; PlayStation games need the DualShock pad.")
        }
    }
}

private struct PadKindSection: View {
    @Bindable var hub: ControllerHub
    /// Set when opened from a PlayStation game: the choice can be for that game alone.
    let gameID: String?

    var body: some View {
        ParlorSection(title: "PlayStation pad", tint: Palette.cyan) {
            Picker(gameID == nil ? "Games get" : "All PlayStation games get", selection: Binding(
                get: { hub.padKinds.systems["psx"] ?? .standard },
                set: { hub.padKinds.systems["psx"] = $0 == .standard ? nil : $0 })) {
                ForEach(PadKind.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            if let gameID {
                Picker("This game gets", selection: Binding(get: { hub.padKinds.games[gameID] }, set: { hub.padKinds.games[gameID] = $0 })) {
                    Text("Same as all games").tag(PadKind?.none)
                    ForEach(PadKind.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                }
            }
        } footer: {
            Text("Some older games only understand the standard pad. A DualShock has a digital and an analog mode, as the original did; Core settings has the button combination that switches.")
        }
    }
}

private struct HotkeySection: View {
    @Bindable var hub: ControllerHub

    /// Player 1's controller names the buttons; with none connected the neutral names are used.
    private var pad: ControllerHub.Info? { hub.primaryInfo }
    private var buttons: [PhysicalButton] {
        let have = pad?.available ?? PhysicalButton.basic.union([.select, .l3, .r3])
        // A saved choice stays listed even when this controller lacks the button.
        return PhysicalButton.remappable.filter { (have.contains($0) && !$0.isStickDirection) || hub.hotkeyConfig.chords[$0.rawValue] != nil }
    }
    private var modifiers: [PhysicalButton?] {
        var m: [PhysicalButton] = [.select, .start, .home]
        m += [.paddle1, .paddle2, .paddle3, .paddle4, .share].filter { pad?.available.contains($0) == true }
        if let chosen = hub.hotkeyConfig.modifier, !m.contains(chosen) { m.append(chosen) }
        return m.map { $0 } + [nil]
    }

    var body: some View {
        ParlorSection(title: "Hotkeys", tint: Palette.mint) {
            Picker("Hold for hotkeys", selection: Binding(get: { hub.hotkeyConfig.modifier }, set: { hub.hotkeyConfig.modifier = $0 })) {
                ForEach(modifiers, id: \.self) { b in
                    if let b { ButtonName(label: label(b)).tag(Optional(b)) } else { Text("Off").tag(PhysicalButton?.none) }
                }
            }
            ForEach(HotkeyAction.allCases, id: \.self) { a in
                Picker(a.title, selection: Binding(get: { button(for: a) }, set: { set(a, to: $0) })) {
                    Text("None").tag(PhysicalButton?.none)
                    ForEach(buttons.filter { $0 != hub.hotkeyConfig.modifier }, id: \.self) { ButtonName(label: label($0)).tag(Optional($0)) }
                }
            }
            Button(role: .destructive) { hub.hotkeyConfig = .standard } label: { ParlorRow(title: "Reset hotkeys", symbol: "arrow.counterclockwise", tint: Palette.red) }.parlorRows()
        } footer: {
            Text("Hold the first button and press another. Home on its own opens the menu.")
        }
    }

    private func label(_ b: PhysicalButton) -> ButtonLabel { pad?.label(b) ?? ButtonLabel(name: b.title) }
    private func button(for a: HotkeyAction) -> PhysicalButton? {
        hub.hotkeyConfig.chords.first { $0.value == a }.flatMap { PhysicalButton(rawValue: $0.key) }
    }
    private func set(_ a: HotkeyAction, to b: PhysicalButton?) {
        var c = hub.hotkeyConfig
        c.chords = c.chords.filter { $0.value != a }
        if let b { c.chords[b.rawValue] = a }
        hub.hotkeyConfig = c
    }
}

/// A button as this controller names it, with the system's symbol for it when there is one.
struct ButtonName: View {
    let label: ButtonLabel
    var body: some View {
        if let s = label.symbol { Label(label.name, systemImage: s) } else { Text(label.name) }
    }
}
