// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Parlor packs: optional, one-time, cosmetic. The free player never changes: every core, every system, every
// existing skin, save states, sync, friends and netplay stay free. A pack only adds NEW touch-skin colourways.
// Pure Foundation so the logic tests can compile it without the app.
//
import Foundation

/// One purchasable pack. The raw value is the product id suffix and the claim value, so it never changes once shipped.
enum PackID: String, CaseIterable, Codable, Sendable, Identifiable {
    case tubes, daylight, pocket
    var id: String { rawValue }

    /// App Store product id (non-consumable): `com.blainemiller.parlor.pack.<slug>`.
    var productID: String { PackCatalog.productPrefix + rawValue }

    var title: String {
        switch self { case .tubes: "Neon Tubes"; case .daylight: "Daylight"; case .pocket: "Pocket Plastics" }
    }
    var blurb: String {
        switch self {
        case .tubes: "Four glowing dark colourways for your touch controls: Cherry Cola, Ultraviolet, Seafoam and Electric Blue."
        case .daylight: "Four bright, light colourways for daytime play: Rose Quartz, Sky, Mint Leaf and Lilac Mist."
        case .pocket: "Four translucent handheld colourways: Grape Clear, Ice Clear, Smoke and Atomic Teal."
        }
    }
    /// `BuiltInSkins.Palette.key`s this pack adds (each applies to every touch-skin family).
    var paletteKeys: [String] {
        switch self {
        case .tubes: ["cherry", "ultraviolet", "seafoam", "electric"]
        case .daylight: ["rose", "sky", "mintleaf", "lilac"]
        case .pocket: ["grape", "ice", "smoke", "teal"]
        }
    }
}

enum PackCatalog {
    static let bundleID = "com.blainemiller.parlor"
    static let productPrefix = "com.blainemiller.parlor.pack."
    static var productIDs: [String] { PackID.allCases.map(\.productID) }

    static func pack(forProductID id: String) -> PackID? {
        guard id.hasPrefix(productPrefix) else { return nil }
        return PackID(rawValue: String(id.dropFirst(productPrefix.count)))
    }

    /// The pack a built-in skin id (`parlor.<palette>.<family>`) belongs to; nil for free skins, user skins and imports.
    static func pack(forSkinID id: String) -> PackID? {
        let parts = id.split(separator: ".")
        guard parts.count >= 3, parts[0] == "parlor" else { return nil }
        let key = String(parts[1])
        return PackID.allCases.first { $0.paletteKeys.contains(key) }
    }
}
