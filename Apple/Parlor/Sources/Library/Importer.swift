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
        // A Flash movie is known by its signature, not its extension: a .swf that is not one is not imported, and a movie
        // that lost its extension (renamed in a zip, say) is still found by the same signature when the extension is .swf-less.
        if ext == "swf" { return FlashFormat.isMovie(head: data) ? GameSystem.byID("flash") : nil }
        // Plain .bin is a Mega Drive cartridge dump when it carries the "SEGA" header at 0x100 (it is otherwise a CD track).
        if ext == "bin" { return ImportPlanner.looksLikeMegaDriveCartridge(data) ? GameSystem.byID("genesis") : nil }
        return GameSystem.byExtension(ext)
    }

    /// CRC candidates for matching No-Intro DATs (copier/iNES/SMD/N64 byte-order variants normalised as well as the raw file).
    nonisolated static func crcCandidates(system: GameSystem, data: Data) -> [String] {
        ROMHasher.digests(system: system.id, data: data).map(\.crc32)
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
                ImportPlanner.plan(files: rootFiles, romExtensions: romExts, readText: { rel in
                    let u = root.base.appendingPathComponent(rel)
                    guard let d = try? Data(contentsOf: u, options: .mappedIfSafe), d.count < 4 << 20 else { return nil }
                    return String(data: d, encoding: .utf8) ?? String(data: d, encoding: .isoLatin1)
                }, isCartridge: { rel in
                    ImportPlanner.looksLikeMegaDriveCartridge(StreamHash.head(url: root.base.appendingPathComponent(rel), count: 0x200))
                })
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
                await identify(game, fingerprint: prep.fingerprint, download: true)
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

    private struct Prepared: Sendable { var system: GameSystem; var crcs: [String]; var sha1: String; var fingerprint: Fingerprint; var problem: String? }

    /// What identifies a game's content: hashes of the clean dump, a disc serial, and the original file name.
    struct Fingerprint: Sendable {
        var digests: [ROMHasher.Digest] = []
        var serial: String?
        var fileName: String = ""
    }

    private nonisolated static func prepare(_ b: ImportPlanner.Bundle, root: ImportFiles.Root, cancel: CancelFlag) -> Prepared? {
        let mainURL = root.base.appendingPathComponent(b.main)
        if b.kind == .rom {
            guard let (system, _) = ImportFiles.detectROM(url: mainURL),
                  let digests = ROMHasher.digests(system: system.id, url: mainURL, isCancelled: { cancel.isSet }), !digests.isEmpty else { return nil }
            return Prepared(system: system, crcs: digests.map(\.crc32), sha1: "", fingerprint: Fingerprint(digests: digests, serial: nil, fileName: ImportPlanner.base(b.main)), problem: nil)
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
        var serial: String?
        let hint = b.title
        if ext == "chd" {
            guard let hdr = CHDHeader.parse(StreamHash.head(url: imageURL, count: 128)) else {
                return Prepared(system: GameSystem.byID("psx")!, crcs: [""], sha1: "", fingerprint: Fingerprint(fileName: hint), problem: "Not a valid CHD file")
            }
            if hdr.hasParent { return Prepared(system: GameSystem.byID(systemID ?? "psx")!, crcs: [""], sha1: "", fingerprint: Fingerprint(fileName: hint), problem: "This CHD needs its parent CHD file next to it") }
            sha1 = hdr.sha1
            crc = String(hdr.sha1.prefix(8)).uppercased()   // identity only: a CHD's SHA-1 is not a database hash, so these discs match by name
        } else {
            if let s = ImportFiles.sniffDisc(url: imageURL), GameSystem.byID(s) != nil { systemID = s }
            guard let h = StreamHash.hash(url: imageURL, isCancelled: { cancel.isSet }) else { return nil }
            crc = h.crc32
            if systemID == "psx" { serial = DiscSerial.playStationSerial(url: imageURL) }
        }
        guard let sid = systemID, let system = GameSystem.byID(sid) else { return nil }
        let hashes = ext == "chd" ? [] : [ROMHasher.Digest(crc32: crc, sha1: "")]
        if b.discs.count > 1 { crc += String(format: "x%d", b.discs.count) }
        return Prepared(system: system, crcs: [crc], sha1: sha1, fingerprint: Fingerprint(digests: hashes, serial: serial, fileName: hint), problem: nil)
    }

    /// Games, zips and folders dropped into the app's Documents folder (Files app, Finder file sharing) are imported.
    /// Loose files are then removed from the inbox; a dropped folder is removed only when everything in the run imported
    /// cleanly (added or already in the library), so nothing the app could not handle is ever deleted.
    static func importInbox(into context: ModelContext) async -> Result {
        #if DEBUG && os(macOS)
        // Unsandboxed debug builds see the developer's real ~/Documents: never sweep (and delete from) it.
        if ProcessInfo.processInfo.environment["PARLOR_ALLOW_INBOX"] == nil { return Result() }
        #endif
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let items = (try? FileManager.default.contentsOfDirectory(at: docs, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        let accept = ImportFiles.wanted(Set(GameSystem.importableExtensions)).subtracting(["bin", "wav"])
        func isDir(_ u: URL) -> Bool { (try? u.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
        let candidates = items.filter { u in
            if isDir(u) { return u.lastPathComponent != "Inbox" }
            let e = u.pathExtension.lowercased()
            // A README.md in Documents is a document, not a Mega Drive game: never import it, never delete it.
            if ImportPlanner.ambiguousExtensions.contains(e) { return ImportPlanner.looksLikeGameData(StreamHash.head(url: u, count: 0x200)) }
            if e == "bin" { return ImportPlanner.looksLikeMegaDriveCartridge(StreamHash.head(url: u, count: 0x200)) }   // a Mega Drive dump, not a CD track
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

    /// Result of one identification attempt, with the reason a game stayed unidentified.
    struct IdentifyOutcome: Sendable, Equatable {
        enum Kind: Sendable, Equatable { case matched(String), notInDatabase, databaseUnavailable(String), fileUnreadable, bundled, userChosen }
        var kind: Kind
        var isMatch: Bool { if case .matched = kind { return true }; return false }
        var reason: String {
            switch kind {
            case .matched(let how): "Matched by \(how)"
            case .notInDatabase: "Not in the game database (homebrew, hacks and bad dumps are not listed)"
            case .databaseUnavailable(let m): m
            case .fileUnreadable: "The game file is missing or unreadable"
            case .bundled: "Bundled homebrew carries its own details"
            case .userChosen: "You set this game's details yourself"
            }
        }
    }

    /// The fingerprint of a game already in the library. Cartridges are re-hashed from the stored file (so header and
    /// byte-order variants are honoured); discs reuse the CRC stored at import plus the disc serial and name.
    nonisolated static func fingerprint(systemID: String, url: URL?, isDisc: Bool, storedCRC: String, fileName: String) -> Fingerprint? {
        guard let url, FileManager.default.fileExists(atPath: url.path) else { return nil }
        if !isDisc {
            guard let d = ROMHasher.digests(system: systemID, url: url), !d.isEmpty else { return nil }
            return Fingerprint(digests: d, serial: nil, fileName: fileName)
        }
        var image = url
        let dir = url.deletingLastPathComponent()
        switch ImportPlanner.ext(url.path) {
        case "cue":
            if let text = try? String(contentsOf: url, encoding: .utf8), let f = CueSheet.parse(text).referencedFiles.first { image = dir.appendingPathComponent((f as NSString).lastPathComponent) }
        case "m3u":
            if let text = try? String(contentsOf: url, encoding: .utf8), let f = DiscSet.parseM3U(text).first { image = dir.appendingPathComponent((f as NSString).lastPathComponent) }
        default: break
        }
        let hex = String(storedCRC.prefix(8))
        let isChd = ImportPlanner.ext(image.path) == "chd"
        let hashes = !isChd && hex.count == 8 && hex.allSatisfy(\.isHexDigit) ? [ROMHasher.Digest(crc32: hex.uppercased(), sha1: "")] : []
        let serial = systemID == "psx" && !isChd ? DiscSerial.playStationSerial(url: image) : nil
        return Fingerprint(digests: hashes, serial: serial, fileName: fileName)
    }

    /// The name the file had before it was copied into the library ("<8 hex>-" prefix removed).
    static func originalName(of game: Game) -> String {
        let n = game.romFolder.isEmpty ? (game.fileName as NSString).lastPathComponent : game.romFolder
        return n.count > 9 && n[n.index(n.startIndex, offsetBy: 8)] == "-" ? String(n.dropFirst(9)) : n
    }

    /// Fills metadata from the database: by SHA-1 / CRC-32 of the clean dump, then disc serial, then file name.
    /// Safe to call offline (`download: false` uses cached lists only). Says why a game could not be identified.
    @discardableResult
    static func identify(_ game: Game, crcs: [String]? = nil, fingerprint given: Fingerprint? = nil, download: Bool) async -> IdentifyOutcome {
        guard let system = game.system else { return IdentifyOutcome(kind: .databaseUnavailable("Unknown system")) }
        if !game.starterID.isEmpty { return IdentifyOutcome(kind: .bundled) }
        if system.id == "flash" { return IdentifyOutcome(kind: .notInDatabase) }   // no database lists Flash movies: never ask the network
        if game.identityPinned { return IdentifyOutcome(kind: .userChosen) }
        var fp = given
        if fp == nil {
            let sysID = system.id, url = game.romURL, disc = !game.romFolder.isEmpty || game.discCount > 0 || ImportPlanner.discExtensions.contains(ImportPlanner.ext(game.fileName))
            let crc = game.crc32, name = originalName(of: game)
            fp = await Task.detached(priority: .utility) { fingerprint(systemID: sysID, url: url, isDisc: disc, storedCRC: crc, fileName: name) }.value
        }
        guard let fp else { return IdentifyOutcome(kind: .fileUnreadable) }
        let q = GameDatabase.Query(digests: fp.digests, crcs: crcs ?? [game.crc32], serial: fp.serial, fileName: fp.fileName)
        switch await GameDatabase.shared.lookup(q, system: system, download: download) {
        case .failure(let f): return IdentifyOutcome(kind: .databaseUnavailable(f.description))
        case .success(nil): return IdentifyOutcome(kind: .notInDatabase)
        case .success(.some(let m)):
            GameIdentity.apply(m.entry, to: game, pin: false, keepManualTitle: true)
            return IdentifyOutcome(kind: .matched(m.method.rawValue))
        }
    }
}
