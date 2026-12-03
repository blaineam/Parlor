// SPDX-License-Identifier: AGPL-3.0-or-later
import Compression
import Foundation

/// Dependency-free ZIP reader: central directory, stored + deflate, ZIP64, streaming extraction to disk.
/// Nothing is ever held whole in memory; entries are inflated through a 1 MiB window.
final class ZipReader {
    struct Entry: Equatable, Sendable {
        var name: String
        var method: UInt16
        var compressedSize: UInt64
        var size: UInt64
        var crc32: UInt32
        var localOffset: UInt64
        var encrypted: Bool
        var isDirectory: Bool { name.hasSuffix("/") }
    }

    struct Limits: Sendable {
        var maxEntryBytes: UInt64 = 8 << 30
        var maxTotalBytes: UInt64 = 16 << 30
        var maxEntries = 20_000
        /// Inflated / compressed ratio above which an entry of any real size is refused as a zip bomb.
        var maxRatio: UInt64 = 1_100
        var ratioFloor: UInt64 = 8 << 20
    }

    enum Failure: Error, Equatable {
        case notAZip, truncated, tooManyEntries, unsupportedMethod(UInt16), encrypted, unsafePath(String)
        case tooLarge(String), bomb(String), corrupt(String), crcMismatch(String), cancelled, io(String)
    }

    let entries: [Entry]
    private let url: URL
    private let fh: FileHandle
    let limits: Limits

    init(url: URL, limits: Limits = Limits()) throws {
        self.url = url
        self.limits = limits
        guard let fh = try? FileHandle(forReadingFrom: url) else { throw Failure.io("cannot open") }
        self.fh = fh
        do { entries = try Self.readDirectory(fh, limits: limits) } catch { try? fh.close(); throw error }
    }
    deinit { try? fh.close() }

    // MARK: central directory

    private static func le16(_ b: [UInt8], _ o: Int) -> UInt16 { UInt16(b[o]) | UInt16(b[o + 1]) << 8 }
    private static func le32(_ b: [UInt8], _ o: Int) -> UInt32 { UInt32(le16(b, o)) | UInt32(le16(b, o + 2)) << 16 }
    private static func le64(_ b: [UInt8], _ o: Int) -> UInt64 { UInt64(le32(b, o)) | UInt64(le32(b, o + 4)) << 32 }

    private static func read(_ fh: FileHandle, at off: UInt64, _ n: Int) throws -> [UInt8] {
        try fh.seek(toOffset: off)
        guard let d = try fh.read(upToCount: n) else { throw Failure.truncated }
        return [UInt8](d)
    }

    private static func readDirectory(_ fh: FileHandle, limits: Limits) throws -> [Entry] {
        let end = try fh.seekToEnd()
        guard end >= 22 else { throw Failure.notAZip }
        let tailLen = Int(min(end, 22 + 65_535 + 20))
        let tailStart = end - UInt64(tailLen)
        let tail = try read(fh, at: tailStart, tailLen)
        var eocd = -1
        var i = tail.count - 22
        while i >= 0 { if le32(tail, i) == 0x0605_4b50 { eocd = i; break }; i -= 1 }
        guard eocd >= 0 else { throw Failure.notAZip }
        var count = UInt64(le16(tail, eocd + 10))
        var cdSize = UInt64(le32(tail, eocd + 12))
        var cdOffset = UInt64(le32(tail, eocd + 16))
        if (count == 0xFFFF || cdSize == 0xFFFF_FFFF || cdOffset == 0xFFFF_FFFF), eocd >= 20, le32(tail, eocd - 20) == 0x0706_4b50 {
            let z64off = le64(tail, eocd - 20 + 8)
            let rec = try read(fh, at: z64off, 56)
            guard rec.count >= 56, le32(rec, 0) == 0x0606_4b50 else { throw Failure.corrupt("zip64 end record") }
            count = le64(rec, 32); cdSize = le64(rec, 40); cdOffset = le64(rec, 48)
        }
        guard count <= UInt64(limits.maxEntries) else { throw Failure.tooManyEntries }
        guard cdSize <= 256 << 20, cdOffset + cdSize <= end else { throw Failure.corrupt("central directory") }
        let cd = try read(fh, at: cdOffset, Int(cdSize))
        guard cd.count == Int(cdSize) else { throw Failure.truncated }
        var out: [Entry] = []
        var p = 0
        for _ in 0..<count {
            guard p + 46 <= cd.count, le32(cd, p) == 0x0201_4b50 else { throw Failure.corrupt("central entry") }
            let flags = le16(cd, p + 8), method = le16(cd, p + 10)
            let crc = le32(cd, p + 16)
            var csize = UInt64(le32(cd, p + 20)), usize = UInt64(le32(cd, p + 24))
            let nlen = Int(le16(cd, p + 28)), xlen = Int(le16(cd, p + 30)), clen = Int(le16(cd, p + 32))
            var local = UInt64(le32(cd, p + 42))
            guard p + 46 + nlen + xlen + clen <= cd.count else { throw Failure.corrupt("central entry length") }
            let nameBytes = Data(cd[(p + 46)..<(p + 46 + nlen)])
            let name = String(data: nameBytes, encoding: .utf8) ?? String(decoding: nameBytes, as: UTF8.self)
            var x = p + 46 + nlen
            let xEnd = x + xlen
            while x + 4 <= xEnd {
                let id = le16(cd, x), sz = Int(le16(cd, x + 2))
                if id == 0x0001, x + 4 + sz <= xEnd {
                    var q = x + 4
                    if usize == 0xFFFF_FFFF, q + 8 <= xEnd { usize = le64(cd, q); q += 8 }
                    if csize == 0xFFFF_FFFF, q + 8 <= xEnd { csize = le64(cd, q); q += 8 }
                    if local == 0xFFFF_FFFF, q + 8 <= xEnd { local = le64(cd, q) }
                }
                x += 4 + sz
            }
            out.append(Entry(name: name, method: method, compressedSize: csize, size: usize, crc32: crc, localOffset: local, encrypted: flags & 1 != 0))
            p += 46 + nlen + xlen + clen
        }
        return out
    }

    // MARK: paths

    /// A relative path that stays inside the destination: no absolute paths, drive letters, `..`, NULs or empty parts.
    static func safeRelativePath(_ name: String) -> String? {
        let n = name.replacingOccurrences(of: "\\", with: "/")
        if n.isEmpty || n.hasPrefix("/") || n.contains("\0") { return nil }
        let parts = n.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        if parts.isEmpty { return nil }
        for part in parts {
            if part == ".." || part == "." { return nil }
            if part.count == 2, part.last == ":" { return nil }
        }
        return parts.joined(separator: "/")
    }

    // MARK: extraction

    /// Inflates one entry into `destination/<safe path>`, creating folders. Verifies size and CRC and enforces limits.
    /// Returns the file URL written. On any failure the partial file is deleted.
    @discardableResult
    func extract(_ e: Entry, to destination: URL, flatten: Bool = false, isCancelled: () -> Bool = { false }) throws -> URL {
        guard !e.isDirectory else { throw Failure.corrupt("directory") }
        guard let rel = Self.safeRelativePath(e.name) else { throw Failure.unsafePath(e.name) }
        if e.encrypted { throw Failure.encrypted }
        guard e.method == 0 || e.method == 8 else { throw Failure.unsupportedMethod(e.method) }
        guard e.size <= limits.maxEntryBytes else { throw Failure.tooLarge(e.name) }
        if e.size > limits.ratioFloor, e.compressedSize == 0 || e.size / max(1, e.compressedSize) > limits.maxRatio { throw Failure.bomb(e.name) }
        let relPath = flatten ? (rel as NSString).lastPathComponent : rel
        let out = destination.appendingPathComponent(relPath)
        // Belt and braces: the resolved parent must still be inside the destination.
        let destPath = destination.standardizedFileURL.path
        guard out.standardizedFileURL.path.hasPrefix(destPath + "/") else { throw Failure.unsafePath(e.name) }
        try FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard FileManager.default.createFile(atPath: out.path, contents: nil), let w = FileHandle(forWritingAtPath: out.path) else { throw Failure.io("cannot create") }
        var ok = false
        defer { try? w.close(); if !ok { try? FileManager.default.removeItem(at: out) } }

        let hdr = try Self.read(fh, at: e.localOffset, 30)
        guard hdr.count == 30, Self.le32(hdr, 0) == 0x0403_4b50 else { throw Failure.corrupt("local header") }
        let dataStart = e.localOffset + 30 + UInt64(Self.le16(hdr, 26)) + UInt64(Self.le16(hdr, 28))
        try fh.seek(toOffset: dataStart)

        var crc = CRC32Stream()
        var remaining = e.compressedSize
        var produced: UInt64 = 0
        let chunk = 1 << 20
        func emit(_ p: UnsafeRawBufferPointer) throws {
            guard !p.isEmpty else { return }
            produced += UInt64(p.count)
            if produced > e.size || produced > limits.maxEntryBytes { throw Failure.bomb(e.name) }
            crc.update(p)
            try w.write(contentsOf: Data(p))
        }
        if e.method == 0 {
            while remaining > 0 {
                if isCancelled() { throw Failure.cancelled }
                guard let d = try fh.read(upToCount: Int(min(UInt64(chunk), remaining))), !d.isEmpty else { throw Failure.truncated }
                remaining -= UInt64(d.count)
                try d.withUnsafeBytes { try emit($0) }
            }
        } else {
            let dst = UnsafeMutablePointer<UInt8>.allocate(capacity: chunk)
            let dummy = UnsafeMutablePointer<UInt8>.allocate(capacity: 1)
            defer { dst.deallocate(); dummy.deallocate() }
            var stream = compression_stream(dst_ptr: dummy, dst_size: 0, src_ptr: UnsafePointer(dummy), src_size: 0, state: nil)
            guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else { throw Failure.io("inflate init") }
            defer { compression_stream_destroy(&stream) }
            var finished = false
            while !finished {
                if isCancelled() { throw Failure.cancelled }
                let input = remaining > 0 ? (try fh.read(upToCount: Int(min(UInt64(chunk), remaining))) ?? Data()) : Data()
                if remaining > 0 && input.isEmpty { throw Failure.truncated }
                remaining -= UInt64(input.count)
                let final = remaining == 0
                try input.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
                    stream.src_ptr = src.bindMemory(to: UInt8.self).baseAddress ?? UnsafePointer(dummy)
                    stream.src_size = input.count
                    while true {
                        stream.dst_ptr = dst; stream.dst_size = chunk
                        let st = compression_stream_process(&stream, final ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue) : 0)
                        try emit(UnsafeRawBufferPointer(start: dst, count: chunk - stream.dst_size))
                        if st == COMPRESSION_STATUS_END { finished = true; return }
                        if st == COMPRESSION_STATUS_ERROR { throw Failure.corrupt(e.name) }
                        if stream.src_size == 0 && stream.dst_size != 0 {
                            if !final { return }
                            if stream.dst_size == chunk { throw Failure.truncated } // finalizing yielded nothing: stream never ended
                        }
                    }
                }
                if final && !finished { throw Failure.truncated }
            }
        }
        guard produced == e.size else { throw Failure.corrupt("size mismatch") }
        guard crc.value == e.crc32 else { throw Failure.crcMismatch(e.name) }
        ok = true
        return out
    }
}
