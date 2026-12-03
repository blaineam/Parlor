// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftData
import SwiftUI
import TetherKit
import UniformTypeIdentifiers

enum LibraryLayout: String, CaseIterable, Identifiable {
    case grid = "Grid", list = "List", shelf = "Shelves"
    var id: String { rawValue }
    var icon: String { switch self { case .grid: "square.grid.2x2"; case .list: "list.bullet"; case .shelf: "books.vertical" } }
}
enum LibrarySort: String, CaseIterable, Identifiable {
    case title = "Title", recent = "Recently played", added = "Recently added", system = "System"
    var id: String { rawValue }
}

struct LibraryView: View {
    @Environment(\.modelContext) private var context
    @Query private var games: [Game]
    @AppStorage("library.layout") private var layout: LibraryLayout = .grid
    @AppStorage("library.sort") private var sort: LibrarySort = .title
    @State private var search = ""
    @State private var systemFilter: String?
    @State private var playing: Game?
    @State private var editing: Game?
    @State private var importing = false
    @State private var showSettings = false
    @State private var banner: String?
    @State private var sync = SyncService.shared
    @State private var netplayHost: Game?
    @State private var showJoin = false
    @State private var importRun: ImportRun?
    @State private var showStarter = false
    @AppStorage("starter.offered") private var starterOffered = false

    private var visible: [Game] {
        var g = games
        if let f = systemFilter { g = g.filter { f == GameCollection.arcade ? $0.isArcade : $0.systemID == f } }
        if !search.isEmpty { g = g.filter { $0.title.localizedCaseInsensitiveContains(search) || $0.publisher.localizedCaseInsensitiveContains(search) } }
        switch sort {
        case .title: g.sort { $0.sortTitle < $1.sortTitle }
        case .recent: g.sort { ($0.lastPlayedAt ?? .distantPast) > ($1.lastPlayedAt ?? .distantPast) }
        case .added: g.sort { $0.addedAt > $1.addedAt }
        case .system: g.sort { ($0.systemID, $0.sortTitle) < ($1.systemID, $1.sortTitle) }
        }
        return g
    }
    private var systemsInLibrary: [GameSystem] {
        // Real systems only: the Parlor Arcade is a collection shelf, not a console.
        let ids = Set(games.map(\.systemID))
        return GameSystem.all.filter { ids.contains($0.id) && !NativeRuntime.isNative($0.id) }
    }
    private var hasArcade: Bool { games.contains(where: \.isArcade) }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.bg.ignoresSafeArea()
                if games.isEmpty { EmptyLibrary(onImport: { importing = true }, onStarter: { showStarter = true }) } else { content }
            }
            .navigationTitle("Library")
            .toolbar { toolbar }
            .searchable(text: $search, prompt: "Search games")
            .overlay(alignment: .bottom) { if let banner { Text(banner).font(.footnote.bold()).padding(12).background(.ultraThinMaterial, in: Capsule()).padding(.bottom, 20).transition(.opacity) } }
        }
        .tint(Theme.cyan)
        #if !os(tvOS)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data, .folder], allowsMultipleSelection: true) { r in
            if case .success(let urls) = r { Task { await handleImport(urls) } }
        }
        .dropDestination(for: URL.self) { urls, _ in Task { await handleImport(urls) }; return true }
        .onOpenURL { url in Task { await handleImport([url]) } }
        .skinInboxAlert()
        .sheet(item: $importRun) { run in ImportProgressView(progress: run.progress) { importRun = nil } }
        #endif
        .onChange(of: games.count, initial: true) { _, _ in
            // Test hook: `--autoplay <title>` opens that game on launch (used by simulator checks).
            let args = ProcessInfo.processInfo.arguments
            if playing == nil, let i = args.firstIndex(of: "--autoplay"), i + 1 < args.count,
               let g = games.first(where: { $0.title.localizedCaseInsensitiveContains(args[i + 1]) }) { playing = g }
        }
        .sheet(item: $editing) { GameEditor(game: $0) }
        .sheet(isPresented: $showStarter) { StarterPackView() }
        .task {
            // First launch with an empty library: offer the starter pack once. It is opt-in; dismissing it changes nothing.
            if games.isEmpty && !starterOffered { starterOffered = true; showStarter = true }
        }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .modifier(PlayerPresenter(game: $playing))
        .modifier(NetplayPresenter(host: $netplayHost, join: $showJoin))
        .onOpenURL { url in if let c = Lobby.code(fromInvite: url) { NetplayLaunch.pendingCode = c; showJoin = true } }
        .onChange(of: sync.pendingLaunch) { _, id in
            guard let id else { return }
            sync.pendingLaunch = nil
            if let g = games.first(where: { $0.id == id }) { playing = g }
        }
    }

    /// Start a game; if its file lives only in iCloud, download it first (with progress on the cover).
    private func play(_ g: Game) {
        let info = GameInfo(id: g.id.uuidString, title: g.title, systemID: g.systemID, fileName: g.fileName, coreTag: g.coreID,
                            romPresent: g.romURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? true)
        if info.romPresent || !info.hasContent { playing = g; return }
        flash("Downloading \(g.title) from iCloud…")
        Task {
            do { try await sync.ensureROM(info); playing = g }
            catch { flash("Couldn't download \(g.title). Check your connection and try again.") }
        }
    }

    private func resume(_ p: ResumePoint) {
        guard let g = games.first(where: { $0.id.uuidString == p.gameID }) else { return }
        flash(p.availability == .needsDownload ? "Fetching your save from \(p.deviceName.isEmpty ? "iCloud" : p.deviceName)…" : "")
        Task {
            do { try await sync.prepareResume(gameID: p.gameID); play(g) }
            catch { flash("Couldn't fetch the latest save. Starting from what's on this device."); play(g) }
        }
    }

    @ViewBuilder private var content: some View {
        VStack(spacing: 0) {
            if systemsInLibrary.count > 1 || hasArcade { filterBar }
            ScrollView {
                ContinueShelf { resume($0) }
                switch layout {
                case .grid: grid
                case .list: list
                case .shelf: shelves
                }
            }
        }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("All", color: Theme.violet, selected: systemFilter == nil) { systemFilter = nil }
                if hasArcade { chip(GameCollection.arcadeTitle, color: Theme.pink, selected: systemFilter == GameCollection.arcade) { systemFilter = GameCollection.arcade } }
                ForEach(systemsInLibrary) { s in chip(s.short, color: s.color, selected: systemFilter == s.id) { systemFilter = s.id } }
            }.padding(.horizontal, 16).padding(.vertical, 8)
        }
    }
    private func chip(_ t: String, color: Color, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(t).font(.system(.footnote, design: .rounded, weight: .bold)).padding(.horizontal, 12).padding(.vertical, 6)
                .background(selected ? color.opacity(0.9) : Color.white.opacity(0.09), in: Capsule()).foregroundStyle(selected ? Color.black : Color.white)
        }.buttonStyle(.plain)
    }

    private var columns: [GridItem] { [GridItem(.adaptive(minimum: tvOrMac ? 190 : 140, maximum: 220), spacing: 16)] }
    private var tvOrMac: Bool {
        #if os(iOS)
        return false
        #else
        return true
        #endif
    }

    private var grid: some View {
        LazyVGrid(columns: columns, spacing: 20) {
            ForEach(visible) { g in
                Button { play(g) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        CoverView(game: g).aspectRatio(1, contentMode: .fit).syncBadge(g.id)
                        Text(g.title).font(.system(.subheadline, design: .rounded, weight: .semibold)).lineLimit(2).foregroundStyle(.white)
                        Text(g.systemShort).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                .contextMenu { menu(g) }
            }
        }.padding(16)
    }

    private var list: some View {
        LazyVStack(spacing: 0) {
            ForEach(visible) { g in
                Button { play(g) } label: {
                    HStack(spacing: 14) {
                        CoverView(game: g).frame(width: 54, height: 54).syncBadge(g.id)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(g.title).font(.system(.body, design: .rounded, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                            Text([g.systemName, g.releaseYear.map(String.init), g.publisher.isEmpty ? nil : g.publisher].compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        if g.isFavorite { Image(systemName: "heart.fill").foregroundStyle(Theme.pink) }
                    }.padding(.horizontal, 16).padding(.vertical, 8).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu { menu(g) }
                Divider().overlay(.white.opacity(0.08)).padding(.leading, 84)
            }
        }
    }

    private var shelves: some View {
        LazyVStack(alignment: .leading, spacing: 26) {
            shelf(title: GameCollection.arcadeTitle, color: Theme.pink, rows: visible.filter(\.isArcade))
            ForEach(systemsInLibrary) { s in shelf(title: s.name, color: s.color, rows: visible.filter { $0.systemID == s.id }) }
        }.padding(.vertical, 16)
    }

    @ViewBuilder private func shelf(title: String, color: Color, rows: [Game]) -> some View {
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack { Circle().fill(color).frame(width: 10, height: 10); Text(title).font(.system(.headline, design: .rounded, weight: .heavy)); Text("\(rows.count)").font(.caption).foregroundStyle(.secondary) }.padding(.horizontal, 16)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(rows) { g in
                            Button { play(g) } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    CoverView(game: g).frame(width: tvOrMac ? 170 : 124, height: tvOrMac ? 170 : 124).syncBadge(g.id)
                                    Text(g.title).font(.caption.weight(.semibold)).lineLimit(2).frame(width: tvOrMac ? 170 : 124, alignment: .leading).foregroundStyle(.white)
                                }
                            }.buttonStyle(.plain).contextMenu { menu(g) }
                        }
                    }.padding(.horizontal, 16)
                }
            }
        }
    }

    @ViewBuilder private func menu(_ g: Game) -> some View {
        Button { play(g) } label: { Label("Play", systemImage: "play.fill") }
        if NetplayAvailability.isAvailable(g) { Button { netplayHost = g } label: { Label("Play with friends…", systemImage: "person.2.wave.2") } }
        Button { g.isFavorite.toggle(); try? context.save() } label: { Label(g.isFavorite ? "Unfavorite" : "Favorite", systemImage: g.isFavorite ? "heart.slash" : "heart") }
        Button { editing = g } label: { Label("Edit info", systemImage: "pencil") }
        Button { Task { await fetchArt(g) } } label: { Label("Fetch artwork", systemImage: "photo") }
        Button(role: .destructive) { delete(g) } label: { Label("Remove", systemImage: "trash") }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Menu {
                Picker("Layout", selection: $layout) { ForEach(LibraryLayout.allCases) { Label($0.rawValue, systemImage: $0.icon).tag($0) } }
                Picker("Sort", selection: $sort) { ForEach(LibrarySort.allCases) { Text($0.rawValue).tag($0) } }
            } label: { Image(systemName: layout.icon) }.accessibilityLabel("Layout and sort")
        }
        #if !os(tvOS)
        ToolbarItem(placement: .primaryAction) { Button { importing = true } label: { Image(systemName: "plus") }.accessibilityLabel("Add games") }
        #endif
        ToolbarItem(placement: .primaryAction) { Button { showStarter = true } label: { Image(systemName: "gift") }.accessibilityLabel("Starter pack") }
        ToolbarItem(placement: .primaryAction) { Button { showJoin = true } label: { Image(systemName: "person.badge.plus") }.accessibilityLabel("Join a friend's game") }
        ToolbarItem(placement: .primaryAction) { Button { showSettings = true } label: { Image(systemName: "gearshape") }.accessibilityLabel("Settings") }
    }

    private func handleImport(_ allURLs: [URL]) async {
        let skins = allURLs.filter(SkinInbox.owns)
        if !skins.isEmpty { SkinInbox.shared.handle(skins) }
        let urls = allURLs.filter { !SkinInbox.owns($0) }
        guard !urls.isEmpty else { return }
        let progress = ImportProgress()
        #if !os(tvOS)
        importRun = ImportRun(progress: progress)
        #endif
        let r = await Importer.importFiles(urls, into: context, progress: progress)
        if !r.added.isEmpty { sync.syncSoon(delay: 2) }
        var parts: [String] = []
        if !r.added.isEmpty { parts.append("Added \(r.added.count)") }
        if r.duplicates > 0 { parts.append("\(r.duplicates) already in library") }
        if !r.unsupported.isEmpty { parts.append("\(r.unsupported.count) not imported") }
        if r.cancelled { parts.append("stopped early") }
        flash(parts.joined(separator: " · "))
    }
    private func fetchArt(_ g: Game) async {
        if !g.identified { await Importer.identify(g, download: true) }
        if let name = await ArtworkService.fetchCover(for: g) { g.coverFileName = name; try? context.save(); flash("Artwork added") } else { flash("No artwork found. You can add your own in Edit info.") }
    }
    private func delete(_ g: Game) {
        if let u = g.romStorageURL, !g.isNative { try? FileManager.default.removeItem(at: u) }
        context.delete(g); try? context.save()
    }
    private func flash(_ s: String) {
        guard !s.isEmpty else { return }
        withAnimation { banner = s }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { withAnimation { banner = nil } }
    }
}

struct EmptyLibrary: View {
    let onImport: () -> Void
    let onStarter: () -> Void
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "gamecontroller.fill").font(.system(size: 54)).foregroundStyle(Theme.cyan)
            Text("Your library is empty").font(.system(.title2, design: .rounded, weight: .heavy))
            #if os(tvOS)
            Text("Add games on your iPhone, iPad or Mac, then turn on iCloud sync in Settings here. Your library, game files and saves appear on this Apple TV.").multilineTextAlignment(.center).foregroundStyle(.secondary)
            #else
            Text("Add games you own, or free homebrew. Drop files here or tap Add.").multilineTextAlignment(.center).foregroundStyle(.secondary)
            Button("Add games", action: onImport).buttonStyle(.borderedProminent).tint(Theme.mint).foregroundStyle(.black)
            #endif
            Button { onStarter() } label: { Label("Get the free starter pack", systemImage: "gift.fill") }.buttonStyle(.bordered).tint(Theme.pink)
            Text("Free, legal homebrew and Parlor's own arcade games. Opt-in, no account.").font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }.padding(32)
    }
}

/// Full-screen on iOS/tvOS, a sheet on macOS.
struct PlayerPresenter: ViewModifier {
    @Binding var game: Game?
    func body(content: Content) -> some View {
        #if os(macOS)
        content.sheet(item: $game) { PlayerView(game: $0).frame(minWidth: 720, minHeight: 560) }
        #else
        content.fullScreenCover(item: $game) { PlayerView(game: $0) }
        #endif
    }
}

/// Presents the "Play with friends" flow full-screen (sheet on macOS).
struct NetplayPresenter: ViewModifier {
    @Binding var host: Game?
    @Binding var join: Bool
    func body(content: Content) -> some View {
        #if os(macOS)
        content
            .sheet(item: $host) { NetplayFlow(entry: .host($0)).frame(minWidth: 720, minHeight: 560) }
            .sheet(isPresented: $join) { NetplayFlow(entry: .join).frame(minWidth: 720, minHeight: 560) }
        #else
        content
            .fullScreenCover(item: $host) { NetplayFlow(entry: .host($0)) }
            .fullScreenCover(isPresented: $join) { NetplayFlow(entry: .join) }
        #endif
    }
}
