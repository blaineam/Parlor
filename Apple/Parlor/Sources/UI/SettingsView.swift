// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftData
import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query private var games: [Game]
    @State private var status: String?
    @AppStorage("ui.haptics") private var haptics = true
    @AppStorage("ui.sounds") private var sounds = false
    @AppStorage("ui.flicker") private var flicker = true

    var body: some View {
        NavigationStack {
            List {
                MarqueeHeader(title: "Settings", subtitle: "House rules for your parlor", tint: Palette.violet, accent: Palette.pink)
                    .listRowBackground(Color.clear).listRowInsets(EdgeInsets(top: 8, leading: 4, bottom: 8, trailing: 4)).hideRowSeparator()
                ParlorSection("Controls", tint: Palette.cyan) {
                    NavigationLink { ControllersView(systemID: nil, gameID: nil) } label: { ParlorRow(title: "Controllers and buttons", subtitle: "Players, remapping, hotkeys", glyph: "glyph-controller", tint: Palette.cyan) }
                    #if os(iOS)
                    NavigationLink { TouchControlsView(systemID: nil, gameID: nil) } label: { ParlorRow(title: "Touch controls and skins", subtitle: "Pick, import or tune a skin", glyph: "glyph-skin", tint: Palette.pink) }
                    #endif
                }
                ParlorSection("Library", tint: Palette.pink) {
                    Button { Task { await identifyAll() } } label: { ParlorRow(title: "Identify unrecognized games", symbol: "magnifyingglass", tint: Palette.mint) }
                    Button { Task { await fetchAllArt() } } label: { ParlorRow(title: "Fetch missing artwork", symbol: "photo.stack", tint: Palette.sky) }
                    ParlorRow(title: "Games", symbol: "square.grid.2x2", tint: Palette.violetText, value: "\(games.count)")
                    NavigationLink { SystemsView() } label: { ParlorRow(title: "Systems and cores", subtitle: "What Parlor can play", glyph: "glyph-family-hexagon", tint: Palette.violetText) }
                } footer: { if let status { Text(status) } }
                RASettingsSection()
                ParlorSection("Look and feel", tint: Palette.mint) {
                    Toggle("Haptics", isOn: $haptics)
                    Toggle("Interface sounds", isOn: $sounds)
                    Toggle("Neon flicker", isOn: $flicker)
                } footer: { Text("Flicker and sounds are off with Reduce Motion or by default respectively. Nothing animates continuously.") }
                ParlorSection("About", tint: Palette.violet) {
                    Text("Parlor is free and open source (AGPL-3.0-or-later). It includes no games. Emulator cores keep their own licenses.").font(PFont.caption).foregroundStyle(Palette.text)
                    Text("Game identification uses libretro-database (CC BY-SA 4.0). Cover art comes from libretro-thumbnails only when you ask. All trademarks belong to their owners; Parlor is not affiliated with any console maker or publisher. Interface lettering: Press Start 2P (SIL OFL 1.1).").font(PFont.caption).foregroundStyle(Palette.textMuted)
                }
            }
            .parlorList()
            .toggleStyle(.parlor)
            .buttonStyle(.plain)
            .navigationTitle("Settings")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .parlorScreen(tint: Palette.violet, floor: false)
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 560)
        #endif
    }

    private func identifyAll() async {
        let todo = games.filter { !$0.identified && $0.systemID != "parlor" }
        for g in todo { await Importer.identify(g, download: true) }
        try? context.save()
        status = "Identified \(todo.filter(\.identified).count) of \(todo.count)"
    }
    private func fetchAllArt() async {
        var n = 0
        for g in games where g.coverFileName.isEmpty && g.identified {
            if let name = await ArtworkService.fetchCover(for: g) { g.coverFileName = name; n += 1 }
        }
        try? context.save()
        status = "Added artwork for \(n) games"
    }
}
