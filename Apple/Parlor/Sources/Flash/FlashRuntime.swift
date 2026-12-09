// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Where the bundled Flash player lives, and what it is. Ruffle ships inside the app (App Review 2.5.2: nothing downloaded):
/// `Flash/ruffle` holds its self-hosted web build, byte-identical to the upstream release, with its licence texts.
enum FlashRuntime {
    /// The pinned upstream release (https://github.com/ruffle-rs/ruffle/releases/tag/v0.6.0, web-selfhosted).
    static let version = "0.6.0"
    static let licence = "MIT OR Apache-2.0"
    static let homepage = "https://ruffle.rs"

    /// Files the player needs. A build missing any of them cannot play movies.
    static let requiredFiles = ["ruffle.js", "core.ruffle.c80159b526e567babaf5.js", "826bb0938097485a2c9d.wasm", "LICENSE_MIT", "LICENSE_APACHE"]

    /// The `Flash` resource folder of this app (nil where it was not built in: Apple TV has no web view).
    static var directory: URL? {
        Bundle.main.url(forResource: "Flash", withExtension: nil)
    }
    static var runtimeDirectory: URL? { directory?.appendingPathComponent("ruffle", isDirectory: true) }
    static var pageURL: URL? { directory?.appendingPathComponent("player.html") }

    static var isInstalled: Bool {
        #if os(tvOS)
        return false
        #else
        guard let dir = runtimeDirectory, pageURL.map({ FileManager.default.fileExists(atPath: $0.path) }) == true else { return false }
        return requiredFiles.allSatisfy { FileManager.default.fileExists(atPath: dir.appendingPathComponent($0).path) }
        #endif
    }

    /// The two licence texts Ruffle ships, for the in-app licences screen.
    static func licenceText(_ name: String) -> String? {
        guard let dir = runtimeDirectory, ["LICENSE_MIT", "LICENSE_APACHE"].contains(name) else { return nil }
        return try? String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8)
    }
}

/// What a movie may do on the network. The default is nothing: a Flash movie's script can ask for any address, and a
/// downloaded game has no business doing that unasked. The choice is per game and takes effect when the game starts.
enum FlashNetworkPolicy: String, Codable, CaseIterable, Sendable {
    case blocked, allowed
    static func key(_ gameID: String) -> String { "flash.network.\(gameID)" }
    static func load(game gameID: String, defaults: UserDefaults = .standard) -> FlashNetworkPolicy {
        defaults.string(forKey: key(gameID)).flatMap(FlashNetworkPolicy.init(rawValue:)) ?? .blocked
    }
    static func save(_ policy: FlashNetworkPolicy, game gameID: String, defaults: UserDefaults = .standard) {
        if policy == .blocked { defaults.removeObject(forKey: key(gameID)) } else { defaults.set(policy.rawValue, forKey: key(gameID)) }
    }
}
