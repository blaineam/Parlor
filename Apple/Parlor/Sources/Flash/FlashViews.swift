// SPDX-License-Identifier: AGPL-3.0-or-later
#if !os(tvOS)
import SwiftData
import SwiftUI
import WebKit

/// The player's web view, as a SwiftUI view. The host owns it; this only places it.
#if os(iOS)
struct FlashWebView: UIViewRepresentable {
    let host: FlashHost
    func makeUIView(context: Context) -> WKWebView { host.webView }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
#else
struct FlashWebView: NSViewRepresentable {
    let host: FlashHost
    func makeNSView(context: Context) -> WKWebView { host.webView }
    func updateNSView(_ view: WKWebView, context: Context) {}
}
#endif

extension Skin {
    /// The skin without the controls that act on an emulated core: Flash movies cannot be fast-forwarded, rewound or
    /// saved to a slot, so those buttons are taken away instead of left dead.
    func withoutCoreActions() -> Skin {
        let dead: Set<HotkeyAction> = [.fastForward, .fastForwardToggle, .rewind, .jumpBack, .saveState, .loadState, .nextSlot, .previousSlot]
        var s = self
        for i in s.layouts.indices { s.layouts[i].controls.removeAll { c in c.inputs.contains { if case .action(let a) = $0 { dead.contains(a) } else { false } } } }
        return s
    }
}

/// Plays one Flash game, in the same frame as the other players: the loading cover, the top bar, the touch skin or the
/// controller's leftovers, the pause menu and the toasts. The picture is Ruffle in a web view.
struct FlashPlayerView: View {
    let game: Game
    @Environment(\.dismiss) private var dismiss
    @Environment(\.playerClose) private var playerClose
    @Environment(\.modelContext) private var context
    @State private var session: FlashSession
    @State private var showMenu = false
    @State private var toast: String?
    #if os(iOS)
    @State private var barVisible = true
    @State private var barHideTask: DispatchWorkItem?
    #endif
    private let hub = ControllerHub.shared

    init(game: Game) {
        self.game = game
        _session = State(initialValue: FlashSession(game: game))
    }

    var body: some View {
        ZStack {
            Color(red: 0.03, green: 0.02, blue: 0.08).ignoresSafeArea()
            #if os(iOS)
            if let skin = activeSkin {
                SkinStage(skin: skin.withoutCoreActions(), settings: touchSettings, input: session.input, suspended: showMenu, attach: { _ in }, display: session.display, customPicture: picture, customAspect: session.keptAspect)
            } else {
                plainPicture.modifier(KeepsAboveFold())
                    .overlay {
                        if let skin = controllerSkin, let pad = controllerPad {
                            ControllerLeftovers(skin: skin.withoutCoreActions(), pad: pad, settings: touchSettings, input: session.input, suspended: showMenu, respectSafe: session.display.respectSafeAreas)
                        }
                    }
            }
            #else
            VStack(spacing: 0) {
                Color.clear.frame(height: 46)
                picture?.background(Color.black)
            }
            // The web view is a real NSView and paints over SwiftUI siblings in its own area; the bar is drawn above it, in the
            // strip the picture leaves free (a sibling above the picture in the VStack was hidden by it on macOS).
            topBar.frame(maxHeight: .infinity, alignment: .top).zIndex(5)
            #endif
            if case .failed(let msg) = session.state {
                EmptyState(glyph: "glyph-controller", title: "Can't start this game", message: msg, tint: Palette.pink, actionTitle: "Close") { close() }
                    .background(Palette.ink.opacity(0.92))
            }
            #if os(macOS)
            FullScreenButton().frame(width: 0, height: 0).opacity(0)
            Button("Pause menu") { openMenu() }.keyboardShortcut(.escape, modifiers: []).frame(width: 0, height: 0).opacity(0)
            #endif
            CaptureOverlay(capture: session.rights)
            if session.isLoading { LoadingCover(game: game).transition(.opacity).zIndex(10) }
            if let toast { ParlorToast(text: toast).frame(maxHeight: .infinity, alignment: .top).padding(.top, 70).transition(.opacity) }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showMenu, onDismiss: { session.resume() }) { FlashPauseMenu(session: session, onQuit: { showMenu = false; close() }).parlorSheetStyle() }
        .onChange(of: session.menuRequests) { _, _ in if !showMenu { openMenu() } }
        .onChange(of: hub.lostSerial) { _, _ in
            guard !showMenu, !session.isLoading else { return }
            session.message = "Player \(hub.lostPort + 1)'s controller disconnected"
            openMenu()
        }
        .animation(.easeOut(duration: 0.25), value: session.isLoading)
        .task { try? await Task.sleep(nanoseconds: 300_000_000); await session.start() }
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

    /// The movie, once the player exists.
    private var picture: AnyView? {
        guard let host = session.host else { return nil }
        return AnyView(FlashWebView(host: host).accessibilityLabel("Game screen"))
    }

    #if os(iOS)
    @ViewBuilder private var plainPicture: some View {
        if controllerPad != nil {
            ZStack(alignment: .top) {
                (picture ?? AnyView(Color.black)).ignoresSafeArea(edges: session.display.respectSafeAreas ? [] : .all)
                if barVisible { topBar.transition(.opacity) }
            }
            .onAppear { revealBar() }
            .onTapGesture { revealBar() }
        } else {
            VStack(spacing: 0) {
                topBar
                (picture ?? AnyView(Color.black)).ignoresSafeArea(edges: session.display.respectSafeAreas ? [] : [.bottom, .horizontal])
            }
        }
    }

    private func revealBar() {
        withAnimation { barVisible = true }
        barHideTask?.cancel()
        let t = DispatchWorkItem { withAnimation { barVisible = false } }
        barHideTask = t
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: t)
    }

    private var touchSettings: TouchSettings { TouchPrefs().resolve(system: "flash", game: game.id.uuidString).settings }
    private var activeSkin: Skin? { controllerPad == nil ? chosenSkin : nil }
    private var chosenSkin: Skin? {
        let r = TouchPrefs().resolve(system: "flash", game: game.id.uuidString)
        if let id = r.skinID, id != "none", let s = SkinStore.shared.skin(id: id), SkinAccess.allows(s), s.supports(system: "flash") { return s }
        if r.skinID == "none" { return nil }
        return SkinStore.shared.skins(for: "flash").first
    }
    private var controllerPad: PadCapabilities? {
        guard touchSettings.hideWithController, TouchPrefs().resolve(system: "flash", game: game.id.uuidString).skinID != "none" else { return nil }
        return hub.primaryPad
    }
    private var controllerSkin: Skin? { controllerPad == nil ? nil : chosenSkin }
    #endif

    private var topBar: some View {
        HStack {
            Button { openMenu() } label: { Image(systemName: "pause.fill") }.buttonStyle(.parlorIcon()).accessibilityLabel("Pause menu")
            Spacer()
            Text(game.title).font(PFont.caption).lineLimit(1).foregroundStyle(Palette.textMuted).padding(.horizontal, 12).padding(.vertical, 6).background(Palette.ink.opacity(0.7), in: Capsule())
            Spacer()
            Button { session.muted.toggle() } label: { Image(systemName: session.muted ? "speaker.slash.fill" : "speaker.wave.2.fill") }
                .buttonStyle(.parlorIcon(session.muted ? Palette.pink : Palette.text)).accessibilityLabel(session.muted ? "Unmute" : "Mute")
            Button { session.toggleRecording() } label: { Image(systemName: session.isRecording ? "stop.circle.fill" : "record.circle") }
                .buttonStyle(.parlorIcon(session.isRecording ? CaptureStyle.rec : Palette.text)).accessibilityLabel(session.isRecording ? "Stop recording" : "Record")
        }
        .padding(.horizontal, 16).padding(.top, 6)
        #if os(macOS)
        .padding(.leading, 68)   // the window's traffic lights sit in the top-left corner of the full-size player
        #endif
    }

    private func openMenu() { session.pause(); showMenu = true }
    private func close() { finish(); if let playerClose { playerClose() } else { dismiss() } }
    private func finish() {
        let t = session.stop()
        if t > 0 { game.playSeconds += t; game.lastPlayedAt = Date(); try? context.save() }
    }
}

/// The pause menu of a Flash game. Rewind and save states are not here: a running movie cannot be captured, so the menu
/// says what is kept instead (the game's own saves) rather than offering buttons that do nothing.
struct FlashPauseMenu: View {
    let session: FlashSession
    let onQuit: () -> Void
    @State private var showErase = false
    @Environment(\.dismiss) private var dismiss
    #if os(iOS)
    @State private var detent: PresentationDetent = .medium
    #endif

    var body: some View {
        @Bindable var session = session
        NavigationStack {
            List {
                Text(session.game.title).font(PFont.title).foregroundStyle(Palette.text).listRowBackground(Color.clear).hideRowSeparator()
                ParlorSection("Game", tint: Palette.mint) {
                    Button { dismiss() } label: { ParlorRow(title: "Resume", symbol: "play.fill", tint: Palette.mint) }
                    #if os(macOS)
                    Button { (NSApp.keyWindow ?? NSApp.windows.first)?.toggleFullScreen(nil) } label: { ParlorRow(title: "Full screen", symbol: "arrow.up.left.and.arrow.down.right") }
                    #endif
                    Button { session.reset(); dismiss() } label: { ParlorRow(title: "Restart game", symbol: "arrow.counterclockwise", tint: Palette.pink) }
                    Button(role: .destructive) { onQuit() } label: { ParlorRow(title: "Quit game", symbol: "xmark.circle", tint: Palette.red) }
                } footer: { Text("The game's own saves (scores, progress, settings) are kept for you automatically. Flash games cannot be rewound or saved to slots.") }
                ParlorSection("Sound and picture", tint: Palette.violet) {
                    Toggle(isOn: $session.muted) { ParlorRow(title: "Mute", symbol: "speaker.slash") }.toggleStyle(.parlor)
                    Picker("Scaling", selection: $session.scaling) { ForEach(FlashScaling.allCases) { Text($0.rawValue).tag($0) } }
                    Text(session.scaling.note).font(PFont.caption).foregroundStyle(Palette.textMuted)
                    #if os(iOS)
                    Toggle("Respect safe areas", isOn: $session.display.respectSafeAreas)
                    Picker("Touch controls", selection: $session.display.controls) { ForEach(ControlsPlacement.allCases) { Text($0.rawValue).tag($0) } }
                    #endif
                }
                ParlorSection("Controls", tint: Palette.cyan) {
                    Toggle(isOn: $session.pointerMode) { ParlorRow(title: "Pointer mode", subtitle: "The stick and D-pad move a mouse pointer; A clicks", symbol: "cursorarrow.rays", tint: Palette.cyan) }.toggleStyle(.parlor)
                    Picker("D-pad sends", selection: $session.directions) { ForEach(FlashInputMap.DirectionKeys.allCases) { Text($0.rawValue).tag($0) } }
                    NavigationLink { ControllersView(systemID: "flash", gameID: session.game.id.uuidString) } label: { ParlorRow(title: "Controllers and buttons", glyph: "glyph-controller", tint: Palette.cyan) }
                    #if os(iOS)
                    NavigationLink { TouchControlsView(systemID: "flash", gameID: session.game.id.uuidString) } label: { ParlorRow(title: "Touch controls and skins", glyph: "glyph-skin", tint: Palette.violetText) }
                    #endif
                } footer: { Text("On a controller: A is Space, B is X, X is Z, Y is C, Start is Enter, Select is Esc. L switches to the pointer and R clicks. The right stick always moves the pointer. A keyboard and mouse work as they are.") }
                ParlorSection("Capture", tint: Palette.cyan) {
                    Button { Task { await session.screenshot() } } label: { ParlorRow(title: "Clean screenshot", symbol: "camera") }
                    Button { session.toggleRecording() } label: {
                        ParlorRow(title: session.isRecording ? "Stop recording" : "Record clean video", symbol: session.isRecording ? "stop.circle.fill" : "record.circle", tint: session.isRecording ? Palette.red : Palette.cyan)
                    }
                    if let url = session.lastClip { FlashShareRow(url: url) }
                } footer: { Text("Only the game's picture and sound are captured. Controls, notifications and menus are never in it.") }
                ParlorSection("Privacy", tint: Palette.pink) {
                    Toggle(isOn: Binding(get: { session.network == .allowed }, set: { session.network = $0 ? .allowed : .blocked })) {
                        ParlorRow(title: "Let this game use the internet", subtitle: session.network == .allowed ? "On: takes effect when you restart the game" : "Off: the game runs fully offline", symbol: "network", tint: Palette.pink)
                    }.toggleStyle(.parlor)
                    Button(role: .destructive) { showErase = true } label: { ParlorRow(title: "Erase this game's saved data", symbol: "trash", tint: Palette.red) }
                        .disabled(!session.hasSaves)
                } footer: { Text("Flash games can try to contact servers. Parlor blocks that unless you allow it here, per game. Most old games need nothing from the internet.") }
            }
            .parlorList().parlorRows()
            .navigationTitle("Paused")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog("Erase this game's saved data?", isPresented: $showErase, titleVisibility: .visible) {
                Button("Erase and restart", role: .destructive) { session.eraseSaves(); dismiss() }
                Button("Cancel", role: .cancel) {}
            } message: { Text("Its scores and progress are removed from this device. This cannot be undone.") }
        }
        .parlorScreen(tint: Palette.cyan, floor: false)
        #if os(iOS)
        .presentationDetents([.fraction(0.42), .medium, .large], selection: $detent)
        .presentationBackgroundInteraction(.enabled(upThrough: .fraction(0.42)))
        #else
        .presentationDetents([.medium, .large])
        .frame(minWidth: 480, idealWidth: 520, minHeight: 600, idealHeight: 680)   // a macOS sheet is as big as its content, and a List has none
        #endif
    }
}

private struct FlashShareRow: View {
    let url: URL
    var body: some View {
        ShareLink(item: url) { ParlorRow(title: "Share \(url.lastPathComponent)", symbol: "square.and.arrow.up") }
    }
}

// MARK: - Settings and licences

/// The Flash system's own screen in Systems and cores: how it plays, what it may do, and what it is made of.
struct FlashSettingsView: View {
    @AppStorage(FlashScaling.key) private var scaling = FlashScaling.fit.rawValue
    @AppStorage(FlashSession.directionsKey) private var directions = FlashInputMap.DirectionKeys.both.rawValue
    @AppStorage(FlashSession.mutedKey) private var muted = false

    var body: some View {
        List {
            ParlorSection("How Flash games play", tint: Palette.violet) {
                Picker("Scaling", selection: $scaling) { ForEach(FlashScaling.allCases) { Text($0.rawValue).tag($0.rawValue) } }
                Picker("D-pad sends", selection: $directions) { ForEach(FlashInputMap.DirectionKeys.allCases) { Text($0.rawValue).tag($0.rawValue) } }
                Toggle("Start games muted", isOn: $muted)
            } footer: { Text("Applies to every Flash game. On a controller, L switches to a mouse pointer and R clicks.") }
            ParlorSection("Privacy", tint: Palette.pink) {
                Text("Flash games run offline. They cannot reach the internet, open links or load other files unless you allow the internet for one game from its pause menu.")
                    .font(PFont.body).foregroundStyle(Palette.text).fixedSize(horizontal: false, vertical: true)
            }
            ParlorSection("Made with", tint: Palette.cyan) {
                NavigationLink { FlashLicencesView() } label: { ParlorRow(title: "Ruffle \(FlashRuntime.version)", subtitle: "\(FlashRuntime.licence) · \(FlashRuntime.homepage)", symbol: "doc.text", tint: Palette.cyan) }
            } footer: { Text("Ruffle is an open source Flash Player emulator, bundled with the app and run on your device. It is not made by or affiliated with Adobe.") }
        }
        .parlorList().parlorRows()
        .parlorScreen(tint: Palette.violet, floor: false)
        .navigationTitle("Flash games")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

/// Ruffle's licence texts, as they ship with it: MIT and Apache-2.0 (Ruffle is under either; Parlor takes it under MIT).
struct FlashLicencesView: View {
    var body: some View {
        List {
            ParlorSection("Ruffle", tint: Palette.cyan) {
                Text("Ruffle \(FlashRuntime.version), Copyright (c) 2018 Ruffle LLC and Ruffle contributors, is licensed under either of the MIT or Apache-2.0 licences, at your option. Parlor uses it under the MIT licence. Both texts follow, as Ruffle ships them.")
                    .font(PFont.body).foregroundStyle(Palette.text).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(["LICENSE_MIT", "LICENSE_APACHE"], id: \.self) { name in
                ParlorSection(name == "LICENSE_MIT" ? "MIT licence" : "Apache License 2.0", tint: Palette.violet) {
                    Text(FlashRuntime.licenceText(name) ?? "The licence text is missing from this build.")
                        .font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.textMuted).textSelection(.enabled)
                }
            }
        }
        .parlorList().parlorRows()
        .parlorScreen(tint: Palette.cyan, floor: false)
        .navigationTitle("Ruffle licence")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}
#endif
