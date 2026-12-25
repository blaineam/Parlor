// SPDX-License-Identifier: AGPL-3.0-or-later
import Observation
import SwiftData
import SwiftUI

/// State of one Identify session: the query, the scope, the candidates and what the lists could (not) do.
/// Network access goes through `GameDatabase` / `ArtworkService`, whose transports tests replace.
@MainActor @Observable
final class IdentifyModel {
    enum Scope: String, CaseIterable, Identifiable { case system = "This system", all = "All systems"; var id: String { rawValue } }

    let game: Game
    private let database: GameDatabase
    var query: String
    var scope: Scope = .system
    private(set) var candidates: [GameCandidate] = []
    private(set) var searching = false
    private(set) var downloading = false
    private(set) var applying = false
    private(set) var needsDownload: [GameSystem] = []
    private(set) var problems: [String] = []
    private(set) var searchedNames: [String] = []
    private(set) var hasSearched = false
    private var task: Task<Void, Never>?

    init(game: Game, database: GameDatabase = .shared) {
        self.game = game
        self.database = database
        let fromFile = TitleCleaner.fromFileName(Importer.originalName(of: game))
        query = fromFile.isEmpty ? game.title : fromFile
    }

    var system: GameSystem? { game.system }
    var queryFromFileName: String { TitleCleaner.fromFileName(Importer.originalName(of: game)) }

    /// Re-runs the search after a short pause (typing), or at once.
    func searchSoon(immediately: Bool = false, download: Bool = false) {
        task?.cancel()
        task = Task { [weak self] in
            if !immediately { try? await Task.sleep(for: .milliseconds(220)) }
            guard !Task.isCancelled else { return }
            await self?.runSearch(download: download)
        }
    }

    func runSearch(download: Bool) async {
        guard let sys = system else { return }
        searching = true
        defer { searching = false }
        if download { await database.forgetFailure(sys) }
        let scopeValue: GameDatabase.SearchScope = scope == .system ? .system(sys) : .allSystems
        let result = await database.search(query, scope: scopeValue, download: download, preferredRegions: game.region.isEmpty ? [] : game.region.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
        guard !Task.isCancelled else { return }
        candidates = result.candidates
        needsDownload = result.needsDownload
        searchedNames = result.searched.map(\.short)
        problems = result.failures.map { "\($0.system.name): \($0.failure.description)" }
        hasSearched = true
    }

    /// Fetches the current system's list (one download, then offline from then on) and searches again.
    func downloadList() async {
        downloading = true
        defer { downloading = false }
        await runSearch(download: true)
    }

    /// Whether the current system's list is missing and no search can run against it.
    var missingOwnList: Bool { scope == .system && !needsDownload.isEmpty }

    /// The player picked a candidate: apply it, remember it, refresh the artwork. Returns the one-line result.
    func choose(_ c: GameCandidate, context: ModelContext) async -> String {
        applying = true
        defer { applying = false }
        let outcome = await GameIdentity.applyAndRefreshArtwork(c, to: game)
        try? context.save()
        switch outcome {
        case .fetched: return "Identified as \(c.title). Artwork updated."
        case .keptCustom: return "Identified as \(c.title). Your own cover was kept."
        case .offline: return "Identified as \(c.title). Artwork needs a connection: use Fetch artwork later."
        case .notAvailable: return "Identified as \(c.title). The artwork project has no picture for it; you can choose your own."
        default: return "Identified as \(c.title)."
        }
    }

    func notInList(context: ModelContext) -> String {
        GameIdentity.markNotListed(game)
        try? context.save()
        return "Kept \"\(game.title)\" as the title."
    }

    func letParlorDecide(context: ModelContext) {
        GameIdentity.releasePin(game)
        try? context.save()
    }
}

/// "Identify": pick the right game from the No-Intro / Redump lists for one game. Opens from the library menu and the editor.
struct IdentifySheet: View {
    let game: Game
    var onDone: (String) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var model: IdentifyModel
    @FocusState private var searchFocused: Bool

    init(game: Game, onDone: @escaping (String) -> Void = { _ in }) {
        self.game = game; self.onDone = onDone
        _model = State(initialValue: IdentifyModel(game: game))
    }

    var body: some View {
        NavigationStack {
            List {
                ParlorSection("Search the game lists", tint: Palette.cyan) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(Palette.textMuted).accessibilityHidden(true)
                        TextField("Game title", text: $model.query).parlorFieldText()
                            .font(PFont.body)
                            .focused($searchFocused)
                            .submitLabel(.search)
                            .onSubmit { model.searchSoon(immediately: true) }
                            #if !os(macOS)
                            .textInputAutocapitalization(.never)
                            #endif
                            .autocorrectionDisabled()
                        if model.searching { ProgressView().controlSize(.small) }
                        else if !model.query.isEmpty && model.query != model.queryFromFileName {
                            Button { model.query = model.queryFromFileName } label: { Image(systemName: "arrow.uturn.backward.circle") }
                                .buttonStyle(.plain).foregroundStyle(Palette.textMuted).accessibilityLabel("Use the file name again")
                        }
                    }
                    Picker("Look in", selection: $model.scope) { ForEach(IdentifyModel.Scope.allCases) { Text($0.rawValue).tag($0) } }
                        .pickerStyle(.segmented)
                    Button { model.searchSoon(immediately: true) } label: { ParlorRow(title: "Search again", symbol: "arrow.clockwise", tint: Palette.cyan) }
                } footer: {
                    Text(footerText)
                }

                if model.missingOwnList {
                    ParlorSection("Game list", tint: Palette.sky) {
                        ParlorRow(title: "No list for \(model.system?.name ?? "this system") on this device yet", subtitle: "Parlor looks games up in the community No-Intro and Redump lists (libretro-database). Download this one once, about a few megabytes, and Identify then works offline.", symbol: "tray.and.arrow.down", tint: Palette.sky)
                        Button { Task { await model.downloadList() } } label: {
                            ParlorRow(title: model.downloading ? "Downloading…" : "Download the list", symbol: "arrow.down.circle", tint: Palette.mint)
                        }.disabled(model.downloading)
                    }
                }
                if !model.problems.isEmpty {
                    ParlorSection("Could not search", tint: Palette.red) {
                        ForEach(model.problems, id: \.self) { Text($0).font(PFont.caption).foregroundStyle(Palette.textMuted) }
                        if model.scope == .system {
                            Button { Task { await model.downloadList() } } label: { ParlorRow(title: "Try again", symbol: "arrow.clockwise", tint: Palette.cyan) }.disabled(model.downloading)
                        }
                    }
                }

                ParlorSection(resultsTitle, tint: Palette.pink) {
                    if model.candidates.isEmpty {
                        Text(emptyText).font(PFont.callout).foregroundStyle(Palette.textMuted).fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(model.candidates) { c in
                        Button { Task { await pick(c) } } label: { row(c) }.disabled(model.applying)
                    }
                }

                ParlorSection("Not here?", tint: Palette.violet) {
                    Button { onDone(model.notInList(context: context)); dismiss() } label: {
                        ParlorRow(title: "Not in the list", subtitle: "Homebrew, hacks and translations are not listed. Keeps the title as it is and stops automatic guessing.", symbol: "questionmark.circle", tint: Palette.violetText)
                    }
                    if game.identityPinned {
                        Button { model.letParlorDecide(context: context); onDone("Parlor will look at this game again."); dismiss() } label: {
                            ParlorRow(title: "Let Parlor decide again", symbol: "wand.and.stars", tint: Palette.cyan)
                        }
                    }
                }
            }
            .parlorList()
            .parlorRows()
            .overlay { if model.applying { applyingOverlay } }
            .navigationTitle("Identify")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onChange(of: model.query) { _, _ in model.searchSoon() }
            .onChange(of: model.scope) { _, _ in model.searchSoon(immediately: true) }
            .task { model.searchSoon(immediately: true) }
        }
        .parlorScreen(tint: game.system?.neon ?? Palette.cyan, floor: false)
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 620)
        #endif
    }

    private var resultsTitle: String { model.candidates.isEmpty ? "Matches" : "Matches (\(model.candidates.count))" }

    private var footerText: String {
        let inList = model.scope == .system ? (model.system?.name ?? "this system") : (model.searchedNames.isEmpty ? "the lists on this device" : "\(model.searchedNames.count) systems")
        return "Searching \(inList). The game file is never uploaded; only the title you type is compared on this device. Your file name stays as it is."
    }

    private var emptyText: String {
        if model.searching || !model.hasSearched { return "Searching…" }
        if model.missingOwnList { return "Download the list above to search it." }
        if model.query.trimmingCharacters(in: .whitespaces).isEmpty { return "Type part of the title." }
        if model.scope == .system { return "Nothing matches \"\(model.query)\" in this system's list. Try fewer words, or search All systems." }
        return "Nothing matches \"\(model.query)\" in the lists on this device. Lists are downloaded per system the first time they are used."
    }

    private func row(_ c: GameCandidate) -> some View {
        let sameSystem = c.systemID == game.systemID
        let sys = GameSystem.byID(c.systemID)
        var parts: [String] = []
        if !c.region.isEmpty { parts.append(c.region) }
        if let y = c.year { parts.append(String(y)) }
        if model.scope == .all || !sameSystem { parts.append(sys?.name ?? c.systemID) }
        return HStack(spacing: 10 * ten) {
            VStack(alignment: .leading, spacing: 2) {
                Text(c.title).font(PFont.body).foregroundStyle(Palette.text).multilineTextAlignment(.leading)
                Text(parts.joined(separator: " · ")).font(PFont.caption).foregroundStyle(Palette.textMuted)
                if c.entry.name != c.title { Text(c.entry.name).font(PFont.caption).foregroundStyle(Palette.textMuted.opacity(0.8)).lineLimit(1).truncationMode(.middle) }
                if !sameSystem { Text("From another system's list: details and artwork only, the game keeps its system.").font(PFont.caption).foregroundStyle(Palette.violetText) }
            }
            Spacer(minLength: 6)
            if game.databaseTitle == c.entry.name { Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.mint).accessibilityLabel("Current match") }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private var applyingOverlay: some View {
        VStack(spacing: 10) {
            ProgressView()
            Text("Applying and fetching artwork…").font(PFont.callout).foregroundStyle(Palette.text)
        }
        .padding(20).background(RoundedRectangle(cornerRadius: Metrics.rSmall, style: .continuous).fill(Palette.ink.opacity(0.92)))
    }

    private func pick(_ c: GameCandidate) async {
        let msg = await model.choose(c, context: context)
        onDone(msg)
        dismiss()
    }
}
