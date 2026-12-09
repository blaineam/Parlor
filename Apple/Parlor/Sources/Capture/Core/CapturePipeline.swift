// SPDX-License-Identifier: AGPL-3.0-or-later
import AVFoundation
import CoreMedia
import CoreVideo
import os

/// Bounded, drop-oldest ring used between real-time audio callbacks and the encoder queue. Never allocates in `write`.
final class SampleRing<T: Numeric>: @unchecked Sendable {
    private var data: [T]
    private var head = 0, count = 0
    private var lock = os_unfair_lock()
    private(set) var lastWriteHost = 0.0
    private(set) var overruns = 0

    init(capacity: Int) { data = [T](repeating: 0, count: capacity) }

    /// Real-time safe: gives up (drops the chunk) instead of waiting for the lock.
    func write(_ src: UnsafePointer<T>, count n: Int, host: Double) {
        guard os_unfair_lock_trylock(&lock) else { return }
        defer { os_unfair_lock_unlock(&lock) }
        if n > data.count - count { overruns += 1; let drop = n - (data.count - count); head = (head + drop) % data.count; count -= min(drop, count) }
        var tail = (head + count) % data.count
        for i in 0..<n { data[tail] = src[i]; tail += 1; if tail == data.count { tail = 0 } }
        count += n; lastWriteHost = host
    }

    var available: Int { os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }; return count }

    func read(max n: Int) -> (samples: [T], remaining: Int, host: Double) {
        os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }
        let k = min(n, count)
        var out = [T](); out.reserveCapacity(k)
        for i in 0..<k { out.append(data[(head + i) % data.count]) }
        head = (head + k) % data.count; count -= k
        return (out, count, lastWriteHost)
    }
}

/// Owns the single encoder pair for a session and fans encoded samples out to the replay ring, the recording file and the live stream.
final class CapturePipeline: @unchecked Sendable {
    struct Config: Equatable {
        var geometry: CaptureGeometry
        var codec: CaptureSettings.Codec
        var fps: Double
        var videoKbps: Int
        var audioKbps: Int
        var coreSampleRate: Double
        var lowLatency = false
        var baseline = false
        var replaySeconds = 0
    }

    let config: Config
    private let video: VideoEncoder
    private let audio: AudioEncoder
    private let resampler = AudioResampler()
    private var timeline = CaptureTimeline()
    private let timelineLock = NSLock()
    private let ring: SampleRing<Int16>
    let micRing = SampleRing<Float>(capacity: 48_000 * 2)
    let replay: ReplayBuffer<CaptureSample>
    private let drainQueue = DispatchQueue(label: "parlor.capture.audio", qos: .userInitiated)
    private var drainTimer: DispatchSourceTimer?
    private let sinkLock = NSLock()
    private var recorder: ClipWriter?
    private var publisher: RTMPPublisher?
    private var startHost = 0.0
    private(set) var offered = 0
    private var lastVideoHost = 0.0
    private var byteWindow: [(Double, Int)] = []

    var audioFormat: CMFormatDescription? { audio.formatDescription }
    var micEnabled = false
    /// Remote seat (browser guests): receives the same encoded video and the 48 kHz PCM for its Opus encoder.
    private let remoteLock = NSLock()
    private var remoteSink: RemoteMediaSink?
    func setRemoteSink(_ s: RemoteMediaSink?) { remoteLock.lock(); remoteSink = s; remoteLock.unlock(); video.requestKeyframe() }
    private var remote: RemoteMediaSink? { remoteLock.lock(); defer { remoteLock.unlock() }; return remoteSink }
    func requestKeyframe() { video.requestKeyframe() }
    var keyframePending: Bool { video.keyframePending }

    init?(config: Config) {
        self.config = config
        replay = ReplayBuffer(seconds: Double(max(config.replaySeconds, 1)), maxBytes: 48 << 20)
        ring = SampleRing<Int16>(capacity: Int(config.coreSampleRate) * 2 * 2)
        var sink: ((CaptureSample) -> Void)?
        guard let v = VideoEncoder(config: .init(width: config.geometry.canvasWidth, height: config.geometry.canvasHeight, codec: config.codec,
                                                 fps: config.fps, kbps: config.videoKbps, keyframeSeconds: config.baseline ? 4 : 2, lowLatency: config.lowLatency, baseline: config.baseline), onSample: { sink?($0) }),
              let a = AudioEncoder(kbps: config.audioKbps, onSample: { sink?($0) }) else { return nil }
        video = v; audio = a
        sink = { [weak self] in self?.fanOut($0) }
        startHost = Self.now
        let t = DispatchSource.makeTimerSource(queue: drainQueue)
        t.schedule(deadline: .now() + .milliseconds(10), repeating: .milliseconds(10), leeway: .milliseconds(5))
        t.setEventHandler { [weak self] in self?.drainAudio() }
        t.resume(); drainTimer = t
        v.requestKeyframe()
    }

    static var now: Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }

    func shutdown() {
        drainTimer?.cancel(); drainTimer = nil
        video.finish(); video.invalidate()
    }

    // MARK: input

    /// Render thread: a buffer to draw the clean frame into, or nil if the encoder is behind (drop this capture frame).
    func nextBuffer() -> CVPixelBuffer? { offered += 1; return video.nextBuffer() }

    /// Called once the GPU finished drawing into `buffer`.
    func submit(_ buffer: CVPixelBuffer, host: Double) {
        timelineLock.lock(); let pts = timeline.videoPTS(host: host); timelineLock.unlock()
        video.encode(buffer, pts: pts)
    }

    /// Audio-callback thread: Int16 stereo from the core, at the core's rate.
    func pushAudio(_ p: UnsafePointer<Int16>, frames: Int) {
        ring.write(p, count: frames * 2, host: Self.now)
    }

    private func drainAudio() {
        let r = ring.read(max: Int(config.coreSampleRate) * 2)
        guard r.samples.count >= 2 else { return }
        let frames = r.samples.count / 2
        var f = r.samples.withUnsafeBufferPointer { resampler.convert(int16: $0.baseAddress!, frames: frames, sampleRate: config.coreSampleRate) }
        guard !f.isEmpty else { return }
        if micEnabled {
            let m = micRing.read(max: f.count / 2).samples
            for (i, v) in m.enumerated() { f[2 * i] = max(-1, min(1, f[2 * i] + v)); f[2 * i + 1] = max(-1, min(1, f[2 * i + 1] + v)) }
        }
        let host = r.host - Double(r.remaining / 2) / config.coreSampleRate
        timelineLock.lock(); let pts = timeline.audioPTS(host: host, frames: f.count / 2, rate: AudioEncoder.sampleRate); timelineLock.unlock()
        f.withUnsafeBufferPointer { audio.append($0, pts: pts); remote?.remotePCM($0, pts: pts) }
    }

    // MARK: sinks

    private func fanOut(_ s: CaptureSample) {
        if config.replaySeconds > 0 { replay.append(s) }
        sinkLock.lock(); let rec = recorder; let pub = publisher; sinkLock.unlock()
        rec?.append(s)
        if s.isVideo { remote?.remoteVideo(s) }
        if let pub, pub.isLive {
            let ms = UInt32(max(0, s.pts) * 1000)
            if s.isVideo { pub.sendVideo(s, ms: ms) } else { pub.sendAudio(s, ms: ms) }
        }
        sinkLock.lock(); byteWindow.append((s.pts, s.byteCount)); while let f = byteWindow.first, s.pts - f.0 > 3 { byteWindow.removeFirst() }; sinkLock.unlock()
    }

    func startRecording(to url: URL) -> Bool {
        let c = ClipWriter(url: url); c.audioFormat = audioFormat
        sinkLock.lock(); recorder = c; sinkLock.unlock()
        video.requestKeyframe()
        return true
    }

    func stopRecording() async throws -> URL? {
        guard let c = takeRecorder() else { return nil }
        video.finish()
        try await c.finish()
        return c.url
    }

    private func takeRecorder() -> ClipWriter? { sinkLock.lock(); defer { sinkLock.unlock() }; let c = recorder; recorder = nil; return c }

    var recordingSeconds: Double { sinkLock.lock(); defer { sinkLock.unlock() }; return recorder?.duration ?? 0 }
    var isRecording: Bool { sinkLock.lock(); defer { sinkLock.unlock() }; return recorder != nil }

    var videoKbps: Int { config.videoKbps }
    func setBitrateScale(_ f: Double) { video.setBitrate(kbps: Int(Double(config.videoKbps) * f)) }

    func attach(publisher p: RTMPPublisher) {
        p.hevc = config.codec == .hevc
        p.metadata = FLVMux.metadata(width: config.geometry.canvasWidth, height: config.geometry.canvasHeight, fps: config.fps, videoKbps: config.videoKbps, audioKbps: config.audioKbps, hevc: p.hevc)
        p.backlogLimit = max(250_000, config.videoKbps * 1000 / 8 * 2)
        sinkLock.lock(); publisher = p; sinkLock.unlock()
        video.requestKeyframe()
    }
    func detachPublisher() { sinkLock.lock(); publisher = nil; sinkLock.unlock() }

    /// The most recent `seconds` as a playable clip.
    func saveReplay(seconds: Double, to url: URL) async throws {
        try await ClipWriter.write(replay.snapshot(lastSeconds: seconds), audioFormat: audioFormat, to: url)
    }

    var stats: CaptureStats {
        sinkLock.lock(); defer { sinkLock.unlock() }
        let span = max(0.5, (byteWindow.last?.0 ?? 0) - (byteWindow.first?.0 ?? 0))
        let bytes = byteWindow.reduce(0) { $0 + $1.1 }
        return CaptureStats(framesOffered: offered, framesEncoded: video.framesEncoded, framesDropped: video.framesDropped, bytesOut: video.bytesOut, bitrateKbps: Int(Double(bytes) * 8 / 1000 / span))
    }
}
