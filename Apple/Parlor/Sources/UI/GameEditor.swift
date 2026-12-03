// SPDX-License-Identifier: AGPL-3.0-or-later
#if !os(tvOS)
import PhotosUI
#endif
import SwiftData
import SwiftUI

struct GameEditor: View {
    @Bindable var game: Game
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var year = ""
    #if !os(tvOS)
    @State private var pick: PhotosPickerItem?
    #endif
    @State private var status: String?

    private var cores: [CoreInfo] { CoreInfo.all.filter { $0.systems.contains(game.systemID) && $0.isAvailable } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack { Spacer(); CoverView(game: game).frame(width: 140, height: 140); Spacer() }.listRowBackground(Color.clear)
                    #if !os(tvOS)
                    PhotosPicker(selection: $pick, matching: .images) { Label("Choose cover from Photos", systemImage: "photo.on.rectangle") }
                    #endif
                    Button { Task { await fetch() } } label: { Label("Fetch artwork", systemImage: "arrow.down.circle") }
                    if !game.coverFileName.isEmpty { Button(role: .destructive) { game.coverFileName = "" } label: { Label("Remove cover", systemImage: "xmark.circle") } }
                    if let status { Text(status).font(.footnote).foregroundStyle(.secondary) }
                } footer: { Text("Artwork is fetched only when you ask, from a community collection, and kept on this device.") }
                Section("Details") {
                    TextField("Title", text: $game.title)
                    TextField("Publisher", text: $game.publisher)
                    TextField("Genre", text: $game.genre)
                    TextField("Year", text: $year).onChange(of: year) { _, v in game.releaseYear = Int(v) }
                    TextField("Notes", text: $game.notes, axis: .vertical).lineLimit(2...6)
                    if game.identified && game.title != TitleCleaner.displayTitle(game.databaseTitle) {
                        Button("Revert title to database name") { game.title = TitleCleaner.displayTitle(game.databaseTitle) }
                    }
                }
                Section("Play") {
                    NavigationLink { AchievementsView(game: game) } label: { Label("Achievements", systemImage: "trophy") }
                    NavigationLink { CheatManagerView(game: game) } label: { Label("Cheats", systemImage: "wand.and.stars") }
                    Toggle("Favorite", isOn: $game.isFavorite)
                    if cores.count > 1 {
                        Picker("Core", selection: $game.coreOverride) {
                            Text("Default").tag("")
                            ForEach(cores) { Text($0.name).tag($0.id) }
                        }
                    }
                    LabeledContent("System", value: game.systemName)
                    if game.isArcade { LabeledContent("Collection", value: GameCollection.arcadeTitle) }
                    if !game.crc32.isEmpty { LabeledContent("CRC32", value: game.crc32) }
                    LabeledContent("Identified", value: game.identified ? "Yes" : "No")
                    LabeledContent("Played", value: Self.format(game.playSeconds))
                    if !game.identified && !game.isNative { Button("Identify now") { Task { await Importer.identify(game, download: true); status = game.identified ? "Identified" : "Not found in the database" } } }
                }
            }
            .navigationTitle("Edit game")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { try? context.save(); dismiss() } } }
            .onAppear { year = game.releaseYear.map(String.init) ?? "" }
            #if !os(tvOS)
            .onChange(of: pick) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self), let name = ArtworkService.setCover(imageData: data, for: game) { game.coverFileName = name; status = "Cover updated" }
                }
            }
            #endif
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 560)
        #endif
    }

    private func fetch() async {
        if !game.identified { await Importer.identify(game, download: true) }
        if let name = await ArtworkService.fetchCover(for: game) { game.coverFileName = name; status = "Artwork added" } else { status = game.identified ? "No artwork found for this title" : "Couldn't identify this game, so there is nothing to look up" }
    }

    static func format(_ s: Double) -> String {
        let m = Int(s / 60)
        return m < 1 ? "Less than a minute" : (m < 60 ? "\(m) min" : "\(m / 60) h \(m % 60) min")
    }
}
