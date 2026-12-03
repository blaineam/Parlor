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
                EmptyState(glyph: "glyph-controller", title: "Can't start this game", message: msg, tint: Palette.pink, actionTitle: "Close") { close() }
                    .background(Palette.ink.opacity(0.92))
            }
            RAToastHost()
            if let netplay { NetplayHUD(model: netplay) }
            if let toast {
                ParlorToast(text: toast, symbol: "bolt.fill", tint: Palette.cyan).frame(maxHeight: .infinity, alignment: .top).padding(.top, 70)
                    .transition(.opacity)
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showMenu, onDismiss: { session.resume() }) { PauseMenu(session: session, onQuit: { showMenu = false; close() }).parlorSheetStyle() }
        .onChange(of: session.menuRequests) { _, _ in if !showMenu { openMenu() } }
        .onAppear { DispatchQueue.main.async { session.start() } }
        .onDisappear { finish() }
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
            Button { openMenu() } label: { Image(systemName: "pause.fill") }.buttonStyle(.parlorIcon(Palette.pink)).accessibilityLabel("Pause menu")
            Spacer()
            Text(game.title.uppercased()).font(PFont.arcade(8)).tracking(0.5).lineLimit(1).foregroundStyle(Palette.textMuted).padding(.horizontal, 10).padding(.vertical, 6).background(Palette.ink.opacity(0.7), in: Capsule())
            Spacer()
            Button { session.fastForward.toggle() } label: { Image(systemName: session.fastForward ? "forward.fill" : "forward") }.buttonStyle(.parlorIcon(session.fastForward ? Palette.mint : Palette.cyan)).accessibilityLabel("Fast forward")
        }
        .padding(.horizontal, 16).padding(.top, 6)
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
                MarqueeHeader(title: "Paused", subtitle: session.game.title, tint: Palette.cyan, accent: Palette.pink, flicker: false)
                    .listRowBackground(Color.clear).listRowInsets(EdgeInsets(top: 8, leading: 4, bottom: 8, trailing: 4)).hideRowSeparator()
                ParlorSection("Game", tint: Palette.mint) {
                    Button { dismiss() } label: { ParlorRow(title: "Resume", symbol: "play.fill", tint: Palette.mint) }
                    Button { session.reset(); dismiss() } label: { ParlorRow(title: "Reset game", symbol: "arrow.counterclockwise", tint: Palette.pink) }
                }
                ParlorSection("Save states", tint: Palette.cyan) {
                    ForEach(1...3, id: \.self) { n in
                        HStack(spacing: 10) {
                            Image("glyph-save-state").renderingMode(.template).resizable().scaledToFit().frame(width: 22, height: 22).foregroundStyle(Palette.cyan).accessibilityHidden(true)
                            Text("Slot \(n)").font(PFont.body)
                            Spacer()
                            Button("Save") { session.saveSlot(n); Feedback.play(.success) }.buttonStyle(.parlor(.secondary, tint: Palette.cyan, compact: true))
                            Button("Load") { session.loadSlot(n); dismiss() }.buttonStyle(.parlor(.secondary, tint: Palette.mint, compact: true)).disabled(!session.slotExists(n) || RAService.shared.hardcoreActive)
                        }
                    }
                }
                ParlorSection("Extras", tint: Palette.pink) {
                    NavigationLink { AchievementsView(game: session.game) } label: { ParlorRow(title: "Achievements", glyph: "glyph-achievements", tint: Palette.mint) }
                    NavigationLink { CheatManagerView(game: session.game, apply: { session.applyCheats($0) }) } label: { ParlorRow(title: "Cheats", glyph: "glyph-cheats", tint: Palette.pink) }
                    NavigationLink { ControllersView(systemID: session.system?.id, gameID: session.game.id.uuidString) } label: { ParlorRow(title: "Controllers and buttons", glyph: "glyph-controller", tint: Palette.cyan) }
                    #if os(iOS)
                    NavigationLink { TouchControlsView(systemID: session.system?.id, gameID: session.game.id.uuidString) } label: { ParlorRow(title: "Touch controls and skins", glyph: "glyph-skin", tint: Palette.violetText) }
                    #endif
                }
                ParlorSection("Picture", tint: Palette.violet) { DisplayOptions(settings: Binding(get: { session.display }, set: { session.display = $0 })) }
                ParlorSection("Leave", tint: Palette.red) {
                    Button(role: .destructive) { onQuit() } label: { ParlorRow(title: "Quit game", symbol: "xmark.circle", tint: Palette.red) }
                } footer: { Text("Your progress is saved automatically.") }
            }
            .parlorList()
            .buttonStyle(.plain)
            .navigationTitle("Paused")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .parlorScreen(tint: Palette.cyan, floor: false)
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
        VStack(alignment: .leading) { Text(title).font(PFont.body); Slider(value: $value, in: range).tint(Palette.pink) }
        #endif
    }
}
