// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Developer credentials for screenscraper.fr and the player's opt-in. Nothing here is committed: the owner registers a developer
/// account (docs/MEDIA-SCANS.md) and either drops `Resources/Local/ScreenScraper.json` (gitignored, copied into the app by the build)
/// or sets SCREENSCRAPER_DEVID / SCREENSCRAPER_DEVPASSWORD / SCREENSCRAPER_SOFTNAME in the environment (Xcode scheme, CI).
/// Without credentials the feature is off, its Settings row is hidden, and no request is ever made.
struct ScreenScraperConfig: Equatable, Sendable {
    let devID: String
    let devPassword: String
    let softName: String

    var isComplete: Bool { !devID.isEmpty && !devPassword.isEmpty && !softName.isEmpty }

    /// `{"devid": "...", "devpassword": "...", "softname": "..."}`.
    static func parse(json: Data) -> ScreenScraperConfig? {
        guard let o = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any] else { return nil }
        let c = ScreenScraperConfig(devID: (o["devid"] as? String) ?? "", devPassword: (o["devpassword"] as? String) ?? "", softName: (o["softname"] as? String) ?? "")
        return c.isComplete ? c : nil
    }

    static func from(environment e: [String: String]) -> ScreenScraperConfig? {
        let c = ScreenScraperConfig(devID: e["SCREENSCRAPER_DEVID"] ?? "", devPassword: e["SCREENSCRAPER_DEVPASSWORD"] ?? "", softName: e["SCREENSCRAPER_SOFTNAME"] ?? "")
        return c.isComplete ? c : nil
    }

    /// Replaceable in tests.
    nonisolated(unsafe) static var current: ScreenScraperConfig? = {
        if let u = Bundle.main.url(forResource: "ScreenScraper", withExtension: "json", subdirectory: "Local"), let d = try? Data(contentsOf: u), let c = parse(json: d) { return c }
        return from(environment: ProcessInfo.processInfo.environment)
    }()

    static let enabledKey = "art.mediaScans"
    /// The player's choice. Off by default; per device on purpose (it is a privacy consent, so it does not sync).
    static var userEnabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }
    /// Credentials present AND the player said yes.
    static var isActive: Bool { current != nil && userEnabled }
}
