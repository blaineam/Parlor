// SPDX-License-Identifier: AGPL-3.0-or-later
import AVFoundation
import CoreMedia

/// Writes already-encoded samples into an .mp4/.mov without re-encoding (AVAssetWriter passthrough).
/// Used for live recordings (samples arrive as they are encoded) and for saving the instant-replay ring.
final class ClipWriter: @unchecked Sendable {
    enum Failure: Error { case empty, writer(String) }

    let url: URL
    /// Declare the audio track's format before the first `append` (the writer needs it up front).
    var audioFormat: CMFormatDescription?
    private var writer: AVAssetWriter?
    private var video: AVAssetWriterInput?
    private var audio: AVAssetWriterInput?
    private var origin: Double?
    private let lock = NSLock()
    private var started = false
    private(set) var videoFrames = 0
    private(set) var duration = 0.0

    init(url: URL) { self.url = url }

    /// Samples that arrive before the first video keyframe are discarded; the clip starts on a keyframe at t=0.
    func append(_ s: CaptureSample) {
        lock.lock(); defer { lock.unlock() }
        if writer == nil {
            guard s.isVideo, s.isKeyframe, let fd = CMSampleBufferGetFormatDescription(s.buffer) else { return }
            try? FileManager.default.removeItem(at: url)
            guard let w = try? AVAssetWriter(outputURL: url, fileType: url.pathExtension.lowercased() == "mov" ? .mov : .mp4) else { return }
            let v = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: fd)
            v.expectsMediaDataInRealTime = true
            w.add(v); video = v; writer = w; origin = s.pts
            if let afd = audioFormat {
                let a = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: afd)
                a.expectsMediaDataInRealTime = true
                w.add(a); audio = a
            }
            guard w.startWriting() else { return }
            w.startSession(atSourceTime: .zero)
            started = true
        }
        guard started, let origin, s.pts >= origin else { return }
        guard let input = s.isVideo ? video : audio, input.isReadyForMoreMediaData, let b = s.retimed(by: origin) else { return }
        if input.append(b) {
            duration = max(duration, s.pts - origin)
            if s.isVideo { videoFrames += 1 }
        }
    }

    var isReadyForMore: Bool { lock.lock(); defer { lock.unlock() }; return (video?.isReadyForMoreMediaData ?? true) && (audio?.isReadyForMoreMediaData ?? true) }

    private func state() -> (AVAssetWriter?, Bool) { lock.lock(); defer { lock.unlock() }; return (writer, started) }

    func finish() async throws {
        let (w, ok) = state()
        guard let w, ok else { throw Failure.empty }
        video?.markAsFinished(); audio?.markAsFinished()
        await w.finishWriting()
        if w.status != .completed { throw Failure.writer(w.error?.localizedDescription ?? "unknown") }
    }

    /// Write a snapshot of the ring (video + audio) to `url`, as fast as the writer accepts it.
    static func write(_ samples: [CaptureSample], audioFormat: CMFormatDescription?, to url: URL) async throws {
        guard samples.contains(where: { $0.isVideo }) else { throw Failure.empty }
        let c = ClipWriter(url: url)
        c.audioFormat = audioFormat
        for s in samples {
            while !c.isReadyForMore && c.videoFrames > 0 { try await Task.sleep(nanoseconds: 2_000_000) }
            c.append(s)
        }
        try await c.finish()
    }
}
