// SPDX-License-Identifier: AGPL-3.0-or-later
import Observation
import SwiftUI

/// Opens a core without a game just to read what it declares (and, with the player's values applied, which options it shows). Only
/// one core can be open per process, so this fails while a game is running; the caller then falls back to the cached catalog.
enum CoreOptionProbe {
    static var cacheDir: URL { LibraryPaths.dir("CoreOptions") }

    static func catalog(core: CoreInfo, values: [String: String]) -> CoreOptionCatalog? {
        guard let path = core.path, let r = try? CoreRunner(corePath: path, systemDir: LibraryPaths.system.path, saveDir: LibraryPaths.saves.path) else { return nil }
        for (k, v) in values { r.setOption(k, v) }
        // melonDS DS declares its options only once a game is loaded: a core opened without one has an empty list. That is not
        // an answer; fall back to the catalog saved by the last game (PlayerSession.start) rather than showing nothing.
        guard let d = r.optionsJSON(), let c = CoreOptionCatalog.parse(d), !c.options.isEmpty else { return nil }
        CoreOptionCache.save(d, core: core.id, in: cacheDir)
        return c.merging(learned: CoreOptionCache.learned(core: core.id, in: cacheDir))
    }
}

/// The state behind one core's settings screen. Built from the core's own declarations; knows nothing about any particular core.
/// Two modes: from Settings (no game: the catalog comes from opening the core, edits are saved for every game), and from the pause
/// menu (the running core's catalog, edits also reach the core at once, and can be kept to this one game).
@MainActor @Observable
final class CoreSettingsModel {
    let core: CoreInfo
    let session: PlayerSession?
    let gameID: String?
    let gameTitle: String?
    @ObservationIgnored let store: CoreOptionStore
    let tier = CoreDefaults.currentTier

    var catalog: CoreOptionCatalog?
    var loading = true
    var fromCache = false
    /// New edits go to this game only (pause menu).
    var gameOnly = false
    /// Bumped on every edit so rows re-read the store.
    private(set) var revision = 0
    private var changedHere = Set<String>()

    init(core: CoreInfo, session: PlayerSession? = nil, gameID: String? = nil, gameTitle: String? = nil, store: CoreOptionStore = .shared) {
        self.core = core; self.session = session; self.gameID = gameID; self.gameTitle = gameTitle; self.store = store
        gameOnly = gameID != nil && store.hasGameValues(game: gameID!, core: core.id) && store.userValues(core: core.id).isEmpty
    }

    var isLive: Bool { session != nil }
    private var cacheDir: URL { CoreOptionProbe.cacheDir }

    // MARK: loading

    func load() async {
        loading = true
        defer { loading = false }
        if isLive { refreshLive(); if catalog != nil { return } }
        let values = store.resolved(core: core.id, tier: tier, game: gameID)
        let core = self.core
        let probed = await Task.detached { CoreOptionProbe.catalog(core: core, values: values) }.value
        if let probed { catalog = probed; fromCache = false }
        else if let cached = CoreOptionCache.load(core: core.id, in: cacheDir) { catalog = cached; fromCache = true }
    }

    private func refreshLive() {
        guard let d = session?.coreOptionsJSON(), let c = CoreOptionCatalog.parse(d) else { return }
        CoreOptionCache.save(d, core: core.id, in: cacheDir)
        CoreOptionCache.learn(c, core: core.id, in: cacheDir)
        catalog = c; fromCache = false
    }

    /// While the screen is open over a running game: pick up visibility and learned apply-state changes the core reports.
    func watch() async {
        guard isLive else { return }
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 400_000_000)
            if session?.coreOptionsChanged() == true { refreshLive() }
        }
    }

    /// A core that shows or hides options as others change (menus inside menus): ask it again with the new values.
    private func reprobeIfDynamic() {
        guard !isLive, catalog?.dynamic == true else { return }
        let values = store.resolved(core: core.id, tier: tier, game: nil), core = self.core
        Task { [weak self] in
            if let c = await Task.detached(operation: { CoreOptionProbe.catalog(core: core, values: values) }).value { self?.catalog = c }
        }
    }

    // MARK: reading

    func shown(query: String) -> [CoreOption] { catalog?.shown(core: core.id, query: query) ?? [] }
    var hiddenByParlor: [CoreOptionPolicy.Reason] {
        guard let c = catalog else { return [] }
        return c.options.compactMap { CoreOptionPolicy.denial(core: core.id, option: $0) }
    }
    func effective(_ o: CoreOption) -> (value: String, source: CoreOptionStore.Source) {
        _ = revision
        return store.effective(o, core: core.id, tier: tier, game: gameID)
    }
    func isResettable(_ o: CoreOption) -> Bool { let s = effective(o).source; return s == .changed || s == .changedForGame }
    var hasGameSettings: Bool { _ = revision; return gameID.map { store.hasGameValues(game: $0, core: core.id) } ?? false }
    var hasUserSettings: Bool { _ = revision; return !store.userValues(core: core.id).isEmpty }
    /// Options changed during this visit that the core only reads when the game starts.
    var restartNeeded: [CoreOption] { isLive ? (catalog?.options.filter { changedHere.contains($0.key) && $0.needsRestart } ?? []) : [] }

    // MARK: editing

    func set(_ o: CoreOption, to value: String) {
        if gameOnly, let g = gameID { store.setGame(game: g, core: core.id, key: o.key, value: value) } else { store.setUser(core: core.id, key: o.key, value: value) }
        push(o.key)
        changedHere.insert(o.key)
        revision += 1
        reprobeIfDynamic()
    }

    func reset(_ o: CoreOption) {
        if gameOnly, let g = gameID { store.clearGame(game: g, core: core.id, key: o.key) } else { store.clearUser(core: core.id, key: o.key) }
        push(o.key)
        changedHere.insert(o.key)
        revision += 1
        reprobeIfDynamic()
    }

    /// Reset to defaults for what the screen is editing: this game's settings, or every game's for this core.
    func resetAll() {
        var keys: [String]
        if gameOnly, let g = gameID {
            keys = Array(store.gameValues(game: g, core: core.id).keys); store.clearAllGame(game: g)
        } else {
            keys = Array(store.userValues(core: core.id).keys); store.clearAllUser(core: core.id)
        }
        keys.forEach { push($0); changedHere.insert($0) }
        revision += 1
        reprobeIfDynamic()
    }

    /// Hands the running core the value now in force for `key`, or lets it fall back to its own default.
    private func push(_ key: String) {
        guard let s = session else { return }
        if let v = store.resolved(core: core.id, tier: tier, game: gameID)[key] { s.setCoreOption(key, v) } else { s.clearCoreOption(key) }
    }
}

struct CoreSettingsView: View {
    @State private var model: CoreSettingsModel
    @State private var query = ""
    @State private var confirmReset = false
    @Environment(\.dismiss) private var dismiss
    /// Pause menu: lets the sheet grow while this screen is open.
    var onShow: (() -> Void)?
    var onHide: (() -> Void)?
    /// Pause menu: closes the menu after the game restarts.
    var onRestart: (() -> Void)?

    init(core: CoreInfo, session: PlayerSession? = nil, game: Game? = nil, onShow: (() -> Void)? = nil, onHide: (() -> Void)? = nil, onRestart: (() -> Void)? = nil) {
        _model = State(initialValue: CoreSettingsModel(core: core, session: session, gameID: game?.id.uuidString, gameTitle: game?.title))
        self.onShow = onShow; self.onHide = onHide; self.onRestart = onRestart
    }

    private var options: [CoreOption] { model.shown(query: query) }
    private var all: [CoreOption] { model.shown(query: "") }

    var body: some View {
        List {
            if model.loading && model.catalog == nil {
                HStack { ProgressView(); Text("Reading the core's settings").font(PFont.callout).foregroundStyle(Palette.textMuted) }.listRowBackground(Color.clear)
            } else if model.catalog == nil {
                ParlorNotice("Parlor can't list this core's settings right now. Open a game with it once, then come back here.", symbol: "info.circle").listRowBackground(Color.clear)
            } else if all.isEmpty {
                ParlorNotice("\(model.core.name) has no settings of its own.", symbol: "checkmark.circle").listRowBackground(Color.clear)
            } else {
                scopeSection
                if !model.restartNeeded.isEmpty { restartSection }
                if options.isEmpty {
                    Text("No settings match \u{201C}\(query)\u{201D}.").font(PFont.callout).foregroundStyle(Palette.textMuted).listRowBackground(Color.clear)
                }
                ForEach(model.catalog?.groups(options) ?? []) { g in
                    ParlorSection(g.title.isEmpty ? "Settings" : g.title, tint: Palette.violet) {
                        ForEach(g.options) { CoreOptionRow(option: $0, model: model) }
                    } footer: { if !g.info.isEmpty { Text(g.info) } }
                }
                resetSection
                footerSection
            }
        }
        .parlorList().parlorRows()
        .modifier(OptionalSearch(enabled: all.count > 12, text: $query))
        .parlorScreen(tint: Palette.violet, floor: false)
        .navigationTitle(model.isLive ? "Core settings" : "\(model.core.name) settings")
        .task { await model.load() }
        .task { await model.watch() }
        .onAppear { onShow?() }
        .onDisappear { onHide?() }
        .confirmationDialog(model.gameOnly ? "Reset this game's settings?" : "Reset \(model.core.name) to its defaults?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Reset to defaults", role: .destructive) { model.resetAll() }
            Button("Cancel", role: .cancel) {}
        } message: { Text(model.gameOnly ? "This game goes back to the settings you have for \(model.core.name)." : "Every setting you changed for \(model.core.name) goes back to Parlor's default, for all games.") }
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    @ViewBuilder private var scopeSection: some View {
        if model.isLive, let title = model.gameTitle {
            ParlorSection("Applies to", tint: Palette.cyan) {
                Toggle(isOn: $model.gameOnly) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Use for this game only").font(PFont.body)
                        Text(model.gameOnly ? "Changes below are kept for \(title) and no other game." : "Changes below apply to every \(model.core.name) game.")
                            .font(PFont.caption).foregroundStyle(Palette.textMuted).fixedSize(horizontal: false, vertical: true)
                    }
                }.toggleStyle(.parlor)
            } footer: { Text("Changes take effect as soon as you resume. A few are only read when a game starts and say so.") }
        } else {
            ParlorSection("About", tint: Palette.cyan) {
                Text("These are the options \(model.core.name) offers, set once for every game it plays. In a game, the pause menu can keep a change for that game only.")
                    .font(PFont.callout).foregroundStyle(Palette.textMuted).fixedSize(horizontal: false, vertical: true)
                if model.fromCache { ParlorNotice("Showing the list from the last time a game used this core.", symbol: "clock.arrow.circlepath") }
            }
        }
    }

    private var restartSection: some View {
        ParlorSection("Restart needed", tint: Palette.pink) {
            ParlorNotice("\(model.restartNeeded.map(\.title).prefix(3).joined(separator: ", ")) only take effect when the game starts.", symbol: "arrow.clockwise")
            Button { model.session?.restartKeepingPlace(); onRestart?() } label: { ParlorRow(title: "Restart game", subtitle: "Reopens the core and returns you to where you were", symbol: "arrow.clockwise", tint: Palette.pink) }
        }
    }

    @ViewBuilder private var resetSection: some View {
        let canReset = model.gameOnly ? model.hasGameSettings : model.hasUserSettings
        ParlorSection("Reset", tint: Palette.red) {
            Button(role: .destructive) { confirmReset = true } label: {
                ParlorRow(title: model.gameOnly ? "Reset this game's settings" : "Reset to defaults", symbol: "arrow.counterclockwise", tint: Palette.red)
            }.disabled(!canReset)
        }
    }

    @ViewBuilder private var footerSection: some View {
        let hidden = Set(model.hiddenByParlor.map(\.rawValue)).count
        if hidden > 0 {
            Text("Parlor keeps a few of this core's options to itself (renderer, CPU core, BIOS files, anything it sets from its own settings), so a wrong choice cannot stop a game from starting.")
                .font(PFont.caption).foregroundStyle(Palette.textFaint).fixedSize(horizontal: false, vertical: true).listRowBackground(Color.clear)
        }
    }
}

/// Adds a search field only when the list is long enough to need one (N64, PSP and PlayStation have dozens of options).
private struct OptionalSearch: ViewModifier {
    let enabled: Bool
    @Binding var text: String
    func body(content: Content) -> some View {
        if enabled { content.searchable(text: $text, prompt: "Search settings") } else { content }
    }
}

/// One option: the core's own label and note, a switch or a picker, and where its value comes from.
struct CoreOptionRow: View {
    let option: CoreOption
    let model: CoreSettingsModel

    var body: some View {
        let eff = model.effective(option)
        VStack(alignment: .leading, spacing: 6 * ten) {
            control(eff.value)
            if !option.info.isEmpty {
                Text(option.info).font(PFont.caption).foregroundStyle(Palette.textMuted).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10 * ten) {
                Text(label(eff.source)).font(PFont.caption).foregroundStyle(eff.source == .changed || eff.source == .changedForGame ? Palette.cyan : Palette.textFaint)
                if option.needsRestart { Text("Applies when the game starts").font(PFont.caption).foregroundStyle(Palette.pink) }
                Spacer(minLength: 0)
                if model.isResettable(option) {
                    Button { model.reset(option) } label: { Label("Reset", systemImage: "arrow.counterclockwise").font(PFont.caption) }
                        .buttonStyle(FocusLiftStyle(shape: .capsule)).foregroundStyle(Palette.cyan).accessibilityLabel("Reset \(option.title)")
                }
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .contain)
    }

    private func label(_ s: CoreOptionStore.Source) -> String {
        switch s {
        case .coreDefault: "Core default"
        case .parlorDefault: "Parlor default"
        case .changed: "Changed"
        case .changedForGame: "Changed for this game"
        }
    }

    @ViewBuilder private func control(_ value: String) -> some View {
        if let t = option.toggleValues {
            Toggle(isOn: Binding(get: { value == t.on }, set: { model.set(option, to: $0 ? t.on : t.off) })) { Text(option.title).font(PFont.body) }.toggleStyle(.parlor)
        } else {
            let picker = Picker(selection: Binding(get: { value }, set: { model.set(option, to: $0) })) {
                // A value the core no longer lists (saved with an older core) stays selectable so the picker never shows blank.
                if !option.choices.contains(where: { $0.value == value }) { Text(value).tag(value) }
                ForEach(option.choices, id: \.value) { Text($0.label).tag($0.value) }
            } label: { Text(option.title).font(PFont.body) }
            #if os(tvOS)
            picker
            #else
            picker.pickerStyle(.menu).tint(Palette.cyan)
            #endif
        }
    }
}
