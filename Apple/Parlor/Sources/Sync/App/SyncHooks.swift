// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The few touch points PlayerSession uses. Thread-safe; never blocks emulation.
enum SyncHooks {
    struct Meta: Sendable { var gameID: String; var title: String; var systemID: String; var coreTag: String }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var _active: String?
    nonisolated(unsafe) private static var _flush: (@Sendable () -> Void)?
    nonisolated(unsafe) private static var _backgrounded = false
    nonisolated(unsafe) private static var _pause: (@Sendable () -> Void)?
    nonisolated(unsafe) private static var _sessionStart: Date?
    nonisolated(unsafe) private static var _claimedAt: Date?
    nonisolated(unsafe) private static var _yielded = false
    nonisolated(unsafe) private static var _lastWrite: Date?
    nonisolated(unsafe) private static var _paused = false

    /// The running game's files are not swapped by sync, except while the app is in the background (we must upload then).
    static var activeGameID: String? { lock.lock(); defer { lock.unlock() }; return _backgrounded ? nil : _active }
    static var runningGameID: String? { lock.lock(); defer { lock.unlock() }; return _active }
    static func setBackgrounded(_ b: Bool) { lock.lock(); _backgrounded = b; lock.unlock() }
    static func flushRunningSession() { lock.lock(); let f = _flush; lock.unlock(); f?() }

    /// When the running session started (or was last claimed): states written now carry it so another device can tell who picked the game up last.
    static var sessionEpoch: Date? { lock.lock(); defer { lock.unlock() }; return _sessionStart.map { max($0, _claimedAt ?? .distantPast) } }
    static var sessionStart: Date? { lock.lock(); defer { lock.unlock() }; return _sessionStart }
    static var claimedAt: Date? { lock.lock(); defer { lock.unlock() }; return _claimedAt }
    static var lastWriteAt: Date? { lock.lock(); defer { lock.unlock() }; return _lastWrite }
    /// This device gave the running game to another device: its autosave must not be written (the other device's is the real one).
    static var isYielded: Bool { lock.lock(); defer { lock.unlock() }; return _yielded }
    static func setYielded(_ y: Bool) { lock.lock(); _yielded = y; lock.unlock() }
    /// "Play here instead": this device takes the game back; the other device will yield in turn.
    static func claim(at t: Date = Date()) { lock.lock(); _claimedAt = t; _yielded = false; lock.unlock() }
    static var isPaused: Bool { lock.lock(); defer { lock.unlock() }; return _paused }
    static func setPaused(_ p: Bool) { lock.lock(); _paused = p; lock.unlock() }
    /// The player asks for a prompt upload (first frames after a resume: tells the other device this one has the game now).
    static func requestUpload(_ trigger: UploadCadence.Trigger) { Task { @MainActor in await SyncService.shared.uploadRunning(trigger) } }
    static func pauseRunningSession() { lock.lock(); let p = _pause; lock.unlock(); p?() }

    static func sessionStarted(_ m: Meta, flush: @escaping @Sendable () -> Void, pause: @escaping @Sendable () -> Void = {}) {
        lock.lock(); _active = m.gameID; _flush = flush; _pause = pause; _sessionStart = Date(); _claimedAt = nil; _yielded = false; _lastWrite = nil; _paused = false; lock.unlock()
        Task { @MainActor in SyncService.shared.sessionStarted(m) }
    }
    static func sessionEnded(_ m: Meta) {
        lock.lock(); _active = nil; _flush = nil; _pause = nil; lock.unlock()   // session start, claim and yield stay readable for the final upload; the next start resets them
        Task { @MainActor in SyncService.shared.sessionEnded(m) }
    }

    static func saved(_ id: ItemID, meta m: Meta, thumbnail: Data? = nil) {
        var e = SyncEntry(id: id, hash: "", size: 0, modifiedAt: Date(), deviceID: SyncConfig.deviceID, deviceName: SyncConfig.deviceName)
        e.coreTag = m.coreTag; e.gameTitle = m.title; e.systemID = m.systemID; e.thumbnail = thumbnail
        if id.kind == .autoState { e.sessionStartedAt = sessionEpoch; lock.lock(); _lastWrite = e.modifiedAt; lock.unlock() }
        FileLocalStore.shared.note(id, e)
        Task { @MainActor in SyncService.shared.localChanged(id) }
    }

    nonisolated(unsafe) private static var _notices: [String: String] = [:]
    /// One line for the player when a cloud save exists but could not be applied (set before launch, read once by the player).
    static func setLaunchNotice(_ s: String?, for gameID: String) { lock.lock(); _notices[gameID] = s; lock.unlock() }
    static func takeLaunchNotice(for gameID: String) -> String? { lock.lock(); defer { lock.unlock() }; return _notices.removeValue(forKey: gameID) }

    /// States are pinned to the core that wrote them; refuse to load a mismatch rather than corrupt the game.
    static func stateLoadable(_ id: ItemID, core: String) -> Bool {
        AutosavePolicy.canLoad(storedTag: FileLocalStore.shared.entryMeta(id)?.coreTag ?? "", core: core)
    }
}

extension CoreRunner {
    /// Small JPEG of the newest frame for the Continue shelf (~192 px wide).
    func thumbnailJPEG(maxWidth: Int = 192) -> Data? {
        var out: Data?
        _ = withFrame(after: 0) { px, f in
            guard f.width > 0, f.height > 0 else { return }
            let cs = CGColorSpaceCreateDeviceRGB()
            let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
            guard let src = CGContext(data: UnsafeMutableRawPointer(mutating: px), width: f.width, height: f.height, bitsPerComponent: 8, bytesPerRow: f.width * 4, space: cs, bitmapInfo: info),
                  let img = src.makeImage() else { return }
            let w = min(maxWidth, f.width), h = max(1, f.height * w / f.width)
            guard let dst = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: info) else { return }
            dst.interpolationQuality = .medium
            dst.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            guard let small = dst.makeImage() else { return }
            let data = NSMutableData()
            guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return }
            CGImageDestinationAddImage(dest, small, [kCGImageDestinationLossyCompressionQuality: 0.6] as CFDictionary)
            if CGImageDestinationFinalize(dest) { out = data as Data }
        }
        return out
    }
}
