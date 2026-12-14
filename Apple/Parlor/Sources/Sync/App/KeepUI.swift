// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

extension GameAvailability {
    /// Live availability of a library game on this device.
    @MainActor static func of(_ g: Game) -> GameAvailability {
        let sync = SyncService.shared
        let hasContent = !g.fileName.isEmpty && !g.isNative
        let local = g.romURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? true
        var p: Double?
        if case .downloading(let x)? = sync.romStates[g.id.uuidString] { p = x }
        return resolve(hasContent: hasContent, local: local, inCloud: sync.cloudROMs.contains(g.id.uuidString), progress: p, remote: sync.cloudPending[g.id.uuidString]?.state)
    }
}

/// Settings rows under iCloud: the keep mode, progress, storage and Remove downloads.
struct KeepSettingsRows: View {
    @State private var keep = KeepService.shared
    @State private var confirmRemove = false

    var body: some View {
        Picker("Keep games downloaded", selection: Binding(get: { keep.mode }, set: { keep.mode = $0 })) {
            Text("Automatic").tag(KeepMode.automatic)
            Text("Keep my games downloaded").tag(KeepMode.all)
        }
        if keep.keepsAnything { ParlorRow(title: "Kept on this device", symbol: "arrow.down.circle", tint: Palette.mint, value: "\(keep.keptCount)") }
        switch keep.phase {
        case .running:
            VStack(alignment: .leading, spacing: 6) {
                Text(runningLine).font(PFont.body).foregroundStyle(Palette.text)
                ProgressView(value: fraction).tint(Palette.mint)
                if !keep.progress.current.isEmpty { Text(keep.progress.current).font(PFont.caption).foregroundStyle(Palette.textMuted).lineLimit(1) }
                Button("Pause") { keep.pause() }.buttonStyle(.parlor(.secondary, compact: true))
            }
        case .paused:
            VStack(alignment: .leading, spacing: 6) {
                Text("Paused. \(keep.progress.done) of \(keep.progress.total) games done.").font(PFont.body).foregroundStyle(Palette.text)
                Button("Resume") { keep.resume() }.buttonStyle(.parlor(.secondary, compact: true))
            }
        case .waiting(let m): ParlorNotice(m, summary: Self.first(m), symbol: "wifi.slash", tint: Palette.sky)
        case .problem(let m): ParlorNotice(m, summary: Self.first(m), symbol: "exclamationmark.triangle", tint: Palette.pink)
        case .idle where keep.keptCount > 0: Text("Every kept game and its newest save is on this device.").font(PFont.callout).foregroundStyle(Palette.mint)
        default: EmptyView()
        }
        ParlorRow(title: "Downloaded games", subtitle: "Game files on this device", symbol: "internaldrive", tint: Palette.sky, value: ByteCountFormatter.string(fromByteCount: keep.downloadedBytes, countStyle: .file))
        NavigationLink { StorageView() } label: { ParlorRow(title: "Storage on this device", subtitle: "Free up space, game by game", symbol: "chart.bar.xaxis", tint: Palette.sky) }
        Button { confirmRemove = true } label: { ParlorRow(title: keep.lastRemoval ?? "Remove downloads", symbol: "trash", tint: Palette.red) }
            .confirmationDialog("Remove downloaded games?", isPresented: $confirmRemove) {
                Button("Remove downloads", role: .destructive) { keep.removeDownloads() }
                Button("Cancel", role: .cancel) {}
            } message: { Text("Game files that are also in iCloud are removed from this device and keeping is turned off. Your library, saves and states stay, and games download again when you open them. Games that are not in iCloud are left alone.") }
            .onAppear { keep.refreshStorage() }
    }

    private var fraction: Double {
        let p = keep.progress
        if p.bytesTotal > 0 { return min(1, Double(p.bytesDone) / Double(p.bytesTotal)) }
        return p.total == 0 ? 0 : Double(p.done) / Double(p.total)
    }
    private var runningLine: String {
        let p = keep.progress
        let left = max(0, p.bytesTotal - p.bytesDone)
        return "Downloading \(min(p.done + 1, max(p.total, 1))) of \(p.total)" + (left > 0 ? " · \(ByteCountFormatter.string(fromByteCount: left, countStyle: .file)) left" : "")
    }
    private static func first(_ s: String) -> String { s.split(separator: ".").first.map { String($0) + "." } ?? s }
}

/// "You're offline" strip for the library: downloaded games play normally.
struct OfflineStrip: View {
    var body: some View {
        ParlorNotice("You're offline. Downloaded games play as usual and saves sync when you're back. Games still in iCloud are dimmed.",
                     summary: "You're offline. Downloaded games play as usual.", symbol: "wifi.slash", tint: Palette.sky)
            .padding(.horizontal, 16 * ten)
    }
}

/// Context-menu / detail control to keep one game on this device.
struct KeepToggleButton: View {
    let game: Game
    @State private var keep = KeepService.shared
    var body: some View {
        let on = keep.isPinned(game.id.uuidString)
        Button { keep.setPinned(game.id.uuidString, !on) } label: {
            Label(on ? "Don't keep on this device" : "Keep on this device", systemImage: on ? "arrow.down.circle.fill" : "arrow.down.circle")
        }
    }
}
