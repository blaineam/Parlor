// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

// Decoded shapes of the RomM API (see docs/ROMM.md for the endpoint list, read from RomM's own source).
// Decoding is lenient: only the id is required, so a newer or older server never breaks the list.

struct RommToken: Decodable, Equatable {
    var accessToken: String
    var refreshToken: String?
    var tokenType: String?
    /// Seconds the access token is valid.
    var expires: Int?
    var refreshExpires: Int?
}

struct RommPlatform: Decodable, Equatable, Identifiable {
    var id: Int
    var slug: String
    var fsSlug: String
    var name: String
    var customName: String?
    var romCount: Int
    var missingFromFs: Bool

    var displayName: String { (customName?.isEmpty == false ? customName : nil) ?? name }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        id = try c.decode(Int.self, forKey: .id)
        slug = try c.decodeIfPresent(String.self, forKey: .slug) ?? ""
        fsSlug = try c.decodeIfPresent(String.self, forKey: .fsSlug) ?? ""
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? slug
        customName = try c.decodeIfPresent(String.self, forKey: .customName)
        romCount = try c.decodeIfPresent(Int.self, forKey: .romCount) ?? 0
        missingFromFs = try c.decodeIfPresent(Bool.self, forKey: .missingFromFs) ?? false
    }
    init(id: Int, slug: String, name: String, romCount: Int = 0) { self.id = id; self.slug = slug; fsSlug = slug; self.name = name; self.romCount = romCount; missingFromFs = false }
    private enum K: String, CodingKey { case id, slug, fsSlug, name, customName, romCount, missingFromFs }
}

struct RommFile: Decodable, Equatable, Identifiable {
    var id: Int
    var fileName: String
    var fileSizeBytes: Int
    var missingFromFs: Bool

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        id = try c.decode(Int.self, forKey: .id)
        fileName = try c.decodeIfPresent(String.self, forKey: .fileName) ?? ""
        fileSizeBytes = try c.decodeIfPresent(Int.self, forKey: .fileSizeBytes) ?? 0
        missingFromFs = try c.decodeIfPresent(Bool.self, forKey: .missingFromFs) ?? false
    }
    init(id: Int, fileName: String, fileSizeBytes: Int = 0) { self.id = id; self.fileName = fileName; self.fileSizeBytes = fileSizeBytes; missingFromFs = false }
    private enum K: String, CodingKey { case id, fileName, fileSizeBytes, missingFromFs }
}

struct RommMetadata: Decodable, Equatable {
    var genres: [String] = []
    var companies: [String] = []
    var publishers: [String] = []
    var developers: [String] = []
    /// Unix seconds (IGDB's unit); some servers send milliseconds. See `RommRom.releaseYear`.
    var firstReleaseDate: Int?
    var playerCount: String?

    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        genres = (try? c.decodeIfPresent([String].self, forKey: .genres)) ?? []
        companies = (try? c.decodeIfPresent([String].self, forKey: .companies)) ?? []
        publishers = (try? c.decodeIfPresent([String].self, forKey: .publishers)) ?? []
        developers = (try? c.decodeIfPresent([String].self, forKey: .developers)) ?? []
        firstReleaseDate = try? c.decodeIfPresent(Int.self, forKey: .firstReleaseDate)
        playerCount = try? c.decodeIfPresent(String.self, forKey: .playerCount)
    }
    private enum K: String, CodingKey { case genres, companies, publishers, developers, firstReleaseDate, playerCount }
}

struct RommRom: Decodable, Equatable, Identifiable {
    var id: Int
    var name: String?
    var fsName: String
    var fsNameNoExt: String
    var fsSizeBytes: Int
    var platformId: Int
    var platformSlug: String
    var platformDisplayName: String
    var summary: String
    var pathCoverSmall: String
    var pathCoverLarge: String
    var regions: [String]
    var languages: [String]
    var metadatum: RommMetadata
    var files: [RommFile]
    var hasFileOnDisk: Bool
    var isPhysical: Bool
    var isMetadataOnly: Bool
    var missingFromFs: Bool

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        id = try c.decode(Int.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        fsName = try c.decodeIfPresent(String.self, forKey: .fsName) ?? ""
        fsNameNoExt = try c.decodeIfPresent(String.self, forKey: .fsNameNoExt) ?? ""
        fsSizeBytes = try c.decodeIfPresent(Int.self, forKey: .fsSizeBytes) ?? 0
        platformId = try c.decodeIfPresent(Int.self, forKey: .platformId) ?? 0
        platformSlug = try c.decodeIfPresent(String.self, forKey: .platformSlug) ?? ""
        platformDisplayName = try c.decodeIfPresent(String.self, forKey: .platformDisplayName) ?? ""
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        pathCoverSmall = try c.decodeIfPresent(String.self, forKey: .pathCoverSmall) ?? ""
        pathCoverLarge = try c.decodeIfPresent(String.self, forKey: .pathCoverLarge) ?? ""
        regions = (try? c.decodeIfPresent([String].self, forKey: .regions)) ?? []
        languages = (try? c.decodeIfPresent([String].self, forKey: .languages)) ?? []
        metadatum = (try? c.decodeIfPresent(RommMetadata.self, forKey: .metadatum)) ?? RommMetadata()
        files = (try? c.decodeIfPresent([RommFile].self, forKey: .files)) ?? []
        hasFileOnDisk = try c.decodeIfPresent(Bool.self, forKey: .hasFileOnDisk) ?? true
        isPhysical = try c.decodeIfPresent(Bool.self, forKey: .isPhysical) ?? false
        isMetadataOnly = try c.decodeIfPresent(Bool.self, forKey: .isMetadataOnly) ?? false
        missingFromFs = try c.decodeIfPresent(Bool.self, forKey: .missingFromFs) ?? false
    }
    private enum K: String, CodingKey {
        case id, name, fsName, fsNameNoExt, fsSizeBytes, platformId, platformSlug, platformDisplayName, summary
        case pathCoverSmall, pathCoverLarge, regions, languages, metadatum, files, hasFileOnDisk, isPhysical, isMetadataOnly, missingFromFs
    }

    /// Memberwise init for tests and previews.
    init(id: Int, name: String? = nil, fsName: String, platformId: Int = 1, platformSlug: String, files: [RommFile] = [], sizeBytes: Int = 0) {
        self.id = id; self.name = name; self.fsName = fsName
        self.fsNameNoExt = (fsName as NSString).deletingPathExtension
        fsSizeBytes = sizeBytes; self.platformId = platformId; self.platformSlug = platformSlug; platformDisplayName = platformSlug
        summary = ""; pathCoverSmall = ""; pathCoverLarge = ""; regions = []; languages = []; metadatum = RommMetadata(); self.files = files
        hasFileOnDisk = true; isPhysical = false; isMetadataOnly = false; missingFromFs = false
    }
}

struct RommPage<T: Decodable>: Decodable {
    var items: [T]
    var total: Int?
    var limit: Int
    var offset: Int

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        items = try c.decode([T].self, forKey: .items)
        total = try c.decodeIfPresent(Int.self, forKey: .total)
        limit = try c.decodeIfPresent(Int.self, forKey: .limit) ?? items.count
        offset = try c.decodeIfPresent(Int.self, forKey: .offset) ?? 0
    }
    private enum K: String, CodingKey { case items, total, limit, offset }
}

/// `GET /api/heartbeat` (no auth). Only the version is read.
struct RommHeartbeat: Decodable, Equatable {
    var version: String?
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        let sys = try? c.nestedContainer(keyedBy: SK.self, forKey: .system)
        version = try? sys?.decodeIfPresent(String.self, forKey: .version)
    }
    private enum K: String, CodingKey { case system = "SYSTEM" }
    private enum SK: String, CodingKey { case version = "VERSION" }
}

/// Decoding for the whole API: snake_case keys.
enum RommJSON {
    static func decoder() -> JSONDecoder { let d = JSONDecoder(); d.keyDecodingStrategy = .convertFromSnakeCase; return d }
}
