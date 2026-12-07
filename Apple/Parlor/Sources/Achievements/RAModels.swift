// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

extension GameSystem {
    /// RetroAchievements console id (rcheevos include/rc_consoles.h, checked against the file on the develop branch), nil if RA has no set for this system here.
    /// RA has no console for the Atari 8-bit computers or CHIP-8. SuperGrafx games sit under PC Engine (8), both Neo Geo Pocket models under 14, both WonderSwans under 53.
    var raConsoleID: UInt32? {
        switch id {
        case "nes": 7
        case "snes": 3
        case "gb": 4
        case "gbc": 6
        case "gba": 5
        case "atari2600": 25
        case "atari7800": 51
        case "atari5200": 50
        case "lynx": 13
        case "pce": 8
        case "supergrafx": 8
        case "ngpc": 14
        case "wswan": 53
        case "vb": 28
        case "pokemini": 24
        case "jaguar": 17
        case "uzebox": 80
        case "psx": 12
        case "genesis": 1
        case "sg1000": 33
        case "n64": 2
        case "ds": 18
        case "psp": 41
        default: nil
        }
    }
}

struct RAAchievement: Identifiable, Codable, Hashable, Sendable {
    enum Kind: Int, Codable, Sendable { case standard = 0, missable, progression, win }
    var id: UInt32
    var title: String
    var detail: String
    var points: Int
    var kind: Kind
    var unlockedSoftcore: Bool
    var unlockedHardcore: Bool
    var unlockTime: Date?
    var progress: String
    var percent: Double
    var rarity: Double
    var badgeURL: URL?
    var unlocked: Bool { unlockedSoftcore || unlockedHardcore }
}

struct RAGameSummary: Codable, Hashable, Sendable {
    var gameID: UInt32
    var title: String
    var badgeURL: URL?
    var achievementCount: Int
    var unlockedCount: Int
    var pointsTotal: Int
    var pointsUnlocked: Int
    var hasRichPresence: Bool
    var hasLeaderboards: Bool
}

struct RALeaderboard: Identifiable, Hashable, Sendable {
    var id: UInt32
    var title: String
    var detail: String
    var lowerIsBetter: Bool
}

struct RALeaderboardEntry: Identifiable, Hashable, Sendable {
    var id: UInt32 { rank }
    var rank: UInt32
    var user: String
    var score: String
}

/// What the Achievements screen shows for a game; also written to disk so it can be viewed offline.
struct RAGameSnapshot: Codable, Sendable {
    var summary: RAGameSummary
    var achievements: [RAAchievement]
    var savedAt: Date
}

/// On-screen notification. No gold/yellow: the palette is Theme.mint / cyan / violet.
struct RAToast: Identifiable, Equatable, Sendable {
    enum Kind: Sendable { case achievement, leaderboard, info, warning, completed }
    let id = UUID()
    var kind: Kind
    var title: String
    var subtitle: String
    var points: Int = 0
    var badgeURL: URL?
}

enum RALoginState: Equatable, Sendable {
    case signedOut, signingIn, signedIn(name: String), failed(String)
}

enum RAGameState: Equatable, Sendable {
    case none, loading, ready, unavailable(String)
}
