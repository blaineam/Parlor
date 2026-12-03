// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// What the replay ring needs to know about an encoded sample.
protocol TimedSample {
    var pts: Double { get }
    var isVideo: Bool { get }
    var isKeyframe: Bool { get }
    var byteCount: Int { get }
}

/// A bounded buffer of *encoded* samples (so a minute of 1080p costs a few MB, not gigabytes).
/// It always starts on a video keyframe, so any snapshot can be written out as a playable clip.
struct EncodedRing<S: TimedSample> {
    private(set) var samples: [S] = []
    private(set) var byteCount = 0
    let maxSeconds: Double
    let maxBytes: Int

    init(maxSeconds: Double, maxBytes: Int = 64 << 20) { self.maxSeconds = maxSeconds; self.maxBytes = maxBytes }

    var count: Int { samples.count }
    var duration: Double { (samples.last?.pts ?? 0) - (samples.first?.pts ?? 0) }

    mutating func append(_ s: S) {
        samples.append(s); byteCount += s.byteCount
        trim()
    }

    mutating func removeAll() { samples.removeAll(keepingCapacity: true); byteCount = 0 }

    /// Drop whole GOPs from the front while the rest still covers the window (or memory is over the limit).
    private mutating func trim() {
        guard let last = samples.last else { return }
        while samples.count > 1 {
            // Where the next GOP starts. With no later keyframe, keep what we have: dropping it would leave nothing playable.
            guard let next = samples.indices.dropFirst().first(where: { samples[$0].isVideo && samples[$0].isKeyframe }) else { break }
            guard byteCount > maxBytes || last.pts - samples[next].pts >= maxSeconds else { break }
            removeFirst(next)
        }
    }

    private mutating func removeFirst(_ n: Int) {
        for s in samples[0..<n] { byteCount -= s.byteCount }
        samples.removeFirst(n)
    }

    /// The most recent `seconds` (rounded out to the keyframe before the cut). Audio before the first keyframe is left out.
    func snapshot(lastSeconds seconds: Double) -> [S] {
        guard let last = samples.last else { return [] }
        let cut = last.pts - seconds
        // Latest keyframe at or before the cut; otherwise the first keyframe we have.
        var start: Int?
        for (i, s) in samples.enumerated() where s.isVideo && s.isKeyframe {
            if s.pts <= cut { start = i } else { if start == nil { start = i }; break }
        }
        guard let st = start else { return [] }
        let t0 = samples[st].pts
        return samples[st...].filter { $0.isVideo || $0.pts >= t0 }
    }
}

/// Thread-safe wrapper the encoder writes into and the UI reads from.
final class ReplayBuffer<S: TimedSample>: @unchecked Sendable {
    private var ring: EncodedRing<S>
    private let lock = NSLock()
    init(seconds: Double, maxBytes: Int = 64 << 20) { ring = EncodedRing(maxSeconds: seconds, maxBytes: maxBytes) }
    func append(_ s: S) { lock.lock(); ring.append(s); lock.unlock() }
    func snapshot(lastSeconds: Double) -> [S] { lock.lock(); defer { lock.unlock() }; return ring.snapshot(lastSeconds: lastSeconds) }
    var bufferedSeconds: Double { lock.lock(); defer { lock.unlock() }; return ring.duration }
    var bytes: Int { lock.lock(); defer { lock.unlock() }; return ring.byteCount }
    func clear() { lock.lock(); ring.removeAll(); lock.unlock() }
}
