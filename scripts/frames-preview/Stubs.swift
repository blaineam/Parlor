// SPDX-License-Identifier: AGPL-3.0-or-later
// Minimal stand-ins so the wall-piece drawing (Core/WallPiece, Design/Handheld, Design/Console, Design/Cabinet, Design/Systems/FramesGallery)
// compiles on its own in `scripts/frames-preview.sh`, without the app, SwiftData or any simulator.
import SwiftUI

struct GameSystem { let id: String; var name: String { id } }
final class Game {
    let title: String; let systemID: String
    var coverURL: URL? { nil }
    var system: GameSystem? { SystemRegistry.system(systemID) == nil ? nil : GameSystem(id: systemID) }
    var systemShort: String { SystemRegistry.system(systemID)?.shortName ?? "" }
    init(title: String, systemID: String, fileName: String) { self.title = title; self.systemID = systemID }
}
enum SystemPresentation { static var mediaFrame: ((Game, AnyView) -> AnyView?)? = nil }
final class ArtworkRevision { static let shared = ArtworkRevision(); var value = 0 }
enum LastFrame {
    static let coverModeKey = "coverMode"
    enum Mode: String { case artwork }
    static func shows(_ g: Game, mode: String) -> Bool { false }
    static func image(for g: Game) -> Image? { nil }
}
extension Color { init(hex: String) {
    let v = UInt32(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0
    self.init(red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255)
} }
