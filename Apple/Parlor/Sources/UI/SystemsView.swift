// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

/// Systems and cores: what Parlor can play, which core runs it, and whether that core is built into this app.
/// Data comes from `SystemRegistry` (systems, status, summaries) and `CoreCatalog` (cores, licences, defaults).
struct SystemsView: View {
    var body: some View {
        List {
            ParlorSection("Systems", tint: Palette.cyan) {
                ForEach(SystemRegistry.systems) { s in
                    let core = CoreInfo.resolve(preferred: s.defaultCore, system: s.id)
                    HStack(alignment: .top, spacing: 12 * ten) {
                        Circle().fill(GameSystem.byID(s.id)?.neon ?? Palette.violet).frame(width: 9, height: 9).padding(.top, 7)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.name).font(PFont.body).foregroundStyle(Palette.text)
                            Text(s.summary).font(PFont.caption).foregroundStyle(Palette.textMuted).fixedSize(horizontal: false, vertical: true)
                            Text(core.map { "Core: \($0.name)" } ?? "No core in this build").font(PFont.caption).foregroundStyle(Palette.textFaint)
                        }
                        Spacer(minLength: 8)
                        NeonBadge(text: core == nil ? "SOON" : "READY", color: Palette.mint, lit: core != nil)
                    }
                    .accessibilityElement(children: .combine)
                }
            } footer: { Text("Each core is a separate open source emulator with its own license. Parlor ships no games or BIOS files.") }
            ParlorSection("Cores", tint: Palette.pink) {
                ForEach(CoreCatalog.entries()) { c in
                    ParlorRow(title: c.name, subtitle: "\(c.license) · Plays \(c.systemsSummary) · \(c.core.autoResume ? "Resumes where you left off" : "Battery saves and manual slots only")", symbol: c.isInstalled ? "checkmark.seal.fill" : "hammer", tint: Palette.cyan, value: c.isInstalled ? "Installed" : (c.core.bundled ? "Not built" : "Planned"))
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
