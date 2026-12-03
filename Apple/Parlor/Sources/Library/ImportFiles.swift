// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Disk work for the importer: gathering files from folders and zips, hashing, and placing files in the library.
/// All of it is nonisolated and streams (1 MiB chunks), so it can run off the main actor.
enum ImportFiles {
    struct Root: Sendable {
        var base: URL
        var files: [String]
        /// Files already live in app-owned staging: move them instead of copying.
        var isStaging: Bool
    }
    struct Gathered: Sendable { var roots: [Root] = []; var failures: [(name: String, reason: String)] = [] }

    static var staging: URL { LibraryPaths.dir("Staging") }
    static func clearStaging() { try? FileManager.default.removeItem(at: staging) }

    /// Extensions worth pulling out of a zip.
    static func wanted(_ romExtensions: Set<String>) -> Set<String> {
        romExtensions.union(ImportPlanner.discExtensions).union(["bin", "wav"])
    }

    static func gather(_ urls: [URL], romExtensions: Set<String>, cancel: CancelFlag, onPhase: @Sendable (String) -> Void) -> Gathered {
        var out = Gathered()
        let fm = FileManager.default
        var loose: [String: (URL, [String])] = [:]
        var zips: [(URL, name: String)] = []
        for url in urls {
            if cancel.isSet { return out }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { out.failures.append((url.lastPathComponent, "Could not be read")); continue }
            if isDir.boolValue {
                var rels: [String] = []
                let base = url.standardizedFileURL
                if let en = fm.enumerator(at: base, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) {
                    for case let f as URL in en {
                        if cancel.isSet { return out }
                        guard (try? f.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
                        let rel = String(f.standardizedFileURL.path.dropFirst(base.path.count + 1))
                        if ImportPlanner.ext(rel) == "zip" { zips.append((f, rel)) } else { rels.append(rel) }
                    }
                }
                out.roots.append(Root(base: base, files: rels, isStaging: false))
            } else if url.pathExtension.lowercased() == "zip" {
                zips.append((url, url.lastPathComponent))
            } else {
                let parent = url.deletingLastPathComponent().standardizedFileURL
                loose[parent.path, default: (parent, [])].1.append(url.lastPathComponent)
            }
        }
        for (_, v) in loose { out.roots.append(Root(base: v.0, files: v.1, isStaging: false)) }
        let want = wanted(romExtensions)
        for (zip, name) in zips {
            if cancel.isSet { return out }
            onPhase("Unpacking \(zip.lastPathComponent)")
            do {
                let r = try ZipReader(url: zip)
                let dest = staging.appendingPathComponent(UUID().uuidString, isDirectory: true)
                try fm.createDirectory(at: dest, withIntermediateDirectories: true)
                var rels: [String] = []
                var total: UInt64 = 0
                for e in r.entries where !e.isDirectory {
                    guard let rel = ZipReader.safeRelativePath(e.name), !rel.hasPrefix("__MACOSX/"), want.contains(ImportPlanner.ext(rel)) else { continue }
                    total += e.size
                    if total > r.limits.maxTotalBytes { throw ZipReader.Failure.tooLarge(name) }
                    try r.extract(e, to: dest, isCancelled: { cancel.isSet })
                    rels.append(rel)
                }
                if rels.isEmpty { try? fm.removeItem(at: dest); out.failures.append((name, "The archive has nothing Parlor can play")) }
                else { out.roots.append(Root(base: dest, files: rels, isStaging: true)) }
            } catch ZipReader.Failure.cancelled { return out }
            catch { out.failures.append((name, describe(error))) }
        }
        return out
    }

    static func describe(_ e: Error) -> String {
        guard let z = e as? ZipReader.Failure else { return e.localizedDescription }
        switch z {
        case .notAZip: return "Not a readable zip file"
        case .unsupportedMethod(let m): return "Zip compression method \(m) is not supported (re-zip with Deflate or Store)"
        case .encrypted: return "Password-protected zip"
        case .tooLarge: return "Too large to unpack safely"
        case .bomb: return "Rejected: the archive expands far more than it should"
        case .unsafePath: return "Rejected: the archive tries to write outside its folder"
        case .crcMismatch: return "Damaged zip (checksum mismatch)"
        case .tooManyEntries: return "Too many files in the archive"
        case .truncated, .corrupt: return "Damaged zip"
        case .cancelled: return "Stopped"
        case .io(let m): return m
        }
    }

    // MARK: identification

    /// Header-aware system detection for single-file ROMs (reads at most 512 bytes).
    static func detectROM(url: URL) -> (system: GameSystem, skip: Int)? {
        let head = StreamHash.head(url: url, count: 0x200)
        guard let system = Importer.detectSystem(fileName: url.lastPathComponent, data: head) else { return nil }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        var skip = 0
        switch system.id {
        case "nes" where head.count >= 16 && head.prefix(4) == Data([0x4E, 0x45, 0x53, 0x1A]): skip = 16
        case "snes" where size % 1024 == 512: skip = 512
        case "lynx" where head.count >= 64 && head.prefix(4) == Data("LYNX".utf8): skip = 64
        case "atari7800" where head.count >= 128 && head[1] == 0x41: skip = 128
        default: break
        }
        return (system, skip)
    }

    /// Disc system from content when the extension is ambiguous (.iso, .img, .cue/.bin, .chd stays on the registry answer).
    static func sniffDisc(url: URL) -> String? {
        let head = StreamHash.head(url: url, count: 0x9400)
        if head.prefix(4) == Data([0x00, 0x50, 0x42, 0x50]) { return sniffPBP(url: url, head: head) }
        func has(_ s: String) -> Bool { head.range(of: Data(s.utf8)) != nil }
        if has("PSP GAME") { return "psp" }
        if has("SEGA SEGASATURN") { return "saturn" }
        if has("SEGADISCSYSTEM") { return "segacd" }
        if has("PLAYSTATION") { return "psx" }
        return nil
    }

    /// `.pbp` is shared by PlayStation eboots (a PSISOIMG / PSTITLEIMG disc image in the DATA.PSAR section) and PSP
    /// homebrew / game eboots (a PSP program, no PS1 disc image). Reads the PBP header (offset 0x24 = DATA.PSAR).
    static func sniffPBP(url: URL, head: Data) -> String? {
        guard head.count >= 0x28 else { return nil }
        let psar = head.subdata(in: 0x24..<0x28).withUnsafeBytes { Int($0.loadUnaligned(as: UInt32.self).littleEndian) }
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        let size = Int((try? fh.seekToEnd()) ?? 0)
        guard psar > 0, psar + 16 <= size else { return "psp" }
        try? fh.seek(toOffset: UInt64(psar))
        let tag = (try? fh.read(upToCount: 16)) ?? Data()
        return tag.starts(with: Data("PSISOIMG".utf8)) || tag.starts(with: Data("PSTITLEIMG".utf8)) ? "psx" : "psp"
    }

    // MARK: placement

    static func uniqueName(_ name: String, in used: inout Set<String>) -> String {
        var n = name, i = 2
        while used.contains(n.lowercased()) {
            n = ((name as NSString).deletingPathExtension) + " \(i)." + (name as NSString).pathExtension; i += 1
        }
        used.insert(n.lowercased())
        return n
    }

    static func sanitize(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|\0").union(.controlCharacters)
        let t = s.components(separatedBy: bad).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return String(t.prefix(80))
    }

    private static func put(_ src: URL, _ dst: URL, move: Bool) throws {
        if move { try FileManager.default.moveItem(at: src, to: dst) } else { try FileManager.default.copyItem(at: src, to: dst) }
    }

    struct Placed: Sendable { var fileName: String; var folder: String; var discCount: Int; var bytes: Int }

    /// Puts a bundle into the library. ROMs become `<id>-<name>`; discs get their own folder with a repaired cue and an m3u when needed.
    static func place(_ b: ImportPlanner.Bundle, root: Root, id: UUID) throws -> Placed {
        let prefix = String(id.uuidString.prefix(8))
        let roms = LibraryPaths.roms
        func size(_ u: URL) -> Int { (try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0 }
        if b.kind == .rom {
            let src = root.base.appendingPathComponent(b.main)
            let stored = "\(prefix)-\(ImportPlanner.base(b.main))"
            let dst = roms.appendingPathComponent(stored)
            do { try put(src, dst, move: root.isStaging) } catch { try? FileManager.default.removeItem(at: dst); throw error }
            return Placed(fileName: stored, folder: "", discCount: 0, bytes: size(dst))
        }
        let folder = "\(prefix)-\(sanitize(b.title))"
        let dir = roms.appendingPathComponent(folder, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var ok = false
        defer { if !ok { try? FileManager.default.removeItem(at: dir) } }
        var used = Set<String>(), rename: [String: String] = [:]
        var bytes = 0
        for rel in b.files {
            let n = uniqueName(ImportPlanner.base(rel), in: &used)
            rename[rel] = n
            try put(root.base.appendingPathComponent(rel), dir.appendingPathComponent(n), move: root.isStaging)
            bytes += size(dir.appendingPathComponent(n))
        }
        let names = Array(rename.values)
        for (rel, n) in rename where ImportPlanner.ext(rel) == "cue" {
            let u = dir.appendingPathComponent(n)
            guard let text = (try? String(contentsOf: u, encoding: .utf8)) ?? (try? String(contentsOf: u, encoding: .isoLatin1)) else { continue }
            let sheet = CueSheet.parse(text)
            let res = sheet.resolve(in: names)
            if res != sheet.referencedFiles.map({ Optional($0) }) { try sheet.rewritten(text, using: res).write(to: u, atomically: true, encoding: .utf8) }
        }
        var main = rename[b.main] ?? ImportPlanner.base(b.main)
        let discNames = b.discs.compactMap { rename[$0] }
        if b.generatePlaylist {
            main = "\(sanitize(b.title)).m3u"
            try DiscSet.makeM3U(discNames).write(to: dir.appendingPathComponent(main), atomically: true, encoding: .utf8)
        } else if ImportPlanner.ext(b.main) == "m3u" {
            let u = dir.appendingPathComponent(main)
            let listed = DiscSet.parseM3U((try? String(contentsOf: u, encoding: .utf8)) ?? "")
            try DiscSet.makeM3U(listed.map { (($0 as NSString).lastPathComponent) }).write(to: u, atomically: true, encoding: .utf8)
        }
        ok = true
        return Placed(fileName: "\(folder)/\(main)", folder: folder, discCount: max(1, b.discs.count), bytes: bytes)
    }
}
