// SPDX-License-Identifier: AGPL-3.0-or-later
import AVFoundation
import CoreMedia
import Foundation

/// What the capture pipeline hands to the remote-seat host. Both calls come from encoder / audio threads and must not block.
protocol RemoteMediaSink: AnyObject, Sendable {
    /// One encoded H.264 access unit (AVCC, as VideoToolbox produced it).
    func remoteVideo(_ sample: CaptureSample)
    /// 48 kHz interleaved stereo Float32 for the Opus encoder; `pts` in capture seconds.
    func remotePCM(_ interleaved: UnsafeBufferPointer<Float>, pts: Double)
}

/// Keeps video and audio timestamps moving forward when the encoder is rebuilt (new size, new frame rate, new game):
/// each new pipeline counts from zero again, and a browser stalls on timestamps that run backwards.
struct RemoteTimeline {
    private var offset = 0.0
    private var last = (video: 0.0, audio: 0.0)

    mutating func video(_ raw: Double) -> Double {
        var t = last.video; defer { last.video = t }
        return map(raw, last: &t)
    }
    mutating func audio(_ raw: Double) -> Double {
        var t = last.audio; defer { last.audio = t }
        return map(raw, last: &t)
    }

    private mutating func map(_ raw: Double, last: inout Double) -> Double {
        if raw + offset < last - 0.5 { offset = last + 0.02 - raw }
        last = max(last, raw + offset)
        return raw + offset
    }
}

enum AnnexB {
    private static let startCode: [UInt8] = [0, 0, 0, 1]

    /// VideoToolbox gives length-prefixed (AVCC) NAL units; WebRTC packetisers want start-code (Annex B) with SPS/PPS inline on keyframes.
    static func convert(_ sb: CMSampleBuffer, isKeyframe: Bool) -> [UInt8]? {
        guard let fmt = CMSampleBufferGetFormatDescription(sb), let block = CMSampleBufferGetDataBuffer(sb) else { return nil }
        var out = [UInt8]()
        var nalLen: Int32 = 4
        var psCount = 0
        CMVideoFormatDescriptionGetH264ParameterSetAtIndex(fmt, parameterSetIndex: 0, parameterSetPointerOut: nil, parameterSetSizeOut: nil, parameterSetCountOut: &psCount, nalUnitHeaderLengthOut: &nalLen)
        if isKeyframe {
            for i in 0..<psCount {
                var p: UnsafePointer<UInt8>?; var n = 0
                if CMVideoFormatDescriptionGetH264ParameterSetAtIndex(fmt, parameterSetIndex: i, parameterSetPointerOut: &p, parameterSetSizeOut: &n, parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil) == noErr, let p {
                    out += startCode; out += UnsafeBufferPointer(start: p, count: n)
                }
            }
        }
        var total = 0; var ptr: UnsafeMutablePointer<CChar>?
        guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &total, dataPointerOut: &ptr) == noErr, let ptr else { return nil }
        let raw = UnsafeRawBufferPointer(start: ptr, count: total)
        var off = 0
        let hl = Int(nalLen)
        while off + hl <= total {
            var len = 0
            for k in 0..<hl { len = (len << 8) | Int(raw[off + k]) }
            off += hl
            guard len > 0, off + len <= total else { break }
            out += startCode; out += raw[off..<off + len]
            off += len
        }
        return out.isEmpty ? nil : out
    }
}

/// Opus encoder over AudioToolbox (no extra library): 48 kHz stereo, 20 ms packets, tuned for game audio over a lossy link.
final class OpusEncoder: @unchecked Sendable {
    static let frame = 960   // 20 ms at 48 kHz
    private let converter: AVAudioConverter
    private let outFormat: AVAudioFormat
    private var pending = [Float]()
    private var nextPTS: Double?
    private let onPacket: ([UInt8], Double) -> Void
    private static let inFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: true)!

    init?(kbps: Int = 96, onPacket: @escaping ([UInt8], Double) -> Void) {
        var d = AudioStreamBasicDescription(mSampleRate: 48_000, mFormatID: kAudioFormatOpus, mFormatFlags: 0, mBytesPerPacket: 0, mFramesPerPacket: UInt32(Self.frame), mBytesPerFrame: 0, mChannelsPerFrame: 2, mBitsPerChannel: 0, mReserved: 0)
        guard let out = AVAudioFormat(streamDescription: &d), let c = AVAudioConverter(from: Self.inFormat, to: out) else { return nil }
        c.bitRate = kbps * 1000
        converter = c; outFormat = out; self.onPacket = onPacket
    }

    /// Interleaved stereo Float32 at 48 kHz; `pts` stamps its first frame (seconds).
    func append(_ f: UnsafeBufferPointer<Float>, pts: Double) {
        if nextPTS == nil { nextPTS = pts }
        let queued = Double(pending.count / 2) / 48_000
        if abs(pts - (nextPTS! + queued)) > 0.1 { nextPTS = pts - queued }
        pending.append(contentsOf: f)
        while pending.count >= Self.frame * 2 {
            encode(Array(pending[0..<Self.frame * 2]))
            pending.removeFirst(Self.frame * 2)
        }
    }

    private func encode(_ f: [Float]) {
        guard let inBuf = AVAudioPCMBuffer(pcmFormat: Self.inFormat, frameCapacity: AVAudioFrameCount(Self.frame)) else { return }
        inBuf.frameLength = AVAudioFrameCount(Self.frame)
        _ = f.withUnsafeBufferPointer { memcpy(inBuf.audioBufferList.pointee.mBuffers.mData!, $0.baseAddress!, f.count * 4) }
        let out = AVAudioCompressedBuffer(format: outFormat, packetCapacity: 4, maximumPacketSize: converter.maximumOutputPacketSize)
        var given = false
        let st = converter.convert(to: out, error: nil) { _, s in
            if given { s.pointee = .noDataNow; return nil }
            given = true; s.pointee = .haveData; return inBuf
        }
        let pts = nextPTS ?? 0
        nextPTS = pts + Double(Self.frame) / 48_000
        guard st != .error, out.packetCount > 0, out.byteLength > 0 else { return }
        onPacket(Array(UnsafeBufferPointer(start: out.data.assumingMemoryBound(to: UInt8.self), count: Int(out.byteLength))), pts)
    }
}
