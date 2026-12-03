// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import SwiftData

/// Copies user-supplied game files into the library, detects the system and identifies the game.
@MainActor
enum Importer {
    struct Result {
        var added: [Game] = []; var duplicates = 0; var unsupported: [String] = []
        /// Why each unsupported or failed entry was not imported (names only; never leaves the device).
        var reasons: [(name: String, reason: String)] = []
        var cancelled = false
    }

    /// Detects the system from the extension and, for ambiguous formats, from the file header.
    nonisolated static func detectSystem(fileName: String, data: Data) -> GameSystem? {
        let ext = (fileName as NSString).pathExtension.lowercased()
        if ext == "gb" || ext == "gbc" {
            // CGB flag at 0x143: 0x80 = CGB-enhanced, 0xC0 = CGB-only.
            if data.count > 0x143, data[0x143] == 0x80 || data[0x143] == 0xC0 { return GameSystem.byID("gbc") }
            return GameSystem.byID(ext == "gbc" ? "gbc" : "gb")
        }
        return GameSystem.byExtension(ext)
    }

    /// CRC candidates for matching No-Intro DATs (copier/iNES headers stripped as well as the raw file).
    nonisolated static func crcCandidates(system: GameSystem, data: Data) -> [String] {
        var out = [CRC32.hex(data)]
        switch system.id {
        case "nes" where data.count > 16 && data.prefix(4) == Data([0x4E, 0x45, 0x53, 0x1A]): out.append(CRC32.hex(data.dropFirst(16)))
        case "snes" where data.count % 1024 == 512: out.append(CRC32.hex(data.dropFirst(512)))
        case "lynx" where data.count > 64 && data.prefix(4) == Data("LYNX".utf8): out.append(CRC32.hex(data.dropFirst(64)))
        case "atari7800" where data.count > 128 && data[1] == 0x41: out.append(CRC32.hex(data.dropFirst(128)))
        default: break
        }
        return out
    }

    /// Imports files and folders (recursively), zips, disc images, cue/bin pairs and multi-disc sets.
    /// Work is streamed and runs off the main actor; `progress` (optional) reports per-entry status and can cancel.
    static func importFiles(_ urls: [URL], into context: ModelContext, progress: ImportProgress? = nil) async -> Result {
        var result = Result()
        let cancel = progress?.cancelFlag ?? CancelFlag()
        let scoped = urls.filter { $0.startAccessingSecurityScopedResource() }
        defer { scoped.forEach { $0.stopAccessingSecurityScopedResource() }; ImportFiles.clearStaging() }
        let romExts = Set(GameSystem.importableExtensions)

        progress?.setPhase("Looking for games")
        let gathered = await Task.detached(priority: .userInitiated) {
            ImportFiles.gather(urls, romExtensions: romExts, cancel: cancel, onPhase: { p in Task { @MainActor in progress?.setPhase(p) } })
        }.value

        // Plan every root, then build one flat list of bundles.
        struct Job { var bundle: ImportPlanner.Bundle; var root: ImportFiles.Root }
        var jobs: [Job] = []
        var skipped: [(String, String)] = gathered.failures.map { ($0.name, $0.reason) }
        for root in gathered.roots {
            // Extensions shared with documents (.md = Mega Drive and Markdown): keep only files that look like game data.
            var rootFiles = root.files
            for rel in root.files where ImportPlanner.ambiguousExtensions.contains(ImportPlanner.ext(rel)) {
                let head = StreamHash.head(url: root.base.appendingPathComponent(rel), count: 0x200)
                if !ImportPlanner.looksLikeGameData(head) {
                    rootFiles.removeAll { $0 == rel }   // documents are not games: dropped quietly, not listed as failures
                }
            }
            let plan = await Task.detached {
                ImportPlanner.plan(files: rootFiles, romExtensions: romExts) { rel in
                    let u = root.base.appendingPathComponent(rel)
                    guard let d = try? Data(contentsOf: u, options: .mappedIfSafe), d.count < 4 << 20 else { return nil }
                    return String(data: d, encoding: .utf8) ?? String(data: d, encoding: .isoLatin1)
                }
            }.value
            jobs += plan.bundles.map { Job(bundle: $0, root: root) }
            skipped += plan.skipped.map { (ImportPlanner.base($0.path), $0.reason) }
        }
        progress?.plan(jobs.map { $0.bundle.title })
        for (n, r) in skipped { progress?.addSkipped(name: n, reason: r); result.unsupported.append(n); result.reasons.append((n, r)) }

        let existing = (try? context.fetch(FetchDescriptor<Game>())) ?? []
        var known = Set(existing.map(\.identityKey))
        for (i, job) in jobs.enumerated() {
            if cancel.isSet { result.cancelled = true; break }
            let b = job.bundle
            progress?.set(i, .working); progress?.setCurrent(b.title); progress?.setPhase("Importing")
            let prep = await Task.detached { prepare(b, root: job.root, cancel: cancel) }.value
            guard let prep else {
                if cancel.isSet { result.cancelled = true; break }
                progress?.set(i, .unsupported("Could not be identified or read")); result.unsupported.append(b.title); result.reasons.append((b.title, "Could not be identified or read")); continue
            }
            if prep.problem == nil, prep.system.info?.status == .planned {
                let why = "\(prep.system.name) is not playable in Parlor yet"
                progress?.set(i, .unsupported(why)); result.unsupported.append(b.title); result.reasons.append((b.title, why)); continue
            }
            if let reason = prep.problem {
                progress?.set(i, .unsupported(reason)); result.unsupported.append(b.title); result.reasons.append((b.title, reason)); continue
            }
            let key = (prep.sha1.isEmpty ? prep.crcs[0] : prep.sha1) + "|" + prep.system.id
            if known.contains(key) { result.duplicates += 1; progress?.set(i, .duplicate); continue }
            let id = UUID()
            do {
                let placed = try await Task.detached { try ImportFiles.place(b, root: job.root, id: id) }.value
                known.insert(key)
                let game = Game(title: TitleCleaner.fromFileName(b.title), systemID: prep.system.id, fileName: placed.fileName, crc32: prep.crcs[0], sizeBytes: placed.bytes)
                game.id = id
                game.sha1 = prep.sha1; game.romFolder = placed.folder; game.discCount = placed.discCount
                await identify(game, crcs: prep.crcs, download: true)
                context.insert(game)
                result.added.append(game)
                progress?.set(i, .added)
            } catch {
                let why = "Could not be copied: \(error.localizedDescription)"
                progress?.set(i, .failed(why)); result.unsupported.append(b.title); result.reasons.append((b.title, why))
            }
        }
        try? context.save()
        progress?.finish()
        return result
    }

    private struct Prepared: Sendable { var system: GameSystem; var crcs: [String]; var sha1: String; var problem: String? }

    private nonisolated static func prepare(_ b: ImportPlanner.Bundle, root: ImportFiles.Root, cancel: CancelFlag) -> Prepared? {
        let mainURL = root.base.appendingPathComponent(b.main)
        if b.kind == .rom {
            guard let (system, skip) = ImportFiles.detectROM(url: mainURL),
                  let h = StreamHash.hash(url: mainURL, skip: skip, isCancelled: { cancel.isSet }) else { return nil }
            return Prepared(system: system, crcs: [h.crc32] + (h.crc32Skipped.map { [$0] } ?? []), sha1: "", problem: nil)
        }
        // Disc: system from the registry by extension, refined by content for ambiguous images; identity from the first disc.
        let first = root.base.appendingPathComponent(b.discs.first ?? b.main)
        var imageURL = first
        var sha1 = "", crc = ""
        if ImportPlanner.ext(first.path) == "cue" {
            let text = (try? String(contentsOf: first, encoding: .utf8)) ?? ""
            if let ref = CueSheet.parse(text).resolve(in: b.files.map(ImportPlanner.base)).compactMap({ $0 }).first,
               let rel = b.files.first(where: { ImportPlanner.base($0) == ref }) { imageURL = root.base.appendingPathComponent(rel) }
        } else if ImportPlanner.ext(first.path) == "m3u" { imageURL = first }
        let ext = ImportPlanner.ext(imageURL.path)
        var systemID = GameSystem.byExtension(ImportPlanner.ext(b.main))?.id ?? GameSystem.byExtension(ext)?.id
        if ext == "chd" {
            guard let hdr = CHDHeader.parse(StreamHash.head(url: imageURL, count: 128)) else {
                return Prepared(system: GameSystem.byID("psx")!, crcs: [""], sha1: "", problem: "Not a valid CHD file")
            }
            if hdr.hasParent { return Prepared(system: GameSystem.byID(systemID ?? "psx")!, crcs: [""], sha1: "", problem: "This CHD needs its parent CHD file next to it") }
            sha1 = hdr.sha1
            crc = String(hdr.sha1.prefix(8)).uppercased()
        } else {
            if let s = ImportFiles.sniffDisc(url: imageURL), GameSystem.byID(s) != nil { systemID = s }
            guard let h = StreamHash.hash(url: imageURL, isCancelled: { cancel.isSet }) else { return nil }
            crc = h.crc32
        }
        guard let sid = systemID, let system = GameSystem.byID(sid) else { return nil }
        if b.discs.count > 1 { crc += String(format: "x%d", b.discs.count) }
        return Prepared(system: system, crcs: [crc], sha1: sha1, problem: nil)
    }

    /// Games, zips and folders dropped into the app's Documents folder (Files app, Finder file sharing) are imported.
    /// Loose files are then removed from the inbox; a dropped folder is removed only when everything in the run imported
    /// cleanly (added or already in the library), so nothing the app could not handle is ever deleted.
    static func importInbox(into context: ModelContext) async -> Result {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let items = (try? FileManager.default.contentsOfDirectory(at: docs, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        let accept = ImportFiles.wanted(Set(GameSystem.importableExtensions)).subtracting(["bin", "wav"])
        func isDir(_ u: URL) -> Bool { (try? u.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
        let candidates = items.filter { u in
            if isDir(u) { return u.lastPathComponent != "Inbox" }
            let e = u.pathExtension.lowercased()
            // A README.md in Documents is a document, not a Mega Drive game: never import it, never delete it.
            if ImportPlanner.ambiguousExtensions.contains(e) { return ImportPlanner.looksLikeGameData(StreamHash.head(url: u, count: 0x200)) }
            return accept.contains(e) || e == "zip"
        }
        guard !candidates.isEmpty else { return Result() }
        let r = await importFiles(candidates, into: context)
        if !r.cancelled {
            let clean = r.unsupported.isEmpty
            for u in candidates where !isDir(u) || clean { try? FileManager.default.removeItem(at: u) }
        }
        return r
    }

    /// One-time clean-up for libraries built before the sniffing existed: Markdown files that were imported as Mega Drive games.
    /// Removes only entries whose file is an `ambiguousExtensions` file that reads as a document (never anything else), and their copy in the library.
    @discardableResult
    static func purgeDocumentsImportedAsGames(from context: ModelContext) -> Int {
        let games = (try? context.fetch(FetchDescriptor<Game>())) ?? []
        var removed = 0
        for g in games where g.romFolder.isEmpty && ImportPlanner.ambiguousExtensions.contains((g.fileName as NSString).pathExtension.lowercased()) {
            guard let u = g.romURL, FileManager.default.fileExists(atPath: u.path),
                  !ImportPlanner.looksLikeGameData(StreamHash.head(url: u, count: 0x200)) else { continue }
            try? FileManager.default.removeItem(at: u)
            context.delete(g); removed += 1
        }
        if removed > 0 { try? context.save() }
        return removed
    }

    /// Fills metadata from the database when the CRC is known. Safe to call offline.
    static func identify(_ game: Game, crcs: [String]? = nil, download: Bool) async {
        guard let system = game.system else { return }
        let candidates = crcs ?? [game.crc32]
        for crc in candidates {
            if let e = await GameDatabase.shared.lookup(crc: crc, system: system, download: download) {
                game.databaseTitle = e.name
                game.region = e.region
                game.identified = true
                if game.title == TitleCleaner.fromFileName(game.romFolder.isEmpty ? game.fileName.dropFirst(9).description : (game.fileName as NSString).lastPathComponent) || game.title.isEmpty { game.title = TitleCleaner.displayTitle(e.name) }
                return
            }
        }
    }
}
