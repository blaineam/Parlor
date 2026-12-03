// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// The one place the skin maker looks up systems. It reads `GameSystem.all` (which another branch is expanding) and
/// adds a few ids that are valid in a skin before their cores exist, so skins can be made ahead of support.
enum MakerSystems {
    struct Entry: Identifiable, Hashable { let id: String; let name: String; let short: String }

    private static let ahead: [Entry] = [
        .init(id: "n64", name: "Nintendo 64", short: "N64"),
        .init(id: "ds", name: "Nintendo DS", short: "DS"),
        .init(id: "3ds", name: "Nintendo 3DS", short: "3DS"),
        .init(id: "psp", name: "PlayStation Portable", short: "PSP"),
    ]

    static var all: [Entry] {
        let reg = GameSystem.all.map { Entry(id: $0.id, name: $0.name, short: $0.short) }
        let known = Set(reg.map(\.id))
        return reg + ahead.filter { !known.contains($0.id) }
    }
    static func entry(_ id: String) -> Entry { all.first { $0.id == id } ?? Entry(id: id, name: id.uppercased(), short: id.uppercased()) }
    static func short(_ id: String) -> String { entry(id).short }
    /// Screen aspect used for the placeholder game picture in the editor.
    static func aspect(_ id: String) -> Double { GameSystem.byID(id).map { Double($0.aspect) } ?? 4.0 / 3.0 }
}
