// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import SwiftData

/// Copies user-supplied game files into the library, detects the system and identifies the game.
@MainActor
enum Importer {
    struct Result { var added: [Game] = []; var duplicates = 0; var unsupported: [String] = [] }

    /// Detects the system from the extension and, for ambiguous formats, from the file header.
    static func detectSystem(fileName: String, data: Data) -> GameSystem? {
        let ext = (fileName as NSString).pathExtension.lowercased()
        if ext == "gb" || ext == "gbc" {
            // CGB flag at 0x143: 0x80 = CGB-enhanced, 0xC0 = CGB-only.
            if data.count > 0x143, data[0x143] == 0x80 || data[0x143] == 0xC0 { return GameSystem.byID("gbc") }
            return GameSystem.byID(ext == "gbc" ? "gbc" : "gb")
        }
        return GameSystem.byExtension(ext)
    }

    /// CRC candidates for matching No-Intro DATs (copier/iNES headers stripped as well as the raw file).
    static func crcCandidates(system: GameSystem, data: Data) -> [String] {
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

    static func importFiles(_ urls: [URL], into context: ModelContext) async -> Result {
        var result = Result()
        let existing = (try? context.fetch(FetchDescriptor<Game>())) ?? []
        var known = Set(existing.map { $0.crc32 + "|" + $0.systemID })
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { result.unsupported.append(url.lastPathComponent); continue }
            let name = url.lastPathComponent
            guard let system = detectSystem(fileName: name, data: data) else { result.unsupported.append(name); continue }
            let crcs = crcCandidates(system: system, data: data)
            let key = crcs[0] + "|" + system.id
            if known.contains(key) { result.duplicates += 1; continue }
            known.insert(key)

            let id = UUID()
            let stored = "\(id.uuidString.prefix(8))-\(name)"
            do { try data.write(to: LibraryPaths.roms.appendingPathComponent(stored), options: .atomic) } catch { result.unsupported.append(name); continue }
            let game = Game(title: TitleCleaner.fromFileName(name), systemID: system.id, fileName: stored, crc32: crcs[0], sizeBytes: data.count)
            game.id = id
            await identify(game, crcs: crcs, download: true)
            context.insert(game)
            result.added.append(game)
        }
        try? context.save()
        return result
    }

    /// Games dropped into the app's Documents folder (Files app, Finder file sharing) are imported and moved into the library.
    static func importInbox(into context: ModelContext) async -> Result {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let items = (try? FileManager.default.contentsOfDirectory(at: docs, includingPropertiesForKeys: [.isRegularFileKey])) ?? []
        let candidates = items.filter { GameSystem.byExtension($0.pathExtension) != nil }
        guard !candidates.isEmpty else { return Result() }
        let r = await importFiles(candidates, into: context)
        for u in candidates { try? FileManager.default.removeItem(at: u) }
        return r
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
                if game.title == TitleCleaner.fromFileName(game.fileName.dropFirst(9).description) || game.title.isEmpty { game.title = TitleCleaner.displayTitle(e.name) }
                return
            }
        }
    }

    /// First-run content: the bundled original game and a freely licensed homebrew (see THIRD_PARTY_NOTICES.md).
    static func seedDemoContent(into context: ModelContext) {
        let existing = (try? context.fetch(FetchDescriptor<Game>())) ?? []
        if existing.contains(where: { $0.systemID == "parlor" }) { return }
        let bash = Game(title: "Bumper Bash", systemID: "parlor", fileName: "")
        bash.publisher = "The Parlor project"; bash.genre = "Party"; bash.releaseYear = 2026
        bash.notes = "Original 2-4 player couch game. Shove your friends off the ice."
        context.insert(bash)
        if let url = Bundle.main.url(forResource: "tobutobugirl", withExtension: "gb"), let data = try? Data(contentsOf: url) {
            let stored = "demo-tobutobugirl.gb"
            try? data.write(to: LibraryPaths.roms.appendingPathComponent(stored), options: .atomic)
            let g = Game(title: "Tobu Tobu Girl", systemID: "gb", fileName: stored, crc32: CRC32.hex(data), sizeBytes: data.count)
            g.publisher = "Tangram Games"; g.genre = "Platformer"; g.releaseYear = 2017
            g.notes = "Free homebrew by Simon Larsen. MIT code, CC BY 4.0 art and music."
            context.insert(g)
        }
        try? context.save()
    }
}
