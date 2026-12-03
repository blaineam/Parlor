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
    @State private var coverOverride = ""

    private var cores: [CoreInfo] { CoreInfo.all.filter { $0.systems.contains(game.systemID) && $0.isAvailable } }

    var body: some View {
        NavigationStack {
            List {
                hero.listRowBackground(Color.clear).hideRowSeparator()
                ParlorSection("Cover", tint: Palette.cyan) {
                    #if !os(tvOS)
                    PhotosPicker(selection: $pick, matching: .images) { ParlorRow(title: "Choose cover from Photos", symbol: "photo.on.rectangle", tint: Palette.cyan) }
                    #endif
                    Button { Task { await fetch() } } label: { ParlorRow(title: "Fetch artwork", symbol: "arrow.down.circle", tint: Palette.mint) }
                    if !game.coverFileName.isEmpty { Button { game.coverFileName = "" } label: { ParlorRow(title: "Remove cover", symbol: "xmark.circle", tint: Palette.red) } }
                    Picker("Cover shows", selection: $coverOverride) {
                        Text("Default").tag("")
                        ForEach(LastFrame.Mode.allCases) { Text($0.rawValue).tag($0.rawValue) }
                    }
                    .onChange(of: coverOverride) { _, v in UserDefaults.standard.set(v, forKey: LastFrame.overrideKey(game)) }
                    if let status { Text(status).font(PFont.caption).foregroundStyle(Palette.textMuted) }
                } footer: { Text("Artwork is fetched only when you ask, from a community collection, and kept on this device.") }
                ParlorSection("Details", tint: Palette.pink) {
                    field("Title", text: $game.title)
                    field("Publisher", text: $game.publisher)
                    field("Genre", text: $game.genre)
                    field("Year", text: $year).onChange(of: year) { _, v in game.releaseYear = Int(v) }
                    TextField("Notes", text: $game.notes, axis: .vertical).lineLimit(2...6).font(PFont.body)
                    if game.identified && game.title != TitleCleaner.displayTitle(game.databaseTitle) {
                        Button { game.title = TitleCleaner.displayTitle(game.databaseTitle) } label: { ParlorRow(title: "Revert title to database name", symbol: "arrow.uturn.backward", tint: Palette.violetText) }
                    }
                }
                if !game.fileName.isEmpty, !game.isNative {
                    ParlorSection("On this device", tint: Palette.sky) {
                        ParlorRow(title: GameAvailability.of(game).label, symbol: GameAvailability.of(game).playableOffline ? "checkmark.circle" : "icloud", tint: Palette.sky, value: GameAvailability.of(game).playableOffline ? "Plays offline" : nil)
                        if SyncService.shared.isEnabled { KeepToggleButton(game: game) }
                    } footer: { Text("Kept games stay downloaded for offline play, along with their newest save and resume point. Parlor's own clean-up never removes them.") }
                }
                ParlorSection("Play", tint: Palette.mint) {
                    NavigationLink { AchievementsView(game: game) } label: { ParlorRow(title: "Achievements", symbol: "trophy", tint: Palette.mint) }
                    NavigationLink { CheatManagerView(game: game) } label: { ParlorRow(title: "Cheats", glyph: "glyph-cheats", tint: Palette.pink) }
                    Toggle("Favorite", isOn: $game.isFavorite)
                    if cores.count > 1 {
                        Picker("Core", selection: $game.coreOverride) {
                            Text("Default").tag("")
                            ForEach(cores) { Text($0.name).tag($0.id) }
                        }
                    }
                    ParlorRow(title: "System", value: game.systemName)
                    if game.isArcade { ParlorRow(title: "Collection", value: GameCollection.arcadeTitle) }
                    if !game.crc32.isEmpty { ParlorRow(title: "CRC32", value: game.crc32) }
                    ParlorRow(title: "Identified", value: game.identified ? "Yes" : "No")
                    ParlorRow(title: "Played", value: Self.format(game.playSeconds))
                    if !game.identified && !game.isNative { Button { Task { let r = await Importer.identify(game, download: true); status = r.isMatch ? "Identified: \(r.reason)" : r.reason } } label: { ParlorRow(title: "Identify now", symbol: "magnifyingglass", tint: Palette.cyan) } }
                }
            }
            .parlorList()
            .toggleStyle(.parlor).parlorRows()
            .navigationTitle("Edit game")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { try? context.save(); dismiss() } } }
            .onAppear { year = game.releaseYear.map(String.init) ?? ""; coverOverride = UserDefaults.standard.string(forKey: LastFrame.overrideKey(game)) ?? "" }
            #if !os(tvOS)
            .onChange(of: pick) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self), let name = ArtworkService.setCover(imageData: data, for: game) { game.coverFileName = name; status = "Cover updated" }
                }
            }
            #endif
        }
        .parlorScreen(tint: game.system?.neon ?? Palette.pink, floor: false)
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 600)
        #endif
    }

    /// The game's own cabinet, big, with its system sign and title.
    private var hero: some View {
        VStack(spacing: 10) {
            CabinetView(game: game, lit: true).frame(width: 150 * ten)
            Text(game.title).font(PFont.title).multilineTextAlignment(.center).foregroundStyle(Palette.text)
            if let s = game.system {
                HStack(spacing: 6) { Image(s.neonGlyph).renderingMode(.template).resizable().scaledToFit().frame(width: 16, height: 16); Text(s.name).font(PFont.caption) }.foregroundStyle(s.neon)
            }
        }.frame(maxWidth: .infinity).padding(.vertical, 8)
    }

    private func field(_ title: String, text: Binding<String>) -> some View {
        HStack { Text(title).font(PFont.caption).foregroundStyle(Palette.textMuted).frame(width: 78 * ten, alignment: .leading); TextField(title, text: text).font(PFont.body) }
    }

    private func fetch() async {
        if !game.identified { await Importer.identify(game, download: true) }
        let r = await ArtworkService.fetchOutcome(for: game)
        if case .fetched(let name) = r { game.coverFileName = name; status = "Artwork added" } else { status = r.reason }
    }

    static func format(_ s: Double) -> String {
        let m = Int(s / 60)
        return m < 1 ? "Less than a minute" : (m < 60 ? "\(m) min" : "\(m / 60) h \(m % 60) min")
    }
}
