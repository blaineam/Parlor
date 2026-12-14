// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
import Observation

/// Storage on this device: the downloaded games that are also in the user's own iCloud library, with real sizes, free-selected,
/// and an optional rule that frees games not played for a while when space is short. It only removes local copies of game files
/// iCloud also holds (the same safe removal as "Remove downloads"); library entries, saves, states and covers stay, and a freed game
/// downloads when opened. Nothing is uploaded or hosted. Free for everyone.
@MainActor @Observable
final class StorageService {
    static let shared = StorageService()
    private static let ruleKey = "storage.autoOffload.v1"

    struct Row: Identifiable, Equatable { var id: String; var title: String; var bytes: Int64; var pinned: Bool; var lastPlayed: Date? }

    private(set) var rows: [Row] = []
    private(set) var loading = false
    private(set) var lastResult: String?
    var rule: AutoOffloadRule { didSet { if let d = try? JSONEncoder().encode(rule) { UserDefaults.standard.set(d, forKey: Self.ruleKey) } } }

    private init() {
        rule = UserDefaults.standard.data(forKey: Self.ruleKey).flatMap { try? JSONDecoder().decode(AutoOffloadRule.self, from: $0) } ?? AutoOffloadRule()
    }

    private func games() -> [KeepGame] { KeepService.shared.snapshot().filter { $0.hasContent && $0.local && !$0.romEntry.isEmpty } }

    /// Reads the real size of each downloaded game off the main thread, then lists them largest first.
    func reload() {
        loading = true
        let games = games().filter(\.inCloud), roms = LibraryPaths.roms
        Task.detached {
            let measured = games.map { g in
                Row(id: g.id, title: g.title, bytes: ProfileLayout.size(of: roms.appendingPathComponent(g.romEntry)), pinned: g.pinned, lastPlayed: g.lastPlayed)
            }
            let order = OffloadPlanner.bySize(measured.map { OffloadCandidate(id: $0.id, title: $0.title, localBytes: $0.bytes, inCloud: true, pinned: $0.pinned, lastPlayed: $0.lastPlayed) }).map(\.id)
            let byID = Dictionary(uniqueKeysWithValues: measured.map { ($0.id, $0) })
            let out = order.compactMap { byID[$0] }
            await MainActor.run { self.rows = out; self.loading = false }
        }
    }

    /// Frees the chosen games from this device.
    func free(_ ids: [String]) {
        let chosen = Set(ids)
        let r = DownloadCleaner.removeDownloads(roms: LibraryPaths.roms, games: games().filter { chosen.contains($0.id) })
        for id in r.removed { SyncService.shared.cancelROM(id) }
        lastResult = "Freed \(KeepService.bytes(r.freed))."
        SyncService.shared.refreshDerived()
        KeepService.shared.refreshStorage()
        reload()
    }

    /// Runs the auto rule once (no-op unless the player turned it on). Kept games are never touched.
    func runAutoRule() {
        guard rule.enabled else { return }
        let cands = games().filter(\.inCloud).map { g in
            OffloadCandidate(id: g.id, title: g.title, localBytes: ProfileLayout.size(of: LibraryPaths.roms.appendingPathComponent(g.romEntry)),
                             inCloud: g.inCloud, pinned: g.pinned || KeepService.shared.isKept(g.id), lastPlayed: g.lastPlayed)
        }
        let ids = OffloadPlanner.auto(rule: rule, games: cands, freeBytes: KeepService.freeBytes())
        if !ids.isEmpty { free(ids) }
    }
}

/// Settings > iCloud > Storage on this device.
struct StorageView: View {
    @State private var storage = StorageService.shared
    @State private var selected: Set<String> = []

    var body: some View {
        List {
            ParlorSection("Games on this device", tint: Palette.sky) {
                if storage.loading && storage.rows.isEmpty { ProgressView() }
                else if storage.rows.isEmpty {
                    Text("Nothing here can be freed. Only games that are also in your iCloud library are listed.").font(PFont.caption).foregroundStyle(Palette.textMuted)
                }
                ForEach(storage.rows) { r in
                    Button { if selected.contains(r.id) { selected.remove(r.id) } else { selected.insert(r.id) } } label: {
                        HStack {
                            Image(systemName: selected.contains(r.id) ? "checkmark.circle.fill" : "circle").foregroundStyle(selected.contains(r.id) ? Palette.pink : Palette.textMuted)
                            VStack(alignment: .leading) {
                                Text(r.title).font(PFont.body).foregroundStyle(Palette.text).lineLimit(1)
                                if r.pinned { Text("Kept downloaded").font(PFont.caption).foregroundStyle(Palette.textMuted) }
                            }
                            Spacer()
                            Text(KeepService.bytes(r.bytes)).font(PFont.caption).foregroundStyle(Palette.textMuted)
                        }
                    }
                }
                if !selected.isEmpty {
                    Button { storage.free(OffloadPlanner.manual(selected: selected, games: candidates)); selected = [] } label: {
                        ParlorRow(title: "Free selected from this device", symbol: "icloud.and.arrow.down", tint: Palette.cyan)
                    }
                }
                if let r = storage.lastResult { Text(r).font(PFont.caption).foregroundStyle(Palette.textMuted) }
            } footer: {
                Text("Freed games stay in your iCloud library and download again when you open them. Saves, states and covers stay.")
            }
            ParlorSection("Automatic", tint: Palette.mint) {
                Toggle("Free games I have not played in a while", isOn: Binding(get: { storage.rule.enabled }, set: { storage.rule.enabled = $0 }))
                if storage.rule.enabled {
                    Picker("Not played for", selection: Binding(get: { storage.rule.unplayedDays }, set: { storage.rule.unplayedDays = $0 })) {
                        ForEach([30, 60, 90, 180], id: \.self) { Text("\($0) days").tag($0) }
                    }
                    Picker("Only when free space is under", selection: Binding(get: { storage.rule.belowFreeBytes }, set: { storage.rule.belowFreeBytes = $0 })) {
                        ForEach([Int64(2), 4, 8, 16], id: \.self) { Text("\($0) GB").tag($0 << 30) }
                    }
                }
            } footer: {
                Text("Games you keep downloaded, and games that are not in your iCloud library, are never freed automatically.")
            }
        }
        .parlorList().toggleStyle(.parlor)
        .parlorScreen(tint: Palette.sky, floor: false)
        .navigationTitle("Storage on this device")
        .onAppear { storage.reload() }
    }

    private var candidates: [OffloadCandidate] {
        storage.rows.map { OffloadCandidate(id: $0.id, title: $0.title, localBytes: $0.bytes, inCloud: true, pinned: $0.pinned, lastPlayed: $0.lastPlayed) }
    }
}
