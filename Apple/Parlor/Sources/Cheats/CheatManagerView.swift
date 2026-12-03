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
                ParlorSection("Locked", tint: Palette.violet) { Label("Cheats are off in hardcore mode. Turn hardcore off in Settings to use them.", systemImage: "lock.fill").font(PFont.body).foregroundStyle(Palette.violetText) }
            }
            if game.system?.cheatSystemID == nil {
                ParlorSection("Heads up", tint: Palette.violet) { Text("Cheats aren't available for this system yet.").font(PFont.body).foregroundStyle(Palette.textMuted) }
            }
            ParlorSection("Codes", tint: Palette.pink) {
                ForEach(store.cheats) { c in
                    HStack {
                        Toggle(isOn: Binding(get: { c.enabled }, set: { store.setEnabled(c.id, $0); reapply() })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(c.desc.isEmpty ? "Untitled code" : c.desc).font(PFont.body)
                                Text(c.code).font(.system(.caption2, design: .monospaced)).foregroundStyle(Palette.textMuted).lineLimit(2)
                            }
                        }
                        .disabled(blocked)
                        if c.enabled, let m = modes[c.id] { NeonBadge(text: m.label.uppercased(), color: m == .none ? Palette.pink : Palette.mint) }
                    }
                    #if !os(tvOS)
                    .swipeActions { Button("Edit") { editing = c }.tint(Palette.violet) }
                    #endif
                    .contextMenu { Button("Edit") { editing = c } }
                }
                .onDelete { store.remove(at: $0); reapply() }
                if store.cheats.isEmpty { EmptyState(glyph: "glyph-cheats", title: "No codes yet", message: "Add your own or download community codes.", tint: Palette.pink) }
            }
            if let a = store.attribution { ParlorSection("Credits", tint: Palette.violet) { Text("Downloaded codes: \(a)").font(PFont.caption).foregroundStyle(Palette.textMuted) } }
        }
        .parlorList()
        .toggleStyle(.parlor)
        .buttonStyle(.plain)
        .parlorScreen(tint: Palette.pink, floor: false)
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
            List {
                ParlorSection("Name", tint: Palette.cyan) { TextField("Name (e.g. Infinite lives)", text: $cheat.desc).font(PFont.body) }
                ParlorSection(title: "Code", tint: Palette.pink) {
                    TextField("Code", text: $cheat.code, axis: .vertical).font(.system(.body, design: .monospaced)).lineLimit(1...6)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.characters)
                        #endif
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Put several lines of one cheat on separate lines or join them with +. Game Genie, GameShark, Action Replay and Pro Action Replay codes work, depending on the system.")
                        if let a, !cheat.code.isEmpty {
                            if a.valid { Label("Recognised: \(a.format)", systemImage: "checkmark.circle").foregroundStyle(Palette.mint) }
                            else { Label(a.error.isEmpty ? "Not a recognised code for this system" : a.error, systemImage: "exclamationmark.triangle").foregroundStyle(Palette.pink) }
                        }
                    }
                }
            }
            .parlorList().buttonStyle(.plain)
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
        .parlorScreen(tint: Palette.pink, floor: false).parlorSheetStyle()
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
                ParlorSection("About", tint: Palette.violet) {
                    Text("Community cheat codes come from the libretro-database project (CC BY-SA 4.0). They're downloaded only now, because you asked, and saved on this device. They're not checked by Parlor and may not match your version of the game.").font(PFont.caption).foregroundStyle(Palette.textMuted)
                }
                switch state {
                case .idle: ParlorSection("Look up", tint: Palette.cyan) { Button { Task { await search() } } label: { ParlorRow(title: "Look up codes for \(game.title)", symbol: "magnifyingglass", tint: Palette.cyan) } }
                case .searching, .downloading: ParlorSection("Working", tint: Palette.cyan) { HStack { ProgressView(); Text(state == .searching ? "Searching…" : "Downloading…").font(PFont.body).foregroundStyle(Palette.textMuted) } }
                case .message(let m): ParlorSection("Result", tint: Palette.cyan) { Text(m).font(PFont.body).foregroundStyle(Palette.textMuted); Button("Try again") { Task { await search() } }.buttonStyle(.parlor(.secondary, tint: Palette.cyan, compact: true)) }
                }
                if !files.isEmpty {
                    ParlorSection("Matches", tint: Palette.pink) { ForEach(files) { f in Button { Task { await get(f) } } label: { ParlorRow(title: f.title, symbol: "arrow.down.circle", tint: Palette.pink) } } }
                }
            }
            .parlorList().buttonStyle(.plain)
            .navigationTitle("Download codes")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .parlorScreen(tint: Palette.pink, floor: false).parlorSheetStyle()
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
