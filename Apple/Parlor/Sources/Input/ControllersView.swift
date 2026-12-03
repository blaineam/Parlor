// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

/// Player assignment, per-controller remapping and hotkeys.
struct ControllersView: View {
    let systemID: String?
    let gameID: String?
    @State private var hub = ControllerHub.shared

    var body: some View {
        Form {
            Section {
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
            } header: { Text("Players") } footer: {
                Text(hub.controllers.isEmpty ? "No controllers connected. Pair one in system settings; up to 8 work at once. Touch controls and the keyboard play as Player 1."
                                              : "Pick a controller for each player. Choosing one that's already in use swaps the two.")
            }
            Section("Buttons") {
                ForEach(hub.controllers) { c in
                    NavigationLink { RemapView(controller: c, systemID: systemID, gameID: gameID) } label: {
                        LabeledContent(c.name, value: c.port.map { "Player \($0 + 1)" } ?? "")
                    }
                }
            }
            HotkeySection(hub: hub)
            #if !os(tvOS)
            Section("Keyboard") {
                Text("Arrows move, Z and X are B and A, A and S are Y and X, Q and W are L and R, Return is Start, Shift is Select. F5 saves, F7 loads, Tab fast-forwards, Esc opens the menu.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            #endif
        }
        .navigationTitle("Controllers")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

private struct HotkeySection: View {
    @Bindable var hub: ControllerHub
    private let modifiers: [PhysicalButton?] = [.select, .start, .home, nil]

    var body: some View {
        Section {
            Picker("Hold for hotkeys", selection: Binding(get: { hub.hotkeyConfig.modifier }, set: { hub.hotkeyConfig.modifier = $0 })) {
                ForEach(modifiers, id: \.self) { Text($0?.title ?? "Off").tag($0) }
            }
            ForEach(HotkeyAction.allCases, id: \.self) { a in
                Picker(a.title, selection: Binding(get: { button(for: a) }, set: { set(a, to: $0) })) {
                    Text("None").tag(PhysicalButton?.none)
                    ForEach(PhysicalButton.remappable.filter { $0 != hub.hotkeyConfig.modifier }, id: \.self) { Text($0.title).tag(Optional($0)) }
                }
            }
            Button("Reset hotkeys", role: .destructive) { hub.hotkeyConfig = .standard }
        } header: { Text("Hotkeys") } footer: {
            Text("Hold the first button and press another. Home on its own opens the menu.")
        }
    }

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

struct RemapView: View {
    let controller: ControllerHub.Info
    let systemID: String?
    let gameID: String?
    private enum Level: Hashable { case model, system, game }
    @State private var level: Level = .model
    @State private var tick = 0

    private var hub: ControllerHub { .shared }
    private var scope: BindingScope {
        switch level {
        case .model: .controllerModel(controller.model)
        case .system: .system(model: controller.model, system: systemID ?? "")
        case .game: .game(model: controller.model, game: gameID ?? "")
        }
    }

    var body: some View {
        let _ = tick
        Form {
            Section {
                Picker("Applies to", selection: $level) {
                    Text("All games").tag(Level.model)
                    if systemID != nil { Text("This system").tag(Level.system) }
                    if gameID != nil { Text("This game").tag(Level.game) }
                }
                .pickerStyle(.segmented)
            } footer: { Text("More specific settings win: game, then system, then all games.") }
            Section("Buttons") {
                ForEach(PhysicalButton.remappable, id: \.self) { b in
                    Picker(b.title, selection: Binding(get: { current(b) }, set: { set(b, $0) })) {
                        Text("Nothing").tag(PadID?.none)
                        ForEach(PadID.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                    }
                }
            }
            Section { Button("Reset this level", role: .destructive) { hub.bindings.save(BindingOverride(), scope: scope); tick += 1 } }
        }
        .navigationTitle(controller.name)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func resolved() -> ButtonMap {
        switch level {
        case .model: hub.bindings.resolve(model: controller.model, system: nil, game: nil)
        case .system: hub.bindings.resolve(model: controller.model, system: systemID, game: nil)
        case .game: hub.bindings.resolve(model: controller.model, system: systemID, game: gameID)
        }
    }
    private func current(_ b: PhysicalButton) -> PadID? { resolved().pad(for: b) }
    private func set(_ b: PhysicalButton, _ p: PadID?) {
        var o = hub.bindings.override(scope)
        o.set(b, to: p)
        hub.bindings.save(o, scope: scope)
        tick += 1
    }
}
