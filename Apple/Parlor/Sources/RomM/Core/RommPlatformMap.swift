// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// RomM platform slug -> Parlor system id. Mirrors `data/romm-platforms.json` (a test keeps them equal).
/// A platform that is not here is hidden: Parlor cannot run it.
enum RommPlatformMap {
    static let table: [String: String] = [
        "nes": "nes", "famicom": "nes", "fds": "nes",
        "snes": "snes", "sfam": "snes",
        "n64": "n64",
        "gb": "gb", "gbc": "gbc", "gba": "gba",
        "nds": "nds", "nintendo-dsi": "nds",
        "psx": "psx", "psp": "psp",
        "genesis": "genesis", "sms": "sms", "sg1000": "sg1000", "gamegear": "gg",
        "atari2600": "atari2600", "atari5200": "atari5200", "atari7800": "atari7800",
        "atari800": "atari800", "atari8bit": "atari800",
        "lynx": "lynx", "jaguar": "jaguar",
        "tg16": "pce", "supergrafx": "supergrafx",
        "neo-geo-pocket": "ngpc", "neo-geo-pocket-color": "ngpc",
        "wonderswan": "wswan", "wonderswan-color": "wswan",
        "virtualboy": "vb", "pokemon-mini": "pokemini", "uzebox": "uzebox",
    ]

    static func systemID(forSlug slug: String) -> String? { table[slug.lowercased()] }

    /// The platforms the library should show: runnable ones, with games, in name order.
    static func runnable(_ platforms: [RommPlatform]) -> [RommPlatform] {
        platforms.filter { systemID(forSlug: $0.slug) != nil && !$0.missingFromFs && $0.romCount > 0 }
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }
}
