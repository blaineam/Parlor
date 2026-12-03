// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// One clock for picture and sound. Video frames are stamped from the host clock when they are rendered;
/// audio is stamped from the number of samples delivered, anchored to the host clock and re-anchored if the
/// two drift apart (the audio device clock and the host clock never agree exactly).
struct CaptureTimeline {
    private(set) var origin: Double?
    private var lastVideo = -1.0
    private var audioAnchor: Double?
    private var audioFrames: Int64 = 0
    private(set) var audioResyncs = 0
    /// Re-anchor audio when it is this far from the host clock.
    let driftLimit: Double

    init(driftLimit: Double = 0.08) { self.driftLimit = driftLimit }

    /// Seconds since capture began for a frame rendered at `host` (monotonic seconds). Strictly increasing.
    mutating func videoPTS(host: Double) -> Double {
        if origin == nil { origin = host }
        var t = max(0, host - origin!)
        if t <= lastVideo { t = lastVideo + 0.001 }
        lastVideo = t
        return t
    }

    /// PTS (seconds) for the next `frames` audio frames at `rate`, delivered at host time `host` (the end of the chunk).
    mutating func audioPTS(host: Double, frames: Int, rate: Double) -> Double {
        if origin == nil { origin = host - Double(frames) / rate }
        let dur = Double(frames) / rate
        let hostStart = max(0, host - origin! - dur)
        if audioAnchor == nil { audioAnchor = hostStart; audioFrames = 0 }
        var pts = audioAnchor! + Double(audioFrames) / rate
        if abs(pts - hostStart) > driftLimit {
            audioAnchor = hostStart; audioFrames = 0; audioResyncs += 1
            pts = hostStart
        }
        audioFrames += Int64(frames)
        return pts
    }
}

/// Counts what the encoder did, for the stream-health HUD and for tests.
struct CaptureStats: Equatable, Sendable {
    var framesOffered = 0
    var framesEncoded = 0
    /// Capture frames skipped because the encoder was behind (never emulation frames).
    var framesDropped = 0
    var bytesOut = 0
    var bitrateKbps = 0
}
