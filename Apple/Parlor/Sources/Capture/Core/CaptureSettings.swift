// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Everything the player can choose about capture. Stored as JSON in UserDefaults (no accounts, nothing leaves the device).
struct CaptureSettings: Codable, Equatable, Sendable {
    enum Resolution: String, Codable, CaseIterable, Identifiable, Sendable {
        case native = "Native", p480 = "480p", p720 = "720p", p1080 = "1080p", p1440 = "1440p", p2160 = "4K"
        var id: String { rawValue }
        /// Canvas height for the scaled presets; nil = the core's own picture size.
        var canvasHeight: Int? {
            switch self { case .native: nil; case .p480: 480; case .p720: 720; case .p1080: 1080; case .p1440: 1440; case .p2160: 2160 }
        }
    }
    enum Codec: String, Codable, CaseIterable, Identifiable, Sendable {
        case hevc = "HEVC", h264 = "H.264"
        var id: String { rawValue }
    }

    var resolution: Resolution = .p1080
    /// Letterbox the picture at the largest whole-number scale (crisp pixels) instead of stretching it to fit.
    var integerScale = true
    /// Include the CRT / LCD look in the capture. Off = the plain pixels.
    var includeShaders = false
    var codec: Codec = .hevc
    var videoMbps: Double = 8
    var audioKbps: Int = 128
    /// Instant replay: seconds of encoded video kept in memory; 0 turns the buffer off.
    var replaySeconds: Int = 30
    /// The replay buffer encodes all the time while on, so it is opt-in.
    var replayEnabled = false
    /// Hides the player's personal info in the app while streaming and keeps notifications out of the capture.
    var streamerMode = false
    /// With streamer mode: show a small, name-free banner for achievements inside the capture.
    var captureSafeOverlays = false
    /// Commentary from the microphone, mixed into recordings and streams. Off until the player turns it on.
    var microphone = false

    static let replayChoices = [0, 15, 30, 60, 120]
    private static let key = "capture.settings"
    static func load() -> CaptureSettings {
        guard let d = UserDefaults.standard.data(forKey: key), let s = try? JSONDecoder().decode(CaptureSettings.self, from: d) else { return CaptureSettings() }
        return s
    }
    func save() { if let d = try? JSONEncoder().encode(self) { UserDefaults.standard.set(d, forKey: Self.key) } }
}

/// Where the picture goes inside the output canvas.
struct CaptureGeometry: Equatable, Sendable {
    var canvasWidth: Int
    var canvasHeight: Int
    /// Content size in output pixels (centered).
    var contentWidth: Int
    var contentHeight: Int
    /// Same convention as the on-screen quad: fraction of the canvas the picture covers.
    var scale: SIMD2<Float> { SIMD2(Float(contentWidth) / Float(canvasWidth), Float(contentHeight) / Float(canvasHeight)) }

    private static func even(_ v: Double) -> Int { max(2, (Int(v.rounded()) + 1) & ~1) }

    /// The canvas for a session. `th` is the core's framebuffer height, `aspect` its display aspect ratio.
    static func make(resolution: CaptureSettings.Resolution, integerScale: Bool, texWidth tw: Int, texHeight th: Int, aspect: Double) -> CaptureGeometry {
        let aspect = aspect > 0 ? aspect : Double(tw) / Double(max(1, th))
        guard let h = resolution.canvasHeight else {
            let w0 = even(Double(th) * aspect), h0 = even(Double(th))
            return CaptureGeometry(canvasWidth: w0, canvasHeight: h0, contentWidth: w0, contentHeight: h0)
        }
        return fit(canvasWidth: even(Double(h) * 16.0 / 9.0), canvasHeight: h, texHeight: th, aspect: aspect, integerScale: integerScale)
    }

    /// A canvas that is exactly the picture, integer-scaled up to `targetHeight` (remote seat: no letterbox bars to spend bits on).
    static func contentOnly(texHeight th: Int, aspect: Double, targetHeight: Int) -> CaptureGeometry {
        let h0 = even(Double(th)), w0 = even(Double(th) * aspect)
        // A source taller than the target (high-resolution 3D cores on a thin link) is scaled down to it.
        if h0 > targetHeight {
            let h = even(Double(targetHeight)), w = even(Double(h) * aspect)
            return CaptureGeometry(canvasWidth: w, canvasHeight: h, contentWidth: w, contentHeight: h)
        }
        // Handheld-sized pictures are always doubled: at 1x the codec smears their colours.
        let f = max(h0 < 180 ? 2 : 1, targetHeight / max(1, h0))
        return CaptureGeometry(canvasWidth: w0 * f, canvasHeight: h0 * f, contentWidth: w0 * f, contentHeight: h0 * f)
    }

    /// Where the picture sits inside a fixed canvas for the core's current framebuffer (cores can change size mid-game).
    static func fit(canvasWidth cw: Int, canvasHeight ch: Int, texHeight th: Int, aspect: Double, integerScale: Bool) -> CaptureGeometry {
        let w0 = even(Double(th) * aspect), h0 = even(Double(th))
        var f = min(Double(cw) / Double(w0), Double(ch) / Double(h0))
        if integerScale && f >= 1 { f = floor(f) }
        return CaptureGeometry(canvasWidth: cw, canvasHeight: ch, contentWidth: min(cw, even(Double(w0) * f)), contentHeight: min(ch, even(Double(h0) * f)))
    }
}

/// Live-stream presets. RTMP services take H.264 everywhere; HEVC is offered as "enhanced RTMP" where the service supports it.
struct StreamPreset: Equatable, Identifiable, Sendable {
    var id: String
    var title: String
    var canvasHeight: Int
    var fps: Int
    var kbps: Int

    static let all = [
        StreamPreset(id: "480p30", title: "480p · 30 fps · 1.5 Mbps", canvasHeight: 480, fps: 30, kbps: 1_500),
        StreamPreset(id: "720p30", title: "720p · 30 fps · 3 Mbps", canvasHeight: 720, fps: 30, kbps: 3_000),
        StreamPreset(id: "720p60", title: "720p · 60 fps · 4.5 Mbps", canvasHeight: 720, fps: 60, kbps: 4_500),
        StreamPreset(id: "1080p60", title: "1080p · 60 fps · 6 Mbps", canvasHeight: 1080, fps: 60, kbps: 6_000),
    ]
    static func byID(_ id: String) -> StreamPreset { all.first { $0.id == id } ?? all[1] }
    var resolution: CaptureSettings.Resolution { canvasHeight <= 480 ? .p480 : (canvasHeight == 720 ? .p720 : .p1080) }
}

/// Backs capture off when the device is hot or low on battery, instead of letting the game stutter.
enum AdaptivePolicy {
    struct Result: Equatable { var maxCanvasHeight: Int?; var bitrateScale: Double; var includeShaders: Bool; var stop: Bool }

    static func evaluate(thermal: ProcessInfo.ThermalState, lowPower: Bool) -> Result {
        var r = Result(maxCanvasHeight: nil, bitrateScale: 1, includeShaders: true, stop: false)
        switch thermal {
        case .nominal: break
        case .fair: r.includeShaders = false
        case .serious: r.maxCanvasHeight = 720; r.bitrateScale = 0.6; r.includeShaders = false
        case .critical: r.stop = true
        @unknown default: break
        }
        if lowPower { r.maxCanvasHeight = min(r.maxCanvasHeight ?? 1080, 1080); r.includeShaders = false; r.bitrateScale = min(r.bitrateScale, 0.8) }
        return r
    }

    static func apply(_ p: Result, to s: CaptureSettings) -> CaptureSettings {
        var o = s
        if let cap = p.maxCanvasHeight, let h = s.resolution.canvasHeight, h > cap { o.resolution = cap <= 720 ? .p720 : .p1080 }
        o.videoMbps = s.videoMbps * p.bitrateScale
        if !p.includeShaders { o.includeShaders = false }
        return o
    }
}
