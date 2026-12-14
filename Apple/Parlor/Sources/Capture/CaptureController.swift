// SPDX-License-Identifier: AGPL-3.0-or-later
import CoreGraphics
import CoreText
import Foundation
import Observation
import os

/// What the controller needs to know about the running core.
struct CaptureSource: Equatable, Sendable {
    var width: Int, height: Int
    var aspect: Double
    var fps: Double
    var sampleRate: Double
    var title: String
}

/// One per game session. Owns the capture pipeline, the render tap, recording / replay / stream state and the health numbers.
/// Everything the UI shows lives here; everything the encoder needs lives in `CapturePipeline`.
@Observable
final class CaptureController: @unchecked Sendable {
    enum StreamState: Equatable { case off, connecting, live, failed(String) }

    var settings = CaptureSettings.load() { didSet { settings.save() } }
    var target = StreamTarget.load() { didSet { target.save() } }
    var message: String?
    private(set) var isRecording = false
    private(set) var streamState: StreamState = .off
    private(set) var recordingSeconds = 0.0
    private(set) var stats = CaptureStats()
    private(set) var replayBuffered = 0.0
    private(set) var thermalNote: String?
    private(set) var lastClip: URL?
    var needsRightsNotice: Bool { !UserDefaults.standard.bool(forKey: "capture.rightsAck") }
    func acknowledgeRights() { UserDefaults.standard.set(true, forKey: "capture.rightsAck") }
    /// Set when the first-time rights notice should be shown; `CaptureOverlay` presents it.
    var rightsPrompt = false
    @ObservationIgnored private var afterRights: (() -> Void)?
    /// Runs `action` now, or after the player has seen the rights notice once.
    func requireRights(_ action: @escaping () -> Void) {
        if needsRightsNotice { afterRights = action; rightsPrompt = true } else { action() }
    }
    func rightsAnswered(_ ok: Bool) {
        rightsPrompt = false
        if ok { acknowledgeRights(); afterRights?() }
        afterRights = nil
    }

    var isCapturing: Bool { isRecording || streamState != .off }
    var isLive: Bool { streamState == .live }

    @ObservationIgnored let tap = CaptureRenderTap()
    @ObservationIgnored weak var renderer: GameRenderer?
    @ObservationIgnored private(set) var source: CaptureSource?
    @ObservationIgnored private let box = PipelineBox()
    @ObservationIgnored private var pipeline: CapturePipeline?
    @ObservationIgnored private var publisher: RTMPPublisher?
    @ObservationIgnored private var pipelineIsStream = false
    @ObservationIgnored private var monitor: Task<Void, Never>?
    @ObservationIgnored private var thermalObserver: NSObjectProtocol?
    #if os(iOS) || os(macOS)
    @ObservationIgnored private var mic: MicCommentary?
    #endif

    init() {
        thermalObserver = NotificationCenter.default.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in self?.thermalChanged() }
    }
    deinit { if let o = thermalObserver { NotificationCenter.default.removeObserver(o) } }

    // MARK: session wiring

    func configure(_ s: CaptureSource) {
        source = s
        if settings.replayEnabled && settings.replaySeconds > 0 { ensurePipeline(stream: false) }
    }

    /// The audio callback calls this with the core's Int16 stereo. Real-time safe: drops instead of waiting.
    func pushAudio(_ p: UnsafePointer<Int16>, frames: Int) { box.push(p, frames) }

    func sessionEnded() {
        stopRemoteSeat()
        if isRecording { stopRecording() }
        if streamState != .off { stopStream() }
        tearDownIfIdle(force: true)
    }

    // MARK: pipeline

    private func makeConfig(stream: Bool) -> CapturePipeline.Config? {
        guard let src = source else { return nil }
        let adapt = AdaptivePolicy.evaluate(thermal: ProcessInfo.processInfo.thermalState, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
        var s = AdaptivePolicy.apply(adapt, to: settings)
        // Browser guests share this one encode: small, low-latency, Constrained Baseline H.264 that every browser decodes.
        if let rp = remotePlan, !stream {
            let g = CaptureGeometry.contentOnly(texHeight: src.height, aspect: src.aspect, targetHeight: rp.height)
            return CapturePipeline.Config(geometry: g, codec: .h264, fps: min(src.fps, Double(rp.fps)), videoKbps: remoteBaseKbps, audioKbps: s.audioKbps, coreSampleRate: src.sampleRate,
                                          lowLatency: true, baseline: true, replaySeconds: settings.replayEnabled ? settings.replaySeconds : 0)
        }
        let preset = StreamPreset.byID(target.presetID)
        if stream { s.resolution = preset.resolution; s.codec = .h264 }
        let g = CaptureGeometry.make(resolution: s.resolution, integerScale: s.integerScale, texWidth: src.width, texHeight: src.height, aspect: src.aspect)
        let fps = min(src.fps, stream ? Double(preset.fps) : 60)
        return CapturePipeline.Config(geometry: g, codec: s.codec, fps: fps, videoKbps: stream ? preset.kbps : Int(s.videoMbps * 1000), audioKbps: s.audioKbps,
                                      coreSampleRate: src.sampleRate, lowLatency: stream && target.lowLatency,
                                      replaySeconds: settings.replayEnabled ? settings.replaySeconds : 0)
    }

    @discardableResult
    private func ensurePipeline(stream: Bool) -> Bool {
        guard let cfg = makeConfig(stream: stream) else { return false }
        if let p = pipeline, p.config == cfg { return true }
        if pipeline != nil && isRecording { message = "Stop recording first"; return false }
        shutdownPipeline()
        guard let p = CapturePipeline(config: cfg) else { message = "This device can't encode video right now"; return false }
        pipeline = p; pipelineIsStream = stream
        if let h = remoteSink { p.setRemoteSink(h) }
        box.set(p)
        var s = settings
        if !stream { s = AdaptivePolicy.apply(AdaptivePolicy.evaluate(thermal: ProcessInfo.processInfo.thermalState, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled), to: settings) }
        tap.attach(p, integerScale: s.integerScale, includeShaders: s.includeShaders)
        startMicIfWanted(p)
        startMonitor()
        return true
    }

    private func shutdownPipeline() {
        tap.attach(nil, integerScale: true, includeShaders: false)
        box.set(nil)
        stopMic()
        pipeline?.shutdown(); pipeline = nil
    }

    private func tearDownIfIdle(force: Bool = false) {
        if force || (!isRecording && streamState == .off && remoteSink == nil && !(settings.replayEnabled && settings.replaySeconds > 0)) {
            shutdownPipeline(); monitor?.cancel(); monitor = nil
        }
    }

    /// Replay on/off or length changed in settings.
    func replaySettingChanged() {
        if settings.replayEnabled && settings.replaySeconds > 0 { if !isRecording && streamState == .off { ensurePipeline(stream: false) } } else { tearDownIfIdle() }
    }

    // MARK: remote seat (browser guests)

    @ObservationIgnored private var remoteSink: RemoteMediaSink?
    @ObservationIgnored private var remotePlan: RemotePlan?
    @ObservationIgnored private var remoteBaseKbps = 2500
    /// Fraction of capture frames the encoder dropped over the last second (feeds the host's overload governor).
    @ObservationIgnored var onDropRate: ((Double) -> Void)?
    @ObservationIgnored private var lastDrops = (offered: 0, dropped: 0)

    func startRemoteSeat(sink: RemoteMediaSink, plan: RemotePlan) {
        remoteSink = sink; remotePlan = plan; remoteBaseKbps = plan.kbps
        tap.setKeepAlive(CaptureCadence.remoteKeepAlive)   // a still picture must not leave a guest's page without frames
        guard ensurePipeline(stream: false) else { remoteSink = nil; remotePlan = nil; return }
        pipeline?.setRemoteSink(sink)
        startMonitor()
    }

    /// Frame-rate and size changes rebuild the encoder (a keyframe and a blink); bitrate changes are live.
    func remotePlanChanged(_ plan: RemotePlan) {
        guard let sink = remoteSink else { return }
        let old = remotePlan; remotePlan = plan
        if old?.fps != plan.fps || old?.height != plan.height { remoteBaseKbps = plan.kbps; if ensurePipeline(stream: false) { pipeline?.setRemoteSink(sink) } }
        else if let p = pipeline { p.setBitrateScale(Double(plan.kbps) / Double(max(1, p.videoKbps))) }
    }

    func requestRemoteKeyframe() { pipeline?.requestKeyframe() }

    func stopRemoteSeat() {
        guard remoteSink != nil else { return }
        pipeline?.setRemoteSink(nil)
        tap.setKeepAlive(CaptureCadence.recordKeepAlive)
        remoteSink = nil; remotePlan = nil
        tearDownIfIdle()
    }

    // MARK: record

    static var capturesDirectory: URL {
        #if os(tvOS)
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        #else
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        #endif
        let d = base.appendingPathComponent("Captures", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    func newFileURL(ext: String) -> URL {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let safe = (source?.title ?? "Game").replacingOccurrences(of: "[/:\\\\]", with: "-", options: .regularExpression)
        return Self.capturesDirectory.appendingPathComponent("Parlor \(safe) \(f.string(from: Date())).\(ext)")
    }

    func toggleRecording() { if isRecording { stopRecording() } else { requireRights { [weak self] in self?.startRecording() } } }

    func startRecording() {
        guard !isRecording else { return }
        guard ClubAccess.isOpen else { message = Self.clubNote; return }
        if streamState != .off, let p = pipeline { _ = p } else if !ensurePipeline(stream: false) { return }
        guard let p = pipeline, p.startRecording(to: newFileURL(ext: "mp4")) else { return }
        isRecording = true; recordingSeconds = 0
        startMonitor()
        message = "Recording"
    }

    func stopRecording() {
        guard isRecording, let p = pipeline else { return }
        isRecording = false
        Task { [weak self] in
            do {
                if let url = try await p.stopRecording() { self?.finished(url, "Saved recording") }
            } catch { self?.setMessage("Couldn't save the recording") }
            self?.tearDownIfIdle()
        }
    }

    // MARK: replay, screenshot, GIF

    static let clubNote = "Capture is part of the Neon Club"

    func saveReplay() {
        guard ClubAccess.isOpen else { message = Self.clubNote; return }
        guard let p = pipeline, settings.replayEnabled, settings.replaySeconds > 0 else { message = "Turn on instant replay in the capture settings first"; return }
        let url = newFileURL(ext: "mp4")
        Task { [weak self] in
            guard let self else { return }
            do { try await p.saveReplay(seconds: Double(self.settings.replaySeconds), to: url); self.finished(url, "Saved the last \(self.settings.replaySeconds) seconds") }
            catch { self.setMessage("Nothing to save yet") }
        }
    }

    func screenshot() {
        guard ClubAccess.isOpen else { message = Self.clubNote; return }
        guard let r = renderer else { return }
        let url = newFileURL(ext: "png")
        let s = settings
        Task { [weak self] in
            guard let data = await r.cleanScreenshotPNG(settings: s), (try? data.write(to: url)) != nil else { self?.setMessage("Couldn't take a screenshot"); return }
            self?.finished(url, "Saved a clean screenshot")
        }
    }

    func makeGIF(from clip: URL? = nil) {
        guard ClubAccess.isOpen else { message = Self.clubNote; return }
        guard let src = clip ?? lastClip, src.pathExtension == "mp4" else { message = "Record or save a replay first, then make a GIF"; return }
        let out = src.deletingPathExtension().appendingPathExtension("gif")
        Task { [weak self] in
            do { try await GIFExport.export(clip: src, to: out); self?.finished(out, "Saved a GIF") } catch { self?.setMessage("Couldn't make a GIF") }
        }
    }

    private func finished(_ url: URL, _ text: String) { DispatchQueue.main.async { self.lastClip = url; self.message = text } }
    private func setMessage(_ t: String) { DispatchQueue.main.async { self.message = t } }

    // MARK: live stream

    func startStream(key: String) {
        guard streamState == .off else { return }
        guard ClubAccess.isOpen else { message = Self.clubNote; return }
        guard !key.isEmpty, let pub = RTMPPublisher(url: target.serverURL, key: key) else { message = "Check the server address and stream key"; return }
        guard ensurePipeline(stream: true) else { return }
        publisher = pub
        pub.videoFormat = nil
        pub.onState = { [weak self] st in self?.streamStateChanged(st) }
        pipeline?.attach(publisher: pub)
        streamState = .connecting
        pub.start()
        startMonitor()
    }

    func stopStream() {
        pipeline?.detachPublisher()
        publisher?.stop(); publisher = nil
        streamState = .off
        tearDownIfIdle()
    }

    private func streamStateChanged(_ st: RTMPPublisher.State) {
        switch st {
        case .live: streamState = .live; pipeline?.attach(publisher: publisher!)   // fresh keyframe + headers once the service accepts us
        case .failed(let m): message = m; streamState = .failed(m); pipeline?.detachPublisher(); publisher?.stop(); publisher = nil; tearDownIfIdle()
        case .closed: if streamState != .off { streamState = .off }
        default: break
        }
    }

    // MARK: health, thermal

    private func startMonitor() {
        guard monitor == nil else { return }
        monitor = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self else { return }
                if let p = self.pipeline {
                    var st = p.stats
                    if let pub = self.publisher { st.framesDropped += pub.droppedVideo }
                    self.stats = st
                    #if DEBUG
                    if self.remoteSink != nil { NSLog("PARLOR-REMOTE offered=%d encoded=%d dropped=%d kbps=%d", st.framesOffered, st.framesEncoded, st.framesDropped, st.bitrateKbps) }
                    #endif
                    let o = st.framesOffered - self.lastDrops.offered, d = st.framesDropped - self.lastDrops.dropped
                    self.lastDrops = (st.framesOffered, st.framesDropped)
                    if self.remoteSink != nil, o > 0 { self.onDropRate?(Double(d) / Double(o)) }
                    self.recordingSeconds = p.recordingSeconds
                    self.replayBuffered = p.replay.bufferedSeconds
                }
            }
        }
    }

    private func thermalChanged() {
        let a = AdaptivePolicy.evaluate(thermal: ProcessInfo.processInfo.thermalState, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
        thermalNote = a.stop ? "Device is very hot" : (a.bitrateScale < 1 ? "Device is warm: quality lowered" : nil)
        // With browser guests the remote-seat plan (RemoteSeatPolicy, which also reads heat and Low Power Mode) owns the bitrate;
        // this generic scale would overwrite it with a number computed for recordings.
        if remoteSink == nil { pipeline?.setBitrateScale(a.bitrateScale) }
        if a.stop && isCapturing {
            message = "Stopped capture: the device is too hot"
            if isRecording { stopRecording() }
            if streamState != .off { stopStream() }
        }
    }

    // MARK: microphone commentary (opt-in)

    private func startMicIfWanted(_ p: CapturePipeline) {
        #if os(iOS) || os(macOS)
        guard settings.microphone else { p.micEnabled = false; return }
        Task { [weak self] in
            guard let self else { return }
            guard await MicCommentary.requestPermission() else { self.setMessage("Microphone access is off, so commentary is muted"); return }
            let m = MicCommentary()
            if m.start(into: p.micRing) { self.mic = m; p.micEnabled = true } else { self.setMessage("Couldn't start the microphone") }
        }
        #endif
    }

    private func stopMic() {
        #if os(iOS) || os(macOS)
        mic?.stop(); mic = nil
        #endif
    }

    // MARK: capture-safe banner

    /// Achievement banner that goes into the capture only (never the player's name or avatar). No-op unless streamer mode + overlays are on.
    func noteAchievement(title: String, points: Int?) {
        guard settings.streamerMode, settings.captureSafeOverlays, isCapturing || (settings.replayEnabled) else { return }
        tap.setOverlay(Self.bannerImage(StreamerMode.safeBannerText(title: title, points: points)))
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.tap.setOverlay(nil) }
    }

    static func bannerImage(_ text: String) -> CGImage? {
        let font = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 34, nil)
        let attr = NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font,
                                                                 NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 0.18, green: 0.9, blue: 1, alpha: 1)])
        let line = CTLineCreateWithAttributedString(attr)
        var asc: CGFloat = 0, desc: CGFloat = 0, lead: CGFloat = 0
        let w = CTLineGetTypographicBounds(line, &asc, &desc, &lead)
        let pad: CGFloat = 20
        let size = CGSize(width: ceil(w) + pad * 2, height: ceil(asc + desc) + pad)
        guard let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        ctx.setFillColor(CGColor(red: 0.04, green: 0.03, blue: 0.12, alpha: 0.85))
        ctx.addPath(CGPath(roundedRect: CGRect(origin: .zero, size: size), cornerWidth: 14, cornerHeight: 14, transform: nil)); ctx.fillPath()
        ctx.textPosition = CGPoint(x: pad, y: pad / 2 + desc)
        CTLineDraw(line, ctx)
        return ctx.makeImage()
    }
}

/// Hands the live pipeline to the audio callback without blocking it.
final class PipelineBox: @unchecked Sendable {
    private var lock = os_unfair_lock()
    private var p: CapturePipeline?
    func set(_ v: CapturePipeline?) { os_unfair_lock_lock(&lock); p = v; os_unfair_lock_unlock(&lock) }
    func push(_ ptr: UnsafePointer<Int16>, _ frames: Int) {
        guard os_unfair_lock_trylock(&lock) else { return }
        let q = p
        os_unfair_lock_unlock(&lock)
        q?.pushAudio(ptr, frames: frames)
    }
}
