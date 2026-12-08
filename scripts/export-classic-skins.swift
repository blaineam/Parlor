// SPDX-License-Identifier: AGPL-3.0-or-later
// Writes the Apple app's Classic skins (BuiltInSkins.Classic) as compact skin-format-v1 JSON for the Android assets.
// Driven by scripts/export-classic-skins.sh; the output is committed so Android builds need no Swift toolchain.
import Foundation

let out = CommandLine.arguments[1]
let enc = JSONEncoder()
enc.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
for c in BuiltInSkins.Classic.allCases {
    let data = try enc.encode(BuiltInSkins.classic(c))
    try data.write(to: URL(fileURLWithPath: "\(out)/\(c.rawValue).json"))
}
