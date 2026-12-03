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
    var state: State = .idle
    var message: String?
    var fps: Double = 0
    var display: DisplaySettings { didSet { display.save(system: system); apply() } }
    var fastForward = false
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

    init(game: Game) {
        self.game = game
        self.system = game.system
        self.gameID = game.id
        self.gameTitle = game.title
        self.display = DisplaySettings.load(system: game.system)
    }

    var autoStateURL: URL { LibraryPaths.stateDir(gameID).appendingPathComponent("auto.state") }
    func slotURL(_ n: Int) -> URL { LibraryPaths.stateDir(gameID).appendingPathComponent("slot\(n).state") }
    var srmURL: URL { LibraryPaths.saves.appendingPathComponent("\(gameID.uuidString).srm") }

    func attach(view: MTKView) {
        renderer = GameRenderer(view: view)
        apply()
    }

    private func apply() {
        renderer?.configure(settings: display, aspect: runner?.av.aspect ?? system?.aspect ?? 4.0 / 3.0)
    }

    func start() {
        guard case .idle = state else { return }
        guard let info = CoreInfo.byID(game.coreID), let corePath = info.path else {
            state = .failed("The \(CoreInfo.byID(game.coreID)?.name ?? game.coreID) core is not available on this device yet."); return
        }
        do {
            let r = try CoreRunner(corePath: corePath, systemDir: LibraryPaths.system.path, saveDir: LibraryPaths.saves.path)
            if let url = game.romURL {
                try r.load(path: url.path, data: r.needsFullPath ? nil : try Data(contentsOf: url, options: .mappedIfSafe))
            } else {
                try r.load(path: "", data: nil)
            }
            runner = r
        } catch { state = .failed("\(error)"); return }
        guard let r = runner else { return }
        apply()
        if netplay == nil, let sram = try? Data(contentsOf: srmURL) { r.setSRAM(sram) }
        if netplay == nil, let st = try? Data(contentsOf: autoStateURL), r.unserialize(st) { resumedFromAutosave = true; message = "Resumed where you left off" }
        audio.start(sampleRate: r.av.sampleRate, runner: r)
        state = .running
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
                if self.pauseFlag { Thread.sleep(forTimeInterval: 0.02); next = DispatchTime.now().uptimeNanoseconds; windowStart = next; frames = 0; continue }
                self.stepOnce(r)
                frames += 1
                next += self.netplay.map { UInt64(Double(frameNs) * $0.timeScale) } ?? (self.fastForward ? frameNs / 4 : frameNs)
                let now = DispatchTime.now().uptimeNanoseconds
                if next > now { Thread.sleep(forTimeInterval: Double(next - now) / 1e9) } else if now - next > frameNs * 5 { next = now }
                if now - windowStart >= 1_000_000_000 {
                    let f = Double(frames) * 1e9 / Double(now - windowStart)
                    frames = 0; windowStart = now
                    DispatchQueue.main.async { self.fps = f }
                    if autotest { print("PARLOR \(self.gameTitle) fps=\(String(format: "%.1f", f)) presented=\(self.renderer?.presentedFrames ?? 0) underruns=\(self.audio.underruns)") }
                    if Date().timeIntervalSince(self.lastAutosave) > 30 { self.lastAutosave = Date(); self.writeAutosave() }
                    if Date().timeIntervalSince(self.lastSRAMSave) > 20 { self.lastSRAMSave = Date(); self.writeSRAM() }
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
        let renderer = self.renderer
        _ = r.withFrame(after: lastSeq) { px, f in
            lastSeq = f.seq
            renderer?.submit(px, width: f.width, height: f.height)
        }
        coreLock.unlock()
    }

    func pause() { if netplay != nil { return }; pauseFlag = true; if case .running = state { state = .paused }; writeAutosave(); writeSRAM() }
    func resume() { pauseFlag = false; if case .paused = state { state = .running } }

    func reset() { if netplay != nil { return }; coreLock.lock(); runner?.reset(); coreLock.unlock(); message = "Reset" }

    func saveSlot(_ n: Int) {
        if netplay != nil { message = "Save states are off during remote play"; return }
        coreLock.lock(); let d = runner?.serialize(); coreLock.unlock()
        guard let d else { message = "This core can't save states"; return }
        try? d.write(to: slotURL(n), options: .atomic)
        message = "Saved to slot \(n)"
    }

    func loadSlot(_ n: Int) {
        if netplay != nil { message = "Save states are off during remote play"; return }
        guard let d = try? Data(contentsOf: slotURL(n)) else { message = "Slot \(n) is empty"; return }
        coreLock.lock(); let ok = runner?.unserialize(d) ?? false; coreLock.unlock()
        message = ok ? "Loaded slot \(n)" : "Couldn't load slot \(n)"
    }

    func slotExists(_ n: Int) -> Bool { FileManager.default.fileExists(atPath: slotURL(n).path) }

    func writeAutosave() {
        if netplay != nil { return }
        coreLock.lock(); let d = runner?.serialize(); coreLock.unlock()
        if let d { try? d.write(to: autoStateURL, options: .atomic) }
    }

    func writeSRAM() {
        if netplay != nil { return }
        coreLock.lock(); let d = runner?.sram(); coreLock.unlock()
        if let d { try? d.write(to: srmURL, options: .atomic) }
    }

    /// Stops the game, writes saves and returns the play time for this session.
    @discardableResult
    func stop() -> TimeInterval {
        guard runner != nil else { return 0 }
        let elapsed = Date().timeIntervalSince(sessionStart)
        stopFlag = true
        writeAutosave(); writeSRAM()
        audio.stop()
        coreLock.lock(); runner = nil; coreLock.unlock()   // deinit closes the core
        state = .idle
        return elapsed
    }
}
