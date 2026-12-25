// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import ImageIO
import MetalKit
import Observation
import UniformTypeIdentifiers
#if os(iOS) || os(tvOS)
import UIKit
#endif

/// Runs one game: owns the core, emulation thread, audio, input and renderer, and keeps saves.
@Observable
final class PlayerSession: @unchecked Sendable {
    enum State { case idle, running, paused, failed(String) }

    let game: Game
    let system: GameSystem?
    let input = InputManager()
    /// Clean capture, recording, replay and streaming (Sources/Capture).
    let capture = CaptureController()
    var state: State = .idle
    /// True once the core has produced its first picture; until then the player shows the loading cover instead of black.
    private(set) var firstFrameShown = false
    var isLoading: Bool { if case .failed = state { return false }; return !firstFrameShown }
    var message: String?
    var fps: Double = 0
    var display: DisplaySettings { didSet { display.save(system: system); apply() } }
    var fastForward = false
    /// Incremented when a hotkey or touch control asks for the pause menu.
    var menuRequests = 0
    /// Slot used by the save/load hotkeys.
    var hotkeySlot = 1
    private(set) var resumedFromAutosave = false
    /// Set for remote play: the Rust netcode drives the core, saves/pause are off.
    var netplay: NetplayDriver?
    /// Browser guests (remote seat): their controller masks drive the player seats they were given.
    var remoteSeat: RemoteSeatHost?

    // MARK: rewind (Sources/Core/RewindPolicy.swift, crates/parlor-host/src/rewind.rs)
    /// True while hold-to-rewind is stepping backward; the player view shows a small "Rewinding" badge.
    private(set) var rewinding = false
    /// How far back the current rewind has gone, in seconds (for the badge).
    private(set) var rewoundSeconds: Double = 0
    /// What the host is keeping for this game (nil = rewind is off here). Set once the game has loaded.
    @ObservationIgnored private(set) var rewindPlan: RewindPolicy.Plan?
    @ObservationIgnored private var rewindBlockApplied = false
    @ObservationIgnored private var rewindWasActive = false
    @ObservationIgnored private var rewoundFrames = 0.0
    @ObservationIgnored private var rewoundPublished = 0.0
    @ObservationIgnored private var stateLoading = false
    @ObservationIgnored private var memoryObserver: NSObjectProtocol?

    // MARK: touch-screen systems (Nintendo DS)
    /// True for systems with a touch screen the player must be able to use (the bottom DS screen).
    var hasTouchScreen: Bool { system?.id == "nds" }
    /// On-screen cursor (controller / Apple TV driving the touch screen), as a position across the whole video frame.
    var cursor = CGPoint(x: 0.5, y: 0.75)
    var cursorVisible = false
    /// Size of the area the game is drawn in, so the DS arrangement can follow it.
    @ObservationIgnored private var viewSize = CGSize.zero
    @ObservationIgnored private var dsSideBySide = false
    @ObservationIgnored private var frameAspect: Float?
    @ObservationIgnored private var lastFrameDims = (0, 0)
    @ObservationIgnored private var cursorIdle = 0
    @ObservationIgnored fileprivate var cursorPos = CGPoint(x: 0.5, y: 0.75)

    private var runner: CoreRunner?
    private var renderer: GameRenderer?
    private let audio = AudioOut()
    private let coreLock = NSLock()
    private var stopFlag = false
    private var pauseFlag = false
    private var lastSeq: UInt64 = 0
    private var latestThumb: Data?
    private var sessionStart = Date()
    private var lastAutosave = Date()
    private var lastSRAMSave = Date()
    private let gameID: UUID
    private let gameTitle: String
    private var syncMeta: SyncHooks.Meta
    /// The core that actually runs (the preferred one, or the fallback when it is not built for this platform).
    private var runningCore: CoreInfo?
    /// Set when the core could not produce a state: stop asking, fall back to battery saves only.
    private var coreCannotSerialize = false
    private var lastStateSaveSeconds: TimeInterval = 0
    private var romData: Data?   // for RetroAchievements hashing
    private var cheatStore: CheatStore?

    init(game: Game) {
        self.game = game
        self.syncMeta = SyncHooks.Meta(gameID: game.id.uuidString, title: game.title, systemID: game.systemID, coreTag: AutosavePolicy.stateTag(core: game.coreID))
        self.system = game.system
        self.gameID = game.id
        self.gameTitle = game.title
        self.display = DisplaySettings.load(system: game.system)
        input.systemID = game.system?.id
        input.gameID = game.id.uuidString
        input.onHotkey = { [weak self] action in self?.handleHotkey(action) }
    }

    var autoStateURL: URL { LibraryPaths.stateDir(gameID).appendingPathComponent("auto.state") }
    func slotURL(_ n: Int) -> URL { LibraryPaths.stateDir(gameID).appendingPathComponent("slot\(n).state") }
    var srmURL: URL { LibraryPaths.saves.appendingPathComponent("\(gameID.uuidString).srm") }

    func attach(view: MTKView) {
        if let renderer { renderer.adopt(view) } else { renderer = GameRenderer(view: view) }
        #if DEBUG && os(macOS)
        if let r = renderer { DebugMetalViews.register(view, r) }
        #endif
        renderer?.captureTap = capture.tap
        capture.renderer = renderer
        ExternalOutput.shared.bind(capture.tap)
        renderer?.setRegions(screenRegions)
        apply()
    }

    #if DEBUG
    /// Debug checks: draw with different picture settings without saving them (the player's own settings stay untouched).
    @ObservationIgnored var debugDisplay: DisplaySettings?
    func debugApplyDisplay() { apply() }
    #endif

    private func apply() {
        #if DEBUG
        let display = (debugDisplay ?? self.display).limitedToFree(!ClubAccess.isOpen)
        #endif
        renderer?.configure(settings: display, aspect: frameAspect ?? runner?.av.aspect ?? system?.aspect ?? 4.0 / 3.0, system: system?.id)
        applyDSLayout()
    }

    // MARK: pointer plumbing

    /// A finger / the mouse is at `p` inside the game view (`size`). Mapped through what the renderer actually draws, so
    /// letterboxing, scaling modes and skin rectangles all land on the right pixel of the core's frame.
    func pointerMoved(_ p: CGPoint, in size: CGSize) {
        guard hasTouchScreen, let f = renderer?.framePoint(p, viewSize: size) else { return }
        input.pointerDown(x: f.x, y: f.y)
    }
    func pointerReleased() { input.pointerUp() }
    /// Where the on-screen cursor is, in the game view's own coordinates.
    func cursorViewPoint(in size: CGSize) -> CGPoint? { renderer?.viewPoint(frame: cursor, viewSize: size) }

    /// Tells the session how much room the game has, so the Automatic DS arrangement can follow rotation and window size.
    func setViewSize(_ size: CGSize) {
        guard hasTouchScreen, size != viewSize else { return }
        viewSize = size
        applyDSLayout()
    }

    /// Set while the stage draws the two DS screens in separate places (a half-open foldable, or a two-screen skin). The core
    /// then keeps them stacked; nil goes back to the player's arrangement.
    func setScreenRegions(_ regions: [ScreenRegion]?) {
        guard hasTouchScreen, regions != screenRegions else { return }
        screenRegions = regions
        renderer?.setRegions(regions)
        applyDSLayout()
    }
    @ObservationIgnored private var screenRegions: [ScreenRegion]?
    private var wantsSideBySide: Bool { screenRegions == nil && DSScreens.useSideBySide(display.dsLayout, viewSize: viewSize) }

    private func applyDSLayout() {
        guard hasTouchScreen else { return }
        let side = wantsSideBySide
        if side == dsSideBySide && dsLayoutSent { return }
        dsSideBySide = side
        if let r = runner { for (k, v) in DSScreens.layoutOptions(core: runningCore?.id ?? "", sideBySide: side) { r.setOption(k, v) }; dsLayoutSent = true } else { dsLayoutSent = false }
    }
    @ObservationIgnored private var dsLayoutSent = false

    /// Runs on the emulation thread once per frame: forwards the pointer to the core (finger/mouse first, else the cursor).
    private func pollPointer(_ r: CoreRunner, pad: (mask: UInt16, analog: InputManager.PadAnalog)) {
        if let d = input.pointerSnapshot() {
            r.setPointer(x: d.x, y: d.y, pressed: d.pressed)
            cursorPos = CGPoint(x: d.x, y: d.y)
            return
        }
        // Cursor: right stick, else left stick, moves it inside the bottom screen; a trigger or stick click taps.
        let a = pad.analog
        var sx = Double(a.rx) / 32767, sy = Double(a.ry) / 32767
        if abs(sx) < 0.15 && abs(sy) < 0.15 { sx = Double(a.lx) / 32767; sy = Double(a.ly) / 32767 }
        let dead = 0.15
        func curve(_ v: Double) -> Double { abs(v) < dead ? 0 : (v < 0 ? -1 : 1) * pow((abs(v) - dead) / (1 - dead), 1.6) }
        let bottom = DSScreens.bottomScreen(sideBySide: dsSideBySide)
        let tapMask: UInt16 = (1 << 12) | (1 << 13) | (1 << 14) | (1 << 15)
        let pressed = pad.mask & tapMask != 0
        let moved = curve(sx) != 0 || curve(sy) != 0
        var c = cursorPos
        if !bottom.insetBy(dx: -0.0001, dy: -0.0001).contains(c) { c = CGPoint(x: bottom.midX, y: bottom.midY) }
        // Full deflection crosses the bottom screen in about a second.
        c.x = min(bottom.maxX, max(bottom.minX, c.x + curve(sx) * bottom.width / 60))
        c.y = min(bottom.maxY, max(bottom.minY, c.y + curve(sy) * bottom.height / 60))
        cursorPos = c
        r.setPointer(x: c.x, y: c.y, pressed: pressed)
        if moved || pressed { cursorIdle = 0 } else { cursorIdle += 1 }
        #if os(tvOS)
        let show = true
        #else
        let show = cursorIdle < 180 && (moved || pressed || cursorVisible)
        #endif
        if c != cursor || show != cursorVisible { DispatchQueue.main.async { [weak self] in self?.cursor = c; self?.cursorVisible = show } }
    }

    func start() {
        guard case .idle = state else { return }
        guard let info = CoreInfo.resolve(preferred: game.coreID, system: game.systemID), let corePath = info.path else {
            state = .failed("The \(CoreInfo.byID(game.coreID)?.name ?? game.coreID) core is not available on this device yet."); return
        }
        // Online play (DS, PSP): off unless the player turned it on and accepted the notice. Must run before the core opens (the nickname is read there).
        let online = OnlineLauncher.prepare(core: info.id)
        do {
            let r = try CoreRunner(corePath: corePath, systemDir: LibraryPaths.system.path, saveDir: LibraryPaths.saves.path)
            // Parlor's defaults, then the player's own core settings, then this game's (see CoreOptionStore), then Online play for the keys it owns.
            let layered = CoreOptionStore.shared.resolved(core: info.id, tier: CoreDefaults.currentTier, game: game.id.uuidString)
            for (k, v) in OnlineOptions.merge(settings: layered, online: online, core: info.id) { r.setOption(k, v) }
            // Remote play: switch the core to its deterministic configuration (fixed clock, no turbo, fixed power-on
            // seed) BEFORE the game loads; some cores read these once at load.
            if netplay != nil { r.enterNetplayMode() }
            if hasTouchScreen {
                dsSideBySide = wantsSideBySide
                for (k, v) in DSScreens.layoutOptions(core: info.id, sideBySide: dsSideBySide) { r.setOption(k, v) }
                dsLayoutSent = true
            }
            #if DEBUG
            // Debug hook for A/B checks: PARLOR_CORE_OPTS="key=value;key=value" overrides core options after the defaults.
            for kv in (ProcessInfo.processInfo.environment["PARLOR_CORE_OPTS"] ?? "").split(separator: ";") {
                let p = kv.split(separator: "=", maxSplits: 1).map(String.init)
                if p.count == 2 { r.setOption(p[0], p[1]) }
            }
            #endif
            if let url = game.romURL, !FileManager.default.fileExists(atPath: url.path) {
                state = .failed("This game's file isn't on this device yet. Open it from the library while you're online (Settings > iCloud > Sync game files) and Parlor will download it first.")
                return
            }
            if let url = game.romURL {
                romData = r.needsFullPath ? nil : try Data(contentsOf: url, options: .mappedIfSafe)
                // Interleaved Super Magic Drive dumps (.smd) are re-ordered into the plain image the cores read.
                if system?.id == "genesis", let d = romData, let plain = ROMHasher.deinterleaveSMD(d) { romData = plain }
                try r.load(path: url.path, data: romData)
            } else {
                try r.load(path: "", data: nil)
            }
            runner = r
            if let problem = online.problem { message = problem }
        } catch { state = .failed("\(error)"); return }
        guard let r = runner else { return }
        apply()
        if netplay == nil, let sram = try? Data(contentsOf: srmURL) { r.setSRAM(sram) }
        runningCore = info
        appliedPadKind = .standard
        rumbleSent = [UInt32](repeating: 0, count: InputManager.maxPorts)
        applyPadKind(r)
        // Some cores (melonDS DS) declare their options only after a game is loaded, so Settings > Core settings, which opens the core
        // without a game, reads this saved copy.
        if let d = r.optionsJSON(), let c = CoreOptionCatalog.parse(d), !c.options.isEmpty { CoreOptionCache.save(d, core: info.id, in: CoreOptionProbe.cacheDir) }
        // Resume where the player left off, unless the policy forbids it: netplay, Hardcore RetroAchievements (loading states is
        // forbidden), the Settings switch, or a core that cannot restore into a fresh process.
        // A resume that crashed the app last time (the marker is still there) must never be tried again: drop that state.
        ResumeGuard.setAsideIfCrashed(autoStateURL)
        if AutosavePolicy.resumeBlocked(autosaveContext()) == nil, SyncHooks.stateLoadable(.auto(syncMeta.gameID), core: game.coreID),
           let st = try? Data(contentsOf: autoStateURL), AutosavePolicy.isPlausibleStoredState(bytes: st.count) {
            ResumeGuard.restoring(autoStateURL)
            // Several cores only initialise video/audio state during the first frame; restoring before
            // that leaves them black or silent, so run one frame first.
            r.run()
            if r.unserialize(st) {
                resumedFromAutosave = true; message = "Resumed where you left off"
                RAService.shared.restoreProgress(try? Data(contentsOf: raSidecar(autoStateURL)))
            } else {
                ResumeGuard.keep(autoStateURL)   // the next autosave would write over it
                message = "Couldn't resume your saved position. It is kept: see the pause menu."
            }
        } else if FileManager.default.fileExists(atPath: autoStateURL.path), AutosavePolicy.resumeBlocked(autosaveContext()) == nil,
                  !SyncHooks.stateLoadable(.auto(syncMeta.gameID), core: game.coreID) {
            ResumeGuard.keep(autoStateURL)
            message = "Your saved position was made by a different core version, so the game starts from its battery save."
        }
        if !resumedFromAutosave, let n = SyncHooks.takeLaunchNotice(for: syncMeta.gameID) { message = n }
        RAService.shared.onResetRequested = { [weak self] in self?.reset() }
        RAService.shared.begin(game: game, coreName: r.coreName, runner: r, data: romData, path: game.romURL?.path ?? "")
        applyCheats()
        setUpRewind(r)
        audio.onAudio = { [capture] p, n in capture.pushAudio(p, frames: n) }
        audio.start(sampleRate: r.av.sampleRate, runner: r)
        capture.configure(CaptureSource(width: r.av.width, height: r.av.height, aspect: Double(r.av.aspect), fps: r.av.fps, sampleRate: r.av.sampleRate, title: gameTitle))
        state = .running
        ControllerHub.shared.claimSystemButtons(system: system?.id, game: game.id.uuidString)
        SyncHooks.sessionStarted(syncMeta, flush: { [weak self] in self?.writeAutosave(); self?.writeSRAM() }, pause: { [weak self] in DispatchQueue.main.async { self?.pause() } })
        // Seamless hand-off: a few seconds in, write and send this session's first autosave. It carries this session's start time, which
        // tells the device the game came from that this one has it now, so it pauses instead of both devices writing the same autosave.
        if netplay == nil { DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            guard let self, self.runner != nil, self.firstFrameShown, !SyncHooks.isYielded else { return }
            self.lastAutosave = Date(); self.writeAutosave(cover: false); SyncHooks.requestUpload(.claimed)
        } }
        sessionStart = Date()
        stopFlag = false
        let frameNs = UInt64(1_000_000_000 / r.av.fps)
        let autotest = ProcessInfo.processInfo.arguments.contains("--autotest")
        Thread.detachNewThread { [weak self] in
            Thread.current.name = "parlor.emulation"
            Thread.current.qualityOfService = .userInteractive
            var next = DispatchTime.now().uptimeNanoseconds
            var frames = 0
            var totalFrames = 0
            var windowStart = next
            while let self, !self.stopFlag {
                if self.pauseFlag { self.stopRumble(); self.coreLock.lock(); RAService.shared.idle(); self.coreLock.unlock(); Thread.sleep(forTimeInterval: 0.02); next = DispatchTime.now().uptimeNanoseconds; windowStart = next; frames = 0; continue }
                if self.stepRewindIfHeld(r) {
                    self.stopRumble()
                    frames += 1
                    next += frameNs
                    let now = DispatchTime.now().uptimeNanoseconds
                    if next > now { Thread.sleep(forTimeInterval: Double(next - now) / 1e9) } else if now - next > frameNs * 5 { next = now }
                    continue
                }
                self.stepOnce(r)
                frames += 1; totalFrames += 1
                if totalFrames == 180 { ResumeGuard.survived(self.autoStateURL) }
                next += self.netplay.map { UInt64(Double(frameNs) * $0.timeScale) } ?? ((self.fastForward || self.input.fastForwardHeld) ? frameNs / 4 : frameNs)
                let now = DispatchTime.now().uptimeNanoseconds
                if next > now { Thread.sleep(forTimeInterval: Double(next - now) / 1e9) } else if now - next > frameNs * 5 { next = now }
                if now - windowStart >= 1_000_000_000 {
                    let f = Double(frames) * 1e9 / Double(now - windowStart)
                    frames = 0; windowStart = now
                    DispatchQueue.main.async { self.fps = f }
                    if autotest { print("PARLOR \(self.gameTitle) fps=\(String(format: "%.1f", f)) presented=\(self.renderer?.presentedFrames ?? 0) underruns=\(self.audio.underruns)") }
                    self.syncRewindBlock(r)
                    if AutosavePolicy.stateDue(lastSave: self.lastAutosave, lastSaveSeconds: self.lastStateSaveSeconds) { self.lastAutosave = Date(); self.writeAutosave(cover: false) }
                    if AutosavePolicy.sramDue(lastSave: self.lastSRAMSave) { self.lastSRAMSave = Date(); self.writeSRAM() }
                }
            }
            RumbleDriver.shared.stopAll()
        }
    }

    // MARK: controllers (Sources/Input)

    @ObservationIgnored private var rumbleSent = [UInt32](repeating: 0, count: InputManager.maxPorts)
    @ObservationIgnored private var appliedPadKind = PadKind.standard

    /// Emulation thread, after a frame: pass on changes in what the core wants the motors to do. `corePort` and `player` differ
    /// only in remote play, where this device's first player may sit in any of the core's seats.
    private func driveRumble(_ r: CoreRunner, corePort: Int, player: Int) {
        guard rumbleSent.indices.contains(player) else { return }
        let v = r.rumble(port: corePort)
        if v != rumbleSent[player] { rumbleSent[player] = v; RumbleDriver.shared.set(port: player, value: v) }
    }

    /// Emulation thread: still while paused or rewinding.
    private func stopRumble() {
        guard rumbleSent.contains(where: { $0 != 0 }) else { return }
        rumbleSent = [UInt32](repeating: 0, count: InputManager.maxPorts)
        RumbleDriver.shared.stopAll()
    }

    /// PlayStation: plug in the kind of pad the player chose. Remote play keeps the standard pad so both ends match.
    private func applyPadKind(_ r: CoreRunner) {
        guard system?.id == "psx" else { return }
        let kind = netplay != nil ? .standard : ControllerHub.shared.padKinds.kind(system: system?.id, game: game.id.uuidString)
        guard kind != appliedPadKind, let device = PadKindChoices.device(for: kind, in: r.controllerTypes()) else { return }
        for port in 0..<InputManager.maxPorts { r.setPortDevice(port: port, device: device) }
        appliedPadKind = kind
    }

    private func stepOnce(_ r: CoreRunner) {
        coreLock.lock()
        if let np = netplay, let h = r.handle {
            let masks = np.localSlots.enumerated().map { input.state(port: $0.offset).mask }
            if np.tick(core: h, masks: masks) == 1 {
                for (player, slot) in np.localSlots.enumerated() { driveRumble(r, corePort: slot, player: player) }
                let renderer = self.renderer
                _ = r.withFrame(after: lastSeq) { px, f in lastSeq = f.seq; renderer?.submit(px, width: f.width, height: f.height) }
            }
            coreLock.unlock()
            return
        }
        for port in 0..<InputManager.maxPorts {
            let s = input.state(port: port)
            if let rs = remoteSeat, rs.isSeated(port) {
                let a = rs.analog(forSeat: port)
                r.setInput(port: port, mask: rs.mask(forSeat: port), lx: a[0], ly: a[1], rx: a[2], ry: a[3]); continue
            }
            r.setInput(port: port, mask: s.mask, lx: s.analog.lx, ly: s.analog.ly, rx: s.analog.rx, ry: s.analog.ry)
            if port == 0 && hasTouchScreen { pollPointer(r, pad: s) }
        }
        r.run()
        for port in 0..<InputManager.maxPorts where remoteSeat?.isSeated(port) != true { driveRumble(r, corePort: port, player: port) }
        RAService.shared.frame()
        let renderer = self.renderer
        _ = r.withFrame(after: lastSeq) { px, f in
            lastSeq = f.seq
            renderer?.submit(px, width: f.width, height: f.height)
            if hasTouchScreen, (f.width, f.height) != lastFrameDims, f.height > 0 {
                // The DS frame changes shape with the screen arrangement: draw it at its own proportions.
                lastFrameDims = (f.width, f.height)
                frameAspect = Float(f.width) / Float(f.height)
                #if DEBUG
                let display = (debugDisplay ?? self.display).limitedToFree(!ClubAccess.isOpen)
                #endif
                renderer?.configure(settings: display, aspect: frameAspect ?? 1, system: system?.id)
            }
            if !firstFrameShown { DispatchQueue.main.async { [weak self] in self?.firstFrameShown = true } }
        }
        coreLock.unlock()
    }

    // MARK: rewind

    /// What the policy needs to know right now.
    func rewindContext() -> RewindPolicy.Context {
        RewindPolicy.Context(netplay: netplay != nil,
                             remoteSeatHost: remoteSeat != nil,
                             hardcore: RAService.shared.hardcoreLikely || RAService.shared.hardcoreActive,
                             loadingState: stateLoading,
                             level: rewindPlan == nil ? .off : .short)
    }
    /// nil = rewind and jump back are allowed right now.
    var rewindBlock: RewindPolicy.Blocked? { RewindPolicy.blocked(rewindContext()) }

    /// Called once the game has loaded: asks the policy for a plan and hands it to the host. Remote play and hardcore never record.
    private func setUpRewind(_ r: CoreRunner) {
        var level = RewindPolicy.level(system: system?.id)
        if level == .long, ClubPolicy.requiresClub(rewindLevelIsLong: true), !ClubAccess.isOpen { level = .short }   // the saved choice is kept
        let fps = r.av.fps
        rewindPlan = RewindPolicy.plan(system: system?.id, level: level, fps: fps, stateBytes: r.serializeSize, tier: CoreDefaults.currentTier)
        r.configureRewind(rewindPlan)
        syncRewindBlock(r)
        #if os(iOS) || os(tvOS)
        // Memory pressure: drop the history (it starts over from now). The game itself keeps running.
        memoryObserver = NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: nil) { [weak self] _ in
            guard let self else { return }
            self.coreLock.lock(); self.runner?.clearRewind(); self.coreLock.unlock()
        }
        #endif
    }

    /// Keeps the host's own block in step with the app's rules (hardcore can turn on after the game opened). Cheap; runs about once a second.
    private func syncRewindBlock(_ r: CoreRunner) {
        guard rewindPlan != nil else { return }
        let blocked = RewindPolicy.blocked(rewindContext()) != nil
        if blocked == rewindBlockApplied { return }
        rewindBlockApplied = blocked
        coreLock.lock(); r.setRewindBlocked(blocked); coreLock.unlock()   // blocking drops the history; unblocking starts recording again
    }

    /// Emulation thread: if a rewind hotkey is held, step the game backward instead of forward. Returns true when this tick was a rewind tick.
    private func stepRewindIfHeld(_ r: CoreRunner) -> Bool {
        guard let plan = rewindPlan, netplay == nil else { return false }
        let wantRewind = input.rewindHeld && rewindBlock == nil
        if !wantRewind {
            if rewindWasActive {
                rewindWasActive = false
                rewoundFrames = 0; rewoundPublished = 0
                coreLock.lock(); r.rewindEnd(); coreLock.unlock()
                DispatchQueue.main.async { [weak self] in self?.rewinding = false; self?.rewoundSeconds = 0 }
            }
            return false
        }
        let steps = RewindPolicy.stepsPerTick(fineEvery: plan.fineInterval)
        coreLock.lock()
        let moved = r.rewindStep(steps)
        if moved {
            let renderer = self.renderer
            _ = r.withFrame(after: lastSeq) { px, f in lastSeq = f.seq; renderer?.submit(px, width: f.width, height: f.height) }
        }
        coreLock.unlock()
        if moved { rewoundFrames += Double(steps) * Double(max(1, plan.fineInterval)) }
        let secs = rewoundFrames / max(1, r.av.fps)
        if !rewindWasActive || secs - rewoundPublished >= 0.1 {
            rewindWasActive = true
            rewoundPublished = secs
            DispatchQueue.main.async { [weak self] in self?.rewinding = true; self?.rewoundSeconds = secs }
        }
        return true
    }

    /// Hotkey, touch button or pause-menu row: jump back by the step set in Settings. The game keeps running (or stays paused when the pause menu is open).
    @discardableResult
    func jumpBack(seconds: Int? = nil) -> String {
        var secs = seconds ?? RewindPolicy.jumpSeconds
        if ClubPolicy.requiresClub(rewindJumpSeconds: secs), !ClubAccess.isOpen { secs = 30 }
        if let why = rewindBlock { message = why.message; return why.message }
        guard let r = runner, let plan = rewindPlan, plan.jumpAvailable else {
            let m = "Rewind isn't on for this game"; message = m; return m
        }
        let fps = r.av.fps
        coreLock.lock()
        let jumped = r.rewindJump(frames: RewindPolicy.jumpFrames(seconds: secs, fps: fps))
        if jumped > 0 {
            let renderer = self.renderer
            _ = r.withFrame(after: lastSeq) { px, f in lastSeq = f.seq; renderer?.submit(px, width: f.width, height: f.height) }
        }
        coreLock.unlock()
        let m = RewindPolicy.jumpedMessage(requestedSeconds: secs, jumpedFrames: jumped, fps: fps)
        message = m
        return m
    }

    /// For the pause menu: how far back each tier reaches right now.
    func rewindReach() -> (jump: Double, hold: Double) {
        coreLock.lock(); defer { coreLock.unlock() }
        let s = runner?.rewindStats()
        return (s?.jumpSeconds ?? 0, s?.holdSeconds ?? 0)
    }
    var rewindJumpAvailable: Bool { rewindPlan?.jumpAvailable == true && rewindBlock == nil }

    // MARK: core settings (Sources/UI/CoreSettingsView.swift)

    /// The core that actually runs (its id keys the saved settings).
    var runningCoreID: String? { runningCore?.id }
    /// The running core's declared options with current values, or nil before the core is open.
    func coreOptionsJSON() -> Data? { coreLock.lock(); defer { coreLock.unlock() }; return runner?.optionsJSON() }
    func coreOptionsChanged() -> Bool { coreLock.lock(); defer { coreLock.unlock() }; return runner?.optionsChanged() ?? false }
    /// Hands the core a new value; it picks it up on its next frame (a paused game: when it resumes).
    func setCoreOption(_ key: String, _ value: String) { coreLock.lock(); runner?.setOption(key, value); coreLock.unlock() }
    /// Back to the core's own default (no value from Parlor at all).
    func clearCoreOption(_ key: String) { coreLock.lock(); runner?.resetOption(key); coreLock.unlock() }

    @ObservationIgnored private var restartAttempts = 0
    /// Closes the core and opens it again with the current settings, then restores where the player was. For options a core reads only at load.
    func restartKeepingPlace() {
        guard netplay == nil, runner != nil else { return }
        stop()
        firstFrameShown = false; lastSeq = 0; coreCannotSerialize = false; dsLayoutSent = false; restartAttempts = 0
        restartWhenCoreFree()
    }
    /// The old core closes when its emulation thread lets go of it (within a frame); opening before that fails with AlreadyOpen.
    private func restartWhenCoreFree() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self else { return }
            self.start()
            if case .failed(let m) = self.state, m.contains("AlreadyOpen"), self.restartAttempts < 16 {
                self.restartAttempts += 1; self.state = .idle; self.restartWhenCoreFree()
            } else { ExternalOutput.shared.bind(self.capture.tap) }
        }
    }

    func pause() { if netplay != nil { return }; SyncHooks.setPaused(true); pauseFlag = true; if case .running = state { state = .paused }; ResumeGuard.survived(autoStateURL); writeAutosave(); writeSRAM(); SyncHooks.requestUpload(.paused) }
    func resume() {
        // The pause menu is where controller choices change: take them up before the game runs again.
        coreLock.lock(); if let r = runner { applyPadKind(r) }; coreLock.unlock()
        ControllerHub.shared.claimSystemButtons(system: system?.id, game: game.id.uuidString)
        if SyncHooks.isYielded { return }   // another device has this game: stay paused until the player chooses (Play here instead)
        SyncHooks.setPaused(false)
        pauseFlag = false; if case .paused = state { state = .running }
    }
    /// "Play here instead" after another device took the game: run again, this device owns it now.
    @MainActor func resumeAfterClaim() { SyncService.shared.playHereInstead(); resume() }

    /// Multi-disc games: number of discs, the current one, and a swap that keeps the shared memory card.
    var discCount: Int { coreLock.lock(); defer { coreLock.unlock() }; return runner?.discCount ?? 0 }
    var currentDisc: Int { coreLock.lock(); defer { coreLock.unlock() }; return runner?.discIndex ?? 0 }
    func changeDisc(to index: Int) {
        guard netplay == nil else { return }
        coreLock.lock(); let ok = runner?.setDisc(index) ?? false; coreLock.unlock()
        message = ok ? "Disc \(index + 1)" : "Could not change disc"
    }

    func reset() { if netplay != nil { return }; coreLock.lock(); runner?.reset(); RAService.shared.reset(); coreLock.unlock(); message = "Reset" }

    /// Slots that already hold a save for this game.
    func existingSlots() -> Set<Int> { Set((1...ClubPolicy.memberManualSlots).filter { slotExists($0) }) }

    func saveSlot(_ n: Int) {
        if netplay != nil { message = "Save states are off during remote play"; return }
        // Free players keep 3 manual slots per game; an existing slot can always be overwritten, loaded or deleted.
        guard ClubPolicy.canSaveSlot(n, existing: existingSlots(), open: ClubAccess.isOpen) else { message = "More save slots are part of the Neon Club"; return }
        coreLock.lock(); let d = runner?.serialize(); coreLock.unlock()
        guard let d else { message = "This core can't save states"; return }
        try? d.write(to: slotURL(n), options: .atomic)
        SyncHooks.saved(.slot(syncMeta.gameID, n), meta: syncMeta)
        writeRASidecar(slotURL(n))
        message = "Saved to slot \(n)"
    }

    /// A resume state that could not be used earlier (see `ResumeGuard`).
    var hasEarlierSpot: Bool { netplay == nil && !RAService.shared.hardcoreActive && FileManager.default.fileExists(atPath: ResumeGuard.earlier(autoStateURL).path) }

    func loadEarlierSpot() {
        guard hasEarlierSpot, let d = try? Data(contentsOf: ResumeGuard.earlier(autoStateURL)) else { return }
        stateLoading = true
        coreLock.lock(); let ok = runner?.unserialize(d) ?? false; coreLock.unlock()
        stateLoading = false
        message = ok ? "Back to your earlier spot" : "That spot can't be loaded by this version"
    }

    func loadSlot(_ n: Int) {
        if netplay != nil { message = "Save states are off during remote play"; return }
        guard !RAService.shared.hardcoreActive else { message = "Hardcore mode: loading save states is off"; return }
        guard let d = try? Data(contentsOf: slotURL(n)) else { message = "Slot \(n) is empty"; return }
        guard SyncHooks.stateLoadable(.slot(syncMeta.gameID, n), core: game.coreID) else { message = "Slot \(n) was saved with a different core version"; return }
        stateLoading = true
        coreLock.lock(); let ok = runner?.unserialize(d) ?? false   // the host drops the rewind history: a loaded state is a new timeline
        if ok { RAService.shared.restoreProgress(try? Data(contentsOf: raSidecar(slotURL(n)))) }
        coreLock.unlock()
        stateLoading = false
        message = ok ? "Loaded slot \(n)" : "Couldn't load slot \(n)"
    }

    /// Pause menu: a slot that only exists in iCloud downloads first, then loads. Says why when it can't.
    func loadSlotDownloading(_ n: Int) async {
        if !slotExists(n) {
            message = "Downloading slot \(n) from iCloud…"
            let why = await SyncService.shared.fetchSlot(gameID: syncMeta.gameID, slot: n, coreTag: syncMeta.coreTag)
            if let why { message = why; return }
        }
        loadSlot(n)
    }

    /// The slot as iCloud holds it (nil: not in iCloud).
    @MainActor func cloudSlot(_ n: Int) -> CloudSlot? { SyncService.shared.cloudSlots[syncMeta.gameID]?.first { $0.slot == n } }

    func slotExists(_ n: Int) -> Bool { FileManager.default.fileExists(atPath: slotURL(n).path) }

    /// What the policy needs to know right now.
    func autosaveContext() -> AutosavePolicy.Context {
        let sameCore = runningCore.map { $0.id == game.coreID } ?? true   // a fallback core would write a state under the wrong tag
        return AutosavePolicy.Context(netplay: netplay != nil,
                                      hardcore: RAService.shared.hardcoreLikely || RAService.shared.hardcoreActive,
                                      resumeEnabled: AutosavePolicy.resumeEnabled,
                                      coreCanResume: (runningCore?.autoResume ?? true) && sameCore && !coreCannotSerialize)
    }

    /// Resume state (+ the library's last-frame cover). `cover: false` for the periodic write, where only the state matters.
    /// Called on the 30 s timer, at pause, when the app leaves the foreground and when the game stops.
    func writeAutosave(cover: Bool = true) {
        if netplay != nil { return }
        if firstFrameShown { ResumeGuard.survived(autoStateURL) }   // saving at all means the restore did not take the app down
        let ctx = autosaveContext()
        if AutosavePolicy.stateWriteBlocked(ctx) == nil, firstFrameShown, !SyncHooks.isYielded {   // a device that gave the game up never writes the autosave
            let t0 = Date()
            coreLock.lock(); let d = runner?.serialize(); let thumb = runner?.thumbnailJPEG(); let alive = runner != nil; coreLock.unlock()
            if let d, AutosavePolicy.isPlausibleState(bytes: d.count) {
                do {
                    try d.write(to: autoStateURL, options: .atomic)   // temp file + rename: a crash never leaves half a state
                    writeRASidecar(autoStateURL)
                    SyncHooks.saved(.auto(syncMeta.gameID), meta: syncMeta, thumbnail: thumb)
                } catch { message = "Couldn't save your place: \(error.localizedDescription)" }
            } else if d == nil, alive { coreCannotSerialize = true }   // battery saves still run; no point asking again
            lastStateSaveSeconds = Date().timeIntervalSince(t0)
        }
        // Clean last frame for the library cover (and 'Last frame' cover mode); skipped in streamer mode by the capture layer.
        // Written for every core, including those that cannot resume; only the Settings switch turns it off.
        guard cover, ctx.resumeEnabled else { return }
        let lastFrameURL = LastFrame.url(for: game)
        Task { @MainActor [capture] in _ = await capture.writeLastFrameThumbnail(to: lastFrameURL, maxEdge: 480) }
    }

    /// One line for the debug hooks and logs: what the autosave left on disk.
    func autosaveReport() -> String {
        func size(_ u: URL) -> Int { ((try? FileManager.default.attributesOfItem(atPath: u.path)[.size]) as? NSNumber)?.intValue ?? -1 }
        let blocked = AutosavePolicy.stateWriteBlocked(autosaveContext()).map { "\($0)" } ?? "none"
        return "resumed=\(resumedFromAutosave) autoState=\(size(autoStateURL)) tag=\(AutosavePolicy.stateTag(core: game.coreID)) srm=\(size(srmURL)) blocked=\(blocked)"
    }

    #if DEBUG && os(macOS)
    func debugPresentedBGRA(width: Int, height: Int) -> [UInt8]? { renderer?.debugPresentedBGRA(width: width, height: height) }
    #endif

    func writeSRAM() {
        if netplay != nil { return }
        coreLock.lock(); let d = runner?.sram(); coreLock.unlock()
        if let d { try? d.write(to: srmURL, options: .atomic); SyncHooks.saved(.sram(syncMeta.gameID), meta: syncMeta) }
    }

    /// Stops the game, writes saves and returns the play time for this session.
    @discardableResult
    func stop() -> TimeInterval {
        guard runner != nil else { return 0 }
        let elapsed = Date().timeIntervalSince(sessionStart)
        stopFlag = true
        ResumeGuard.survived(autoStateURL)   // quitting within seconds of a resume is not a crash
        writeAutosave(); writeSRAM()
        capture.sessionEnded(); ExternalOutput.shared.bind(nil)
        audio.onAudio = nil
        if let o = memoryObserver { NotificationCenter.default.removeObserver(o); memoryObserver = nil }
        rewinding = false
        audio.stop()
        RumbleDriver.shared.stopAll()
        ControllerHub.shared.releaseSystemButtons()
        coreLock.lock(); RAService.shared.end(); runner = nil; coreLock.unlock()   // deinit closes the core
        SyncHooks.sessionEnded(syncMeta)
        state = .idle
        return elapsed
    }

    // MARK: achievements + cheats glue (see Sources/Achievements, Sources/Cheats)

    private func raSidecar(_ state: URL) -> URL { state.appendingPathExtension("ra") }

    /// Softcore keeps achievement progress next to each state so loading a state doesn't desync it.
    private func writeRASidecar(_ state: URL) {
        if let d = RAService.shared.progressData() { try? d.write(to: raSidecar(state), options: .atomic) } else { try? FileManager.default.removeItem(at: raSidecar(state)) }
    }

    /// Pushes the saved cheat list to the core. Hardcore RetroAchievements turns cheats off.
    @discardableResult
    func applyCheats(_ list: [Cheat]? = nil) -> [UUID: CheatMode] {
        guard let r = runner, let sys = system else { return [:] }
        if cheatStore == nil { cheatStore = CheatStore(gameID: gameID) }
        let cheats = list ?? cheatStore?.cheats ?? []
        coreLock.lock(); defer { coreLock.unlock() }
        if RAService.shared.hardcoreActive || RAService.shared.hardcoreLikely { CheatCodec.clear(runner: r); return [:] }
        // Cheats are a Neon Club feature (or kept by early installs). Saved cheats are never deleted, they just are not applied.
        if !ClubAccess.isOpen { CheatCodec.clear(runner: r); return [:] }
        return CheatCodec.apply(cheats, system: sys, runner: r)
    }
}
