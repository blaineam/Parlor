// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// One deterministic archive for a disc folder (cue + bins, m3u + discs, an extracted PSP/PS1 folder), so it travels as a
/// single resumable ROM. Layout: magic, then per file `u32 pathLength, path (UTF-8, "/" separated, relative), u64 size, bytes`,
/// then a `u32 0` terminator. Files are sorted by path and carry no dates, so packing the same folder twice gives the same
/// bytes (part names and the sha256 stay valid across retries). Everything streams in 1 MB blocks: a 2 GB disc never sits in memory.
/// Relative paths are preserved exactly, so cue sheets and m3u playlists keep resolving their bins and discs after unpacking.
enum FolderArchive {
    static let magic = Data("PARLORDIR1\n".utf8)
    static let block = 1 << 20

    enum Failure: Error, Equatable { case notAFolder, empty, badArchive, unsafePath(String) }

    /// Relative paths of the regular files under `folder` (hidden files skipped), sorted bytewise.
    static func files(in folder: URL) throws -> [String] {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: folder.path, isDirectory: &isDir), isDir.boolValue else { throw Failure.notAFolder }
        guard let en = fm.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { throw Failure.notAFolder }
        let base = folder.resolvingSymlinksInPath().path
        var out: [String] = []
        for case let u as URL in en {
            guard (try? u.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            let p = u.resolvingSymlinksInPath().path
            guard p.hasPrefix(base + "/") else { continue }
            out.append(String(p.dropFirst(base.count + 1)))
        }
        return out.sorted { Array($0.utf8).lexicographicallyPrecedes(Array($1.utf8)) }
    }

    private static func fileSize(_ u: URL) -> Int { (try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? Int) ?? 0 }

    static func size(of folder: URL) -> Int {
        ((try? files(in: folder)) ?? []).reduce(0) { $0 + fileSize(folder.appendingPathComponent($1)) }
    }

    @discardableResult
    static func pack(folder: URL, to archive: URL, progress: (Double) -> Void = { _ in }) throws -> Int {
        let names = try files(in: folder)
        guard !names.isEmpty else { throw Failure.empty }
        let fm = FileManager.default
        try? fm.removeItem(at: archive)
        fm.createFile(atPath: archive.path, contents: nil)
        let out = try FileHandle(forWritingTo: archive); defer { try? out.close() }
        try out.write(contentsOf: magic)
        let total = max(1, names.reduce(0) { $0 + fileSize(folder.appendingPathComponent($1)) })
        var done = 0
        for n in names {
            let src = folder.appendingPathComponent(n)
            let sz = fileSize(src)
            let p = Data(n.utf8)
            var head = Data(); head.append(le32(UInt32(p.count))); head.append(p); head.append(le64(UInt64(sz)))
            try out.write(contentsOf: head)
            let h = try FileHandle(forReadingFrom: src); defer { try? h.close() }
            var left = sz
            while left > 0 {
                try Task.checkCancellation()
                guard let d = try h.read(upToCount: min(block, left)), !d.isEmpty else { throw Failure.badArchive }   // file shrank while packing
                try out.write(contentsOf: d); left -= d.count; done += d.count
                progress(Double(done) / Double(total))
            }
        }
        try out.write(contentsOf: le32(0))
        return names.count
    }

    /// Unpacks into `folder`. Rejects absolute paths, `..`, `.` and empty components.
    @discardableResult
    static func unpack(archive: URL, into folder: URL, progress: (Double) -> Void = { _ in }) throws -> [String] {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let total = max(1, fileSize(archive))
        let h = try FileHandle(forReadingFrom: archive); defer { try? h.close() }
        guard try h.read(upToCount: magic.count) == magic else { throw Failure.badArchive }
        var done = magic.count
        var names: [String] = []
        let root = folder.standardizedFileURL.path
        while true {
            guard let l = try h.read(upToCount: 4), l.count == 4 else { throw Failure.badArchive }
            let plen = Int(readLE(l)); done += 4
            if plen == 0 { break }
            guard plen < 4096, let pd = try h.read(upToCount: plen), pd.count == plen, let path = String(data: pd, encoding: .utf8) else { throw Failure.badArchive }
            let comps = path.split(separator: "/", omittingEmptySubsequences: false)
            guard !path.hasPrefix("/"), !comps.contains(where: { $0.isEmpty || $0 == ".." || $0 == "." }) else { throw Failure.unsafePath(path) }
            guard let sd = try h.read(upToCount: 8), sd.count == 8 else { throw Failure.badArchive }
            var left = Int(readLE(sd)); done += plen + 8
            let dst = folder.appendingPathComponent(path)
            guard dst.standardizedFileURL.path.hasPrefix(root + "/") else { throw Failure.unsafePath(path) }
            try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
            fm.createFile(atPath: dst.path, contents: nil)
            let o = try FileHandle(forWritingTo: dst); defer { try? o.close() }
            while left > 0 {
                try Task.checkCancellation()
                guard let d = try h.read(upToCount: min(block, left)), !d.isEmpty else { throw Failure.badArchive }
                try o.write(contentsOf: d); left -= d.count; done += d.count
                progress(Double(done) / Double(total))
            }
            names.append(path)
        }
        return names
    }

    private static func le32(_ v: UInt32) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }
    private static func le64(_ v: UInt64) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }
    private static func readLE(_ d: Data) -> UInt64 { d.enumerated().reduce(0) { $0 | (UInt64($1.element) << (8 * UInt64($1.offset))) } }
}
