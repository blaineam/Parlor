// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftData
import SwiftUI

struct PlayerView: View {
    let game: Game
    var netplay: NetplayModel?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var session: PlayerSession
    @State private var showMenu = false
    @State private var toast: String?
    private let hub = ControllerHub.shared

    init(game: Game, netplay: NetplayModel? = nil) {
        self.game = game
        self.netplay = netplay
        let s = PlayerSession(game: game)
        s.netplay = netplay?.driver
        _session = State(initialValue: s)
    }

    var body: some View {
        ZStack {
            Color(red: 0.03, green: 0.02, blue: 0.08).ignoresSafeArea()
            #if os(iOS)
            if let skin = activeSkin {
                SkinStage(skin: skin, settings: touchSettings, input: session.input) { session.attach(view: $0) }
            } else {
                GeometryReader { geo in
                    if geo.size.width > geo.size.height {
                        // No skin (or a controller is in use): landscape fills the screen with just the top bar over it.
                        ZStack {
                            MetalGameView { view in session.attach(view: view) }.ignoresSafeArea().accessibilityLabel("Game screen")
                            VStack { topBar; Spacer() }
                        }
                    } else {
                        VStack(spacing: 0) {
                            topBar
                            MetalGameView { view in session.attach(view: view) }.accessibilityLabel("Game screen")
                        }
                    }
                }
            }
            #else
            MetalGameView { view in session.attach(view: view) }.accessibilityLabel("Game screen")
            #endif
            if case .failed(let msg) = session.state {
                VStack(spacing: 12) {
                    Text("Can't start this game").font(.headline)
                    Text(msg).font(.subheadline).multilineTextAlignment(.center).foregroundStyle(.secondary)
                    Button("Close") { close() }.buttonStyle(.borderedProminent)
                }.padding(24)
            }
            RAToastHost()
            CaptureOverlay(capture: session.capture)
            if let netplay { NetplayHUD(model: netplay) }
            if let toast {
                Text(toast).font(.footnote.bold()).padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule()).frame(maxHeight: .infinity, alignment: .top).padding(.top, 70)
                    .transition(.opacity)
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showMenu, onDismiss: { session.resume() }) { PauseMenu(session: session, onQuit: { showMenu = false; close() }) }
        .onChange(of: session.menuRequests) { _, _ in if !showMenu { openMenu() } }
        .onAppear { DispatchQueue.main.async { session.start() } }
        .onDisappear { finish() }
        .onChange(of: session.capture.message) { _, m in if let m { session.message = m; session.capture.message = nil } }
        .onChange(of: RAService.shared.toasts) { old, new in
            // Capture-safe banner: achievement title only (no name/avatar), and only if streamer mode + overlays are on.
            for t in new where t.kind == .achievement && !old.contains(where: { $0.id == t.id }) { session.capture.noteAchievement(title: t.title, points: t.points) }
        }
        .onChange(of: session.message) { _, m in
            guard let m else { return }
            withAnimation { toast = m }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { withAnimation { if toast == m { toast = nil } }; if session.message == m { session.message = nil } }
        }
        #if os(macOS)
        .onExitCommand { openMenu() }
        #endif
    }

    #if os(iOS)
    private var touchSettings: TouchSettings { TouchPrefs().resolve(system: session.system?.id, game: game.id.uuidString).settings }
    /// The skin to show, or nil to use the plain full-screen layout (no skin for this system, or a controller is in use).
    private var activeSkin: Skin? {
        guard let sys = session.system?.id else { return nil }
        let r = TouchPrefs().resolve(system: sys, game: game.id.uuidString)
        if r.settings.hideWithController && !hub.controllers.isEmpty { return nil }
        if let id = r.skinID, id != "none", let s = SkinStore.shared.skin(id: id), s.supports(system: sys) { return s }
        if r.skinID == "none" { return nil }
        return SkinStore.shared.skins(for: sys).first
    }
    #endif

    private var topBar: some View {
        HStack {
            Button { openMenu() } label: { Image(systemName: "pause.circle.fill").font(.title2) }.accessibilityLabel("Pause menu")
            Spacer()
            Text(game.title).font(.footnote.bold()).lineLimit(1).foregroundStyle(.secondary)
            Spacer()
            Button { session.capture.toggleRecording() } label: { Image(systemName: session.capture.isRecording ? "stop.circle.fill" : "record.circle").font(.title3).foregroundStyle(session.capture.isRecording ? CaptureStyle.rec : .white.opacity(0.85)) }.accessibilityLabel("Record")
            Button { session.fastForward.toggle() } label: { Image(systemName: session.fastForward ? "forward.fill" : "forward").font(.title3) }.accessibilityLabel("Fast forward")
        }
        .padding(.horizontal, 16).padding(.top, 6).foregroundStyle(.white.opacity(0.85))
    }

    private func openMenu() {
        let wait = RAService.shared.framesUntilPauseAllowed()
        if wait > 0 { session.message = "Hardcore: you can pause again in a moment"; return }
        session.pause(); showMenu = true
    }

    private func close() { finish(); dismiss() }

    private func finish() {
        let t = session.stop()
        if t > 0 { game.playSeconds += t; game.lastPlayedAt = Date(); try? context.save() }
    }
}

struct PauseMenu: View {
    let session: PlayerSession
    let onQuit: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { dismiss() } label: { Label("Resume", systemImage: "play.fill") }
                    Button { session.reset(); dismiss() } label: { Label("Reset game", systemImage: "arrow.counterclockwise") }
                }
                Section("Save states") {
                    ForEach(1...3, id: \.self) { n in
                        HStack {
                            Text("Slot \(n)")
                            Spacer()
                            Button("Save") { session.saveSlot(n) }.buttonStyle(.bordered)
                            Button("Load") { session.loadSlot(n); dismiss() }.buttonStyle(.bordered).disabled(!session.slotExists(n) || RAService.shared.hardcoreActive)
                        }
                    }
                }
                Section("Game") {
                    NavigationLink { AchievementsView(game: session.game) } label: { Label("Achievements", systemImage: "trophy") }
                    NavigationLink { CheatManagerView(game: session.game, apply: { session.applyCheats($0) }) } label: { Label("Cheats", systemImage: "wand.and.stars") }
                }
                Section("Picture") { DisplayOptions(settings: Binding(get: { session.display }, set: { session.display = $0 })) }
                CaptureMenuSection(capture: session.capture)
                #if os(macOS)
                CleanWindowSection(capture: session.capture)
                #endif
                Section("Controls") {
                    NavigationLink { ControllersView(systemID: session.system?.id, gameID: session.game.id.uuidString) } label: { Label("Controllers and buttons", systemImage: "gamecontroller") }
                    #if os(iOS)
                    NavigationLink { TouchControlsView(systemID: session.system?.id, gameID: session.game.id.uuidString) } label: { Label("Touch controls and skins", systemImage: "hand.tap") }
                    #endif
                }
                Section { Button(role: .destructive) { onQuit() } label: { Label("Quit game", systemImage: "xmark.circle") } } footer: { Text("Your progress is saved automatically.") }
            }
            .navigationTitle("Paused")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

struct DisplayOptions: View {
    @Binding var settings: DisplaySettings
    var body: some View {
        Picker("Scaling", selection: $settings.scaling) { ForEach(DisplaySettings.Scaling.allCases) { Text($0.rawValue).tag($0) } }
        Picker("Filter", selection: $settings.filter) { ForEach(DisplaySettings.Filter.allCases) { Text($0.rawValue).tag($0) } }
        Picker("Look", selection: $settings.look) { ForEach(DisplaySettings.Look.allCases) { Text($0.rawValue).tag($0) } }
        if settings.look == .crt {
            StrengthControl(title: "Scanlines", value: $settings.scanlineStrength, range: 0...1)
            StrengthControl(title: "Screen curve", value: $settings.curvature, range: 0...1)
            StrengthControl(title: "Phosphor mask", value: $settings.maskStrength, range: 0...0.6)
        } else if settings.look == .lcd {
            StrengthControl(title: "Grid", value: $settings.scanlineStrength, range: 0...1)
        }
    }
}

/// Slider where available; quarter-step picker on tvOS (no Slider/Stepper there).
struct StrengthControl: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var body: some View {
        #if os(tvOS)
        Picker(title, selection: Binding(get: { Int((value / range.upperBound * 4).rounded()) }, set: { value = Double($0) / 4 * range.upperBound })) {
            ForEach(0...4, id: \.self) { Text("\($0 * 25)%").tag($0) }
        }
        #else
        VStack(alignment: .leading) { Text(title); Slider(value: $value, in: range) }
        #endif
    }
}
