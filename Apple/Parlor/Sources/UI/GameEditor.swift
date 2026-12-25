// SPDX-License-Identifier: AGPL-3.0-or-later
#if !os(tvOS)
import PhotosUI
import UniformTypeIdentifiers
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
    @State private var importingCover = false
    @State private var cropping: CoverSource?
    #endif
    @State private var status: String?
    @State private var coverOverride = ""
    @State private var identifying = false
    @State private var busy = false

    private var cores: [CoreInfo] { CoreInfo.all.filter { $0.systems.contains(game.systemID) && $0.isAvailable } }
    private var canIdentify: Bool { !game.isNative && game.starterID.isEmpty }

    var body: some View {
        NavigationStack {
            List {
                hero.listRowBackground(Color.clear).hideRowSeparator()
                coverSection
                ParlorSection("Details", tint: Palette.pink) {
                    field("Title", text: $game.title)
                    field("Publisher", text: $game.publisher)
                    field("Genre", text: $game.genre)
                    field("Year", text: $year).onChange(of: year) { _, v in game.releaseYear = Int(v) }
                    TextField("Notes", text: $game.notes, axis: .vertical).parlorFieldText().lineLimit(2...6).font(PFont.body)
                    if canIdentify {
                        Button { identifying = true } label: {
                            ParlorRow(title: "Identify…", subtitle: game.identified ? "Matched: \(game.databaseTitle)" : "Pick the right game from the database lists", symbol: "magnifyingglass", tint: Palette.cyan)
                        }
                    }
                    if game.identified && game.title != TitleCleaner.displayTitle(game.databaseTitle) {
                        Button { game.title = TitleCleaner.displayTitle(game.databaseTitle) } label: { ParlorRow(title: "Revert title to database name", symbol: "arrow.uturn.backward", tint: Palette.violetText) }
                    }
                }
                if !game.fileName.isEmpty, !game.isNative {
                    ParlorSection("On this device", tint: Palette.sky) {
                        ParlorRow(title: GameAvailability.of(game).label, symbol: GameAvailability.of(game).playableOffline ? "checkmark.circle" : "icloud", tint: Palette.sky, value: GameAvailability.of(game).playableOffline ? "Plays offline" : nil)
                        if SyncService.shared.isEnabled { GameFileSyncRow(game: game) }
                        if SyncService.shared.isEnabled { KeepToggleButton(game: game) }
                    } footer: { Text("Kept games stay downloaded for offline play, along with their newest save and resume point. Parlor's own clean-up never removes them.") }
                }
                ParlorSection("Play", tint: Palette.mint) {
                    NavigationLink { AchievementsView(game: game) } label: { ParlorRow(title: "Achievements", symbol: "trophy", tint: Palette.mint) }
                    NavigationLink { CheatManagerView(game: game) } label: { ParlorRow(title: "Cheats", glyph: "glyph-cheats", tint: Palette.pink) }
                        .clubLocked(.cheats, "Cheats")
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
                    ParlorRow(title: "Identified", value: game.identified ? "Yes" : (game.identityPinned ? "Not in the list" : "No"))
                    if !game.region.isEmpty { ParlorRow(title: "Region", value: game.region) }
                    ParlorRow(title: "Played", value: Self.format(game.playSeconds)).parlorReadable(radius: Metrics.rSmall)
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
            .parlorSheet(isPresented: $identifying) {
                IdentifySheet(game: game) { msg in status = msg; year = game.releaseYear.map(String.init) ?? "" }.parlorSheetStyle()
            }
            #if !os(tvOS)
            .onChange(of: pick) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self) { cropping = CoverSource(data: data) } else { status = "Could not read that photo" }
                    pick = nil
                }
            }
            .fileImporter(isPresented: $importingCover, allowedContentTypes: [.image]) { r in
                guard case .success(let url) = r else { return }
                if let data = CoverInput.read(url) { cropping = CoverSource(data: data) } else { status = "Could not read that file (pictures up to 60 MB)" }
            }
            .dropDestination(for: URL.self) { urls, _ in
                guard let u = urls.first(where: { (UTType(filenameExtension: $0.pathExtension) ?? .data).conforms(to: .image) }), let data = CoverInput.read(u) else { status = "Drop a picture file to use it as the cover"; return false }
                cropping = CoverSource(data: data); return true
            }
            .sheet(item: $cropping) { src in
                CoverCropSheet(source: src) { data in
                    if ArtworkService.setCustomCover(data, for: game) { try? context.save(); status = "Cover updated. Automatic artwork will not replace it." } else { status = "Could not save the cover" }
                }.parlorSheetStyle()
            }
            #endif
        }
        .parlorScreen(tint: game.system?.neon ?? Palette.pink, floor: false)
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 600)
        #endif
    }

    private var coverSection: some View {
        ParlorSection("Cover", tint: Palette.cyan) {
            #if !os(tvOS)
            PhotosPicker(selection: $pick, matching: .images) { ParlorRow(title: "Choose from Photos", symbol: "photo.on.rectangle", tint: Palette.cyan) }
            Button { importingCover = true } label: { ParlorRow(title: "Choose from Files…", symbol: "folder", tint: Palette.cyan) }
            Button { pasteCover() } label: { ParlorRow(title: "Paste image", symbol: "doc.on.clipboard", tint: Palette.cyan) }
            Button { useLastFrame() } label: { ParlorRow(title: "Use a screenshot", subtitle: "The last picture saved from this game", symbol: "camera.viewfinder", tint: Palette.cyan) }
                .disabled(!FileManager.default.fileExists(atPath: LastFrame.url(for: game).path))
            #endif
            if game.coverIsCustom {
                Button { Task { await resetCover() } } label: { ParlorRow(title: "Reset to the automatic artwork", subtitle: "Removes your cover and looks the game up again", symbol: "arrow.counterclockwise", tint: Palette.mint) }.disabled(busy)
            } else {
                Button { Task { await fetch() } } label: { ParlorRow(title: busy ? "Fetching…" : "Fetch artwork", symbol: "arrow.down.circle", tint: Palette.mint) }.disabled(busy)
                if !game.coverFileName.isEmpty { Button { ArtworkService.removeOwned(game.coverFileName, for: game, except: ""); game.coverFileName = "" } label: { ParlorRow(title: "Remove cover", symbol: "xmark.circle", tint: Palette.red) } }
            }
            Picker("Cover shows", selection: $coverOverride) {
                Text("Default").tag("")
                ForEach(LastFrame.Mode.allCases) { Text($0.rawValue).tag($0.rawValue) }
            }
            .onChange(of: coverOverride) { _, v in UserDefaults.standard.set(v, forKey: LastFrame.overrideKey(game)) }
            if let status { Text(status).font(PFont.caption).foregroundStyle(Palette.textMuted) }
        } footer: {
            #if os(macOS)
            Text("Drop a picture anywhere in this window to use it as the cover. Automatic artwork is fetched only when you ask, from a community collection, and kept on this device. A cover you choose is never replaced by it.")
            #elseif os(tvOS)
            Text("Artwork is fetched only when you ask, from a community collection, and kept on this device. Choose your own cover on iPhone, iPad or Mac; it syncs here.")
            #else
            Text("Automatic artwork is fetched only when you ask, from a community collection, and kept on this device. A cover you choose is never replaced by it.")
            #endif
        }
    }

    #if !os(tvOS)
    private func pasteCover() {
        if let d = CoverInput.clipboard() { cropping = CoverSource(data: d) } else { status = "There is no picture on the clipboard" }
    }
    private func useLastFrame() {
        if let d = try? Data(contentsOf: LastFrame.url(for: game)) { cropping = CoverSource(data: d) } else { status = "This game has no saved screenshot yet. Play it with Resume where I left off on." }
    }
    #endif

    /// The game's own cabinet (or handheld, or console set), big, with its system sign and title.
    private var hero: some View {
        VStack(spacing: 10) {
            switch WallPiece.of(systemID: game.systemID) {
            case .cabinet: CabinetView(game: game, lit: true).frame(width: 150 * ten)
            case .handheld(let form): ArtPieceView(game: game, artID: form.artID, lit: true, top: WallPieceView.room(form.artID)).frame(width: 170 * ten)
            case .console(let form): ArtPieceView(game: game, artID: form.artID, lit: true, top: WallPieceView.room(form.artID)).frame(width: 170 * ten)
            }
            Text(game.title).font(PFont.title).multilineTextAlignment(.center).foregroundStyle(Palette.text)
            if let s = game.system {
                HStack(spacing: 6) { Image(s.neonGlyph).renderingMode(.template).resizable().scaledToFit().frame(width: 16, height: 16); Text(s.name).font(PFont.caption) }.foregroundStyle(s.neon)
            }
        }.frame(maxWidth: .infinity).padding(.vertical, 8)
    }

    private func field(_ title: String, text: Binding<String>) -> some View {
        HStack { Text(title).font(PFont.caption).foregroundStyle(Palette.textMuted).frame(width: 78 * ten, alignment: .leading); TextField(title, text: text).parlorFieldText().font(PFont.body) }
    }

    private func fetch() async {
        busy = true; defer { busy = false }
        if !game.identified && !game.identityPinned { await Importer.identify(game, download: true) }
        let r = await ArtworkService.refresh(game)
        try? context.save()
        if case .fetched = r { status = "Artwork added" } else { status = r.reason }
    }

    private func resetCover() async {
        busy = true; defer { busy = false }
        ArtworkService.clearCustomCover(game)
        try? context.save()
        if game.identified {
            let r = await ArtworkService.refresh(game)
            try? context.save()
            if case .fetched = r { status = "Back to the automatic artwork" } else { status = "Your cover was removed. \(r.reason)." }
        } else { status = "Your cover was removed. Identify the game to get automatic artwork." }
    }

    static func format(_ s: Double) -> String {
        let m = Int(s / 60)
        return m < 1 ? "Less than a minute" : (m < 60 ? "\(m) min" : "\(m / 60) h \(m % 60) min")
    }
}
