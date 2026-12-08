// SPDX-License-Identifier: AGPL-3.0-or-later
import GameController
import Combine
import SwiftUI

/// One controller: what each of its buttons does, plus stick and trigger feel.
struct RemapView: View {
    let controllerKey: String
    let systemID: String?
    let gameID: String?
    private enum Level: Hashable { case model, system, game }
    private struct Target: Identifiable { let pad: PadID; var id: Int { pad.rawValue } }
    @State private var level: Level = .model
    @State private var tick = 0
    @State private var listening: Target?
    @State private var hub = ControllerHub.shared

    private var controller: ControllerHub.Info? { hub.controllers.first { $0.key == controllerKey } }

    private func scope(_ c: ControllerHub.Info) -> BindingScope {
        switch level {
        case .model: .controllerModel(c.model)
        case .system: .system(model: c.model, system: systemID ?? "")
        case .game: .game(model: c.model, game: gameID ?? "")
        }
    }

    var body: some View {
        let _ = tick
        List {
            if let c = controller {
                rows(c)
            } else {
                EmptyState(glyph: "glyph-controller", title: "Controller disconnected", message: "Connect it again to change its buttons.", tint: Palette.cyan)
            }
        }
        .parlorList()
        .parlorScreen(tint: Palette.cyan, floor: false)
        .navigationTitle(controller?.name ?? "Controller")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .modifier(CaptureCover(item: $listening) { t in
            PressCaptureView(controllerKey: controllerKey, target: t.pad) { pressed in
                if let pressed, let c = controller { press(pressed, for: t.pad, on: c) }
                listening = nil
            }
        })
    }

    @ViewBuilder private func rows(_ c: ControllerHub.Info) -> some View {
        ParlorSection(title: "Applies to", tint: Palette.cyan) {
            Picker("Applies to", selection: $level) {
                Text("All games").tag(Level.model)
                if systemID != nil { Text("This system").tag(Level.system) }
                if gameID != nil { Text("This game").tag(Level.game) }
            }
            .pickerStyle(.segmented)
        } footer: { Text("More specific settings win: game, then system, then all games.") }

        ParlorSection(title: "Set by pressing", tint: Palette.mint) {
            ForEach(PadID.allCases, id: \.self) { p in
                Button { listening = Target(pad: p) } label: { ParlorRow(title: p.title, tint: Palette.mint, value: holders(p, c)) }.parlorRows()
            }
        } footer: { Text("Choose a game button, then press the button you want for it. The old button takes over what the new one did.") }

        ParlorSection("What each button does", tint: Palette.pink) {
            ForEach(PhysicalButton.remappable.filter { c.available.contains($0) }, id: \.self) { b in
                Picker(selection: Binding(get: { resolved(c).pad(for: b) }, set: { set([b: $0], c) })) {
                    Text("Nothing").tag(PadID?.none)
                    ForEach(PadID.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                } label: { ButtonName(label: c.label(b)) }
            }
        }

        if c.available.contains(.stickUp) || c.available.contains(.l2) {
            ParlorSection(title: "Sticks and triggers", tint: Palette.cyan) {
                if c.available.contains(.stickUp) {
                    Picker("Stick dead zone", selection: tuning(c, \.stickDeadZone)) {
                        ForEach(options([0, 0.05, 0.1, 0.15, 0.2, 0.3, 0.4], including: hub.tunings.tuning(model: c.model).stickDeadZone), id: \.self) { Text("\(Int(($0 * 100).rounded()))%").tag($0) }
                    }
                }
                if c.available.contains(.l2) {
                    Picker("Trigger press point", selection: tuning(c, \.triggerPoint)) {
                        ForEach(options([0, 0.1, 0.25, 0.5, 0.75, 0.9], including: hub.tunings.tuning(model: c.model).triggerPoint), id: \.self) { v in
                            Text(v == 0 ? "System default" : "\(Int((v * 100).rounded()))%").tag(v)
                        }
                    }
                }
            } footer: { Text("Raise the dead zone if a worn stick drifts. The trigger press point sets how far a trigger travels before it counts. These apply to every game with this kind of controller.") }
        }

        if c.canRumble {
            ParlorSection("Rumble", tint: Palette.violet) {
                Button { RumbleDriver.shared.test(controller: c.key) } label: { ParlorRow(title: "Test rumble", symbol: "waveform", tint: Palette.violet) }.parlorRows()
            }
        }

        ParlorSection("Reset", tint: Palette.red) { Button(role: .destructive) { hub.bindings.save(BindingOverride(), scope: scope(c)); tick += 1 } label: { ParlorRow(title: "Reset this level", symbol: "arrow.counterclockwise", tint: Palette.red) }.parlorRows() }
    }

    private func options(_ list: [Double], including v: Double) -> [Double] { list.contains(v) ? list : (list + [v]).sorted() }

    private func tuning(_ c: ControllerHub.Info, _ key: WritableKeyPath<PadTuning, Double>) -> Binding<Double> {
        Binding(get: { hub.tunings.tuning(model: c.model)[keyPath: key] },
                set: { v in var t = hub.tunings.tuning(model: c.model); t[keyPath: key] = v; hub.tunings.set(t, model: c.model) })
    }

    private func resolved(_ c: ControllerHub.Info) -> ButtonMap {
        hub.bindings.resolve(model: c.model, system: level == .model ? nil : systemID, game: level == .game ? gameID : nil, available: c.available)
    }
    private func holders(_ p: PadID, _ c: ControllerHub.Info) -> String {
        let map = resolved(c)
        let names = PhysicalButton.allCases.filter { c.available.contains($0) && !$0.isStickDirection && map.pad(for: $0) == p }.map { c.label($0).name }
        return names.isEmpty ? "None" : names.joined(separator: ", ")
    }
    private func press(_ pressed: PhysicalButton, for target: PadID, on c: ControllerHub.Info) {
        let changes = Remap.assign(target, to: pressed, in: resolved(c), available: c.available)
        set(changes.mapValues { Optional($0) }, c)
    }
    private func set(_ changes: [PhysicalButton: PadID?], _ c: ControllerHub.Info) {
        var o = hub.bindings.override(scope(c))
        for (b, p) in changes { o.set(b, to: p) }
        hub.bindings.save(o, scope: scope(c))
        tick += 1
    }
}

/// A full-screen cover on Apple TV (so nothing behind it can take focus), a sheet elsewhere.
private struct CaptureCover<Item: Identifiable, Cover: View>: ViewModifier {
    @Binding var item: Item?
    @ViewBuilder let cover: (Item) -> Cover
    func body(content: Content) -> some View {
        #if os(tvOS)
        content.fullScreenCover(item: $item, content: cover)
        #else
        content.sheet(item: $item) { cover($0).presentationDetents([.medium]).parlorSheetStyle() }
        #endif
    }
}

/// "Press the button you want": waits for one press on this controller, then for it to be let go (so it does not also act on the
/// screen underneath). Gives up on its own after a few seconds.
struct PressCaptureView: View {
    let controllerKey: String
    let target: PadID
    let done: (PhysicalButton?) -> Void
    @State private var capture = PressCapture()
    @State private var got: PhysicalButton?
    @State private var started = Date()
    @State private var finished = false
    private static let limit: TimeInterval = 8
    private let tick = Timer.publish(every: 1.0 / 30, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            Palette.ink.ignoresSafeArea()
            #if os(tvOS)
            ControllerCaptureShield().ignoresSafeArea()
            #endif
            VStack(spacing: 14) {
                Image("glyph-controller").renderingMode(.template).resizable().scaledToFit().frame(width: 56, height: 56).foregroundStyle(Palette.cyan).accessibilityHidden(true)
                Text("Press the button for \(target.title)").font(PFont.title).foregroundStyle(Palette.text).multilineTextAlignment(.center)
                Text("This closes by itself if nothing is pressed.").font(PFont.caption).foregroundStyle(Palette.textMuted)
                #if !os(tvOS)
                Button("Cancel") { finish(nil) }.buttonStyle(.parlor(.secondary, compact: true))
                #endif
            }
            .padding(32)
        }
        .onReceive(tick) { now in
            let pressed = ControllerHub.shared.pressedButtons(key: controllerKey)
            if got == nil { got = capture.feed(pressed) }
            if let got, !pressed.contains(got) { finish(got) } else if got == nil, now.timeIntervalSince(started) > Self.limit { finish(nil) }
        }
    }

    private func finish(_ b: PhysicalButton?) {
        if finished { return }
        finished = true
        done(b)
    }
}

#if os(tvOS)
/// Keeps controller presses away from the focus system while a button is being captured, so they only reach GameController.
private struct ControllerCaptureShield: UIViewControllerRepresentable {
    final class Shield: GCEventViewController {
        private final class FocusView: UIView { override var canBecomeFocused: Bool { true } }
        override func loadView() { view = FocusView() }
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            controllerUserInteractionEnabled = false
            setNeedsFocusUpdate(); updateFocusIfNeeded()
        }
        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            controllerUserInteractionEnabled = true
        }
    }
    func makeUIViewController(context: Context) -> Shield { Shield() }
    func updateUIViewController(_ c: Shield, context: Context) {}
}
#endif
