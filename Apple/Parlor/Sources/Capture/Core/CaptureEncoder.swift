// SPDX-License-Identifier: AGPL-3.0-or-later
import AVFoundation
import CoreMedia
import VideoToolbox

/// An encoded video or audio sample (H.264/HEVC access unit or AAC packet) with the seconds-since-start stamp used everywhere.
struct CaptureSample: TimedSample, @unchecked Sendable {
    let buffer: CMSampleBuffer
    let isVideo: Bool
    let pts: Double
    let isKeyframe: Bool
    var byteCount: Int { CMSampleBufferGetTotalSampleSize(buffer) }

    init(_ b: CMSampleBuffer, isVideo: Bool) {
        buffer = b; self.isVideo = isVideo
        pts = CMSampleBufferGetPresentationTimeStamp(b).seconds
        // A sync frame has no NotSync attachment (or none at all).
        let a = CMSampleBufferGetSampleAttachmentsArray(b, createIfNecessary: false) as? [NSDictionary]
        let notSync = (a?.first?[kCMSampleAttachmentKey_NotSync] as? NSNumber)?.boolValue ?? false
        isKeyframe = !isVideo || !notSync
    }

    /// A copy shifted earlier by `offset` seconds (clips start at zero).
    func retimed(by offset: Double) -> CMSampleBuffer? {
        var t = CMSampleTimingInfo(duration: CMSampleBufferGetDuration(buffer),
                                   presentationTimeStamp: CMTime(seconds: pts - offset, preferredTimescale: 90_000),
                                   decodeTimeStamp: .invalid)
        var out: CMSampleBuffer?
        CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: buffer, sampleTimingEntryCount: 1, sampleTimingArray: &t, sampleBufferOut: &out)
        return out
    }
}

/// Hardware video encoder (VideoToolbox). Frames are submitted from the render thread; output arrives on a VideoToolbox thread.
/// No B-frames, so decode order equals presentation order (needed for live streaming and the replay ring).
final class VideoEncoder: @unchecked Sendable {
    struct Config: Equatable {
        var width: Int, height: Int
        var codec: CaptureSettings.Codec
        var fps: Double
        var kbps: Int
        var keyframeSeconds: Double = 2
        var lowLatency = false
        /// Constrained Baseline: the profile every browser's WebRTC decoder accepts (remote seat).
        var baseline = false
    }

    let config: Config
    private var session: VTCompressionSession?
    /// A frame can still be arriving from the GPU while capture stops: encoding and tearing the session down take turns.
    private let sessionLock = NSLock()
    private let onSample: (CaptureSample) -> Void
    private(set) var pool: CVPixelBufferPool?
    private let lock = NSLock()
    private var inFlight = 0
    private var wantKeyframe = false
    private var lastKeyPTS = -Double.infinity
    /// Frames the encoder may hold before we drop capture frames. Small on purpose: a late frame is worth nothing.
    static let maxInFlight = 3

    private(set) var framesEncoded = 0
    private(set) var framesDropped = 0
    private(set) var bytesOut = 0

    init?(config: Config, onSample: @escaping (CaptureSample) -> Void) {
        self.config = config
        self.onSample = onSample
        // Ask for hardware + low-latency rate control first; a device or simulator whose encoder refuses that combination gets a plain
        // session instead of no video at all (the iOS Simulator has no hardware encoder and rejects the low-latency key).
        var s: VTCompressionSession?
        var rc: OSStatus = -1
        for attempt in 0..<3 {
            var spec: [CFString: Any] = [:]
            if attempt < 2 { spec["EnableHardwareAcceleratedVideoEncoder" as CFString] = true }   // the symbol needs iOS 17.4; the key is older
            if config.lowLatency && attempt == 0 { spec[kVTVideoEncoderSpecification_EnableLowLatencyRateControl] = true }
            rc = VTCompressionSessionCreate(allocator: nil, width: Int32(config.width), height: Int32(config.height),
                                            codecType: config.codec == .hevc ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264,
                                            encoderSpecification: spec as CFDictionary, imageBufferAttributes: nil,
                                            compressedDataAllocator: nil, outputCallback: nil, refcon: nil, compressionSessionOut: &s)
            if rc == noErr, s != nil { break }
            s = nil
        }
        guard rc == noErr, let s else { return nil }
        session = s
        func set(_ k: CFString, _ v: CFTypeRef) { VTSessionSetProperty(s, key: k, value: v) }
        set(kVTCompressionPropertyKey_RealTime, kCFBooleanTrue)
        set(kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse)
        set(kVTCompressionPropertyKey_ProfileLevel, config.codec == .hevc ? kVTProfileLevel_HEVC_Main_AutoLevel : (config.baseline ? kVTProfileLevel_H264_ConstrainedBaseline_AutoLevel : kVTProfileLevel_H264_High_AutoLevel))
        set(kVTCompressionPropertyKey_AverageBitRate, config.kbps * 1000 as CFNumber)
        // One second may burst to 1.5x: keeps live streams inside what ingest servers accept.
        set(kVTCompressionPropertyKey_DataRateLimits, Self.rateLimits(kbps: config.kbps, baseline: config.baseline))
        set(kVTCompressionPropertyKey_ExpectedFrameRate, config.fps as CFNumber)
        set(kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, config.keyframeSeconds as CFNumber)
        set(kVTCompressionPropertyKey_ColorPrimaries, kCVImageBufferColorPrimaries_ITU_R_709_2)
        set(kVTCompressionPropertyKey_TransferFunction, kCVImageBufferTransferFunction_ITU_R_709_2)
        set(kVTCompressionPropertyKey_YCbCrMatrix, kCVImageBufferYCbCrMatrix_ITU_R_709_2)
        if config.lowLatency { set(kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality, kCFBooleanTrue) }
        VTCompressionSessionPrepareToEncodeFrames(s)
        pool = Self.makePool(width: config.width, height: config.height)
    }

    deinit { invalidate() }

    /// Metal-writable, IOSurface-backed BGRA buffers. The threshold makes the pool refuse (instead of grow) when the encoder is behind.
    static func makePool(width: Int, height: Int) -> CVPixelBufferPool? {
        let attrs: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey: width, kCVPixelBufferHeightKey: height,
            kCVPixelBufferMetalCompatibilityKey: true,
            kCVPixelBufferIOSurfacePropertiesKey: [String: Any](),
        ]
        var p: CVPixelBufferPool?
        CVPixelBufferPoolCreate(nil, [kCVPixelBufferPoolMinimumBufferCountKey: 4] as CFDictionary, attrs as CFDictionary, &p)
        return p
    }

    /// A buffer to render into, or nil when the encoder is behind (the caller drops this capture frame).
    func nextBuffer() -> CVPixelBuffer? {
        lock.lock(); let busy = inFlight >= Self.maxInFlight; lock.unlock()
        if busy { lock.lock(); framesDropped += 1; lock.unlock(); return nil }
        guard let pool else { return nil }
        var b: CVPixelBuffer?
        let aux = [kCVPixelBufferPoolAllocationThresholdKey: 6] as CFDictionary
        guard CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(nil, pool, aux, &b) == kCVReturnSuccess else {
            lock.lock(); framesDropped += 1; lock.unlock(); return nil
        }
        return b
    }

    /// Live bitrate change (thermal back-off): VideoToolbox accepts this mid-session.
    func setBitrate(kbps: Int) {
        guard let session else { return }
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate, value: kbps * 1000 as CFNumber)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_DataRateLimits, value: Self.rateLimits(kbps: kbps, baseline: config.baseline))
    }

    /// Browser guests get a tight half-second budget: one oversized frame sits in the send queue and the picture stutters.
    private static func rateLimits(kbps: Int, baseline: Bool) -> CFArray {
        let bytes = Double(kbps) * 1000 / 8
        return (baseline ? [bytes * 0.6, 0.5] : [bytes * 1.5, 1.0]) as CFArray
    }

    func requestKeyframe() { lock.lock(); wantKeyframe = true; lock.unlock() }
    var keyframePending: Bool { lock.lock(); defer { lock.unlock() }; return wantKeyframe }

    func encode(_ pixels: CVPixelBuffer, pts: Double) {
        sessionLock.lock(); defer { sessionLock.unlock() }
        guard let session else { return }
        // Keyframes on a fixed schedule (services want one every 2 s; the replay ring cuts on them), whatever the encoder's own idea of its interval.
        lock.lock(); inFlight += 1
        let key = wantKeyframe || pts - lastKeyPTS >= config.keyframeSeconds
        if key { lastKeyPTS = pts }
        wantKeyframe = false; lock.unlock()
        let props: CFDictionary? = key ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary : nil
        let t = CMTime(seconds: pts, preferredTimescale: 90_000)
        let rc = VTCompressionSessionEncodeFrame(session, imageBuffer: pixels, presentationTimeStamp: t,
                                                 duration: CMTime(seconds: 1 / config.fps, preferredTimescale: 90_000),
                                                 frameProperties: props, infoFlagsOut: nil) { [weak self] status, _, sb in
            guard let self else { return }
            self.lock.lock(); self.inFlight -= 1
            if status == noErr, let sb, CMSampleBufferDataIsReady(sb) {
                self.framesEncoded += 1; self.bytesOut += CMSampleBufferGetTotalSampleSize(sb)
                self.lock.unlock()
                self.onSample(CaptureSample(sb, isVideo: true))
            } else { self.lock.unlock() }
        }
        if rc != noErr { lock.lock(); inFlight -= 1; framesDropped += 1; lock.unlock() }
        #if targetEnvironment(simulator)
        // The simulator's software H.264 encoder holds frames until flushed. Flushing per frame costs nothing real there and lets
        // simulator runs of the remote seat produce a picture; devices and Macs never take this path.
        if rc == noErr { VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: t) }
        #endif
    }

    func finish() {
        sessionLock.lock(); defer { sessionLock.unlock() }
        if let s = session { VTCompressionSessionCompleteFrames(s, untilPresentationTimeStamp: .invalid) }
    }

    func invalidate() {
        sessionLock.lock(); defer { sessionLock.unlock() }
        if let s = session { VTCompressionSessionInvalidate(s); session = nil }
    }
}

/// AAC-LC encoder: takes 48 kHz stereo Float32 and produces AAC packets as sample buffers.
final class AudioEncoder: @unchecked Sendable {
    static let sampleRate = 48_000.0
    static let inputFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 2, interleaved: true)!
    private let converter: AVAudioConverter
    private let outFormat: AVAudioFormat
    private let onSample: (CaptureSample) -> Void
    private var pending: [Float] = []        // interleaved stereo awaiting a full AAC frame (1024)
    private var nextPTS: Double?
    private(set) var formatDescription: CMAudioFormatDescription?

    init?(kbps: Int, onSample: @escaping (CaptureSample) -> Void) {
        var d = AudioStreamBasicDescription(mSampleRate: Self.sampleRate, mFormatID: kAudioFormatMPEG4AAC, mFormatFlags: 0, mBytesPerPacket: 0,
                                            mFramesPerPacket: 1024, mBytesPerFrame: 0, mChannelsPerFrame: 2, mBitsPerChannel: 0, mReserved: 0)
        guard let out = AVAudioFormat(streamDescription: &d), let c = AVAudioConverter(from: Self.inputFormat, to: out) else { return nil }
        c.bitRate = kbps * 1000
        converter = c; outFormat = c.outputFormat; self.onSample = onSample
        formatDescription = c.outputFormat.formatDescription
    }

    /// Feed interleaved stereo Float32 at 48 kHz stamped `pts` for its first frame.
    func append(_ interleaved: UnsafeBufferPointer<Float>, pts: Double) {
        if nextPTS == nil { nextPTS = pts }
        // Keep one continuous timeline: tiny differences between `pts` and the sample count are absorbed by the timeline's own re-anchoring.
        if abs(pts - (nextPTS! + Double(pending.count / 2) / Self.sampleRate)) > 0.08 { nextPTS = pts - Double(pending.count / 2) / Self.sampleRate }
        pending.append(contentsOf: interleaved)
        while pending.count >= 2048 {
            encodeFrame(Array(pending[0..<2048]))
            pending.removeFirst(2048)
        }
    }

    private func encodeFrame(_ f: [Float]) {
        guard let inBuf = AVAudioPCMBuffer(pcmFormat: Self.inputFormat, frameCapacity: 1024) else { return }
        inBuf.frameLength = 1024
        _ = f.withUnsafeBufferPointer { src in
            memcpy(inBuf.audioBufferList.pointee.mBuffers.mData, src.baseAddress!, 2048 * MemoryLayout<Float>.size)
        }
        let out = AVAudioCompressedBuffer(format: outFormat, packetCapacity: 4, maximumPacketSize: converter.maximumOutputPacketSize)
        var given = false
        var err: NSError?
        let st = converter.convert(to: out, error: &err) { _, status in
            if given { status.pointee = .noDataNow; return nil }
            given = true; status.pointee = .haveData; return inBuf
        }
        let pts = nextPTS ?? 0
        nextPTS = pts + 1024 / Self.sampleRate
        guard st != .error, out.packetCount > 0, let fd = formatDescription else { return }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1024, timescale: 48_000), presentationTimeStamp: CMTime(seconds: pts, preferredTimescale: 48_000), decodeTimeStamp: .invalid)
        var sb: CMSampleBuffer?
        let size = Int(out.byteLength)
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: size, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: size, flags: 0, blockBufferOut: &block) == noErr,
              let block, CMBlockBufferReplaceDataBytes(with: out.data, blockBuffer: block, offsetIntoDestination: 0, dataLength: size) == noErr else { return }
        var sizeArr = [size]
        guard CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: fd, sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 1, sampleSizeArray: &sizeArr, sampleBufferOut: &sb) == noErr, let sb else { return }
        onSample(CaptureSample(sb, isVideo: false))
    }
}

/// Converts the core's native-rate Int16 stereo to 48 kHz Float32 for the AAC encoder, optionally mixing in commentary.
final class AudioResampler {
    private var converter: AVAudioConverter?
    private var inFormat: AVAudioFormat?
    private var rate = 0.0

    /// Returns interleaved stereo Float32 at 48 kHz.
    func convert(int16 src: UnsafePointer<Int16>, frames: Int, sampleRate: Double) -> [Float] {
        if sampleRate == AudioEncoder.sampleRate {
            return (0..<(frames * 2)).map { Float(src[$0]) / 32768 }
        }
        if converter == nil || rate != sampleRate {
            inFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 2, interleaved: true)
            converter = AVAudioConverter(from: inFormat!, to: AudioEncoder.inputFormat); rate = sampleRate
        }
        guard let converter, let inFormat, let inBuf = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: AVAudioFrameCount(frames)) else { return [] }
        inBuf.frameLength = AVAudioFrameCount(frames)
        let dst = inBuf.audioBufferList.pointee.mBuffers.mData!.assumingMemoryBound(to: Float.self)
        for i in 0..<(frames * 2) { dst[i] = Float(src[i]) / 32768 }
        let cap = AVAudioFrameCount(Double(frames) * AudioEncoder.sampleRate / sampleRate) + 64
        guard let outBuf = AVAudioPCMBuffer(pcmFormat: AudioEncoder.inputFormat, frameCapacity: cap) else { return [] }
        var given = false
        converter.convert(to: outBuf, error: nil) { _, st in
            if given { st.pointee = .noDataNow; return nil }
            given = true; st.pointee = .haveData; return inBuf
        }
        let n = Int(outBuf.frameLength) * 2
        return Array(UnsafeBufferPointer(start: outBuf.audioBufferList.pointee.mBuffers.mData!.assumingMemoryBound(to: Float.self), count: n))
    }
}
