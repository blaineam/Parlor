// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import ImageIO
import MetalKit
import Observation
import UniformTypeIdentifiers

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
        renderer = GameRenderer(view: view)
        renderer?.captureTap = capture.tap
        capture.renderer = renderer
        ExternalOutput.shared.bind(capture.tap)
        apply()
    }

    private func apply() {
        renderer?.configure(settings: display, aspect: runner?.av.aspect ?? system?.aspect ?? 4.0 / 3.0)
    }

    func start() {
        guard case .idle = state else { return }
        guard let info = CoreInfo.resolve(preferred: game.coreID, system: game.systemID), let corePath = info.path else {
            state = .failed("The \(CoreInfo.byID(game.coreID)?.name ?? game.coreID) core is not available on this device yet."); return
        }
        do {
            let r = try CoreRunner(corePath: corePath, systemDir: LibraryPaths.system.path, saveDir: LibraryPaths.saves.path)
            for (k, v) in CoreDefaults.options(core: info.id, tier: CoreDefaults.currentTier) { r.setOption(k, v) }
            #if DEBUG
            // Debug hook for A/B checks: PARLOR_CORE_OPTS="key=value;key=value" overrides core options after the defaults.
            for kv in (ProcessInfo.processInfo.environment["PARLOR_CORE_OPTS"] ?? "").split(separator: ";") {
                let p = kv.split(separator: "=", maxSplits: 1).map(String.init)
                if p.count == 2 { r.setOption(p[0], p[1]) }
            }
            #endif
            if let url = game.romURL {
                romData = r.needsFullPath ? nil : try Data(contentsOf: url, options: .mappedIfSafe)
                try r.load(path: url.path, data: romData)
            } else {
                try r.load(path: "", data: nil)
            }
            runner = r
        } catch { state = .failed("\(error)"); return }
        guard let r = runner else { return }
        apply()
        if netplay == nil, let sram = try? Data(contentsOf: srmURL) { r.setSRAM(sram) }
        runningCore = info
        // Resume where the player left off, unless the policy forbids it: netplay, Hardcore RetroAchievements (loading states is
        // forbidden), the Settings switch, or a core that cannot restore into a fresh process.
        if AutosavePolicy.resumeBlocked(autosaveContext()) == nil, SyncHooks.stateLoadable(.auto(syncMeta.gameID), core: game.coreID),
           let st = try? Data(contentsOf: autoStateURL), AutosavePolicy.isPlausibleStoredState(bytes: st.count) {
            // Several cores only initialise video/audio state during the first frame; restoring before
            // that leaves them black or silent, so run one frame first.
            r.run()
            if r.unserialize(st) {
                resumedFromAutosave = true; message = "Resumed where you left off"
                RAService.shared.restoreProgress(try? Data(contentsOf: raSidecar(autoStateURL)))
            }
        }
        RAService.shared.onResetRequested = { [weak self] in self?.reset() }
        RAService.shared.begin(game: game, coreName: r.coreName, runner: r, data: romData, path: game.romURL?.path ?? "")
        applyCheats()
        audio.onAudio = { [capture] p, n in capture.pushAudio(p, frames: n) }
        audio.start(sampleRate: r.av.sampleRate, runner: r)
        capture.configure(CaptureSource(width: r.av.width, height: r.av.height, aspect: Double(r.av.aspect), fps: r.av.fps, sampleRate: r.av.sampleRate, title: gameTitle))
        state = .running
        SyncHooks.sessionStarted(syncMeta) { [weak self] in self?.writeAutosave(); self?.writeSRAM() }
        sessionStart = Date()
        stopFlag = false
        let frameNs = UInt64(1_000_000_000 / r.av.fps)
        let autotest = ProcessInfo.processInfo.arguments.contains("--autotest")
        Thread.detachNewThread { [weak self] in
            Thread.current.name = "parlor.emulation"
            Thread.current.qualityOfService = .userInteractive
            var next = DispatchTime.now().uptimeNanoseconds
            var frames = 0
            var windowStart = next
            while let self, !self.stopFlag {
                if self.pauseFlag { self.coreLock.lock(); RAService.shared.idle(); self.coreLock.unlock(); Thread.sleep(forTimeInterval: 0.02); next = DispatchTime.now().uptimeNanoseconds; windowStart = next; frames = 0; continue }
                self.stepOnce(r)
                frames += 1
                next += self.netplay.map { UInt64(Double(frameNs) * $0.timeScale) } ?? ((self.fastForward || self.input.fastForwardHeld) ? frameNs / 4 : frameNs)
                let now = DispatchTime.now().uptimeNanoseconds
                if next > now { Thread.sleep(forTimeInterval: Double(next - now) / 1e9) } else if now - next > frameNs * 5 { next = now }
                if now - windowStart >= 1_000_000_000 {
                    let f = Double(frames) * 1e9 / Double(now - windowStart)
                    frames = 0; windowStart = now
                    DispatchQueue.main.async { self.fps = f }
                    if autotest { print("PARLOR \(self.gameTitle) fps=\(String(format: "%.1f", f)) presented=\(self.renderer?.presentedFrames ?? 0) underruns=\(self.audio.underruns)") }
                    if AutosavePolicy.stateDue(lastSave: self.lastAutosave, lastSaveSeconds: self.lastStateSaveSeconds) { self.lastAutosave = Date(); self.writeAutosave(cover: false) }
                    if AutosavePolicy.sramDue(lastSave: self.lastSRAMSave) { self.lastSRAMSave = Date(); self.writeSRAM() }
                }
            }
        }
    }

    private func stepOnce(_ r: CoreRunner) {
        coreLock.lock()
        if let np = netplay, let h = r.handle {
            let masks = np.localSlots.enumerated().map { input.state(port: $0.offset).mask }
            if np.tick(core: h, masks: masks) == 1 {
                let renderer = self.renderer
                _ = r.withFrame(after: lastSeq) { px, f in lastSeq = f.seq; renderer?.submit(px, width: f.width, height: f.height) }
            }
            coreLock.unlock()
            return
        }
        for port in 0..<InputManager.maxPorts {
            let s = input.state(port: port)
            r.setInput(port: port, mask: s.mask, lx: s.analog.lx, ly: s.analog.ly, rx: s.analog.rx, ry: s.analog.ry)
        }
        r.run()
        RAService.shared.frame()
        let renderer = self.renderer
        _ = r.withFrame(after: lastSeq) { px, f in
            lastSeq = f.seq
            renderer?.submit(px, width: f.width, height: f.height)
            if !firstFrameShown { DispatchQueue.main.async { [weak self] in self?.firstFrameShown = true } }
        }
        coreLock.unlock()
    }

    func pause() { if netplay != nil { return }; pauseFlag = true; if case .running = state { state = .paused }; writeAutosave(); writeSRAM() }
    func resume() { pauseFlag = false; if case .paused = state { state = .running } }

    /// Multi-disc games: number of discs, the current one, and a swap that keeps the shared memory card.
    var discCount: Int { coreLock.lock(); defer { coreLock.unlock() }; return runner?.discCount ?? 0 }
    var currentDisc: Int { coreLock.lock(); defer { coreLock.unlock() }; return runner?.discIndex ?? 0 }
    func changeDisc(to index: Int) {
        guard netplay == nil else { return }
        coreLock.lock(); let ok = runner?.setDisc(index) ?? false; coreLock.unlock()
        message = ok ? "Disc \(index + 1)" : "Could not change disc"
    }

    func reset() { if netplay != nil { return }; coreLock.lock(); runner?.reset(); RAService.shared.reset(); coreLock.unlock(); message = "Reset" }

    func saveSlot(_ n: Int) {
        if netplay != nil { message = "Save states are off during remote play"; return }
        coreLock.lock(); let d = runner?.serialize(); coreLock.unlock()
        guard let d else { message = "This core can't save states"; return }
        try? d.write(to: slotURL(n), options: .atomic)
        SyncHooks.saved(.slot(syncMeta.gameID, n), meta: syncMeta)
        writeRASidecar(slotURL(n))
        message = "Saved to slot \(n)"
    }

    func loadSlot(_ n: Int) {
        if netplay != nil { message = "Save states are off during remote play"; return }
        guard !RAService.shared.hardcoreActive else { message = "Hardcore mode: loading save states is off"; return }
        guard let d = try? Data(contentsOf: slotURL(n)) else { message = "Slot \(n) is empty"; return }
        guard SyncHooks.stateLoadable(.slot(syncMeta.gameID, n), core: game.coreID) else { message = "Slot \(n) was saved with a different core version"; return }
        coreLock.lock(); let ok = runner?.unserialize(d) ?? false
        if ok { RAService.shared.restoreProgress(try? Data(contentsOf: raSidecar(slotURL(n)))) }
        coreLock.unlock()
        message = ok ? "Loaded slot \(n)" : "Couldn't load slot \(n)"
    }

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
        let ctx = autosaveContext()
        if AutosavePolicy.stateWriteBlocked(ctx) == nil, firstFrameShown {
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
        writeAutosave(); writeSRAM()
        capture.sessionEnded(); ExternalOutput.shared.bind(nil)
        audio.onAudio = nil
        audio.stop()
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
        return CheatCodec.apply(cheats, system: sys, runner: r)
    }
}
