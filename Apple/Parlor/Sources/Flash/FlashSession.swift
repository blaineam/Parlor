// SPDX-License-Identifier: AGPL-3.0-or-later
#if !os(tvOS)
import CoreGraphics
import Foundation
import ImageIO
import Observation
import UniformTypeIdentifiers
import WebKit
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// How the movie is fitted into the room it has. Ruffle's own scale modes: the picture keeps its shape and may letterbox
/// (fit), is cropped to fill (fill), or is stretched out of shape (stretch).
enum FlashScaling: String, CaseIterable, Identifiable, Sendable {
    case fit = "Fit", fill = "Fill (crop the edges)", stretch = "Stretch"
    var id: String { rawValue }
    var ruffle: String { switch self { case .fit: "showAll"; case .fill: "noBorder"; case .stretch: "exactFit" } }
    var note: String {
        switch self {
        case .fit: "The whole movie, in its own shape. Bars appear where the screen is a different shape."
        case .fill: "Fills the room and crops whatever hangs over the edges."
        case .stretch: "Fills the room by stretching the picture out of shape."
        }
    }
    static let key = "flash.scaling"
    static var saved: FlashScaling { UserDefaults.standard.string(forKey: key).flatMap(FlashScaling.init(rawValue:)) ?? .fit }
}

/// Runs one Flash game: owns the web view host, turns controllers and the Flash skin into keys and a pointer, and keeps the
/// movie's saves beside the game. The counterpart of `PlayerSession` for games that are not emulated cores.
@MainActor @Observable
final class FlashSession {
    enum State: Equatable { case idle, running, paused, failed(String) }

    let game: Game
    let system: GameSystem?
    /// Controllers, the touch skin and hotkeys. The keyboard is left out: the web view takes real keys itself.
    @ObservationIgnored let input = InputManager()
    /// Used only for the first-time notice before recording (the same words as for emulated games).
    @ObservationIgnored let rights = CaptureController()

    private(set) var state: State = .idle
    private(set) var firstFrameShown = false
    var isLoading: Bool { if case .failed = state { return false }; return !firstFrameShown }
    var message: String?
    /// Incremented when a hotkey or touch control asks for the pause menu.
    private(set) var menuRequests = 0
    /// The movie's own stage size, once it is known.
    private(set) var movieSize: CGSize?
    /// The shape the movie is shown in, while the scaling keeps the whole of it in its own shape.
    var keptAspect: CGFloat? { scaling == .fit ? movieSize.map { $0.width / $0.height } : nil }
    private(set) var isRecording = false
    private(set) var lastClip: URL?

    var scaling: FlashScaling { didSet { UserDefaults.standard.set(scaling.rawValue, forKey: FlashScaling.key); host?.setScale(scaling.ruffle) } }
    var muted: Bool { didSet { UserDefaults.standard.set(muted, forKey: Self.mutedKey); host?.setMuted(muted) } }
    var directions: FlashInputMap.DirectionKeys { didSet { UserDefaults.standard.set(directions.rawValue, forKey: Self.directionsKey) } }
    /// The pointer mode of the pad: the stick and D-pad move a mouse pointer and A clicks.
    var pointerMode = false { didSet { if pointerMode != oldValue { pointerActivity(); message = pointerMode ? "Pointer: stick moves it, A clicks" : "Keys: D-pad sends the arrow keys" } } }
    var display: DisplaySettings { didSet { display.save(system: system) } }
    /// Applies from the next start of the game.
    var network: FlashNetworkPolicy { didSet { FlashNetworkPolicy.save(network, game: game.id.uuidString) } }
    /// The pointer drawn for controllers is on screen right now.
    private(set) var pointerShown = false

    private(set) var host: FlashHost?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var sessionStart = Date()
    @ObservationIgnored private var held: Set<String> = []
    @ObservationIgnored private var pointer = (x: 0.5, y: 0.5)
    @ObservationIgnored private var pointerDown = false
    @ObservationIgnored private var lastPadMask: UInt16 = 0
    @ObservationIgnored private var pointerIdleUntil = Date.distantPast
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var lastSavesJSON: String?
    @ObservationIgnored private var coverTried = false
    @ObservationIgnored private var stopped = false

    static let mutedKey = "flash.muted"
    static let directionsKey = "flash.directions"

    init(game: Game) {
        self.game = game
        system = game.system
        let d = UserDefaults.standard
        scaling = FlashScaling.saved
        muted = d.bool(forKey: Self.mutedKey)
        directions = d.string(forKey: Self.directionsKey).flatMap(FlashInputMap.DirectionKeys.init(rawValue:)) ?? .both
        display = DisplaySettings.load(system: game.system)
        network = FlashNetworkPolicy.load(game: game.id.uuidString)
        input.systemID = game.system?.id
        input.gameID = game.id.uuidString
        input.includesKeyboard = false
        input.onHotkey = { [weak self] action in Task { @MainActor in self?.handleHotkey(action) } }
    }

    /// The movie's saves (Flash's Local Shared Objects), kept per game. Not synced: a movie's saves are small, but they are
    /// raw browser storage, and two devices cannot merge them.
    var savesURL: URL { LibraryPaths.stateDir(game.id).appendingPathComponent("flash-saves.json") }
    var hasSaves: Bool { ((try? Data(contentsOf: savesURL))?.count ?? 0) > 2 }

    // MARK: lifecycle

    func start() async {
        guard host == nil, !stopped else { return }
        guard FlashRuntime.isInstalled else { state = .failed("The Flash player is missing from this copy of Parlor."); return }
        guard let movie = game.romURL, FileManager.default.fileExists(atPath: movie.path) else { state = .failed("The game file is missing. It may still be downloading from iCloud."); return }
        let head = (try? FileHandle(forReadingFrom: movie)).flatMap { h -> Data? in defer { try? h.close() }; return try? h.read(upToCount: 64) } ?? Data()
        guard FlashFormat.sniff(head) != nil else { state = .failed("This file is not a Flash movie."); return }
        let saves = try? String(contentsOf: savesURL, encoding: .utf8)
        lastSavesJSON = saves
        let rules = network == .blocked ? await FlashContentRules.compile() : nil
        guard let h = FlashHost(movie: movie, saves: saves, network: network, muted: muted, scale: scaling.ruffle, rules: rules) else {
            state = .failed("The Flash player could not start."); return
        }
        host = h
        h.onReady = { [weak self] r in self?.ready(r) }
        h.onError = { [weak self] m in self?.fail(m) }
        h.onSaves = { [weak self] json in self?.store(saves: json) }
        h.onRecordingState = { [weak self] e in self?.recordingEvent(e) }
        #if os(macOS)
        installEscapeMonitor()
        #endif
        sessionStart = Date()
        state = .running
        startPolling()
        observe()
    }

    private func ready(_ r: FlashHost.Ready) {
        movieSize = CGSize(width: max(1, r.width), height: max(1, r.height))
        firstFrameShown = true
        host?.setMuted(muted)
        #if DEBUG
        FlashQAProbe.runIfRequested(host)
        #endif
        // A game with no picture of its own gets one from its first moments, once they have something on screen.
        if game.coverFileName.isEmpty, !coverTried {
            coverTried = true
            Task { @MainActor [weak self] in
                for delay in [3.0, 5.0, 8.0] {
                    try? await Task.sleep(nanoseconds: UInt64(delay * 1e9))
                    guard let self, !self.stopped, let png = await self.host?.screenshot() else { return }
                    if FlashCover.save(png: png, for: self.game) { return }
                }
            }
        }
    }

    private func fail(_ message: String) {
        guard !stopped else { return }
        state = .failed(message)
    }

    private func store(saves json: String) {
        guard json != lastSavesJSON, json != "{}" || lastSavesJSON != nil else { return }
        lastSavesJSON = json
        try? json.write(to: savesURL, atomically: true, encoding: .utf8)
    }

    func pause() {
        guard state == .running else { return }
        state = .paused
        releaseAll()
        host?.pause()
        Task { @MainActor [weak self] in
            if let png = await self?.host?.screenshot(), let self { FlashCover.saveLastFrame(png: png, for: self.game) }
        }
    }

    func resume() {
        guard state == .paused else { return }
        state = .running
        host?.resume()
        focus()
    }

    func focus() {
        guard let w = host?.webView else { return }
        #if os(iOS)
        _ = w.becomeFirstResponder()
        #else
        w.window?.makeFirstResponder(w)
        #endif
    }

    /// Restarts the movie from its first frame. Its saves stay.
    func reset() {
        releaseAll()
        pointerMode = false
        host?.restart()
        state = .running
    }

    /// Forgets the movie's saved data (its high scores and progress) and starts it again.
    func eraseSaves() {
        try? FileManager.default.removeItem(at: savesURL)
        lastSavesJSON = nil
        message = "Saved data erased"
        // The page keeps its own copy until it is told otherwise: reloading the player clears it.
        stopPolling(); host?.shutdown(); host = nil; firstFrameShown = false; state = .idle
        Task { await start() }
    }

    /// Ends the session and returns the seconds played. The movie's saves are written first.
    func stop() -> TimeInterval {
        guard !stopped else { return 0 }
        stopped = true
        let elapsed = host == nil ? 0 : Date().timeIntervalSince(sessionStart)
        stopPolling()
        releaseAll()
        #if os(macOS)
        if let m = escapeMonitor { NSEvent.removeMonitor(m); escapeMonitor = nil }
        #endif
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        if isRecording { host?.stopRecording() }
        if let h = host {
            let url = savesURL
            let previous = lastSavesJSON
            // Ask the page for the saves as they are now (a flush is a message that would arrive after the page is gone).
            h.webView.evaluateJavaScript("JSON.stringify(savesSnapshot())") { value, _ in
                if let json = value as? String, json != previous, json != "{}" || previous != nil { try? json.write(to: url, atomically: true, encoding: .utf8) }
                Task { @MainActor in h.shutdown() }
            }
        }
        host = nil
        state = .idle
        input.applyTouch(TouchOutput())
        return elapsed
    }

    private func observe() {
        let nc = NotificationCenter.default
        #if os(iOS)
        let resign = UIApplication.willResignActiveNotification
        #else
        let resign = NSApplication.willResignActiveNotification
        #endif
        observers.append(nc.addObserver(forName: resign, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.host?.flushSaves(); self?.message = nil; self?.requestMenu() }
        })
    }

    // MARK: input

    private func handleHotkey(_ a: HotkeyAction) {
        switch a {
        case .menu: requestMenu()
        case .screenshot: Task { await screenshot() }
        case .toggleRecording: toggleRecording()
        default: break   // fast-forward, rewind and save states do not exist for Flash movies
        }
    }

    func requestMenu() { menuRequests += 1 }

    #if os(macOS)
    private var escapeMonitor: Any?
    /// A web view that has the keyboard swallows Escape for the page, so the pause menu's shortcut never sees it. A local
    /// monitor sees the key first; while the menu is up Escape is left alone (it closes the sheet).
    private func installEscapeMonitor() {
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.keyCode == 53, event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty,
                  self.state == .running, event.window === self.host?.webView.window else { return event }
            self.requestMenu()
            return nil
        }
    }
    #endif

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { @MainActor [weak self] in
            var last = Date()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 16_000_000)
                guard let self, self.state == .running else { last = Date(); continue }
                let now = Date()
                self.tick(dt: min(0.1, now.timeIntervalSince(last)))
                last = now
            }
        }
    }
    private func stopPolling() { pollTask?.cancel(); pollTask = nil }

    private func tick(dt: Double) {
        guard let host else { return }
        let s = input.state(port: 0)
        // L toggles the pointer mode on its leading edge.
        let lPressed = s.mask & PadID.l.bit != 0, lWas = lastPadMask & PadID.l.bit != 0
        lastPadMask = s.mask
        if lPressed && !lWas { pointerMode.toggle() }
        // The L button itself is not a game key; remove it from what is mapped.
        let out = FlashInputMap.map(mask: s.mask & ~PadID.l.bit, lx: s.analog.lx, ly: s.analog.ly, rx: s.analog.rx, ry: s.analog.ry, pointerMode: pointerMode, directions: directions)

        for key in out.keys.subtracting(held) { host.key(key, down: true) }
        for key in held.subtracting(out.keys) { host.key(key, down: false) }
        held = out.keys

        let moving = out.pointerX != 0 || out.pointerY != 0
        if moving {
            let p = FlashInputMap.advance(x: pointer.x, y: pointer.y, vx: out.pointerX, vy: out.pointerY, dt: dt)
            pointer = p
            pointerActivity()
            host.pointerMove(x: p.x, y: p.y, visible: true)
        }
        if out.click != pointerDown {
            pointerDown = out.click
            if out.click { pointerActivity() }
            host.pointerButton(down: out.click)
        }
        if pointerShown, !pointerMode, !moving, !pointerDown, Date() > pointerIdleUntil {
            pointerShown = false
            host.showPointer(false)
        }
    }

    private func pointerActivity() {
        pointerShown = true
        pointerIdleUntil = Date().addingTimeInterval(3)
        host?.showPointer(true)
    }

    private func releaseAll() {
        if pointerDown { host?.pointerButton(down: false); pointerDown = false }
        for key in held { host?.key(key, down: false) }
        held = []
        host?.releaseKeys()
    }

    // MARK: capture

    private func captureName(_ ext: String) -> URL {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let safe = game.title.replacingOccurrences(of: "[/:\\\\]", with: "-", options: .regularExpression)
        return CaptureController.capturesDirectory.appendingPathComponent("Parlor \(safe) \(f.string(from: Date())).\(ext)")
    }

    /// A clean screenshot: the movie's own picture, none of the controls or the pointer.
    func screenshot() async {
        guard let png = await host?.screenshot() else { message = "Couldn't take a screenshot"; return }
        let url = captureName("png")
        if (try? png.write(to: url)) != nil { lastClip = url; message = "Saved a clean screenshot" } else { message = "Couldn't take a screenshot" }
    }

    func toggleRecording() {
        if isRecording { host?.stopRecording(); return }
        rights.requireRights { [weak self] in
            guard let self, let host = self.host else { return }
            self.isRecording = true
            host.startRecording(to: self.captureName("mp4"))
        }
    }

    private func recordingEvent(_ e: FlashHost.RecordingEvent) {
        switch e {
        case .started: message = "Recording"
        case .finished(let url, let mime):
            isRecording = false
            guard let url else { return }
            // The web engine says what it wrote. A file named .mp4 that holds WebM would not open where it is shared.
            if mime.contains("webm") {
                let fixed = url.deletingPathExtension().appendingPathExtension("webm")
                try? FileManager.default.moveItem(at: url, to: fixed)
                lastClip = fixed
            } else { lastClip = url }
            message = "Saved recording"
        case .failed(let why): isRecording = false; message = why
        }
    }
}

/// Covers for Flash games: the first moments of the movie itself, so a library of movies is not a row of identical cards.
enum FlashCover {
    /// True for a picture with enough going on to be a cover: not a black preloader or one flat colour.
    nonisolated static func isInteresting(_ image: CGImage) -> Bool {
        let w = 24, h = 24
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        ctx.interpolationQuality = .low
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        var counts: [UInt32: Int] = [:]
        for i in stride(from: 0, to: px.count, by: 4) {
            counts[UInt32(px[i] >> 4) << 8 | UInt32(px[i + 1] >> 4) << 4 | UInt32(px[i + 2] >> 4), default: 0] += 1
        }
        guard let top = counts.values.max() else { return false }
        return Double(top) / Double(w * h) < 0.9   // under 90% of the picture is one colour
    }

    nonisolated static func downscaled(png: Data, maxEdge: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(png as CFData, nil) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: maxEdge, kCGImageSourceCreateThumbnailWithTransform: true]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }

    @MainActor
    static func save(png: Data, for game: Game) -> Bool {
        guard let image = downscaled(png: png, maxEdge: 640), isInteresting(image) else { return false }
        let name = "flash-\(game.id.uuidString).png"
        let url = ArtworkService.coversDirectory().appendingPathComponent(name)
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { return false }
        game.coverFileName = name
        try? game.modelContext?.save()
        ArtworkRevision.shared.value += 1
        return true
    }

    @MainActor
    static func saveLastFrame(png: Data, for game: Game) {
        guard let image = downscaled(png: png, maxEdge: 480), let data = NSMutableData() as NSMutableData?,
              let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        if CGImageDestinationFinalize(dest) { LastFrame.save(jpeg: data as Data, for: game) }
    }
}
#endif
