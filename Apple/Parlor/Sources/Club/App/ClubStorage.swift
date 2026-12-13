// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
import Observation

/// Neon Club cloud-library tools on top of the free iCloud sync: a per-game storage view for this device, free-selected, and an
/// optional auto-offload rule. It only removes local copies of game files that the user's own iCloud also holds (the same safe
/// removal "Remove downloads" uses); library entries, saves, states and covers stay, and a freed game downloads when opened.
/// Nothing is uploaded, hosted or indexed by us.
@MainActor @Observable
final class ClubStorage {
    static let shared = ClubStorage()
    private static let ruleKey = "club.autoOffload.v1"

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
        let games = games(), roms = LibraryPaths.roms
        Task.detached {
            let measured = games.filter(\.inCloud).map { g in
                ClubStorage.Row(id: g.id, title: g.title, bytes: ProfileLayout.size(of: roms.appendingPathComponent(g.romEntry)), pinned: g.pinned, lastPlayed: g.lastPlayed)
            }
            let sorted = OffloadPlanner.bySize(measured.map { OffloadCandidate(id: $0.id, title: $0.title, localBytes: $0.bytes, inCloud: true, pinned: $0.pinned, lastPlayed: $0.lastPlayed) })
            let byID = Dictionary(uniqueKeysWithValues: measured.map { ($0.id, $0) })
            let out = sorted.compactMap { byID[$0.id] }
            await MainActor.run { self.rows = out; self.loading = false }
        }
    }

    /// Frees the chosen games from this device.
    func free(_ ids: [String]) {
        let chosen = Set(ids)
        let r = DownloadCleaner.removeDownloads(roms: LibraryPaths.roms, games: games().filter { chosen.contains($0.id) })
        for id in r.removed { SyncService.shared.cancelROM(id) }
        lastResult = String(localized: "Freed \(KeepService.bytes(r.freed)).", table: "Club")
        SyncService.shared.refreshDerived()
        KeepService.shared.refreshStorage()
        reload()
    }

    /// Runs the auto rule once. Members only; no-op unless enabled.
    func runAutoRule(isMember: Bool) {
        guard isMember, rule.enabled else { return }
        let cands = games().filter(\.inCloud).map { g in
            OffloadCandidate(id: g.id, title: g.title, localBytes: ProfileLayout.size(of: LibraryPaths.roms.appendingPathComponent(g.romEntry)),
                             inCloud: g.inCloud, pinned: g.pinned || KeepService.shared.isKept(g.id), lastPlayed: g.lastPlayed)
        }
        let ids = OffloadPlanner.auto(rule: rule, games: cands, freeBytes: KeepService.freeBytes())
        if !ids.isEmpty { free(ids) }
    }
}

/// Settings > Neon Club > Storage on this device.
struct ClubStorageView: View {
    @State private var club = ClubStore.shared
    @State private var storage = ClubStorage.shared
    @State private var selected: Set<String> = []
    @State private var showClub = false

    var body: some View {
        List {
            if !club.isMember {
                ParlorSection(String(localized: "Neon Club", table: "Club"), tint: Palette.violet) {
                    Text("Free up space on this device, game by game, or let a rule do it. Optional, and the plain Remove downloads button in iCloud settings stays free.", tableName: "Club")
                        .font(PFont.callout).foregroundStyle(Palette.text).fixedSize(horizontal: false, vertical: true)
                    NavigationLink { ClubView() } label: { ParlorRow(title: String(localized: "About Neon Club", table: "Club"), symbol: "sparkles", tint: Palette.violet) }
                }
            }
            ParlorSection(String(localized: "Games on this device", table: "Club"), tint: Palette.sky) {
                if storage.loading && storage.rows.isEmpty { ProgressView() }
                else if storage.rows.isEmpty {
                    Text("Nothing here can be freed. Only games that are also in your iCloud library are listed.", tableName: "Club").font(PFont.caption).foregroundStyle(Palette.textMuted)
                }
                ForEach(storage.rows) { r in
                    Button { if selected.contains(r.id) { selected.remove(r.id) } else { selected.insert(r.id) } } label: {
                        HStack {
                            Image(systemName: selected.contains(r.id) ? "checkmark.circle.fill" : "circle").foregroundStyle(selected.contains(r.id) ? Palette.pink : Palette.textMuted)
                            VStack(alignment: .leading) {
                                Text(r.title).font(PFont.body).foregroundStyle(Palette.text).lineLimit(1)
                                if r.pinned { Text("Kept downloaded", tableName: "Club").font(PFont.caption).foregroundStyle(Palette.textMuted) }
                            }
                            Spacer()
                            Text(KeepService.bytes(r.bytes)).font(PFont.caption).foregroundStyle(Palette.textMuted)
                        }
                    }
                    .disabled(!club.isMember)
                }
                if club.isMember && !selected.isEmpty {
                    Button { storage.free(OffloadPlanner.manual(selected: selected, games: candidates)); selected = [] } label: {
                        ParlorRow(title: String(localized: "Free selected from this device", table: "Club"), symbol: "icloud.and.arrow.down", tint: Palette.cyan)
                    }
                }
                if let r = storage.lastResult { Text(r).font(PFont.caption).foregroundStyle(Palette.textMuted) }
            } footer: {
                Text("Freed games stay in your iCloud library and download again when you open them. Saves, states and covers stay.", tableName: "Club")
            }
            ParlorSection(String(localized: "Automatic", table: "Club"), tint: Palette.mint) {
                Toggle(String(localized: "Free games I have not played in a while", table: "Club"), isOn: Binding(get: { storage.rule.enabled }, set: { storage.rule.enabled = $0 }))
                    .disabled(!club.isMember)
                if storage.rule.enabled {
                    Picker(String(localized: "Not played for", table: "Club"), selection: Binding(get: { storage.rule.unplayedDays }, set: { storage.rule.unplayedDays = $0 })) {
                        ForEach([30, 60, 90, 180], id: \.self) { Text(String(localized: "\($0) days", table: "Club")).tag($0) }
                    }
                    Picker(String(localized: "Only when free space is under", table: "Club"), selection: Binding(get: { storage.rule.belowFreeBytes }, set: { storage.rule.belowFreeBytes = $0 })) {
                        ForEach([Int64(2), 4, 8, 16], id: \.self) { Text("\($0) GB").tag($0 << 30) }
                    }
                }
            } footer: {
                Text("Games you keep downloaded, and games that are not in your iCloud library, are never freed automatically.", tableName: "Club")
            }
        }
        .parlorList().toggleStyle(.parlor)
        .parlorScreen(tint: Palette.sky, floor: false)
        .navigationTitle(Text("Storage", tableName: "Club"))
        .onAppear { storage.reload() }
    }

    private var candidates: [OffloadCandidate] {
        storage.rows.map { OffloadCandidate(id: $0.id, title: $0.title, localBytes: $0.bytes, inCloud: true, pinned: $0.pinned, lastPlayed: $0.lastPlayed) }
    }
}
