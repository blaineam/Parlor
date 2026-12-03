// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import Observation
import Security

/// Streamer mode keeps the player's personal info off anything a viewer could see: the app hides the RetroAchievements
/// name/avatar while it is on (window capture, AirPlay mirroring and screen sharing show the app, not just the game),
/// and capture itself is already UI-free. Persisted with the capture settings.
@Observable
final class StreamerMode: @unchecked Sendable {
    static let shared = StreamerMode()
    var isOn: Bool { didSet { var s = CaptureSettings.load(); s.streamerMode = isOn; s.save() } }
    private init() { isOn = CaptureSettings.load().streamerMode }

    static let hidden = "Hidden (streamer mode)"
    /// What to show in the UI instead of a personal name.
    func redact(_ s: String) -> String { isOn ? Self.hidden : s }
    /// Avatars are never shown while on.
    var showAvatars: Bool { !isOn }

    /// What a capture-safe banner may say: the achievement title only, never who earned it.
    static func safeBannerText(title: String, points: Int?) -> String { points.map { "\(title) · \($0) pts" } ?? title }
}

/// The stream key is a secret that lets anyone broadcast as the player: Keychain only, never UserDefaults, never logged.
enum StreamKeyStore {
    private static let service = "parlor.capture.streamkey"
    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }
    static func save(_ key: String, account: String = "default") {
        var q = query(account); SecItemDelete(q as CFDictionary)
        guard !key.isEmpty else { return }
        q[kSecValueData as String] = Data(key.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly   // never in backups or other devices
        SecItemAdd(q as CFDictionary, nil)
    }
    static func load(account: String = "default") -> String? {
        var q = query(account); q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    static func delete(account: String = "default") { SecItemDelete(query(account) as CFDictionary) }
}

/// Where a stream goes. The URL is not secret, the key is.
struct StreamTarget: Codable, Equatable, Sendable {
    var serverURL = "rtmp://live.twitch.tv/app"
    var presetID = "720p30"
    var lowLatency = true
    private static let k = "capture.stream.target"
    static func load() -> StreamTarget { (UserDefaults.standard.data(forKey: k).flatMap { try? JSONDecoder().decode(StreamTarget.self, from: $0) }) ?? StreamTarget() }
    func save() { if let d = try? JSONEncoder().encode(self) { UserDefaults.standard.set(d, forKey: Self.k) } }

    struct Service: Identifiable { let name: String; let url: String; var id: String { name } }
    static let presets = [Service(name: "Twitch", url: "rtmp://live.twitch.tv/app"), Service(name: "YouTube", url: "rtmp://a.rtmp.youtube.com/live2"), Service(name: "Custom", url: "")]
}
