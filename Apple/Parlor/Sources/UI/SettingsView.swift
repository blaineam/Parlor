// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftData
import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query private var games: [Game]
    @State private var input = InputManager()
    @State private var status: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Controllers") {
                    if input.controllerNames.isEmpty { Text("None connected. Pair a controller in system settings; up to 8 work at once.").foregroundStyle(.secondary) }
                    ForEach(Array(input.controllerNames.enumerated()), id: \.offset) { i, n in LabeledContent("Player \(i + 1)", value: n) }
                }
                Section("Library") {
                    Button { Task { await identifyAll() } } label: { Label("Identify unrecognized games", systemImage: "magnifyingglass") }
                    Button { Task { await fetchAllArt() } } label: { Label("Fetch missing artwork", systemImage: "photo.stack") }
                    if let status { Text(status).font(.footnote).foregroundStyle(.secondary) }
                    LabeledContent("Games", value: "\(games.count)")
                }
                SyncSettingsSection()
                Section("Cores") {
                    ForEach(CoreInfo.all) { c in
                        HStack { VStack(alignment: .leading) { Text(c.name); Text(c.license).font(.caption).foregroundStyle(.secondary) }; Spacer(); Text(c.isAvailable ? "Installed" : "Not built").font(.caption).foregroundStyle(c.isAvailable ? Theme.mint : .secondary) }
                    }
                }
                Section("About") {
                    Text("Parlor is free and open source (AGPL-3.0-or-later). It includes no games. Emulator cores keep their own licenses.").font(.footnote)
                    Text("Game identification uses libretro-database (CC BY-SA 4.0). Cover art comes from libretro-thumbnails only when you ask. All trademarks belong to their owners; Parlor is not affiliated with any console maker or publisher.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 520)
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
