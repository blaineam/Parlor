// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

/// Cheat manager for one game. While the game runs, `apply` pushes changes to the core immediately.
struct CheatManagerView: View {
    let game: Game
    /// Applies the current list to the running core and returns per-cheat modes (nil when no game is running).
    var apply: (([Cheat]) -> [UUID: CheatMode])?
    @State private var store: CheatStore
    @State private var modes: [UUID: CheatMode] = [:]
    @State private var editing: Cheat?
    @State private var showDownload = false
    @State private var ra = RAService.shared

    init(game: Game, apply: (([Cheat]) -> [UUID: CheatMode])? = nil) {
        self.game = game
        self.apply = apply
        _store = State(initialValue: CheatStore(gameID: game.id))
    }

    private var blocked: Bool { ra.hardcoreActive }

    var body: some View {
        List {
            if blocked {
                Section { Label("Cheats are off in hardcore mode. Turn hardcore off in Settings to use them.", systemImage: "lock.fill").foregroundStyle(Theme.violet) }
            }
            if game.system?.cheatSystemID == nil {
                Section { Text("Cheats aren't available for this system yet.").foregroundStyle(.secondary) }
            }
            Section {
                ForEach(store.cheats) { c in
                    HStack {
                        Toggle(isOn: Binding(get: { c.enabled }, set: { store.setEnabled(c.id, $0); reapply() })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(c.desc.isEmpty ? "Untitled code" : c.desc)
                                Text(c.code).font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }
                        .disabled(blocked)
                        if c.enabled, let m = modes[c.id] { Text(m.label).font(.caption2).padding(.horizontal, 6).padding(.vertical, 2).background((m == .none ? Theme.pink : Theme.mint).opacity(0.22), in: Capsule()) }
                    }
                    #if !os(tvOS)
                    .swipeActions { Button("Edit") { editing = c }.tint(Theme.violet) }
                    #endif
                    .contextMenu { Button("Edit") { editing = c } }
                }
                .onDelete { store.remove(at: $0); reapply() }
                if store.cheats.isEmpty { Text("No codes yet. Add your own or download community codes.").foregroundStyle(.secondary) }
            }
            if let a = store.attribution { Section { Text("Downloaded codes: \(a)").font(.caption2).foregroundStyle(.secondary) } }
        }
        .navigationTitle("Cheats")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItemGroup {
                Button { showDownload = true } label: { Label("Download codes", systemImage: "icloud.and.arrow.down") }.disabled(game.system?.cheatSystemID == nil)
                Button { editing = Cheat(desc: "", code: "") } label: { Label("Add code", systemImage: "plus") }.disabled(game.system?.cheatSystemID == nil)
            }
        }
        .sheet(item: $editing) { c in CheatEditor(game: game, cheat: c, isNew: !store.cheats.contains { $0.id == c.id }) { saved in
            if store.cheats.contains(where: { $0.id == saved.id }) { store.update(saved) } else { store.add(saved) }
            reapply()
        } }
        .sheet(isPresented: $showDownload) { CheatDownloadView(game: game, store: store) { reapply() } }
        .onAppear { reapply() }
    }

    private func reapply() { if !blocked, let apply { modes = apply(store.cheats) } }
}

private struct CheatEditor: View {
    let game: Game
    @State var cheat: Cheat
    let isNew: Bool
    let onSave: (Cheat) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let a = game.system.map { CheatCodec.analyze(system: $0, code: cheat.code) }
        NavigationStack {
            Form {
                Section { TextField("Name (e.g. Infinite lives)", text: $cheat.desc) }
                Section {
                    TextField("Code", text: $cheat.code, axis: .vertical).font(.system(.body, design: .monospaced)).lineLimit(1...6)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.characters)
                        #endif
                } header: { Text("Code") } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Put several lines of one cheat on separate lines or join them with +. Game Genie, GameShark, Action Replay and Pro Action Replay codes work, depending on the system.")
                        if let a, !cheat.code.isEmpty {
                            if a.valid { Label("Recognised: \(a.format)", systemImage: "checkmark.circle").foregroundStyle(Theme.mint) }
                            else { Label(a.error.isEmpty ? "Not a recognised code for this system" : a.error, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.pink) }
                        }
                    }
                }
            }
            .navigationTitle(isNew ? "New cheat" : "Edit cheat")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { cheat.code = cheat.code.trimmingCharacters(in: .whitespacesAndNewlines); onSave(cheat); dismiss() }
                        .disabled(cheat.code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || a?.valid == false)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 340)
        #endif
    }
}

private struct CheatDownloadView: View {
    let game: Game
    let store: CheatStore
    let onAdded: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var files: [CheatDatabase.File] = []
    @State private var state: Phase = .idle
    enum Phase: Equatable { case idle, searching, downloading, message(String) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Community cheat codes come from the libretro-database project (CC BY-SA 4.0). They're downloaded only now, because you asked, and saved on this device. They're not checked by Parlor and may not match your version of the game.").font(.footnote).foregroundStyle(.secondary)
                }
                switch state {
                case .idle: Section { Button { Task { await search() } } label: { Label("Look up codes for \(game.title)", systemImage: "magnifyingglass") } }
                case .searching, .downloading: HStack { ProgressView(); Text(state == .searching ? "Searching…" : "Downloading…").foregroundStyle(.secondary) }
                case .message(let m): Section { Text(m).foregroundStyle(.secondary); Button("Try again") { Task { await search() } } }
                }
                if !files.isEmpty {
                    Section("Matches") { ForEach(files) { f in Button(f.title) { Task { await get(f) } } } }
                }
            }
            .navigationTitle("Download codes")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 360)
        #endif
    }

    private func search() async {
        state = .searching; files = []
        do {
            let f = try await CheatDatabase.find(for: game)
            if f.count == 1 { await get(f[0]) } else { files = f; state = .idle }
        } catch { state = .message(error.localizedDescription) }
    }

    private func get(_ f: CheatDatabase.File) async {
        state = .downloading
        do {
            let parsed = try await CheatDatabase.download(f)
            let n = store.addDownloaded(parsed, attribution: "\(f.title) — \(CheatDatabase.license)")
            onAdded()
            state = .message(n == 0 ? "Those codes are already in your list." : "Added \(n) codes (all off until you turn them on).")
            files = []
        } catch { state = .message(error.localizedDescription) }
    }
}
