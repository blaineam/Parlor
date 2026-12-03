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
    @AppStorage(AutosavePolicy.resumeKey) private var resumeWhereILeftOff = true
    @AppStorage(LastFrame.coverModeKey) private var coverMode = LastFrame.Mode.artwork.rawValue
    @State private var cleared = false

    var body: some View {
        NavigationStack {
            List {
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
                    NavigationLink { SystemsView() } label: { ParlorRow(title: "Systems, cores and picture", subtitle: "What Parlor can play, CRT and LCD looks", glyph: "glyph-family-hexagon", tint: Palette.violetText) }
                } footer: { if let status { Text(status) } }
                #if os(tvOS)
                ProfileSettingsSection()
                #endif
                SyncSettingsSection()
                MirrorSettingsSection()
                RASettingsSection()
                ParlorSection("Look and feel", tint: Palette.mint) {
                    Toggle("Haptics", isOn: $haptics)
                    Toggle("Interface sounds", isOn: $sounds)
                } footer: { Text("Haptics are on by default; interface sounds are off.") }
                ParlorSection("Saving", tint: Palette.mint) {
                    Toggle("Resume where I left off", isOn: $resumeWhereILeftOff)
                } footer: { Text("On: Parlor saves your exact place every 30 seconds, when you pause, leave the app or quit, and puts you back there next time. Games that keep their own saves (memory cards, battery saves) are always kept. Off: games start fresh and no place is saved. Resume is skipped during remote play and Hardcore achievements, and a few systems cannot resume (see Systems and cores).") }
                ParlorSection("Game cards", tint: Palette.pink) {
                    Picker("Cover shows", selection: $coverMode) { ForEach(LastFrame.Mode.allCases) { Text($0.rawValue).tag($0.rawValue) } }
                    Button(role: .destructive) { LastFrame.clearAll(games); cleared = true } label: { ParlorRow(title: cleared ? "Last frames cleared" : "Clear saved last frames", symbol: "trash", tint: Palette.red) }
                } footer: { Text("Last frame needs Resume where I left off. The frame stays on this device, is never synced, and falls back to artwork when a game has no saved state.") }
                ParlorSection("About", tint: Palette.violet) {
                    Text("Parlor is free and open source (AGPL-3.0-or-later). It includes no games. Emulator cores keep their own licenses.").font(PFont.callout).foregroundStyle(Palette.text).fixedSize(horizontal: false, vertical: true)
                    Text("Game identification uses libretro-database (CC BY-SA 4.0). Cover art comes from libretro-thumbnails only when you ask. All trademarks belong to their owners; Parlor is not affiliated with any console maker or publisher. Wordmark lettering: Yellowtail (Apache-2.0).").font(PFont.caption).foregroundStyle(Palette.textMuted).fixedSize(horizontal: false, vertical: true)
                }
            }
            .parlorList()
            .toggleStyle(.parlor).parlorRows()
            .navigationTitle("Settings")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .parlorScreen(tint: Palette.violet, floor: false)
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 600)
        #endif
    }

    private func identifyAll() async {
        let todo = games.filter { !$0.identified && !$0.isNative }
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
