// SPDX-License-Identifier: AGPL-3.0-or-later
import AVFoundation

/// Pulls interleaved stereo Int16 from the Rust host's audio ring at the core's native rate; the engine resamples.
final class AudioOut: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private var node: AVAudioSourceNode?
    private(set) var underruns = 0
    /// Capture tap: the core's own stereo Int16 (before the mixer, so UI sounds and other apps never reach it). Real-time thread.
    var onAudio: ((UnsafePointer<Int16>, Int) -> Void)?
    /// Posted (userInfo `began`: Bool) when a call, alarm or Siri takes the audio session and when it gives it back.
    static let interruptionNotification = Notification.Name("parlor.audio.interruption")
    private var observers: [NSObjectProtocol] = []

    func start(sampleRate: Double, runner: CoreRunner) {
        #if os(iOS) || os(tvOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [])
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 2, interleaved: false)!
        var scratch = [Int16](repeating: 0, count: 8192)
        let node = AVAudioSourceNode(format: fmt) { [unowned self] _, _, frames, abl in
            let bufs = UnsafeMutableAudioBufferListPointer(abl)
            let l = bufs[0].mData!.assumingMemoryBound(to: Float.self)
            let r = bufs[1].mData!.assumingMemoryBound(to: Float.self)
            let n = min(Int(frames), scratch.count / 2)
            let got = scratch.withUnsafeMutableBufferPointer { runner.readAudio(into: $0.baseAddress!, frames: n) }
            if let tap = onAudio {
                if got < n { for i in (got * 2)..<(n * 2) { scratch[i] = 0 } }      // silence keeps the capture timeline continuous
                scratch.withUnsafeBufferPointer { tap($0.baseAddress!, n) }
            }
            for i in 0..<got { l[i] = Float(scratch[i * 2]) / 32768; r[i] = Float(scratch[i * 2 + 1]) / 32768 }
            if got < Int(frames) { underruns += 1; for i in got..<Int(frames) { l[i] = 0; r[i] = 0 } }
            return noErr
        }
        self.node = node
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: fmt)
        try? engine.start()
        #if os(iOS) || os(tvOS)
        watchSession()
        #endif
    }

    func stop() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }; observers = []
        engine.stop(); if let n = node { engine.detach(n) }; node = nil
    }

    #if os(iOS) || os(tvOS)
    /// A phone call or alarm stops the engine and the capture tap with it (guests would hear nothing for good), and so does a route change
    /// such as unplugging headphones. Bring the session and engine back as soon as iOS allows.
    private func watchSession() {
        guard observers.isEmpty else { return }
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            guard let self, let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt, let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            if type == .began {
                NotificationCenter.default.post(name: Self.interruptionNotification, object: nil, userInfo: ["began": true])
            } else {
                self.recover()
                NotificationCenter.default.post(name: Self.interruptionNotification, object: nil, userInfo: ["began": false])
            }
        })
        observers.append(nc.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in self?.recover() })
        observers.append(nc.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in self?.recover() })
    }

    private func recover() {
        try? AVAudioSession.sharedInstance().setActive(true)
        if node != nil, !engine.isRunning { try? engine.start() }
    }
    #endif
}
