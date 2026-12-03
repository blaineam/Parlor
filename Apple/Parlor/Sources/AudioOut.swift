// SPDX-License-Identifier: AGPL-3.0-or-later
import AVFoundation

/// Pull-model audio: the emulation thread pushes interleaved Int16 stereo into a ring and an
/// AVAudioSourceNode drains it. The node runs at the core's native rate; the engine resamples.
final class AudioOut: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private var node: AVAudioSourceNode?
    private let lock = NSLock()
    private var ring = [Int16](repeating: 0, count: 1 << 16)
    private var readIdx = 0, writeIdx = 0, count = 0
    private(set) var underruns = 0

    func start(sampleRate: Double) {
        #if os(iOS) || os(tvOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [])
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 2, interleaved: false)!
        let node = AVAudioSourceNode(format: fmt) { [unowned self] _, _, frames, abl in
            let bufs = UnsafeMutableAudioBufferListPointer(abl)
            let l = bufs[0].mData!.assumingMemoryBound(to: Float.self)
            let r = bufs[1].mData!.assumingMemoryBound(to: Float.self)
            self.lock.lock()
            for i in 0..<Int(frames) {
                if self.count >= 2 {
                    l[i] = Float(self.ring[self.readIdx]) / 32768
                    r[i] = Float(self.ring[(self.readIdx + 1) & (self.ring.count - 1)]) / 32768
                    self.readIdx = (self.readIdx + 2) & (self.ring.count - 1)
                    self.count -= 2
                } else { l[i] = 0; r[i] = 0; self.underruns += 1 }
            }
            self.lock.unlock()
            return noErr
        }
        self.node = node
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: fmt)
        try? engine.start()
    }

    func push(_ samples: UnsafeBufferPointer<Int16>) {
        lock.lock()
        for s in samples where count < ring.count {
            ring[writeIdx] = s
            writeIdx = (writeIdx + 1) & (ring.count - 1)
            count += 1
        }
        lock.unlock()
    }

    func stop() { engine.stop() }
}
