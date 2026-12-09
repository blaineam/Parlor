// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// The browser guest's on-screen controller, described from the same table the built-in touch skins are drawn from,
/// so a guest sees the buttons the system really has.
enum RemoteSeatPad {
    /// The seat message as the page reads it (docs/REMOTE-SEAT.md "Wire"). `sys` and `pad` are additive: older pages ignore them.
    static func seatMessage(seat: Int?, layout: String, sys: String, title: String, lib: Bool, pad: String?) -> [String: Any] {
        var m: [String: Any] = ["t": "seat", "seat": seat ?? -1, "layout": layout, "title": title, "lib": lib]
        if !sys.isEmpty { m["sys"] = sys }
        if let pad, let o = try? JSONSerialization.jsonObject(with: Data(pad.utf8)) { m["pad"] = o }
        return m
    }

    /// The system id the page draws a controller for (its skins.json is keyed by system), or "" for the app's own games. Only ids that have a
    /// Classic skin are sent, so a page never asks for one it does not have.
    static func systemName(forSystem id: String) -> String {
        BuiltInSkins.Classic.allCases.contains { $0.systems.contains(id) } ? id : ""
    }

    /// nil for games with no console family (Parlor's own arcade games): the page falls back to its generic pad.
    static func json(forSystem id: String) -> String? {
        guard let family = BuiltInSkins.Family.allCases.first(where: { $0.systems.contains(id) }) else { return nil }
        let s = BuiltInSkins.spec(family)
        var pad: [String: Any] = [
            "face": s.face.map { ["l": $0.label, "b": $0.pad.rawValue, "x": $0.dx, "y": $0.dy, "d": $0.d] as [String: Any] },
            "sh": [s.rowA, s.rowB].enumerated().flatMap { row, buttons in buttons.map { ["l": $0.label, "b": $0.pad.rawValue, "right": $0.right, "row": row] as [String: Any] } },
            "ls": s.leftStick, "rs": s.rightStick,
        ]
        if let l = s.rightStickLabel { pad["rsLabel"] = l }
        if let l = s.select { pad["select"] = l }
        if let l = s.start { pad["start"] = l }
        return (try? JSONSerialization.data(withJSONObject: pad, options: .sortedKeys)).flatMap { String(data: $0, encoding: .utf8) }
    }
}
