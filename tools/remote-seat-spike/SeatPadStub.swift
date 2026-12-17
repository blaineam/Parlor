// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// The spike does not link the app's skin tables: it sends the seat message with the layout name only (the page falls back to it).
enum RemoteSeatPad {
    static func seatMessage(seat: Int?, layout: String, sys: String, title: String, lib: Bool, pad: String?) -> [String: Any] {
        ["t": "seat", "seat": seat ?? -1, "layout": layout, "title": title, "lib": lib]
    }
}
