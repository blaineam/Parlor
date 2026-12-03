// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Turns a database name like "Tetris (World) (Rev 1)" into display parts.
enum TitleCleaner {
    static func displayTitle(_ name: String) -> String {
        var s = name
        while let r = s.range(of: #"\s*\([^)]*\)\s*$"#, options: .regularExpression) { s.removeSubrange(r) }
        s = s.replacingOccurrences(of: " - ", with: ": ")
        // "Legend of Zelda, The: Link's Awakening" -> "The Legend of Zelda: Link's Awakening"
        s = s.replacingOccurrences(of: #"^(.+?), (The|A|An)(:|$)"#, with: "$2 $1$3", options: .regularExpression)
        return s.isEmpty ? name : s
    }

    /// File name -> readable title for unidentified games.
    static func fromFileName(_ file: String) -> String {
        var s = (file as NSString).deletingPathExtension
        s = s.replacingOccurrences(of: "_", with: " ")
        return displayTitle(s)
    }
}
