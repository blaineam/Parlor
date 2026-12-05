// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import SwiftData

/// One library entry. Every property has a default so the schema stays CloudKit-compatible for the sync phase.
@Model
final class Game {
    var id: UUID = UUID()
    var title: String = ""
    var systemID: String = ""
    /// File name inside LibraryPaths.roms (empty for no-content originals).
    var fileName: String = ""
    var crc32: String = ""
    var sizeBytes: Int = 0
    var addedAt: Date = Date()
    var lastPlayedAt: Date?
    var playSeconds: Double = 0
    var isFavorite: Bool = false
    var releaseYear: Int?
    var publisher: String = ""
    var genre: String = ""
    var notes: String = ""
    var region: String = ""
    /// Title as identified from the database (so edits can be reverted).
    var databaseTitle: String = ""
    var identified: Bool = false
    /// File name inside LibraryPaths.covers.
    var coverFileName: String = ""
    /// The player chose this cover (or the game's own screenshot): automatic artwork never replaces it.
    var coverIsCustom: Bool = false
    /// The chosen cover's bytes (a small JPEG/PNG), so the choice syncs with the library row and any device can write the file again.
    @Attribute(.externalStorage) var customCoverData: Data?
    /// A scan of the real cartridge or disc (a small PNG, at most 512 px), fetched only when the player turns on "Real cartridge and disc art".
    /// Syncs with the library row like a chosen cover; empty = draw the generated label.
    @Attribute(.externalStorage) var mediaScanData: Data?
    /// When a lookup found no scan for this game; other devices skip it for a month (the lookup is rate-limited).
    var mediaScanMissAt: Date?
    /// The player picked the details by hand (an Identify choice, or "Not in the list"): automatic identification leaves them alone.
    var identityPinned: Bool = false
    /// Preferred core id, empty = system default. Always set for native (no-content) Parlor games.
    var coreOverride: String = ""
    /// Shelf the game belongs to ("arcade" = Parlor Arcade). A collection, never a system.
    var collection: String = ""
    /// Starter pack entry id, empty for games the player added.
    var starterID: String = ""
    var license: String = ""
    var credit: String = ""
    var sourceURL: String = ""
    /// SHA-1 of the decoded content for CHD discs (read from the container header), empty otherwise.
    var sha1: String = ""
    /// Folder under LibraryPaths.roms holding a disc game's files (empty for single-file games).
    var romFolder: String = ""
    /// Number of discs (0 or 1 = single disc). More than one means `fileName` is an .m3u playlist.
    var discCount: Int = 0

    init(title: String, systemID: String, fileName: String, crc32: String = "", sizeBytes: Int = 0) {
        self.title = title
        self.systemID = systemID
        self.fileName = fileName
        self.crc32 = crc32
        self.sizeBytes = sizeBytes
    }

    var system: GameSystem? { GameSystem.byID(systemID) }
    var isNative: Bool { NativeRuntime.isNative(systemID) }
    var isArcade: Bool { collection == GameCollection.arcade }
    /// Short label for covers and chips: the real system, or "Arcade" for native Parlor games.
    var systemShort: String { isNative ? "Arcade" : (system?.short ?? "") }
    var systemName: String { isNative ? GameCollection.arcadeTitle : (system?.name ?? systemID) }
    var romURL: URL? { fileName.isEmpty ? nil : LibraryPaths.roms.appendingPathComponent(fileName) }
    /// Everything that must be removed with the game.
    var romStorageURL: URL? { romFolder.isEmpty ? romURL : LibraryPaths.roms.appendingPathComponent(romFolder, isDirectory: true) }
    var isMultiDisc: Bool { discCount > 1 }
    /// Key for duplicate detection: the CHD SHA-1 when there is one, else the CRC-32.
    var identityKey: String { (sha1.isEmpty ? crc32 : sha1) + "|" + systemID }
    var coverURL: URL? { coverFileName.isEmpty ? nil : ArtworkService.coversDirectory().appendingPathComponent(coverFileName) }
    /// The cover file is on this device (a synced row can name a file another device wrote).
    var coverFileExists: Bool {
        guard let u = coverURL else { return false }
        return ((try? FileManager.default.attributesOfItem(atPath: u.path)[.size]) as? Int ?? 0) > 0
    }
    static func bundledCoverName(forStarterID id: String) -> String { "starter-\(id).png" }
    /// The cover is the one that ships with a starter game: automatic artwork never replaces or removes it.
    var hasBundledCover: Bool { !starterID.isEmpty && coverFileName == Self.bundledCoverName(forStarterID: starterID) }
    var coreID: String { coreOverride.isEmpty ? (system?.defaultCoreID ?? "") : coreOverride }
    var sortTitle: String { title.lowercased().replacingOccurrences(of: "the ", with: "", options: .anchored) }
}
