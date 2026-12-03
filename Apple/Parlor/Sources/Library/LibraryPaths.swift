// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// All on-device storage lives under Application Support/Parlor. Nothing leaves the device unless the user turns on sync.
enum LibraryPaths {
    static let root: URL = {
        #if os(tvOS)
        // Each Apple TV profile (iCloud account) gets its own tree; see docs/TVOS-USERS.md.
        let r = ProfileRuntime.root
        try? FileManager.default.createDirectory(at: r, withIntermediateDirectories: true)
        return r
        #else
        #if DEBUG
        // Debug checks run against a scratch library, never the real one: PARLOR_DATA_ROOT=<folder>.
        let base = ProcessInfo.processInfo.environment["PARLOR_DATA_ROOT"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Parlor", isDirectory: true)
        #else
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Parlor", isDirectory: true)
        #endif
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
        #endif
    }()
    static func dir(_ name: String) -> URL {
        let u = root.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static var roms: URL { dir("ROMs") }
    static var covers: URL { dir("Covers") }
    static var saves: URL { dir("Saves") }
    static var states: URL { dir("States") }
    static var databases: URL { dir("Databases") }
    static var system: URL { dir("System") }
    static func stateDir(_ gameID: UUID) -> URL {
        let u = states.appendingPathComponent(gameID.uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
}
