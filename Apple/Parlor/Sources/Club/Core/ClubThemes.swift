// SPDX-License-Identifier: AGPL-3.0-or-later
// Neon Club cosmetic themes: wall backdrop, cabinet and handheld colourways and a neon accent, all original colour sets
// (no console marks, never yellow, gold or amber). A theme applies only while membership is active; the choice is kept either way.
import Foundation

public struct ClubTheme: Equatable, Identifiable, Sendable {
    public let key: String
    public let name: String
    public let wallTop: UInt32, wallBottom: UInt32
    public let cabinetBody: UInt32, cabinetPanel: UInt32
    public let handheldBody: UInt32
    public let accent: UInt32
    public var id: String { ClubThemes.prefix + key }
}

public enum ClubThemes {
    public static let prefix = "club.theme."
    public static let defaultsKey = "ui.clubTheme"
    public static let all: [ClubTheme] = [
        ClubTheme(key: "aurora", name: "Aurora", wallTop: 0x0A2A33, wallBottom: 0x04141A, cabinetBody: 0x08242B, cabinetPanel: 0x0E4655, handheldBody: 0x12505E, accent: 0x7CF2C8),
        ClubTheme(key: "orchid", name: "Orchid", wallTop: 0x2A1040, wallBottom: 0x12071F, cabinetBody: 0x230D36, cabinetPanel: 0x4A1F6B, handheldBody: 0x5B2A85, accent: 0xFF7AD9),
        ClubTheme(key: "glacier", name: "Glacier", wallTop: 0x0F2442, wallBottom: 0x060D1A, cabinetBody: 0x0B1B33, cabinetPanel: 0x1B3A63, handheldBody: 0x2A5A92, accent: 0x8FD3FF),
        ClubTheme(key: "noir", name: "Crimson Noir", wallTop: 0x2A0A12, wallBottom: 0x0E0407, cabinetBody: 0x1E070D, cabinetPanel: 0x4A1422, handheldBody: 0x5E1B2D, accent: 0xFF4D6A),
        ClubTheme(key: "circuit", name: "Circuit", wallTop: 0x0B2A1D, wallBottom: 0x04100A, cabinetBody: 0x08201A, cabinetPanel: 0x0F4A33, handheldBody: 0x145C40, accent: 0x3DFFB0),
        ClubTheme(key: "dusk", name: "Dusk", wallTop: 0x211A3D, wallBottom: 0x0C0918, cabinetBody: 0x1A1432, cabinetPanel: 0x362F70, handheldBody: 0x433A8C, accent: 0x9A8CFF),
    ]
    public static func theme(id: String?) -> ClubTheme? { all.first { $0.id == id } }

    /// The theme to draw now: the saved choice, but only for an active member. Free users and lapsed members see the free look.
    public static func active(id: String?, entitlement: ClubEntitlement, now: Date = Date()) -> ClubTheme? {
        guard let id, let t = theme(id: id), ClubGate.canApplyCosmetic(id: t.id, entitlement, now: now) else { return nil }
        return t
    }
}
