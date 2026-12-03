// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

/// Systems and cores: what Parlor can play, which core runs it, and whether that core is built into this app.
/// Reads `GameSystem.all` / `CoreInfo.all`; a system registry replaces those sources without touching this view.
struct SystemsView: View {
    var body: some View {
        List {
            ParlorSection("Systems", tint: Palette.cyan) {
                ForEach(GameSystem.all) { s in
                    let core = CoreInfo.resolve(preferred: s.defaultCoreID, system: s.id)
                    HStack(spacing: 12 * ten) {
                        Image(s.neonGlyph).renderingMode(.template).resizable().scaledToFit().frame(width: 26 * ten, height: 26 * ten).foregroundStyle(s.neon)
                            .frame(width: 40 * ten, height: 40 * ten).background(s.neon.opacity(0.14), in: RoundedRectangle(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(s.neon.opacity(0.6)))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.name).font(PFont.body).foregroundStyle(Palette.text)
                            Text(core.map { "Core: \($0.name)" } ?? "No core in this build").font(PFont.caption).foregroundStyle(Palette.textMuted)
                            if !s.extensions.isEmpty { Text(s.extensions.map { ".\($0)" }.joined(separator: " ")).font(PFont.mono).foregroundStyle(Palette.textFaint).lineLimit(1) }
                        }
                        Spacer()
                        NeonBadge(text: core == nil ? "SOON" : "READY", color: core == nil ? Palette.violet : Palette.mint, lit: core != nil)
                    }
                    .accessibilityElement(children: .combine)
                }
            } footer: { Text("Each core is a separate open source emulator with its own license. Parlor ships no games or BIOS files.") }
            ParlorSection("Cores", tint: Palette.pink) {
                ForEach(CoreInfo.all) { c in
                    ParlorRow(title: c.name, subtitle: c.license, symbol: c.isAvailable ? "checkmark.seal.fill" : "hammer", tint: c.isAvailable ? Palette.mint : Palette.textFaint, value: c.isAvailable ? "Installed" : "Not built")
                }
            }
        }
        .parlorList()
        .parlorScreen(tint: Palette.cyan, floor: false)
        .navigationTitle("Systems and cores")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}
