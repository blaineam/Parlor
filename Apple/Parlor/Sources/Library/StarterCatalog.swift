// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// The Parlor Arcade is a shelf (a collection of our own games), never a console. Games always keep their real system.
enum GameCollection {
    static let arcade = "arcade"
    static let arcadeTitle = "Parlor Arcade"
    static func title(_ id: String) -> String { id == arcade ? arcadeTitle : "" }
}

/// Runtime slot for original no-content cores that belong to no console (Bumper Bash and friends). It is not a system:
/// the library never lists it as one, and such games are shown under the Parlor Arcade collection.
enum NativeRuntime {
    static let systemID = "parlor"
    static func isNative(_ systemID: String) -> Bool { systemID == Self.systemID }
}

/// One freely licensed game in the optional starter pack. Pure data so it can be tested without the app.
struct StarterEntry: Codable, Identifiable, Hashable {
    var id: String
    var title: String
    /// Real system id (nes, snes, gb, gbc, gba, genesis, ...) or `NativeRuntime.systemID` for no-content original cores.
    var systemID: String
    var collection: String
    /// ROM file inside the bundle's StarterPack folder; empty for native cores.
    var file: String
    /// Core id for native games (e.g. "bumperbash"); empty for ROMs (the system's default core runs them).
    var core: String
    /// Cover PNG inside the StarterPack folder.
    var cover: String
    var players: String
    var author: String
    var year: Int
    var genre: String
    var blurb: String
    /// Short SPDX-style summary, e.g. "MIT code, CC BY 4.0 art and music".
    var license: String
    /// Full credit line to show in the app.
    var credit: String
    var sourceURL: String
    var sizeBytes: Int

    var isNative: Bool { file.isEmpty }
    var isArcade: Bool { collection == GameCollection.arcade }
    var ext: String { (file as NSString).pathExtension }
}

struct StarterCatalog: Codable {
    var version: Int
    var entries: [StarterEntry]

    static func decode(_ data: Data) throws -> StarterCatalog { try JSONDecoder().decode(StarterCatalog.self, from: data) }
    var romBytes: Int { entries.reduce(0) { $0 + $1.sizeBytes } }
}
