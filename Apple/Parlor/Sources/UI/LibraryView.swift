// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftData
import SwiftUI
import TetherKit
import UniformTypeIdentifiers

enum LibraryLayout: String, CaseIterable, Identifiable {
    case wall = "Wall", grid = "Grid", list = "List", shelf = "Shelves"
    var id: String { rawValue }
    var icon: String { switch self { case .wall: "square.grid.3x2.fill"; case .grid: "square.grid.2x2"; case .list: "list.bullet"; case .shelf: "books.vertical" } }
    var blurb: String { switch self { case .wall: "Cabinets"; case .grid: "Covers"; case .list: "List"; case .shelf: "Media shelf" } }
    /// `--layout` launch argument: the case name or the menu title, in any case ("shelf" and "shelves" both mean `.shelf`).
    init?(argument: String) {
        let a = argument.lowercased()
        guard let match = Self.allCases.first(where: { "\($0)" == a || $0.rawValue.lowercased() == a }) else { return nil }
        self = match
    }
}
enum LibrarySort: String, CaseIterable, Identifiable {
    case title = "Title", recent = "Recently played", added = "Recently added", system = "System"
    var id: String { rawValue }
}

/// Sidebar destinations (Mac, iPad). On iPhone and Apple TV the same choices are chips.
enum SidebarItem: Hashable { case all, favorites, recent, offline, system(String) }

struct LibraryView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif
    @Query private var games: [Game]
    @AppStorage(ScreenScraperConfig.enabledKey) private var scansOn = false
    @AppStorage("library.layout") private var layout: LibraryLayout = .shelf
    @AppStorage("library.sort") private var sort: LibrarySort = .title
    @State private var search = ""
    @State private var selection: SidebarItem? = .all
    @State private var era: Era?
    @State private var detailSystem: GameSystem?
    @State private var playing: Game?
    @State private var launching = false
    @State private var editing: Game?
    @State private var identifyingGame: Game?
    @State private var importing = false
    @State private var showSettings = false
    @State private var showRomm = false
    /// Set when a RomM server is connected (the password is in the Keychain); shows the RomM button.
    @AppStorage(RommConfig.addressKey) private var rommAddress = ""
    @State private var banner: String?
    @State private var netplayHost: Game?
    @State private var netplayUnavailable: String?
    #if !os(tvOS)
    @State private var remoteSeatHost: Game?
    @State private var guestInvite: RemoteInvite?
    #endif
    @State private var showJoin = false
    @State private var showLobby = false
    @State private var importRun: ImportRun?
    @State private var sync = SyncService.shared
    @State private var showStarter = false
    #if os(tvOS)
    /// Apple TV focus: the tile that had focus last, so moving down from the top buttons or the filter chips lands back on it.
    @FocusState private var focusedTile: UUID?
    @State private var lastTile: UUID?
    #endif
    @AppStorage("starter.offered") private var starterOffered = false
    @Namespace private var chipNS
    #if !os(tvOS)
    /// Debug builds: `--hide-sidebar` opens the library detail-only, so store screenshots show the shelf without the system list.
    @State private var columnVisibility: NavigationSplitViewVisibility = {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("--hide-sidebar") ? .detailOnly : .automatic
        #else
        .automatic
        #endif
    }()
    #endif

    /// The room the library has. An unfolded iPhone Duo is an iPhone with an iPad-sized inner screen, so the layout follows
    /// the width, not only the size class.
    @State private var containerSize = CGSize.zero

    private var usesSidebar: Bool {
        #if os(macOS)
        true
        #elseif os(iOS)
        LibraryRoom.usesSidebar(containerSize, regularWidth: sizeClass == .regular)
        #else
        false
        #endif
    }
    private var systemFilter: String? { if case .system(let id) = selection { id } else { nil } }
    private var favoritesOnly: Bool { selection == .favorites }
    private var recentOnly: Bool { selection == .recent }
    private var offlineOnly: Bool { selection == .offline }
    /// The "Available offline" filter is worth showing once some game lives only in iCloud.
    private var showsOfflineFilter: Bool { sync.isEnabled && games.contains { GameAvailability.of($0) == .inICloud } }
    private var hasPlayed: Bool { games.contains { $0.lastPlayedAt != nil } }

    private var visible: [Game] {
        var g = games
        if let f = systemFilter { g = g.filter { f == GameCollection.arcade ? $0.isArcade : $0.systemID == f } }
        if favoritesOnly { g = g.filter(\.isFavorite) }
        if recentOnly { g = g.filter { $0.lastPlayedAt != nil } }
        if offlineOnly { g = g.filter { GameAvailability.of($0).playableOffline } }
        if let era { g = g.filter { !$0.isArcade && $0.system?.look.era == era } }   // the Parlor Arcade has no era of its own
        if !search.isEmpty { g = g.filter { $0.title.localizedCaseInsensitiveContains(search) || $0.publisher.localizedCaseInsensitiveContains(search) } }
        switch sort {
        case .title: g.sort { $0.sortTitle < $1.sortTitle }
        case .recent: g.sort { ($0.lastPlayedAt ?? .distantPast) > ($1.lastPlayedAt ?? .distantPast) }
        case .added: g.sort { $0.addedAt > $1.addedAt }
        case .system: g.sort { ($0.systemID, $0.sortTitle) < ($1.systemID, $1.sortTitle) }
        }
        if recentOnly { g.sort { ($0.lastPlayedAt ?? .distantPast) > ($1.lastPlayedAt ?? .distantPast) } }   // Recently played is always newest first
        return g
    }
    private var systemsInLibrary: [GameSystem] {
        // Real systems only: the Parlor Arcade is a collection shelf, not a console.
        let ids = Set(games.map(\.systemID))
        return GameSystem.all.filter { ids.contains($0.id) && !NativeRuntime.isNative($0.id) }
    }
    private var erasInLibrary: Set<Era> { Set(systemsInLibrary.map { $0.look.era }) }
    private var hasArcade: Bool { games.contains(where: \.isArcade) }
    private var continuePlaying: [Game] {
        guard search.isEmpty, systemFilter == nil, !favoritesOnly, !recentOnly, !offlineOnly else { return [] }
        return Array(games.filter { $0.lastPlayedAt != nil }.sorted { ($0.lastPlayedAt ?? .distantPast) > ($1.lastPlayedAt ?? .distantPast) }.prefix(8))
    }

    var body: some View {
        // A ZStack, not a Group: a Group hands the modifiers below to whichever shell is showing, so folding or unfolding an
        // iPhone Duo (which swaps shells) would take the player and any open sheet down with it.
        ZStack {
            #if os(tvOS)
            stackShell
            #else
            if usesSidebar { splitShell } else { stackShell }
            #endif
        }
        .parlorScreen()
        .parlorToast($banner)
        #if os(iOS)
        .background(GeometryReader { g in Color.clear.onAppear { containerSize = g.size }.onChange(of: g.size) { _, n in containerSize = n } })
        #endif
        #if !os(tvOS)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data, .folder], allowsMultipleSelection: true) { r in
            if case .success(let urls) = r { Task { await handleImport(urls) } }
        }
        .dropDestination(for: URL.self) { urls, _ in Task { await handleImport(urls) }; return true }
        .onOpenURL { url in if url.isFileURL { Task { await handleImport([url]) } } }
        .skinInboxAlert()
        .sheet(item: $importRun) { run in ImportProgressView(progress: run.progress) { importRun = nil } }
        #endif
        .onChange(of: games.count, initial: true) { _, _ in
            // Test hooks used by simulator checks: `--autoplay <title>` opens a game on launch.
            let args = ProcessInfo.processInfo.arguments
            if playing == nil, let i = args.firstIndex(of: "--autoplay"), i + 1 < args.count,
               let g = games.first(where: { $0.title.localizedCaseInsensitiveContains(args[i + 1]) }) { playing = g }
            #if DEBUG && os(macOS)
            // `--autoplay-rom <path> --autoplay-rom-system <id>`: plays a file that is not in the library (the bundled homebrew under
            // Showcase/roms) as a throwaway game with a fixed id, so checks never touch or depend on the player's own games.
            // The debug report removes the throwaway's states and battery save at the end.
            if playing == nil, let i = args.firstIndex(of: "--autoplay-rom"), i + 1 < args.count,
               let j = args.firstIndex(of: "--autoplay-rom-system"), j + 1 < args.count {
                let path = args[i + 1]
                let up = String(repeating: "../", count: LibraryPaths.roms.pathComponents.count)
                let g = Game(title: URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent, systemID: args[j + 1], fileName: up + path)
                g.id = DebugThrowaway.id(for: path)
                playing = g
            }
            #endif
            // `--autoplay-system <id> [--autoplay-index n]`: the n-th game of a system (titles are the owner's, so tests pick by system).
            if playing == nil, let i = args.firstIndex(of: "--autoplay-system"), i + 1 < args.count {
                let n = args.firstIndex(of: "--autoplay-index").flatMap { $0 + 1 < args.count ? Int(args[$0 + 1]) : nil } ?? 0
                let of = games.filter { $0.systemID == args[i + 1] && !$0.fileName.isEmpty }.sorted { $0.fileName < $1.fileName }
                if n < of.count { playing = of[n] }
            }
        }
        .task { ScreenshotHooks.apply(layout: $layout, showSettings: $showSettings, showJoin: $showJoin, editing: $editing, games: games, selection: $selection) }
        #if DEBUG
        // `--era bit8|bit16|bit3d|handheld`: opens with that era's shelves only (store screenshots of the Media shelf).
        .task {
            let a = ProcessInfo.processInfo.arguments
            if let i = a.firstIndex(of: "--era"), i + 1 < a.count, let e = Era(rawValue: a[i + 1]) { era = e }
        }
        #endif
        .parlorSheet(item: $editing) { GameEditor(game: $0).parlorSheetStyle() }
        .parlorSheet(item: $identifyingGame) { g in IdentifySheet(game: g) { flash($0) }.parlorSheetStyle() }
        // A cover chosen on another device arrives with the library row; write its file here.
        // A starter game's cover (or any cover file) missing on this device is restored from the bundle / the synced bytes.
        .task(id: games.map(\.coverFileName)) {
            ArtworkService.restoreCustomCovers(games)
            if StarterPack.repairCovers(games) > 0 { try? context.save() }
        }
        // Games that synced in from another device show their art without tapping "Fetch missing artwork" (Apple TV included).
        .task(id: games.filter { ArtworkService.needsBackfill($0) }.map(\.id)) {
            // Keep going until every synced game has art: a miss (slow server, brief outage) is retried every few minutes.
            while !Task.isCancelled {
                _ = await ArtworkService.backfill(games)
                guard games.contains(where: { ArtworkService.needsBackfill($0) }) else { break }
                try? await Task.sleep(for: .seconds(120))
            }
        }
        // Opt-in real cartridge/disc scans (Settings > Cartridge and disc art): slow, rate-limited, never blocks anything.
        .task(id: (scansOn ? "on" : "off") + games.filter { MediaScanService.needsScan($0) }.map { $0.id.uuidString }.joined()) {
            while !Task.isCancelled, ScreenScraperConfig.isActive {
                _ = await MediaScanService.backfill(games)
                guard games.contains(where: { MediaScanService.needsScan($0) }) else { break }
                try? await Task.sleep(for: .seconds(300))
            }
        }
        .parlorSheet(isPresented: $showStarter) { StarterPackView().parlorSheetStyle() }
        .task {
            // First launch with an empty library: offer the starter pack once. Opt-in; dismissing it changes nothing.
            // A profile whose library is still arriving from iCloud is not "empty": wait for its first load (tvOS profiles).
            #if DEBUG
            // Debug check hook: `--install-starter` installs every bundled starter game (use with PARLOR_DATA_ROOT, a scratch library).
            if ProcessInfo.processInfo.arguments.contains("--install-starter"), let c = StarterPack.catalog() {
                // `--starter-only arcade` installs one collection, `--starter-ids a,b,c` named entries (the store-screenshot rig shows no trademarked titles).
                var picked = c.entries
                let sa = ProcessInfo.processInfo.arguments
                if let k = sa.firstIndex(of: "--starter-only"), k + 1 < sa.count { picked = picked.filter { $0.collection == sa[k + 1] } }
                if let k = sa.firstIndex(of: "--starter-ids"), k + 1 < sa.count { let ids = Set(sa[k + 1].split(separator: ",").map(String.init)); picked = picked.filter { ids.contains($0.id) } }
                StarterPack.install(picked, into: context)
                // `--seed-extra <dir>`: library rows (no ROM) for the freely licensed homebrew of systems the starter pack does not ship, with covers drawn by tools/capture/make_seed_covers.py.
                if let k = sa.firstIndex(of: "--seed-extra"), k + 1 < sa.count { DebugSeedExtra.install(from: URL(fileURLWithPath: sa[k + 1]), into: context) }
                #if !os(tvOS)
                // `--remote-seat-auto "<title>"`: open the browser-seat invite for that bundled game (simulator checks, scratch library only).
                let a = ProcessInfo.processInfo.arguments
                if let i = a.firstIndex(of: "--remote-seat-auto"), i + 1 < a.count {
                    UserDefaults.standard.set(true, forKey: RemoteSeatFlag.key)
                    for _ in 0..<40 { if let g = games.first(where: { $0.title.localizedCaseInsensitiveContains(a[i + 1]) }) { remoteSeatHost = g; break }; try? await Task.sleep(for: .milliseconds(250)) }
                }
                // `--netplay-auto-host "<title>"` opens the host flow; `--netplay-auto-join` opens the join sheet and joins `--netplay-code` (loading-screen checks with `-netplay.relayURL`).
                if let i = a.firstIndex(of: "--netplay-auto-host"), i + 1 < a.count {
                    for _ in 0..<40 { if let g = games.first(where: { $0.title.localizedCaseInsensitiveContains(a[i + 1]) }) { netplayHost = g; break }; try? await Task.sleep(for: .milliseconds(250)) }
                }
                if a.contains("--netplay-auto-join") { showJoin = true }
                #endif
                return
            }
            #endif
            while !ProfileRuntime.model.firstLoadDone { try? await Task.sleep(for: .milliseconds(500)) }
            if games.isEmpty && !starterOffered && !ProcessInfo.processInfo.arguments.contains("--seed-demo") { starterOffered = true; showStarter = true }
        }
        .parlorSheet(isPresented: $showSettings) { SettingsView().parlorSheetStyle() }
        .parlorSheet(isPresented: $showRomm) { RommLibraryView(onPlay: { g in showRomm = false; Task { try? await Task.sleep(nanoseconds: 600_000_000); play(g) } }).parlorSheetStyle() }
        .parlorSheet(item: $detailSystem) { s in SystemDetailView(system: s, gameCount: games.filter { $0.systemID == s.id }.count).parlorSheetStyle() }
        .modifier(PlayerPresenter(game: $playing))
        .modifier(PlansOfferHost(playing: playing?.id))
        .overlay { HandoffProgressCard() }
        .modifier(TopShelfHooks(games: games, play: play))
        .modifier(NetplayPresenter(host: $netplayHost, join: $showJoin, lobby: $showLobby))
        .alert("Remote play isn't available for this game", isPresented: Binding(get: { netplayUnavailable != nil }, set: { if !$0 { netplayUnavailable = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(netplayUnavailable ?? "") }
        #if !os(tvOS)
        .modifier(RemoteSeatPresenter(game: $remoteSeatHost))
        .modifier(RemoteSeatGuestPresenter(invite: $guestInvite))
        #endif
        .onOpenURL { url in
            #if !os(tvOS)
            if let page = RemoteSeatPolicy.seatURL(fromAppLink: url, relay: RemoteSeatModel.relayURL) { guestInvite = RemoteInvite(url: page); return }
            #endif
            if let c = Lobby.code(fromInvite: url) { NetplayLaunch.pendingCode = c; showJoin = true }
        }
        .onChange(of: sync.pendingLaunch) { _, id in
            guard let id else { return }
            sync.pendingLaunch = nil
            if let g = games.first(where: { $0.id == id }) { play(g) }
        }
    }

    /// Start a game; if its file lives only in iCloud, download it first.
    private func play(_ g: Game) {
        if launching { return }   // a second tap while the first is still preparing must not queue another start
        // A bundled game whose file is missing here (a synced row from another device, a wiped library) comes back from the app itself.
        if !g.starterID.isEmpty { StarterPack.restoreROM(for: g) }
        let info = GameInfo(id: g.id.uuidString, title: g.title, systemID: g.systemID, fileName: g.fileName, coreTag: g.coreID,
                            romPresent: g.romURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? true)
        if info.romPresent || !info.hasContent { launch(g, info); return }
        // Not on this device yet. With no network there is nothing to wait for: say so at once instead of timing out.
        if sync.isOffline {
            flash("You're offline, and \(g.title) isn't downloaded on this device. Connect to download it. To play offline next time, turn on Keep games downloaded in Settings.")
            return
        }
        flash("Downloading \(g.title) from iCloud…")
        Task {
            do { try await sync.ensureROM(info); launch(g, info) }
            catch {
                if sync.isOffline { flash("You're offline, so \(g.title) couldn't be downloaded. Try again when you're connected.") }
                else if let e = error as? LocalizedError, let m = e.errorDescription { flash("\(g.title): \(m)") }
                else { flash("Couldn't download \(g.title) (\(RomSync.describe(error))). Check your connection and try again.") }
            }
        }
    }

    /// Start the player only after this game's cloud saves (battery save + auto-resume state) are on the device.
    private func launch(_ g: Game, _ info: GameInfo) {
        guard info.hasContent, sync.isEnabled, !sync.isOffline else { playing = g; return }
        // Fetching the cloud saves can take several seconds: say so at once, or the tap looks like it did nothing.
        launching = true
        flash("Opening \(g.title)…")
        Task { await sync.prepareSaves(info); launching = false; playing = g }
    }

    private func resume(_ p: ResumePoint) {
        guard let g = games.first(where: { $0.id.uuidString == p.gameID }) else { return }
        sync.dismissOffer()
        // Progress (waiting, game file, save) shows in the "Picking up" card; Cancel there leaves everything as it was.
        sync.pickUp(gameID: p.gameID, device: p.deviceName) { play(g) }
    }

    // MARK: shells

    private var stackShell: some View {
        NavigationStack {
            VStack(spacing: 0) {
                header
                #if os(tvOS)
                libraryBody
                    .parlorFocusSection()
                    .defaultFocus($focusedTile, lastTile)
                #else
                libraryBody
                #endif
            }
            #if os(tvOS)
            .environment(\.tileFocus, $focusedTile)
            .onChange(of: focusedTile) { _, new in if let new { lastTile = new } }
            #endif
            .background(ParlorBackdrop())
            #if os(iOS)
            .toolbar(.hidden, for: .navigationBar)
            #endif
        }
    }

    #if !os(tvOS)
    private var splitShell: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebar
                #if os(macOS)
                .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 300)
                #endif
        } detail: {
            NavigationStack {
                libraryBody
                    .background(ParlorBackdrop())
                    .navigationTitle(title)
                    .searchable(text: $search, prompt: "Search games")
                    .toolbar { toolbar }
                    #if os(macOS)
                    .toolbarBackground(.hidden, for: .windowToolbar)
                    #endif
            }
        }
        .navigationSplitViewStyle(.balanced)
    }

    private var title: String {
        switch selection {
        case .favorites: "Favorites"
        case .recent: "Recently played"
        case .offline: "Available offline"
        case .system(let id): GameSystem.byID(id)?.name ?? "Library"
        default: "Library"
        }
    }

    private var sidebar: some View {
        List(selection: $selection) {
            Section {
                NeonText("Parlor", font: PFont.wordmark(40), glow: 12)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
                    .listRowBackground(Color.clear).hideRowSeparator()
            }
            Section {
                sidebarRow("All games", symbol: "square.grid.2x2.fill", tint: Palette.pink, count: games.count).tag(SidebarItem.all)
                sidebarRow("Recently played", symbol: "clock.fill", tint: Palette.cyan, count: games.filter { $0.lastPlayedAt != nil }.count).tag(SidebarItem.recent)
                sidebarRow("Favorites", symbol: "heart.fill", tint: Palette.red, count: games.filter(\.isFavorite).count).tag(SidebarItem.favorites)
                if showsOfflineFilter { sidebarRow("Available offline", symbol: "arrow.down.circle.fill", tint: Palette.mint, count: games.filter { GameAvailability.of($0).playableOffline }.count).tag(SidebarItem.offline) }
            }
            SystemSidebarSections(systems: systemsInLibrary) { s in
                HStack(spacing: 10) {
                    SystemIcon(s, size: 20)
                    Text(s.name).font(PFont.callout).foregroundStyle(Palette.text).lineLimit(1)
                    Spacer()
                    Text("\(games.filter { $0.systemID == s.id }.count)").font(PFont.mono).foregroundStyle(Palette.textMuted)
                }
                .contentShape(Rectangle())
                .contextMenu { Button { detailSystem = s } label: { Label("About \(s.name)", systemImage: "info.circle") } }
                .tag(SidebarItem.system(s.id))
            }
            Section {
                Button { showLobby = true } label: { sidebarRow("Start a lobby", symbol: "person.3.fill", tint: Palette.mint, count: nil) }.buttonStyle(.plain)
                Button { showJoin = true } label: { sidebarRow("Join a friend", symbol: "person.badge.plus", tint: Palette.cyan, count: nil) }.buttonStyle(.plain)
                Button { showSettings = true } label: { sidebarRow("Settings", symbol: "gearshape.fill", tint: Palette.violet, count: nil) }.buttonStyle(.plain)
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge: .bottom) { Text("Free and open source").font(PFont.caption).foregroundStyle(Palette.textFaint).padding(8) }
    }

    private func sidebarRow(_ title: String, symbol: String? = nil, glyph: String? = nil, tint: Color, count: Int?) -> some View {
        HStack(spacing: 10) {
            Group {
                if let glyph { Image(glyph).renderingMode(.template).resizable().scaledToFit() } else if let symbol { Image(systemName: symbol) }
            }
            .foregroundStyle(tint).frame(width: 20, height: 20)
            Text(title).font(PFont.callout).foregroundStyle(Palette.text).lineLimit(1)
            Spacer()
            if let count { Text("\(count)").font(PFont.mono).foregroundStyle(Palette.textMuted) }
        }
        .contentShape(Rectangle())
    }

    #endif

    // MARK: header (iPhone / Apple TV)

    private var header: some View {
        VStack(spacing: 10 * ten) {
            HStack(spacing: 10) {
                NeonText("Parlor", font: PFont.wordmark(46 * ten), glow: 14)
                Spacer(minLength: 8)
                headerButtons
            }
            // Apple TV: the whole row is one focus section, so moving up from anywhere on the shelves reaches the top buttons.
            .parlorFocusSection()
            #if os(tvOS)
            .onMoveCommand { if $0 == .down, !showsFilterBar { returnToLastTile() } }
            #endif
            #if !os(tvOS)
            searchField
            #endif
            if showsFilterBar {
                filterBar.parlorFocusSection()
                    #if os(tvOS)
                    .onMoveCommand { if $0 == .down { returnToLastTile() } }
                    #endif
            }
        }
        .padding(.horizontal, 16 * ten).padding(.top, 6 * ten).padding(.bottom, 6)
    }

    private var showsFilterBar: Bool { systemsInLibrary.count > 1 || hasArcade || games.contains(where: \.isFavorite) || showsOfflineFilter }

    #if os(tvOS)
    /// Moving down out of the top buttons or the chip row goes back to the tile that had focus, not to whichever tile is nearest.
    private func returnToLastTile() { if let t = lastTile { focusedTile = t } }
    #endif

    @ViewBuilder private var headerButtons: some View {
        HStack(spacing: 10) {
            PlansCornerButton(still: playing != nil)
            layoutMenu
            #if !os(tvOS)
            Button { importing = true } label: { Image(systemName: "plus") }.buttonStyle(.parlorIcon()).accessibilityLabel("Add games")
            #endif
            if !rommAddress.isEmpty { Button { showRomm = true } label: { Image(systemName: "externaldrive.connected.to.line.below") }.buttonStyle(.parlorIcon()).accessibilityLabel("RomM server").accessibilityIdentifier("header.romm") }
            Button { showStarter = true } label: { Image(systemName: "gift") }.buttonStyle(.parlorIcon()).accessibilityLabel("Starter games").accessibilityIdentifier("header.starter")
            Button { showLobby = true } label: { Image(systemName: "person.3.fill") }.buttonStyle(.parlorIcon()).accessibilityLabel("Start a lobby").accessibilityIdentifier("header.lobby")
            Button { showJoin = true } label: { Image(systemName: "person.badge.plus") }.buttonStyle(.parlorIcon()).accessibilityLabel("Join a friend's game").accessibilityIdentifier("header.join")
            Button { showSettings = true } label: { Image(systemName: "gearshape") }.buttonStyle(.parlorIcon()).accessibilityLabel("Settings").accessibilityIdentifier("header.settings")
        }
    }

    private var layoutMenu: some View {
        Menu {
            Picker("Layout", selection: $layout) { ForEach(LibraryLayout.allCases) { Label($0.rawValue, systemImage: $0.icon).tag($0) } }
            Picker("Sort", selection: $sort) { ForEach(LibrarySort.allCases) { Text($0.rawValue).tag($0) } }
        } label: { Image(systemName: layout.icon) }
        .buttonStyle(.parlorIcon()).accessibilityLabel("Layout and sort").accessibilityIdentifier("header.layout")
    }

    #if !os(tvOS)
    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Palette.textMuted)
            TextField("Search games", text: $search).font(PFont.body).textFieldStyle(.plain).autocorrectionDisabled()
            if !search.isEmpty { Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.textMuted) }.buttonStyle(.plain).accessibilityLabel("Clear search") }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(Capsule().fill(Palette.booth))
    }
    #endif

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                NeonChip(title: "All", selected: selection == .all || selection == nil, namespace: chipNS) { selection = .all }
                if hasPlayed { NeonChip(title: "Recent", selected: selection == .recent, namespace: chipNS) { selection = .recent } }
                if games.contains(where: \.isFavorite) { NeonChip(title: "Favorites", selected: selection == .favorites, namespace: chipNS) { selection = .favorites } }
                if showsOfflineFilter { NeonChip(title: "Available offline", selected: selection == .offline, namespace: chipNS) { selection = .offline } }
                if hasArcade { NeonChip(title: GameCollection.arcadeTitle, color: Palette.pink, dot: true, selected: systemFilter == GameCollection.arcade, namespace: chipNS) { selection = .system(GameCollection.arcade) } }
                ForEach(systemsInLibrary) { s in
                    SystemChip(system: s, selected: systemFilter == s.id, namespace: chipNS) { selection = .system(s.id) }
                }
            }.padding(.vertical, 4).padding(.horizontal, 2)
        }
        .scrollClipDisabled()
    }

    // MARK: body

    @ViewBuilder private var libraryBody: some View {
        if games.isEmpty {
            ScrollView { EmptyLibrary(onImport: { importing = true }, onStarters: { showStarter = true }).padding(.top, 40) }
        } else if visible.isEmpty {
            EmptyState(glyph: "glyph-empty-search", title: "Nothing on this wall", message: search.isEmpty ? "No games match this filter yet." : "No games match “\(search)”.", tint: Palette.violet)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 22 * ten) {
                    if sync.isOffline { OfflineStrip() }
                    ContinueOfferCard { o in if let p = sync.resumePoints.first(where: { $0.gameID == o.gameID }) { resume(p) } }
                    if !sync.resumePoints.isEmpty { ContinueShelf { resume($0) } } else if !continuePlaying.isEmpty { continueRow }
                    if erasInLibrary.count > 1 { EraStrip(selection: $era, available: erasInLibrary).padding(.horizontal, 16 * ten) }
                    switch layout {
                    case .wall: wall
                    case .grid: grid
                    case .list: list
                    case .shelf: if recentOnly { grid } else { shelves }
                    }
                }
                .padding(.vertical, 8)
            }
            #if DEBUG
            .modifier(DebugScrollOffset())
            #endif
        }
    }

    private func sectionTitle(_ t: String, tint: Color = Palette.pink) -> some View {
        Text(t).font(PFont.headline).foregroundStyle(Palette.text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16 * ten).accessibilityAddTraits(.isHeader)
    }

    private var continueRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Continue playing")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12 * ten) {
                    ForEach(continuePlaying) { g in
                        Button { play(g) } label: { ContinueCard(game: g) }.buttonStyle(FocusLiftStyle()).tileFocus(g.id).contextMenu { menu(g) }
                    }
                }.padding(.horizontal, 16 * ten).padding(.vertical, 6)
            }
            .parlorFocusSection()
        }
    }

    private var columns: [GridItem] {
        #if os(tvOS)
        [GridItem(.adaptive(minimum: 220, maximum: 260), spacing: 40, alignment: .top)]
        #elseif os(macOS)
        [GridItem(.adaptive(minimum: layout == .wall ? 128 : 150, maximum: 200), spacing: 18, alignment: .top)]
        #else
        [GridItem(.adaptive(minimum: layout == .wall ? (usesSidebar ? 150 : 100) : (usesSidebar ? 180 : 140), maximum: 240), spacing: 14, alignment: .top)]
        #endif
    }

    private var wall: some View {
        let shown = visible
        let top = WallPieceView.headroom(Set(shown.map(\.systemID)))
        return LazyVGrid(columns: columns, spacing: 22 * ten) {
            ForEach(shown) { g in
                Button { play(g) } label: { WallCell(game: g, top: top).syncBadge(g) }
                    .buttonStyle(FocusLiftStyle(lift: 1.1))
                    .tileFocus(g.id)
                    .contextMenu { menu(g) }
            }
        }.padding(.horizontal, 16 * ten)
    }

    private var grid: some View {
        LazyVGrid(columns: columns, spacing: 20 * ten) {
            ForEach(visible) { g in
                Button { play(g) } label: { CoverCard(game: g).syncBadge(g) }
                    .buttonStyle(FocusLiftStyle())
                    .tileFocus(g.id)
                    .contextMenu { menu(g) }
            }
        }.padding(.horizontal, 16 * ten)
    }

    private var list: some View {
        LazyVStack(spacing: 0) {
            ForEach(visible) { g in
                Button { play(g) } label: { GameRow(game: g).syncBadge(g) }
                    .buttonStyle(FocusLiftStyle(lift: 1.03))
                    .tileFocus(g.id)
                    .contextMenu { menu(g) }
            }
        }.padding(.horizontal, 16 * ten)
    }

    private var shelves: some View {
        VStack(alignment: .leading, spacing: 26 * ten) {
            arcadeShelf(rows: visible.filter(\.isArcade))
            MediaShelves(games: visible.filter { !$0.isArcade }, era: era, onPlay: { play($0) }, onInfo: { detailSystem = $0 },
                         menu: { AnyView(menu($0)) })
        }
    }

    /// The Parlor Arcade is a collection, not a console: it keeps plain cover tiles.
    @ViewBuilder private func arcadeShelf(rows: [Game]) -> some View {
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) { Circle().fill(Palette.pink).frame(width: 9, height: 9); Text(GameCollection.arcadeTitle).font(PFont.headline).foregroundStyle(Palette.text) }.padding(.horizontal, 16 * ten)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .bottom, spacing: 14 * ten) {
                        ForEach(rows) { g in
                            Button { play(g) } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    CoverView(game: g, radius: 12).frame(width: 124 * ten, height: 124 * ten)
                                    Text(g.title).font(PFont.caption).foregroundStyle(Palette.text).lineLimit(2).frame(width: 124 * ten, alignment: .leading)
                                }
                            }.buttonStyle(FocusLiftStyle()).tileFocus(g.id).contextMenu { menu(g) }
                        }
                    }
                    .padding(.horizontal, 16 * ten).padding(.vertical, 6)
                }
                .parlorFocusSection()
            }
        }
    }

    @ViewBuilder private func menu(_ g: Game) -> some View {
        Button { play(g) } label: { Label("Play", systemImage: "play.fill") }
        #if os(tvOS)
        // A shelf's info button is out of the remote's way for most tiles, so the same page is also in the tile's menu.
        if let s = g.system, !g.isArcade { Button { detailSystem = s } label: { Label("About \(s.name)", systemImage: "info.circle") } }
        if let why = NetplayAvailability.unavailableReason(g) {
            Button { netplayUnavailable = why } label: { Label("Play with friends: not available", systemImage: "person.2.slash") }
        } else if !sync.isOffline {
            Button { netplayHost = g } label: { Label("Play with friends…", systemImage: "person.2.wave.2") }
        }
        #else
        if g.systemID == "flash" {
            // A Flash game runs in this device's web view: there is no frame stream to share and no rollback to run.
        } else if !sync.isOffline {
            if let why = NetplayAvailability.unavailableReason(g) {
                // Games too heavy to run in step on two devices are still playable together: this one runs the game and
                // the friend plays it by link, with or without Parlor. Offer that, not a dead end.
                if RemoteSeatFlag.isEnabled { Button { remoteSeatHost = g } label: { Label("Play with friends (send a link)…", systemImage: "person.2.wave.2") } }
                else { Button { netplayUnavailable = why } label: { Label("Play with friends: not available", systemImage: "person.2.slash") } }
            } else if RemoteSeatFlag.isEnabled {
                Menu { Button { netplayHost = g } label: { Label("Friends with Parlor", systemImage: "person.2.wave.2") }
                       Button { remoteSeatHost = g } label: { Label("A friend in a web browser", systemImage: "safari") } } label: { Label("Play with friends…", systemImage: "person.2.wave.2") }
            } else {
                Button { netplayHost = g } label: { Label("Play with friends…", systemImage: "person.2.wave.2") }
            }
        } else if let why = NetplayAvailability.unavailableReason(g) {
            Button { netplayUnavailable = why } label: { Label("Play with friends: not available", systemImage: "person.2.slash") }
        }
        #endif
        Button { g.isFavorite.toggle(); try? context.save() } label: { Label(g.isFavorite ? "Unfavorite" : "Favorite", systemImage: g.isFavorite ? "heart.slash" : "heart") }
        if sync.isEnabled, !g.fileName.isEmpty, !g.isNative { KeepToggleButton(game: g) }
        Button { editing = g } label: { Label("Edit info", systemImage: "pencil") }
        if !g.isNative && g.starterID.isEmpty && g.systemID != "flash" { Button { identifyingGame = g } label: { Label("Identify…", systemImage: "magnifyingglass") } }
        if !g.coverIsCustom && g.systemID != "flash" { Button { Task { await fetchArt(g) } } label: { Label("Fetch artwork", systemImage: "photo") } }
        Button(role: .destructive) { delete(g) } label: { Label("Remove", systemImage: "trash") }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) { PlansCornerButton(still: playing != nil) }
        ToolbarItem(placement: .primaryAction) { layoutMenu }
        #if !os(tvOS)
        ToolbarItem(placement: .primaryAction) { Button { importing = true } label: { Image(systemName: "plus") }.accessibilityLabel("Add games") }
        #endif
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
        var parts: [String] = []
        if !r.added.isEmpty { parts.append("Added \(r.added.count)") }
        if r.duplicates > 0 { parts.append("\(r.duplicates) already in library") }
        if !r.unsupported.isEmpty { parts.append("\(r.unsupported.count) not imported") }
        if r.cancelled { parts.append("stopped early") }
        flash(parts.joined(separator: " · "))
    }
    private func fetchArt(_ g: Game) async {
        if sync.isOffline { flash("You're offline. Artwork can be fetched when you're connected."); return }
        if !g.identified && !g.identityPinned { await Importer.identify(g, download: true) }
        let r = await ArtworkService.refresh(g)
        if case .fetched = r { try? context.save(); flash("Artwork added") } else { flash("\(r.reason). You can add your own in Edit info.") }
    }
    private func delete(_ g: Game) {
        if let u = g.romStorageURL, !g.isNative { try? FileManager.default.removeItem(at: u) }
        context.delete(g); try? context.save()
    }
    private func flash(_ s: String) { if !s.isEmpty { banner = s } }
}

// MARK: - Library pieces

/// Wall cell (a cabinet, or a handheld for handheld systems) that lights up on focus (tvOS) or hover (Mac).
private struct WallCell: View {
    let game: Game
    /// Empty space cut off the top of every cell (`WallPieceView.headroom`).
    let top: Double
    @Environment(\.isFocused) private var focused
    @State private var hover = false
    var body: some View {
        VStack(spacing: 4) {
            WallPieceView(game: game, lit: focused || hover, top: top)
            CabinetFloorShadow(color: game.system?.neon ?? Palette.violet).padding(.horizontal, 6).offset(y: -8).padding(.bottom, -8)
            Text(game.title).font(PFont.caption).foregroundStyle(Palette.text).lineLimit(2).multilineTextAlignment(.center).frame(maxWidth: .infinity)
        }
        .contentShape(Rectangle())
        #if os(macOS)
        .onHover { hover = $0 }
        #endif
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(game.title), \(game.system?.name ?? "")")
        .accessibilityAddTraits(.isButton)
    }
}

private struct ContinueCard: View {
    let game: Game
    var body: some View {
        HStack(spacing: 12 * ten) {
            CoverView(game: game, radius: 12).frame(width: 64 * ten, height: 64 * ten)
            VStack(alignment: .leading, spacing: 4) {
                Text(game.title).font(PFont.callout).foregroundStyle(Palette.text).lineLimit(2)
                HStack(spacing: 6) {
                    Image(systemName: "play.fill").font(.caption2)
                    Text("Resume").font(PFont.caption)
                }.foregroundStyle(Palette.pink)
            }
            .frame(width: 118 * ten, alignment: .leading)
        }
        .parlorCard(radius: Metrics.rCard, padding: 10)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Resume \(game.title)")
        .accessibilityAddTraits(.isButton)
    }
}

private struct GameRow: View {
    let game: Game
    var body: some View {
        let c = game.system?.neon ?? Palette.violet
        HStack(spacing: 14 * ten) {
            CoverView(game: game, radius: 10).frame(width: 54 * ten, height: 54 * ten)
            VStack(alignment: .leading, spacing: 3) {
                Text(game.title).font(PFont.body).foregroundStyle(Palette.text).lineLimit(1)
                HStack(spacing: 6) {
                    Circle().fill(c).frame(width: 7, height: 7)
                    Text(game.system?.short ?? "").font(PFont.caption).foregroundStyle(Palette.textMuted)
                    Text([game.releaseYear.map(String.init), game.publisher.isEmpty ? nil : game.publisher].compactMap { $0 }.joined(separator: " · ")).font(PFont.caption).foregroundStyle(Palette.textMuted).lineLimit(1)
                }
            }
            Spacer()
            if game.isFavorite { Image(systemName: "heart.fill").foregroundStyle(Palette.pink) }
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Palette.textFaint)
        }
        .padding(.vertical, 6).overlay(alignment: .bottom) { Rectangle().fill(Palette.line.opacity(0.4)).frame(height: 0.5).padding(.leading, 68 * ten) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(game.title), \(game.system?.name ?? "")")
        .accessibilityAddTraits(.isButton)
    }
}

struct EmptyLibrary: View {
    let onImport: () -> Void
    var onStarters: (() -> Void)?
    @State private var sync = SyncService.shared
    var body: some View {
        VStack(spacing: 18) {
            #if os(tvOS)
            // Apple TV has no file picker: the library arrives from iCloud (made on an iPhone, iPad or Mac) or from the starter games.
            EmptyState(glyph: "glyph-empty-library", title: "The wall is empty", message: Self.tvMessage(sync.status), tint: Palette.pink,
                       actionTitle: Self.tvCanSync(sync.status) ? "Check iCloud now" : nil, action: { Task { await sync.syncNow() } })
            #else
            EmptyState(glyph: "glyph-empty-library", title: "The wall is empty", message: "Add games you own, or free homebrew. Drop files here or tap Add.", tint: Palette.pink, actionTitle: "Add games", action: onImport)
            #endif
            if let onStarters {
                Button("Add the starter games", action: onStarters).buttonStyle(.parlor(.secondary)).accessibilityIdentifier("empty.starter")
            }
        }
    }

    /// What the Apple TV empty library says, by what iCloud is doing.
    static func tvMessage(_ s: SyncService.Status) -> String {
        switch s {
        case .notSignedIn, .off: "Sign in to iCloud in Settings > Users and Accounts to bring your games here. Games you add on your iPhone, iPad or Mac show up on this Apple TV through iCloud."
        case .syncing: "Looking for your games in iCloud…"
        case .offline: "This Apple TV is offline. Your games will appear when it is back online."
        case .problem: "iCloud hit a problem. Your games are safe; Parlor will try again."
        case .idle: "Games you add on your iPhone, iPad or Mac show up here through iCloud. Open Parlor there with Sync with iCloud on, then check again."
        }
    }
    static func tvCanSync(_ s: SyncService.Status) -> Bool { switch s { case .idle, .problem: true; default: false } }
}

/// The player for a game: Flash games run in the web player, everything else in an emulator core.
struct GamePlayer: View {
    let game: Game
    var body: some View {
        #if os(tvOS)
        PlayerView(game: game)
        #else
        if game.systemID == "flash" { FlashPlayerView(game: game) } else { PlayerView(game: game) }
        #endif
    }
}

/// Full-screen on iOS/tvOS, a sheet on macOS.
struct PlayerPresenter: ViewModifier {
    @Binding var game: Game?
    func body(content: Content) -> some View {
        #if os(macOS)
        // The player fills the whole window (so Full Screen is the game, not a sheet inside a full-screen window).
        content.toolbar(game != nil ? .hidden : .automatic, for: .windowToolbar).overlay {
            if let g = game {
                GamePlayer(game: g).id(g.id).environment(\.playerClose, { game = nil })
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.black).ignoresSafeArea().transition(.opacity)
            }
        }
        #else
        content.fullScreenCover(item: $game) { GamePlayer(game: $0) }
        #endif
    }
}

/// Presents the "Play with friends" flow full-screen (sheet on macOS).
struct NetplayPresenter: ViewModifier {
    @Binding var host: Game?
    @Binding var join: Bool
    @Binding var lobby: Bool
    func body(content: Content) -> some View {
        #if os(macOS)
        content
            .sheet(isPresented: $lobby) { NetplayFlow(entry: .lobby).frame(minWidth: 720, minHeight: 640) }
            .sheet(item: $host) { NetplayFlow(entry: .host($0)).frame(minWidth: 720, minHeight: 640) }
            .sheet(isPresented: $join) { NetplayFlow(entry: .join).frame(minWidth: 720, minHeight: 640) }
        #else
        content
            .fullScreenCover(isPresented: $lobby) { NetplayFlow(entry: .lobby) }
            .fullScreenCover(item: $host) { NetplayFlow(entry: .host($0)) }
            .fullScreenCover(isPresented: $join) { NetplayFlow(entry: .join) }
        #endif
    }
}
