// SPDX-License-Identifier: AGPL-3.0-or-later
import AVFoundation

#if os(iOS) || os(macOS)
/// Optional commentary. Nothing here runs, and no permission is requested, until the player turns commentary on.
/// The microphone goes only into the recording/stream mix (never to the speaker), so there is no feedback loop; on
/// speakers the game can bleed into the mic, so headphones are recommended in the UI.
final class MicCommentary: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private var converter: AVAudioConverter?
    private var ring: SampleRing<Float>?
    private(set) var running = false

    static func requestPermission() async -> Bool {
        #if os(iOS)
        return await AVAudioApplication.requestRecordPermission()
        #else
        return await AVCaptureDevice.requestAccess(for: .audio)
        #endif
    }

    func start(into ring: SampleRing<Float>) -> Bool {
        guard !running else { return true }
        self.ring = ring
        #if os(iOS)
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothA2DP, .mixWithOthers])
        try? s.setAllowHapticsAndSystemSoundsDuringRecording(true)   // the touch controls keep their haptics with commentary on
        try? s.setActive(true)
        #endif
        let input = engine.inputNode
        let inFmt = input.outputFormat(forBus: 0)
        guard inFmt.sampleRate > 0, let outFmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false),
              let conv = AVAudioConverter(from: inFmt, to: outFmt) else { return false }
        converter = conv
        input.installTap(onBus: 0, bufferSize: 1024, format: inFmt) { [weak self] buf, _ in self?.handle(buf, outFmt) }
        do { try engine.start() } catch { input.removeTap(onBus: 0); return false }
        running = true
        return true
    }

    private func handle(_ buf: AVAudioPCMBuffer, _ outFmt: AVAudioFormat) {
        guard let conv = converter, let out = AVAudioPCMBuffer(pcmFormat: outFmt, frameCapacity: AVAudioFrameCount(Double(buf.frameLength) * 48_000 / buf.format.sampleRate) + 64) else { return }
        var given = false
        conv.convert(to: out, error: nil) { _, st in if given { st.pointee = .noDataNow; return nil }; given = true; st.pointee = .haveData; return buf }
        if let p = out.floatChannelData?[0] { ring?.write(p, count: Int(out.frameLength), host: CapturePipeline.now) }
    }

    func stop() {
        guard running else { return }
        engine.inputNode.removeTap(onBus: 0); engine.stop(); running = false
    }
}
#endif
