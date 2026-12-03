// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Turns a flat list of files (paths relative to one root) into library entries: single ROMs, single discs,
/// and multi-disc sets. Pure logic over names, so it is unit-tested without touching the disk.
enum ImportPlanner {
    struct Bundle: Equatable, Sendable {
        enum Kind: Equatable, Sendable { case rom, disc }
        var kind: Kind
        var title: String
        /// File the core is given (the ROM, the .cue/.chd/.iso/.pbp, or the .m3u).
        var main: String
        /// Everything that belongs to the entry (relative paths), including `main` unless the playlist is generated.
        var files: [String]
        /// Disc images in play order (empty for ROMs). More than one means a playlist is used.
        var discs: [String] = []
        /// True when `main` does not exist yet and must be written as a playlist of `discs`.
        var generatePlaylist = false
    }
    struct Skipped: Equatable, Sendable { var path: String; var reason: String }
    struct Plan: Equatable, Sendable { var bundles: [Bundle] = []; var skipped: [Skipped] = [] }

    static let discExtensions: Set<String> = ["cue", "chd", "iso", "img", "pbp", "m3u", "cso"]
    /// Files that ride along with discs or are harmless clutter in a backup folder; never reported as unsupported.
    static let ignorable: Set<String> = ["txt", "nfo", "jpg", "jpeg", "png", "gif", "sub", "sbi", "ccd", "mds", "mdf", "xml", "dat", "db", "ini", "pdf", "md5", "sha1", "sfv", "log", "ds_store", "url", "html", "htm", "lnk", "m3u8", "srm", "sav", "state", "ips", "bps", "ups"]
    private static let trackExts: Set<String> = ["bin", "img", "iso", "wav", "ape", "flac", "mp3", "ogg", "raw"]

    /// Extensions that real games share with ordinary documents (`.md` is both Mega Drive and Markdown).
    static let ambiguousExtensions: Set<String> = ["md"]

    /// Whether the first bytes of a file with an `ambiguousExtensions` extension look like game data rather than a text document.
    /// Mega Drive: "SEGA" at 0x100 (or an interleaved .smd header). Otherwise anything that reads as plain text is not a game.
    static func looksLikeGameData(_ head: Data) -> Bool {
        let b = [UInt8](head)
        func sega(at o: Int) -> Bool { b.count >= o + 4 && Array(b[o..<o + 4]) == Array("SEGA".utf8) }
        if sega(at: 0x100) || sega(at: 0x101) { return true }
        if b.count >= 10, b[8] == 0xAA, b[9] == 0xBB { return true }
        guard !b.isEmpty else { return false }
        if b.contains(0) { return b.count >= 0x104 }   // binary but no console header: a headerless homebrew; accept
        let text = b.filter { $0 == 9 || $0 == 10 || $0 == 13 || ($0 >= 32 && $0 < 127) || $0 >= 0xC2 }.count
        return Double(text) / Double(b.count) < 0.9   // mostly printable = a document
    }

    /// A Mega Drive cartridge dump: "SEGA" at 0x100 (Mega Drive / Genesis headers). 32X and Sega CD images are not these.
    static func looksLikeMegaDriveCartridge(_ head: Data) -> Bool {
        let b = [UInt8](head)
        guard b.count >= 0x110, Array(b[0x100..<0x104]) == Array("SEGA".utf8) else { return false }
        return Array(b[0x100..<0x108]) != Array("SEGA 32X".utf8)
    }

    static func ext(_ p: String) -> String { (p as NSString).pathExtension.lowercased() }
    static func base(_ p: String) -> String { (p as NSString).lastPathComponent }
    static func dir(_ p: String) -> String { (p as NSString).deletingLastPathComponent }

    /// - Parameters:
    ///   - files: relative paths of regular files.
    ///   - romExtensions: extensions the systems registry accepts for single-file content.
    ///   - readText: returns the text of a relative path (for .cue and .m3u); nil if unreadable.
    ///   - isCartridge: for a stray `.bin` (no cue sheet), whether it is a cartridge dump (Mega Drive) rather than a CD track.
    static func plan(files: [String], romExtensions: Set<String>, readText: (String) -> String?, isCartridge: (String) -> Bool = { _ in false }) -> Plan {
        var plan = Plan()
        var byDir: [String: [String]] = [:]
        for f in files where !base(f).hasPrefix("._") && !f.hasPrefix("__MACOSX/") { byDir[dir(f), default: []].append(f) }
        for d in byDir.keys.sorted() { planDirectory(byDir[d]!.sorted(), romExtensions: romExtensions, readText: readText, isCartridge: isCartridge, into: &plan) }
        return plan
    }

    private static func planDirectory(_ files: [String], romExtensions: Set<String>, readText: (String) -> String?, isCartridge: (String) -> Bool, into plan: inout Plan) {
        var consumed = Set<String>()
        let names = files.map(base)
        func path(_ name: String) -> String? { files.first { base($0).lowercased() == name.lowercased() } }

        func resolve(_ ref: String) -> String? {
            let n = ref.replacingOccurrences(of: "\\", with: "/")
            return path((n as NSString).lastPathComponent)
        }

        // 1. Playlists the user already has.
        for m3u in files where ext(m3u) == "m3u" {
            guard let text = readText(m3u) else { plan.skipped.append(.init(path: m3u, reason: "Could not read the playlist")); consumed.insert(m3u); continue }
            let listed = DiscSet.parseM3U(text)
            var discs: [String] = [], members: [String] = [m3u], missing: [String] = []
            for item in listed {
                guard let p = resolve(item) else { missing.append(item); continue }
                discs.append(p); members.append(p)
                if ext(p) == "cue", let t = readText(p) {
                    let sheet = CueSheet.parse(t)
                    for (i, r) in sheet.resolve(in: names).enumerated() { if let r, let rp = path(r) { members.append(rp) } else { _ = i } }
                }
            }
            consumed.insert(m3u)
            guard !discs.isEmpty else { plan.skipped.append(.init(path: m3u, reason: "The playlist lists no files that are present")); continue }
            if !missing.isEmpty { plan.skipped.append(.init(path: m3u, reason: "Playlist entry missing: \(missing[0])")); members.forEach { consumed.insert($0) }; continue }
            members.forEach { consumed.insert($0) }
            let title = (base(m3u) as NSString).deletingPathExtension
            plan.bundles.append(Bundle(kind: .disc, title: title, main: m3u, files: Array(NSOrderedSet(array: members)) as! [String], discs: discs))
        }

        // 2. Cue sheets (each one disc), then group "(Disc N)" sets.
        var cueDiscs: [(cue: String, files: [String])] = []
        for cue in files where ext(cue) == "cue" && !consumed.contains(cue) {
            guard let text = readText(cue) else { plan.skipped.append(.init(path: cue, reason: "Could not read the cue sheet")); consumed.insert(cue); continue }
            let sheet = CueSheet.parse(text)
            let resolved = sheet.resolve(in: names)
            if sheet.entries.isEmpty { plan.skipped.append(.init(path: cue, reason: "The cue sheet has no FILE entries")); consumed.insert(cue); continue }
            if resolved.contains(where: { $0 == nil }) {
                plan.skipped.append(.init(path: cue, reason: "The cue sheet points to a file that is not there")); consumed.insert(cue)
                resolved.compactMap { $0 }.compactMap(path).forEach { consumed.insert($0) }; continue
            }
            let members = resolved.compactMap { $0 }.compactMap(path)
            consumed.insert(cue); members.forEach { consumed.insert($0) }
            cueDiscs.append((cue, [cue] + members))
        }
        func addDiscs(_ items: [(main: String, files: [String])]) {
            let grouped = DiscSet.group(items.map { base($0.main) })
            let byBase = Dictionary(items.map { (base($0.main), $0) }, uniquingKeysWith: { a, _ in a })
            for set in grouped.sets {
                let parts = set.files.compactMap { byBase[$0] }
                let title = set.base
                plan.bundles.append(Bundle(kind: .disc, title: title, main: "\(title).m3u", files: parts.flatMap(\.files), discs: parts.map(\.main), generatePlaylist: true))
            }
            for s in grouped.singles {
                guard let it = byBase[s] else { continue }
                plan.bundles.append(Bundle(kind: .disc, title: (s as NSString).deletingPathExtension, main: it.main, files: it.files, discs: [it.main]))
            }
        }
        addDiscs(cueDiscs.map { ($0.cue, $0.files) })

        // 3. Single-file disc images and PBP/CHD.
        let images = files.filter { !consumed.contains($0) && ["chd", "iso", "img", "pbp", "cso"].contains(ext($0)) && !(ext($0) == "img" && sibling(withExt: "cue", of: $0, in: files)) }
        images.forEach { consumed.insert($0) }
        addDiscs(images.map { ($0, [$0]) })

        // 4. Everything else.
        for f in files where !consumed.contains(f) {
            let e = ext(f)
            if romExtensions.contains(e) || (e == "bin" && isCartridge(f)) {
                plan.bundles.append(Bundle(kind: .rom, title: (base(f) as NSString).deletingPathExtension, main: f, files: [f]))
            } else if trackExts.contains(e) || ignorable.contains(e) || e.isEmpty {
                if e == "bin" || e == "wav" { plan.skipped.append(.init(path: f, reason: "No .cue sheet found for this track")) }
            } else {
                plan.skipped.append(.init(path: f, reason: "Not a format Parlor plays (.\(e))"))
            }
        }
    }

    private static func sibling(withExt e: String, of f: String, in files: [String]) -> Bool {
        let stem = (f as NSString).deletingPathExtension.lowercased()
        return files.contains { ext($0) == e && ($0 as NSString).deletingPathExtension.lowercased() == stem }
    }
}
