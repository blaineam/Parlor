// SPDX-License-Identifier: AGPL-3.0-or-later
import CoreMedia
import Foundation

/// The small subset of AMF0 that RTMP publishing needs.
enum AMF: Equatable {
    case number(Double), bool(Bool), string(String), object([String: AMF]), null, array([String: AMF])

    var string: String? { if case .string(let s) = self { s } else { nil } }
    var number: Double? { if case .number(let n) = self { n } else { nil } }
    var fields: [String: AMF]? { switch self { case .object(let o), .array(let o): o; default: nil } }

    func encode(into d: inout Data) {
        switch self {
        case .number(let n): d.append(0x00); d.append(contentsOf: withUnsafeBytes(of: n.bitPattern.bigEndian, Array.init))
        case .bool(let b): d.append(0x01); d.append(b ? 1 : 0)
        case .string(let s): d.append(0x02); AMF.putString(s, &d)
        case .null: d.append(0x05)
        case .object(let o): d.append(0x03); AMF.putFields(o, &d)
        case .array(let o):
            d.append(0x08); d.append(contentsOf: withUnsafeBytes(of: UInt32(o.count).bigEndian, Array.init)); AMF.putFields(o, &d)
        }
    }

    private static func putString(_ s: String, _ d: inout Data) {
        let u = Array(s.utf8)
        d.append(contentsOf: withUnsafeBytes(of: UInt16(u.count).bigEndian, Array.init)); d.append(contentsOf: u)
    }
    private static func putFields(_ o: [String: AMF], _ d: inout Data) {
        for k in o.keys.sorted() { putString(k, &d); o[k]!.encode(into: &d) }
        d.append(contentsOf: [0, 0, 9])
    }

    static func encodeAll(_ values: [AMF]) -> Data { var d = Data(); for v in values { v.encode(into: &d) }; return d }

    static func decodeAll(_ data: Data) -> [AMF] {
        var i = data.startIndex
        var out: [AMF] = []
        while i < data.endIndex, let v = decode(data, &i) { out.append(v) }
        return out
    }

    private static func decode(_ d: Data, _ i: inout Int) -> AMF? {
        guard i < d.endIndex else { return nil }
        let t = d[i]; i += 1
        switch t {
        case 0x00:
            guard i + 8 <= d.endIndex else { return nil }
            let bits = d[i..<i + 8].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }; i += 8
            return .number(Double(bitPattern: bits))
        case 0x01: guard i < d.endIndex else { return nil }; defer { i += 1 }; return .bool(d[i] != 0)
        case 0x02: return readString(d, &i).map { .string($0) }
        case 0x05, 0x06: return .null
        case 0x03: return readFields(d, &i).map { .object($0) }
        case 0x08: i += 4; return readFields(d, &i).map { .array($0) }
        default: return nil
        }
    }
    private static func readString(_ d: Data, _ i: inout Int) -> String? {
        guard i + 2 <= d.endIndex else { return nil }
        let n = Int(d[i]) << 8 | Int(d[i + 1]); i += 2
        guard i + n <= d.endIndex else { return nil }
        defer { i += n }
        return String(decoding: d[i..<i + n], as: UTF8.self)
    }
    private static func readFields(_ d: Data, _ i: inout Int) -> [String: AMF]? {
        var o: [String: AMF] = [:]
        while i + 3 <= d.endIndex {
            if d[i] == 0, d[i + 1] == 0, d[i + 2] == 9 { i += 3; return o }
            guard let k = readString(d, &i), let v = decode(d, &i) else { return nil }
            o[k] = v
        }
        return nil
    }
}

struct RTMPMessage: Equatable {
    var csid: Int
    var timestamp: UInt32
    var type: UInt8
    var streamID: UInt32
    var payload: Data
}

/// Builds chunks for outgoing messages.
struct RTMPChunkWriter {
    var chunkSize = 128

    func chunks(_ m: RTMPMessage) -> Data {
        var d = Data()
        let ext = m.timestamp >= 0xFF_FFFF
        d.append(UInt8(m.csid & 0x3F))       // fmt 0
        let ts = ext ? 0xFF_FFFF : m.timestamp
        d.append(contentsOf: [UInt8(ts >> 16 & 0xFF), UInt8(ts >> 8 & 0xFF), UInt8(ts & 0xFF)])
        let n = UInt32(m.payload.count)
        d.append(contentsOf: [UInt8(n >> 16 & 0xFF), UInt8(n >> 8 & 0xFF), UInt8(n & 0xFF), m.type])
        d.append(contentsOf: withUnsafeBytes(of: m.streamID.littleEndian, Array.init))
        func extTS() { if ext { d.append(contentsOf: withUnsafeBytes(of: m.timestamp.bigEndian, Array.init)) } }
        extTS()
        var off = 0
        while off < m.payload.count {
            let end = min(off + chunkSize, m.payload.count)
            if off > 0 { d.append(0xC0 | UInt8(m.csid & 0x3F)); extTS() }
            d.append(m.payload[m.payload.startIndex + off..<m.payload.startIndex + end])
            off = end
        }
        if m.payload.isEmpty { /* header only */ }
        return d
    }
}

/// Reassembles messages from the incoming byte stream. Applies the peer's Set Chunk Size itself.
struct RTMPChunkReader {
    private struct Slot { var ts: UInt32 = 0; var delta: UInt32 = 0; var len = 0; var type: UInt8 = 0; var sid: UInt32 = 0; var partial = Data(); var ext = false }
    private var buf = Data()
    private var slots: [Int: Slot] = [:]
    private(set) var chunkSize = 128

    mutating func feed(_ d: Data) -> [RTMPMessage] {
        buf.append(d)
        var out: [RTMPMessage] = []
        while let m = parseOne() { if let m { out.append(m) } }
        return out
    }

    /// Returns nil when more bytes are needed; `.some(nil)` for a chunk that did not finish a message.
    private mutating func parseOne() -> RTMPMessage?? {
        var p = buf.startIndex
        func need(_ n: Int) -> Bool { p + n <= buf.endIndex }
        guard need(1) else { return nil }
        let b0 = buf[p]; p += 1
        let fmt = Int(b0 >> 6)
        var csid = Int(b0 & 0x3F)
        if csid == 0 { guard need(1) else { return nil }; csid = Int(buf[p]) + 64; p += 1 }
        else if csid == 1 { guard need(2) else { return nil }; csid = Int(buf[p]) + Int(buf[p + 1]) * 256 + 64; p += 2 }
        var s = slots[csid] ?? Slot()
        let hdr = [11, 7, 3, 0][fmt]
        guard need(hdr) else { return nil }
        var ts: UInt32 = 0
        if fmt <= 2 { ts = UInt32(buf[p]) << 16 | UInt32(buf[p + 1]) << 8 | UInt32(buf[p + 2]) }
        if fmt <= 1 {
            s.len = Int(buf[p + 3]) << 16 | Int(buf[p + 4]) << 8 | Int(buf[p + 5]); s.type = buf[p + 6]
        }
        if fmt == 0 { s.sid = UInt32(buf[p + 7]) | UInt32(buf[p + 8]) << 8 | UInt32(buf[p + 9]) << 16 | UInt32(buf[p + 10]) << 24 }
        p += hdr
        if fmt <= 2 {
            if ts == 0xFF_FFFF { guard need(4) else { return nil }; ts = buf[p..<p + 4].reduce(0) { $0 << 8 | UInt32($1) }; p += 4; s.ext = true } else { s.ext = false }
        } else if s.ext { guard need(4) else { return nil }; p += 4 }
        let startOfMessage = s.partial.isEmpty
        let take = min(chunkSize, s.len - s.partial.count)
        guard need(take) else { return nil }
        // Header fully parsed and payload present: commit.
        if startOfMessage {
            if fmt == 0 { s.ts = ts; s.delta = 0 } else if fmt <= 2 { s.delta = ts; s.ts &+= ts } else { s.ts &+= s.delta }
        }
        s.partial.append(buf[p..<p + take]); p += take
        buf.removeSubrange(buf.startIndex..<p)
        var result: RTMPMessage?
        if s.partial.count == s.len {
            let m = RTMPMessage(csid: csid, timestamp: s.ts, type: s.type, streamID: s.sid, payload: s.partial)
            if m.type == 1, m.payload.count >= 4 { chunkSize = Int(m.payload.reduce(0) { $0 << 8 | UInt32($1) } & 0x7FFF_FFFF) }
            result = m; s.partial = Data()
        }
        slots[csid] = s
        return .some(result)
    }
}

/// FLV tag bodies for RTMP video/audio messages.
enum FLVMux {
    static func atom(_ fd: CMFormatDescription, _ name: String) -> Data? {
        guard let ext = CMFormatDescriptionGetExtension(fd, extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) as? [String: Any] else { return nil }
        return ext[name] as? Data
    }

    /// Sequence header for the first video message (avcC for H.264, hvcC for HEVC via "enhanced RTMP").
    static func videoSequenceHeader(_ fd: CMFormatDescription, hevc: Bool) -> Data? {
        if hevc {
            guard let c = atom(fd, "hvcC") else { return nil }
            return Data([0x80 | 0x10 | 0x00]) + Data("hvc1".utf8) + c
        }
        guard let c = atom(fd, "avcC") else { return nil }
        return Data([0x17, 0, 0, 0, 0]) + c
    }

    static func videoFrame(_ s: CaptureSample, hevc: Bool) -> Data? {
        guard let block = CMSampleBufferGetDataBuffer(s.buffer) else { return nil }
        var len = 0, ptr: UnsafeMutablePointer<CChar>?
        guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &len, dataPointerOut: &ptr) == noErr, let ptr else { return nil }
        let body = Data(bytes: ptr, count: len)
        if hevc { return Data([0x80 | (s.isKeyframe ? 0x10 : 0x20) | 0x03]) + Data("hvc1".utf8) + body }
        return Data([s.isKeyframe ? 0x17 : 0x27, 1, 0, 0, 0]) + body
    }

    /// AAC-LC, 48 kHz, stereo AudioSpecificConfig.
    static let audioSequenceHeader = Data([0xAF, 0x00, 0x11, 0x90])
    static func audioFrame(_ s: CaptureSample) -> Data? {
        guard let block = CMSampleBufferGetDataBuffer(s.buffer) else { return nil }
        var len = 0, ptr: UnsafeMutablePointer<CChar>?
        guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &len, dataPointerOut: &ptr) == noErr, let ptr else { return nil }
        return Data([0xAF, 0x01]) + Data(bytes: ptr, count: len)
    }

    static func metadata(width: Int, height: Int, fps: Double, videoKbps: Int, audioKbps: Int, hevc: Bool) -> Data {
        var v: [String: AMF] = ["width": .number(Double(width)), "height": .number(Double(height)), "framerate": .number(fps),
                                "videodatarate": .number(Double(videoKbps)), "audiocodecid": .number(10), "audiodatarate": .number(Double(audioKbps)),
                                "audiosamplerate": .number(48_000), "audiosamplesize": .number(16), "stereo": .bool(true), "encoder": .string("Parlor")]
        v["videocodecid"] = hevc ? .string("hvc1") : .number(7)
        return AMF.encodeAll([.string("@setDataFrame"), .string("onMetaData"), .array(v)])
    }
}
