// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import MetalKit
import Observation

/// Owns one running core: emulation thread, audio, input and renderer.
@Observable
final class EmulatorSession: @unchecked Sendable {
    var status = "Starting…"
    var fps: Double = 0
    var stateSize = 0
    var running = false
    var scanlines = false { didSet { renderer?.scanlines = scanlines } }

    let input = InputManager()
    private var renderer: GameRenderer?
    private let audio = AudioOut()
    private var core: LibretroCore?
    private var stopFlag = false
    private var savedState: Data?

    func attach(view: MTKView) -> GameRenderer? {
        renderer = GameRenderer(view: view)
        return renderer
    }

    func start(romName: String) {
        guard !running else { return }
        guard let corePath = Bundle.main.privateFrameworksPath.map({ $0 + "/mgba_libretro.framework/mgba_libretro" }),
              let romURL = Bundle.main.url(forResource: romName, withExtension: "gb"),
              let rom = try? Data(contentsOf: romURL) else { status = "Missing core or ROM"; return }
        let docs = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let sys = docs.appendingPathComponent("system"), sav = docs.appendingPathComponent("saves")
        try? FileManager.default.createDirectory(at: sys, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: sav, withIntermediateDirectories: true)

        let core = LibretroCore(systemDir: sys.path, saveDir: sav.path)
        do { try core.load(corePath: corePath, rom: rom, romPath: romURL.path) }
        catch { status = "Load failed: \(error)"; return }
        self.core = core
        renderer?.aspect = core.aspect
        renderer?.scanlines = scanlines
        stateSize = core.serializeSize()
        audio.start(sampleRate: core.sampleRate)
        let input = self.input, audio = self.audio, renderer = self.renderer
        core.inputProvider = { port in input.mask(port: port) }
        core.onAudio = { audio.push($0) }
        core.onVideo = { renderer?.submit($0) }
        status = "Playing"
        running = true
        stopFlag = false
        let frameNs = UInt64(1_000_000_000 / core.fps)
        let autotest = ProcessInfo.processInfo.arguments.contains("--autotest")
        Thread.detachNewThread { [weak self] in
            Thread.current.name = "parlor.emulation"
            Thread.current.qualityOfService = .userInteractive
            var next = DispatchTime.now().uptimeNanoseconds
            var frames = 0
            var windowStart = next
            while let self, !self.stopFlag {
                core.runFrame()
                frames += 1
                next += frameNs
                let now = DispatchTime.now().uptimeNanoseconds
                if next > now { Thread.sleep(forTimeInterval: Double(next - now) / 1e9) } else if now - next > frameNs * 5 { next = now }
                if now - windowStart >= 1_000_000_000 {
                    let f = Double(frames) * 1e9 / Double(now - windowStart)
                    frames = 0; windowStart = now
                    DispatchQueue.main.async { self.fps = f }
                    if autotest { print("PARLOR fps=\(String(format: "%.1f", f)) presented=\(renderer?.presentedFrames ?? 0) underruns=\(audio.underruns)") }
                }
            }
        }
    }

    func saveState() {
        // Serialize on the main actor is fine for the spike (GB state is ~100 KB).
        savedState = core?.serialize()
        status = "State saved (\(savedState?.count ?? 0) bytes)"
    }

    func loadState() {
        guard let s = savedState else { status = "No state"; return }
        status = (core?.unserialize(s) ?? false) ? "State loaded" : "State load failed"
    }

    func stop() {
        stopFlag = true
        running = false
        audio.stop()
    }
}
