// SPDX-License-Identifier: AGPL-3.0-or-later
import ImageIO
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Set by presenters that are not a system sheet/cover (the Mac library shows the player over its whole window).
private struct PlayerCloseKey: EnvironmentKey { static let defaultValue: (() -> Void)? = nil }
extension EnvironmentValues { var playerClose: (() -> Void)? { get { self[PlayerCloseKey.self] } set { self[PlayerCloseKey.self] = newValue } } }

/// What the player shows while the core loads (big cores take a few seconds): the last frame if there is one, else the title.
struct LoadingCover: View {
    let game: Game
    var body: some View {
        ZStack {
            Color(red: 0.03, green: 0.02, blue: 0.08)
            if let img = LastFrame.image(for: game) { img.resizable().scaledToFit().opacity(0.28).blur(radius: 6) }
            VStack(spacing: 10) {
                Text(game.title).font(PFont.title).foregroundStyle(Palette.text).multilineTextAlignment(.center).lineLimit(3)
                if let s = game.system { Text(s.name).font(PFont.caption).foregroundStyle(Palette.textMuted) }
                Text("Loading").font(PFont.label(11)).tracking(1.2).foregroundStyle(Palette.cyan).padding(.top, 6)
            }.padding(32)
        }
        .ignoresSafeArea()
        .accessibilityElement(children: .combine).accessibilityLabel("Loading \(game.title)")
    }
}

struct PlayerView: View {
    let game: Game
    var netplay: NetplayModel?
    #if !os(tvOS)
    var remoteSeat: RemoteSeatModel?
    #endif
    @Environment(\.dismiss) private var dismiss
    @Environment(\.playerClose) private var playerClose
    @Environment(\.modelContext) private var context
    @State private var session: PlayerSession
    @State private var showMenu = false
    @State private var toast: String?
    #if os(iOS)
    @State private var barVisible = true
    @State private var barHideTask: DispatchWorkItem?
    #endif
    private let hub = ControllerHub.shared

    #if os(tvOS)
    init(game: Game, netplay: NetplayModel? = nil) {
        self.game = game
        self.netplay = netplay
        let s = PlayerSession(game: game)
        s.netplay = netplay?.driver
        _session = State(initialValue: s)
    }
    #else
    init(game: Game, netplay: NetplayModel? = nil, remoteSeat: RemoteSeatModel? = nil) {
        self.game = game
        self.netplay = netplay
        self.remoteSeat = remoteSeat
        let s = PlayerSession(game: game)
        s.netplay = netplay?.driver
        s.remoteSeat = remoteSeat?.host
        _session = State(initialValue: s)
    }
    #endif

    #if !os(tvOS)
    /// Once the core is up (the capture source exists), point the shared encoder at the browser guests.
    private func wireRemoteSeat() async {
        guard let m = remoteSeat, let host = m.host else { return }
        while session.capture.source == nil { try? await Task.sleep(nanoseconds: 200_000_000); if Task.isCancelled { return } }
        let capture = session.capture
        m.onPlan = { capture.remotePlanChanged($0) }
        m.onKeyframe = { capture.requestRemoteKeyframe() }
        // App in the background or the pause menu open: the game stops (and saves), guests are told, and it resumes with the app.
        let s = session
        m.onHostPause = { paused in if paused { s.pause() } else { s.resume() } }
        capture.onDropRate = { [weak m] f in Task { @MainActor in m?.encoderDrop(f) } }
        capture.startRemoteSeat(sink: host, plan: m.plan)
        host.setHold(nil)   // a game switch ends here: take the "switching" bar off the guests' picture
    }
    #endif

    var body: some View {
        ZStack {
            Color(red: 0.03, green: 0.02, blue: 0.08).ignoresSafeArea()
            #if os(tvOS)
            // The remote's clicks and Menu land here: the only focusable thing on screen while a game is up.
            SiriRemoteSurface(onMenu: { if !showMenu { openMenu() } }).ignoresSafeArea()
            #endif
            #if os(iOS)
            if let skin = activeSkin {
                SkinStage(skin: skin, settings: touchSettings, input: session.input, suspended: showMenu, attach: { session.attach(view: $0) }, session: session.hasTouchScreen ? session : nil, display: session.display)
            } else {
                plainPicture
                .modifier(KeepsAboveFold())
                .overlay {
                    // A controller is in use: the picture has the screen, and only controls the pad lacks float over it.
                    if let skin = controllerSkin, let pad = controllerPad {
                        ControllerLeftovers(skin: skin, pad: pad, settings: touchSettings, input: session.input, suspended: showMenu, respectSafe: session.display.respectSafeAreas)
                    }
                }
            }
            #else
            // Mac: the same bar as on iPhone, above the picture (the library's window toolbar is hidden while a game is up).
            VStack(spacing: 0) {
                #if !os(tvOS)
                topBar   // Apple TV has no pointer: the pause menu is the Menu button
                #endif
                GameSurface(session: session)
            }
            #endif
            if case .failed(let msg) = session.state {
                EmptyState(glyph: "glyph-controller", title: "Can't start this game", message: msg, tint: Palette.pink, actionTitle: "Close") { close() }
                    .background(Palette.ink.opacity(0.92))
            }
            #if os(macOS)
            FullScreenButton().frame(width: 0, height: 0).opacity(0)   // Control-Command-F; no button over the picture (it is also in the pause menu)
            Button("Pause menu") { openMenu() }.keyboardShortcut(.escape, modifiers: []).frame(width: 0, height: 0).opacity(0)   // Esc, wherever the focus is
            #endif
            RAToastHost()
            CaptureOverlay(capture: session.capture)
            if let netplay { NetplayHUD(model: netplay) }
            #if !os(tvOS)
            if let remoteSeat { RemoteSeatHUD(model: remoteSeat, clearsTopButtons: skinHasTopButtons) }
            #endif
            if session.isLoading { LoadingCover(game: game).transition(.opacity).zIndex(10) }
            HandoverOverlay(gameID: game.id.uuidString, onClose: { close() }, onPlayHere: { session.resumeAfterClaim() }).zIndex(20)
            if session.rewinding {
                RewindBadge(seconds: session.rewoundSeconds).frame(maxHeight: .infinity, alignment: .top).padding(.top, 4).transition(.opacity)
            }
            if let toast {
                ParlorToast(text: toast).frame(maxHeight: .infinity, alignment: .top).padding(.top, 70)
                    .transition(.opacity)
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showMenu, onDismiss: { session.resume() }) { PauseMenu(session: session, onQuit: { showMenu = false; close() }).parlorSheetStyle() }
        .onChange(of: session.menuRequests) { _, _ in if !showMenu { openMenu() } }
        .onChange(of: hub.lostSerial) { _, _ in
            // A player's controller dropped out: stop the game rather than let them stand still. Shared games carry on.
            guard netplay == nil, !showMenu, !session.isLoading else { return }
            #if !os(tvOS)
            guard remoteSeat == nil else { return }
            #endif
            session.message = "Player \(hub.lostPort + 1)'s controller disconnected"
            openMenu()
        }
        .animation(.easeOut(duration: 0.25), value: session.isLoading)
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { session.start() }
            #if os(tvOS)
            if hub.remoteActsAsController { session.message = "Siri Remote is your controller: swipe or click the edges to move, click for A, Play/Pause for Start, Menu to pause" }
            #endif
        }   // let the loading cover draw before the core load blocks the main thread
        #if DEBUG && os(macOS)
        .task { await DebugAutoplayShot.runIfRequested(session) }
        #endif
        #if DEBUG
        .task { await DebugScripted.run(session, openMenu: { openMenu() }) }
        #endif
        .onDisappear { finish() }
        #if !os(tvOS)
        .task { await wireRemoteSeat() }
        #endif
        #if !os(tvOS)
        .onChange(of: showMenu) { _, open in remoteSeat?.setMenuOpen(open) }
        #endif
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

    /// An on-screen skin is up, with its Menu and Fast buttons in the top corners when the phone is upright.
    private var skinHasTopButtons: Bool {
        #if os(iOS)
        activeSkin != nil
        #else
        false
        #endif
    }

    #if os(iOS)
    /// No skin on screen (none chosen, or a controller is in use). With a controller the picture takes the whole screen and the
    /// top bar floats over it, fading out after a few seconds (tap the picture to bring it back); otherwise the bar keeps its row.
    @ViewBuilder private var plainPicture: some View {
        if controllerPad != nil, !session.hasTouchScreen {
            ZStack(alignment: .top) {
                GameSurface(session: session)
                    .ignoresSafeArea(edges: session.display.respectSafeAreas ? [] : .all)
                    .contentShape(Rectangle()).onTapGesture { revealBar() }
                if barVisible { topBar.transition(.opacity) }
            }
            .onAppear { revealBar() }
        } else {
            VStack(spacing: 0) {
                topBar
                GameSurface(session: session).ignoresSafeArea(edges: session.display.respectSafeAreas ? [] : [.bottom, .horizontal])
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

    private var touchSettings: TouchSettings { TouchPrefs().resolve(system: session.system?.id, game: game.id.uuidString).settings }
    /// The skin to show, or nil to use the plain full-screen layout (no skin for this system, or a controller is in use).
    private var activeSkin: Skin? { controllerPad == nil ? chosenSkin : nil }
    /// The skin the user (or the default) picked for this game, whether or not a controller is hiding it.
    private var chosenSkin: Skin? {
        guard let sys = session.system?.id else { return nil }
        let r = TouchPrefs().resolve(system: sys, game: game.id.uuidString)
        if let id = r.skinID, id != "none", let s = SkinStore.shared.skin(id: id), SkinAccess.allows(s), s.supports(system: sys) { return s }
        if r.skinID == "none" { return nil }
        return SkinStore.shared.skins(for: sys).first
    }
    /// What the connected controller can do, when the setting says to let it replace the on-screen controls.
    private var controllerPad: PadCapabilities? {
        guard let sys = session.system?.id, touchSettings.hideWithController, TouchPrefs().resolve(system: sys, game: game.id.uuidString).skinID != "none" else { return nil }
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
            Button { session.capture.toggleRecording() } label: { Image(systemName: session.capture.isRecording ? "stop.circle.fill" : "record.circle") }.buttonStyle(.parlorIcon(session.capture.isRecording ? CaptureStyle.rec : Palette.text)).accessibilityLabel(session.capture.isRecording ? "Stop recording" : "Record")
            Button { session.fastForward.toggle() } label: { Image(systemName: session.fastForward ? "forward.fill" : "forward") }.buttonStyle(.parlorIcon(session.fastForward ? Palette.mint : Palette.text)).accessibilityLabel("Fast forward")
        }
        .padding(.horizontal, 16).padding(.top, 6)
    }

    private func openMenu() {
        let wait = RAService.shared.framesUntilPauseAllowed()
        if wait > 0 { session.message = "Hardcore: you can pause again in a moment"; return }
        session.pause(); showMenu = true
    }

    private func close() { finish(); if let playerClose { playerClose() } else { dismiss() } }

    private func finish() {
        let t = session.stop()
        if t > 0 { game.playSeconds += t; game.lastPlayedAt = Date(); try? context.save() }
    }
}

#if os(macOS)
import AppKit
/// Toggles the window's full screen (the same as View > Enter Full Screen, Control-Command-F). Quiet until hovered.
struct FullScreenButton: View {
    @State private var hover = false
    var body: some View {
        Button { (NSApp.keyWindow ?? NSApp.windows.first)?.toggleFullScreen(nil) } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
            .buttonStyle(.parlorIcon()).opacity(hover ? 1 : 0.35).onHover { hover = $0 }
            .keyboardShortcut("f", modifiers: [.command, .control])
            .help("Full screen").accessibilityLabel("Full screen")
    }
}
#endif

struct PauseMenu: View {
    let session: PlayerSession
    let onQuit: () -> Void
    @State private var showStream = false
    @State private var jumpResult: String?
    @Environment(\.dismiss) private var dismiss
    #if os(iOS)
    @State private var detent: PresentationDetent = .medium
    #endif

    var body: some View {
        NavigationStack {
            List {
                Text(session.game.title).font(PFont.title).foregroundStyle(Palette.text)
                    .listRowBackground(Color.clear).hideRowSeparator()
                #if os(tvOS)
                SiriRemoteHintSection()
                #endif
                ParlorSection("Game", tint: Palette.mint) {
                    Button { dismiss() } label: { ParlorRow(title: "Resume", symbol: "play.fill", tint: Palette.mint) }
                    #if os(macOS)
                    Button { (NSApp.keyWindow ?? NSApp.windows.first)?.toggleFullScreen(nil) } label: { ParlorRow(title: "Full screen", symbol: "arrow.up.left.and.arrow.down.right") }
                    #endif
                    if session.hasEarlierSpot {
                        Button { session.loadEarlierSpot(); dismiss() } label: { ParlorRow(title: "Bring back my earlier spot", symbol: "clock.arrow.circlepath", tint: Palette.cyan) }
                    }
                    Button { session.reset(); dismiss() } label: { ParlorRow(title: "Reset game", symbol: "arrow.counterclockwise", tint: Palette.pink) }
                    Button(role: .destructive) { onQuit() } label: { ParlorRow(title: "Quit game", symbol: "xmark.circle", tint: Palette.red) }
                } footer: { Text("Your progress is saved automatically.") }
                if session.netplay == nil {
                    ParlorSection("Time", tint: Palette.cyan) {
                        Button { jumpResult = session.jumpBack() } label: {
                            ParlorRow(title: RewindPolicy.jumpTitle(seconds: RewindPolicy.jumpSeconds), subtitle: jumpResult ?? rewindSubtitle, symbol: "gobackward", tint: Palette.cyan)
                        }.disabled(!session.rewindJumpAvailable)
                    } footer: { Text(rewindFooter) }
                }
                if session.discCount > 1 {
                    ParlorSection("Change disc", tint: Palette.cyan) {
                        ForEach(0..<session.discCount, id: \.self) { i in
                            Button { session.changeDisc(to: i); dismiss() } label: {
                                ParlorRow(title: "Disc \(i + 1)", symbol: session.currentDisc == i ? "opticaldisc.fill" : "opticaldisc")
                            }
                        }
                    }
                }
                ParlorSection("Save states", tint: Palette.cyan) {
                    ForEach(1...(ClubStore.shared.isOpen ? ClubPolicy.memberManualSlots : ClubPolicy.freeManualSlots), id: \.self) { n in
                        HStack(spacing: 10) {
                            Image("glyph-save-state").renderingMode(.template).resizable().scaledToFit().frame(width: 22, height: 22).foregroundStyle(Palette.cyan).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Slot \(n)").font(PFont.body)
                                if let c = session.cloudSlot(n), !session.slotExists(n) {
                                    Text(SavePrep.incompatibility(stored: c.coreTag, current: AutosavePolicy.stateTag(core: session.game.coreID), device: c.deviceName) ?? "In iCloud, from \(c.deviceName.isEmpty ? "another device" : c.deviceName). Load downloads it.")
                                        .font(PFont.caption).foregroundStyle(Palette.textMuted)
                                }
                            }
                            Spacer()
                            Button("Save") { session.saveSlot(n); Feedback.play(.success) }.buttonStyle(.parlor(.secondary, compact: true))
                            Button("Load") { if session.slotExists(n) { session.loadSlot(n); dismiss() } else { Task { await session.loadSlotDownloading(n); dismiss() } } }.buttonStyle(.parlor(.secondary, compact: true)).disabled((!session.slotExists(n) && session.cloudSlot(n) == nil) || RAService.shared.hardcoreActive)
                        }
                    }
                    if !ClubStore.shared.isOpen {
                        ParlorRow(title: "More save slots", subtitle: "Up to \(ClubPolicy.memberManualSlots) per game with the Neon Club", symbol: "plus.square.on.square", tint: Palette.pink)
                            .clubLocked(.saveSlots, "More save slots")
                    }
                }
                CaptureMenuSection(capture: session.capture, showStream: $showStream)
                #if os(macOS)
                CleanWindowSection(capture: session.capture)
                #endif
                ParlorSection("Extras", tint: Palette.pink) {
                    NavigationLink { AchievementsView(game: session.game) } label: { ParlorRow(title: "Achievements", glyph: "glyph-achievements", tint: Palette.mint) }
                    NavigationLink { CheatManagerView(game: session.game, apply: { session.applyCheats($0) }) } label: { ParlorRow(title: "Cheats", glyph: "glyph-cheats", tint: Palette.pink) }
                        .clubLocked(.cheats, "Cheats")
                    NavigationLink { ControllersView(systemID: session.system?.id, gameID: session.game.id.uuidString) } label: { ParlorRow(title: "Controllers and buttons", glyph: "glyph-controller", tint: Palette.cyan) }
                    if session.netplay == nil, let online = session.system.flatMap({ OnlineSystem(systemID: $0.id) }) {
                        NavigationLink { OnlinePlayView(system: online, session: session, onRestart: { dismiss() }) } label: { ParlorRow(title: "Online play", subtitle: "Community servers for \(online.shortName) multiplayer", symbol: "network", tint: Palette.violetText) }
                    }
                    if session.netplay == nil, let core = session.runningCoreID.flatMap(CoreInfo.byID) {
                        NavigationLink { coreSettingsScreen(core) } label: { ParlorRow(title: "Core settings", subtitle: "\(core.name): the options the emulator offers", symbol: "slider.horizontal.3", tint: Palette.violetText) }
                    }
                    #if os(iOS)
                    NavigationLink { TouchControlsView(systemID: session.system?.id, gameID: session.game.id.uuidString) } label: { ParlorRow(title: "Touch controls and skins", glyph: "glyph-skin", tint: Palette.violetText) }
                    #endif
                }
                ParlorSection("Picture", tint: Palette.violet) {
                    NavigationLink { pictureScreen } label: { ParlorRow(title: "Picture", subtitle: "Scaling, filter, CRT and LCD looks", symbol: "tv", tint: Palette.violetText, value: session.display.look.rawValue) }
                }
            }
            .parlorList().parlorRows()
            .navigationTitle("Paused")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .parlorScreen(tint: Palette.cyan, floor: false)
        .sheet(isPresented: $showStream) { StreamSetupSheet(capture: session.capture) }
        #if os(iOS)
        .presentationDetents([.fraction(0.42), .medium, .large], selection: $detent)
        .presentationBackgroundInteraction(.enabled(upThrough: .fraction(0.42)))
        #else
        .presentationDetents([.medium, .large])
        #endif
    }

    /// What the Back row says about history: how far it reaches, or why it is unavailable.
    private var rewindSubtitle: String {
        if let why = session.rewindBlock { return why.message }
        if session.rewindPlan == nil { return "Off for this game (Settings > Systems and cores)" }
        let s = session.rewindReach().jump
        return s < 1 ? "Nothing recorded yet" : "Up to \(s >= 120 ? "\(Int(s / 60)) min" : "\(Int(s)) s") of history"
    }
    private var rewindFooter: String {
        #if os(tvOS)
        "Press again to keep going back. A controller can also hold Select and press the D-pad down, or hold Select and L1 to rewind while held."
        #else
        "Press again to keep going back. Hold Select and L1 (or Backspace on a keyboard) to rewind while held; Select and D-pad down (or B) jumps back. The step is in Settings > Saving."
        #endif
    }

    private func coreSettingsScreen(_ core: CoreInfo) -> some View {
        #if os(iOS)
        CoreSettingsView(core: core, session: session, game: session.game, onShow: { withAnimation { detent = .large } }, onHide: { withAnimation { detent = .medium } }, onRestart: { dismiss() })
        #else
        CoreSettingsView(core: core, session: session, game: session.game, onRestart: { dismiss() })
        #endif
    }

    private var pictureScreen: some View {
        #if os(iOS)
        PictureOptionsScreen(session: session, detent: $detent)
        #else
        PictureOptionsScreen(session: session)
        #endif
    }
}

/// Picture options from the pause menu. On iPhone and iPad the sheet drops to a compact detent so the game stays visible behind it and
/// every change shows on the real picture at once. Where a sheet cannot be shortened (Mac, Apple TV) a preview of the game's last
/// frame (or a test card) goes through the same renderer instead.
struct PictureOptionsScreen: View {
    let session: PlayerSession
    #if os(iOS)
    @Binding var detent: PresentationDetent
    #endif

    var body: some View {
        List {
            #if !os(iOS)
            ParlorSection("Preview", tint: Palette.cyan) { PicturePreview(settings: session.display, system: session.system, game: session.game) }
            #endif
            ParlorSection("Picture", tint: Palette.violet) { DisplayOptions(settings: Binding(get: { session.display }, set: { session.display = $0 }), showsScreens: session.hasTouchScreen) }
        }
        .parlorList().parlorRows()
        .navigationTitle("Picture")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { withAnimation { detent = .fraction(0.42) } }
        .onDisappear { withAnimation { detent = .medium } }
        #endif
    }
}

struct DisplayOptions: View {
    @Binding var settings: DisplaySettings
    /// Nintendo DS: stacked or side by side.
    var showsScreens = false
    var body: some View {
        if showsScreens { Picker("Screens", selection: $settings.dsLayout) { ForEach(DisplaySettings.DSLayout.allCases) { Text($0.rawValue).tag($0) } } }
        Picker("Scaling", selection: $settings.scaling) { ForEach(DisplaySettings.Scaling.allCases) { Text($0.label).tag($0) } }
            .clubLocked(.pictureControls, "Scaling")
        Text(settings.scaling.note).font(PFont.caption).foregroundStyle(settings.scaling == .fillScreen || settings.scaling == .stretch ? Palette.pink : Palette.textMuted)
        if !showsScreens {
            Picker("Crop borders", selection: $settings.crop) { ForEach(CropMode.allCases) { Text($0.rawValue).tag($0) } }
                .clubLocked(.pictureControls, "Crop borders")
            Text(settings.crop.note).font(PFont.caption).foregroundStyle(Palette.textMuted)
        }
        #if os(iOS)
        Toggle("Respect safe areas", isOn: $settings.respectSafeAreas)
        Text(settings.respectSafeAreas ? "Keeps the picture clear of the notch and the home bar." : "The picture can reach the screen edges, under the notch.").font(PFont.caption).foregroundStyle(Palette.textMuted)
        Picker("Touch controls", selection: $settings.controls) { ForEach(ControlsPlacement.allCases) { Text($0.rawValue).tag($0) } }
        #endif
        Picker("Filter", selection: $settings.filter) { ForEach(DisplaySettings.Filter.allCases) { Text($0.rawValue).tag($0) } }
            .clubLocked(.pictureControls, "Filter")
        Picker("Look", selection: $settings.look) { ForEach(DisplaySettings.Look.allCases) { Text($0.rawValue).tag($0) } }
            .clubLocked(.customization, "CRT and LCD looks")
        if settings.look == .crt, ClubStore.shared.isOpen {
            StrengthControl(title: "Scanlines", value: $settings.scanlineStrength, range: 0...1)
            StrengthControl(title: "Screen curve", value: $settings.curvature, range: 0...1)
            StrengthControl(title: "Phosphor mask", value: $settings.maskStrength, range: 0...0.6)
        } else if settings.look == .lcd, ClubStore.shared.isOpen {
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

#if DEBUG && os(macOS)
/// Debug builds only: `--autoplay <title>` / `--autoplay-system <id> --autoplay-index <n>` plays a game and
/// `--shot <png> [--shot-after <seconds>]` writes the renderer's clean last frame to the PNG after the delay (no screen-recording
/// permission needed), reports whether it is blank, and quits. Extras:
///   `--shot-count <n> --shot-every <s>`  more frames: `<png>` then `<name>-1.png` ...
///   `--shot-crop` / `--shot-scaling`     picture settings for this run only, never saved (off|auto|overscan, fit|fillwidth|fillscreen|integer|stretch)
///   `--shot-present <W>x<H>`             also `<name>.present.png`: the picture as the window presents it at that size
///                                        (Metal "Sharp pixels" pass included), which the clean frame does not show
/// `--keep-saves` keeps a throwaway game's states for a second run, which then reports `resumed=true` when the restore worked.
/// The report line ends with the autosave verdict (state file size, tag, cover, battery save) from the real exit path.
enum DebugAutoplayShot {
    @MainActor static func runIfRequested(_ session: PlayerSession) async {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: "--shot"), i + 1 < a.count else { return }
        func arg(_ k: String) -> String? { a.firstIndex(of: k).flatMap { $0 + 1 < a.count ? a[$0 + 1] : nil } }
        FileHandle.standardError.write(Data("SHOT armed\n".utf8))
        // `--shot-crop off|auto|overscan`, `--shot-scaling fit|fillwidth|fillscreen|integer|stretch`: picture settings for this run only (never saved).
        if arg("--shot-crop") != nil || arg("--shot-scaling") != nil {
            var d = session.display
            if let c = arg("--shot-crop") { d.crop = CropMode.allCases.first { $0.rawValue.lowercased() == c } ?? d.crop }
            if let c = arg("--shot-scaling") { d.scaling = PictureScaling.allCases.first { $0.label.lowercased().replacingOccurrences(of: " ", with: "") == c } ?? d.scaling }
            session.debugDisplay = d; session.debugApplyDisplay()
        }
        let after = arg("--shot-after").flatMap(Double.init) ?? 30
        let count = max(1, arg("--shot-count").flatMap(Int.init) ?? 1)
        let every = arg("--shot-every").flatMap(Double.init) ?? 1
        DebugScripted.input(session)
        try? await Task.sleep(nanoseconds: UInt64(after * 1e9))
        let base = URL(fileURLWithPath: a[i + 1])
        var ok = false
        for n in 0..<count {
            let name = n == 0 ? base : URL(fileURLWithPath: base.deletingPathExtension().path + "-\(n)." + base.pathExtension)
            ok = await session.capture.writeLastFrameThumbnail(to: name, maxEdge: 640)
            if let p = arg("--shot-present") {
                let dims = p.split(separator: "x").compactMap { Int($0) }
                if dims.count == 2, let bytes = session.debugPresentedBGRA(width: dims[0], height: dims[1]) {
                    writePNG(bytes: bytes, width: dims[0], height: dims[1], to: URL(fileURLWithPath: name.deletingPathExtension().path + ".present.png"))
                }
            }
            if n + 1 < count { try? await Task.sleep(nanoseconds: UInt64(every * 1e9)) }
        }
        var state = "\(session.state)"
        if let img = await session.capture.lastCleanFrame(maxEdge: 64), let d = img.dataProvider?.data as Data? {
            let nonBlack = stride(from: 0, to: d.count, by: 4).filter { d[$0] > 12 || d[$0 + 1] > 12 || d[$0 + 2] > 12 }.count
            state += " nonblack=\(nonBlack)/\(d.count / 4)"
        }
        // The same path the real exit/pause uses: auto-resume state + the library's last-frame cover.
        session.writeAutosave()
        session.writeSRAM()
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        let cover = FileManager.default.fileExists(atPath: LastFrame.url(for: session.game).path)
        state += " lastFrameCover=\(cover) \(session.autosaveReport())"
        FileHandle.standardError.write(Data("SHOT written=\(ok) state=\(state)\n".utf8))
        _ = session.stop()   // join the emulation thread and unload the core first: exit() runs the cores' static destructors
        if a.contains("--autoplay-rom"), !a.contains("--keep-saves") { DebugThrowaway.cleanUp(session.game) }
        exit(0)
    }

    private static func writePNG(bytes: [UInt8], width: Int, height: Int, to url: URL) {
        var b = bytes
        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
        b.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info),
                  let img = ctx.makeImage(), let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return }
            CGImageDestinationAddImage(dest, img, nil); CGImageDestinationFinalize(dest)
        }
    }
}

/// Fixed ids and cleanup for the `--autoplay-rom` throwaway games.
enum DebugThrowaway {
    static func id(for path: String) -> UUID {
        var h = [UInt8](repeating: 0x5A, count: 16)
        for (i, b) in path.utf8.enumerated() { h[i % 16] = h[i % 16] &* 31 &+ b }
        return UUID(uuid: (h[0], h[1], h[2], h[3], h[4], h[5], h[6], h[7], h[8], h[9], h[10], h[11], h[12], h[13], h[14], h[15]))
    }
    static func cleanUp(_ g: Game) {
        try? FileManager.default.removeItem(at: LibraryPaths.stateDir(g.id))
        try? FileManager.default.removeItem(at: LibraryPaths.saves.appendingPathComponent("\(g.id.uuidString).srm"))
    }
}
#endif

#if DEBUG
/// Debug builds only, every platform: scripted input and the pause menu for the App Store screenshot rigs (`Tools/capture_screenshots.sh`).
///   `--tap fx,fy@seconds`   `--press bit@seconds`   see `DebugAutoplayShot`;   `--pause-after <seconds>` opens the pause menu.
///   `--rewind-hold <seconds>@<at>` holds the rewind button (a touch-skin action) for that long; `--jump <seconds>@<at>` presses Back.
enum DebugScripted {
    @MainActor static func input(_ session: PlayerSession) {
        let a = ProcessInfo.processInfo.arguments
        // Scripted input for checks without a person: `--tap fx,fy@seconds` touches that spot of the core's whole frame (0...1)
        // for a quarter second; `--press bit@seconds` holds a RetroPad button (3 = Start, 8 = A, ...) for a quarter second.
        for (j, arg) in a.enumerated() where (arg == "--rewind-hold" || arg == "--jump") && j + 1 < a.count {
            let parts = a[j + 1].split(separator: "@"), at = parts.count == 2 ? Double(parts[1]) ?? 0 : 0
            let secs = Double(parts[0]) ?? 1
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(at * 1e9))
                if arg == "--jump" {
                    let m = session.jumpBack(seconds: Int(secs))
                    FileHandle.standardError.write(Data("SHOT jump \(Int(secs)) s -> \(m)\n".utf8))
                } else {
                    session.input.applyTouch(TouchOutput(actions: [.rewind]))
                    try? await Task.sleep(nanoseconds: UInt64(min(secs, 0.5) * 1e9))
                    FileHandle.standardError.write(Data("SHOT rewind held rewinding=\(session.rewinding) plan=\(String(describing: session.rewindPlan))\n".utf8))
                    try? await Task.sleep(nanoseconds: UInt64(max(0, secs - 0.5) * 1e9))
                    FileHandle.standardError.write(Data("SHOT rewind badge=\(session.rewinding) back=\(String(format: "%.1f", session.rewoundSeconds)) s\n".utf8))
                    session.input.applyTouch(TouchOutput())
                }
            }
        }
        for (j, arg) in a.enumerated() where (arg == "--tap" || arg == "--press") && j + 1 < a.count {
            let parts = a[j + 1].split(separator: "@"), at = parts.count == 2 ? Double(parts[1]) ?? 0 : 0
            let spec = String(parts[0])
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(at * 1e9))
                if arg == "--tap" {
                    let xy = spec.split(separator: ",").compactMap { Double($0) }
                    guard xy.count == 2 else { return }
                    session.input.pointerDown(x: xy[0], y: xy[1])
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    session.input.pointerUp()
                } else if let bit = Int(spec) {
                    session.input.setTouch(button: bit, pressed: true)
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    session.input.setTouch(button: bit, pressed: false)
                }
                FileHandle.standardError.write(Data("SHOT input \(arg) \(spec)@\(at)\n".utf8))
            }
        }
    }

    @MainActor static func run(_ session: PlayerSession, openMenu: @escaping () -> Void) async {
        let a = ProcessInfo.processInfo.arguments
        if !a.contains("--shot") { input(session) }   // with --shot the autoplay report script owns the input
        guard let i = a.firstIndex(of: "--pause-after"), i + 1 < a.count, let t = Double(a[i + 1]) else { return }
        try? await Task.sleep(nanoseconds: UInt64(t * 1e9))
        openMenu()
    }
}
#endif
