// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
import SwiftData

/// "Continue playing": the freshest resume point per game across all your devices.
struct ContinueShelf: View {
    @State private var sync = SyncService.shared
    @Query private var games: [Game]
    let onResume: (ResumePoint) -> Void

    var body: some View {
        if !sync.resumePoints.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Continue playing").font(PFont.headline).foregroundStyle(Palette.text).padding(.horizontal, 16)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(sync.resumePoints.prefix(8)) { p in
                            Button { onResume(p) } label: { card(p) }.buttonStyle(FocusLiftStyle())
                                .disabled(p.availability == .incompatible)
                        }
                    }.padding(.horizontal, 16)
                }
            }.padding(.top, 8)
        }
    }

    private func card(_ p: ResumePoint) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                Group {
                    if let d = p.thumbnail, let img = PlatformImage(data: d) { Image(platform: img).resizable().interpolation(.none).scaledToFill() }
                    // No saved-frame thumbnail yet: show the game's own cover (bundled starter art included), not a blank card.
                    else if let g = games.first(where: { $0.id.uuidString == p.gameID }), g.coverFileExists { CoverView(game: g, radius: 0, allowLastFrame: false).aspectRatio(contentMode: .fill) }
                    else { Rectangle().fill(Theme.violet.opacity(0.25)).overlay(Image(systemName: "play.fill").foregroundStyle(.white.opacity(0.7))) }
                }
                .frame(width: cardWidth, height: cardWidth * 0.75).clipShape(RoundedRectangle(cornerRadius: 12))
                if p.availability == .needsDownload { Image(systemName: "icloud.and.arrow.down").padding(6).background(.ultraThinMaterial, in: Circle()).padding(6) }
                if p.availability == .incompatible { Image(systemName: "exclamationmark.triangle").padding(6).background(.ultraThinMaterial, in: Circle()).padding(6) }
            }
            Text(p.title).font(.caption.weight(.semibold)).lineLimit(1).frame(width: cardWidth, alignment: .leading).foregroundStyle(.white)
            Text(subtitle(p)).font(.caption2).foregroundStyle(.secondary).lineLimit(1).frame(width: cardWidth, alignment: .leading)
        }
    }
    private var cardWidth: CGFloat {
        #if os(iOS)
        return 150
        #else
        return 240
        #endif
    }
    private func subtitle(_ p: ResumePoint) -> String {
        if p.availability == .incompatible { return "Saved with a different core version" }
        let when = p.modifiedAt.formatted(.relative(presentation: .named))
        return p.fromThisDevice || p.deviceName.isEmpty ? when : "\(p.deviceName) · \(when)"
    }
}

struct SyncStatusLine: View {
    @State private var sync = SyncService.shared
    var body: some View {
        #if DEBUG
        // Store-screenshot rigs run unsigned with no iCloud account: `--shot-sync-idle` shows the signed-in, up-to-date line instead.
        if ProcessInfo.processInfo.arguments.contains("--shot-sync-idle") { line("Up to date · just now", color: Palette.mint) } else { statusBody }
        #else
        statusBody
        #endif
    }
    @ViewBuilder private var statusBody: some View {
        switch sync.status {
        case .off: line("iCloud sync is off.")
        case .idle: line(sync.lastSync.map { "Up to date · \($0.formatted(.relative(presentation: .named)))" } ?? "Ready", color: Palette.mint)
        case .syncing: HStack(spacing: 10) { ProgressView(); Text("Syncing…").font(PFont.callout).foregroundStyle(Palette.textMuted) }
        case .offline: line("Offline. Everything still works; changes sync when you're back online\(sync.pending > 0 ? " (\(sync.pending) waiting)" : "").")
        case .notSignedIn:
            #if os(tvOS)
            line("Sign in to iCloud in Settings > Users and Accounts on this Apple TV to sync your games.")
            #else
            line("Sign in to iCloud in system settings to sync.")
            #endif
        case .problem(let m): ParlorNotice(m, summary: "Sync hit a problem. Your games and saves are safe here; Parlor will try again.")
        }
    }
    private func line(_ t: String, color: Color = Palette.textMuted) -> some View {
        Text(t).font(PFont.callout).foregroundStyle(color).fixedSize(horizontal: false, vertical: true)
    }
}

/// Settings section.
struct SyncSettingsSection: View {
    @State private var sync = SyncService.shared
    @AppStorage(SyncConfig.enabledKey) private var enabled = true
    @AppStorage(SyncConfig.romsKey) private var roms = true
    @AppStorage(SyncConfig.cellularKey) private var cellular = false

    var body: some View {
        ParlorSection("iCloud", tint: Palette.sky) {
            Toggle("Sync with iCloud", isOn: Binding(get: { enabled }, set: { enabled = $0; sync.setEnabled($0) }))
            SyncStatusLine()
            if enabled {
                Toggle("Sync game files", isOn: $roms)
                #if os(iOS)
                Toggle("Use cellular data for game files", isOn: $cellular)
                #endif
                KeepSettingsRows()
                Button { Task { await sync.syncNow() } } label: { ParlorRow(title: "Sync now", symbol: "arrow.triangle.2.circlepath", tint: Palette.cyan) }
                ForEach(sync.conflicts) { c in
                    VStack(alignment: .leading, spacing: 8 * ten) {
                        ParlorRow(title: "Two devices changed the same save", subtitle: "Both copies are kept. Pick the one to continue with; the other stays recoverable from backups.", symbol: "exclamationmark.triangle", tint: Palette.violetText)
                        HStack {
                            Button("Keep newest") { sync.resolve(c, keepAlt: false) }
                            Button("Use older copy") { sync.resolve(c, keepAlt: true) }
                        }.buttonStyle(.parlor(.secondary, compact: true))
                    }
                }
            }
        } footer: {
            Text("Your library, saves and game files sync through your own iCloud account. Nothing is sent to us. Turning sync on or off fully applies the next time you open Parlor. Keep games downloaded fetches your game files and newest saves in the background on Wi-Fi (cellular only if allowed above), so you can play with no connection; you can also keep single games from their menu.")
        }
    }
}

/// Small "Downloaded" / "In iCloud" / "Downloading n%" indicator on a tile; dims games that cannot be played while offline.
/// "Downloaded" shows once you keep games on this device (otherwise every tile would say it).
struct CloudBadge: ViewModifier {
    let game: Game
    @State private var sync = SyncService.shared
    @State private var keep = KeepService.shared
    func body(content: Content) -> some View {
        let a = GameAvailability.of(game)
        let dim = sync.isOffline && !a.playableOffline && a != .unavailable
        content
            .opacity(dim ? 0.5 : 1)
            .overlay(alignment: .topTrailing) { badge(a).padding(4) }
            .accessibilityValue(a.label)
    }
    @ViewBuilder private func badge(_ a: GameAvailability) -> some View {
        switch a {
        case .inICloud: chip("icloud.and.arrow.down", a.label, Palette.sky)
        case .downloading(let p): HStack(spacing: 4) { ProgressView(value: p).progressViewStyle(.circular).controlSize(.mini); Text(a.label).font(.caption2) }.padding(.horizontal, 6).padding(.vertical, 3).background(.ultraThinMaterial, in: Capsule())
        case .downloaded: if keep.isKept(game.id.uuidString) { chip("checkmark.circle.fill", a.label, Palette.mint) }
        case .waitingForUpload(let p): chip("icloud.and.arrow.up", p > 0 ? "Uploading \(Int((p * 100).rounded()))%" : "Waiting for upload", Palette.sky)
        case .uploadFailed: chip("exclamationmark.icloud", "Upload failed", Palette.pink)
        case .unavailable: chip("icloud.slash", "Not in iCloud", Palette.pink)
        default:
            switch sync.romStates[game.id.uuidString] {
            case .uploading(let p)?: chip("icloud.and.arrow.up", "Uploading \(Int((p * 100).rounded()))%", Palette.sky)
            case .uploadFailed?: chip("exclamationmark.icloud", "Upload failed", Palette.pink)
            default: EmptyView()
            }
        }
    }
    private func chip(_ symbol: String, _ text: String, _ tint: Color) -> some View {
        HStack(spacing: 4) { Image(systemName: symbol).foregroundStyle(tint); Text(text) }
            .font(.caption2).padding(.horizontal, 6).padding(.vertical, 3).background(.ultraThinMaterial, in: Capsule())
    }
}
extension View { func syncBadge(_ game: Game) -> some View { modifier(CloudBadge(game: game)) } }

#if canImport(UIKit)
import UIKit
typealias PlatformImage = UIImage
extension Image { init(platform i: UIImage) { self.init(uiImage: i) } }
#else
import AppKit
typealias PlatformImage = NSImage
extension Image { init(platform i: NSImage) { self.init(nsImage: i) } }
#endif


/// Detail-page status of this game's file in iCloud: uploading n%, upload failed (Retry), or what the other device is doing.
struct GameFileSyncRow: View {
    let game: Game
    @State private var sync = SyncService.shared
    var body: some View {
        let id = game.id.uuidString
        switch sync.romStates[id] {
        case .uploading(let p)?:
            ParlorRow(title: "Uploading to iCloud \(Int((p * 100).rounded()))%", subtitle: "Other devices can download this game when it finishes", symbol: "icloud.and.arrow.up", tint: Palette.sky)
        case .uploadFailed(let why)?:
            VStack(alignment: .leading, spacing: 6) {
                ParlorNotice("Upload failed: \(why). This game is not in iCloud yet, so your other devices cannot download it.", summary: "Upload failed: \(why)", symbol: "exclamationmark.icloud", tint: Palette.pink)
                Button("Retry upload") { sync.retryUpload(id) }.buttonStyle(.parlor(.secondary, compact: true))
            }
        case .waitingForUpload(let p, let device)?:
            ParlorRow(title: "Waiting for \(device.isEmpty ? "the other device" : device) to finish uploading", subtitle: p > 0 ? "\(Int((p * 100).rounded()))% uploaded" : "Keep Parlor open there", symbol: "icloud.and.arrow.up", tint: Palette.sky)
        case .remoteUploadFailed(let why, let device)?:
            ParlorNotice("The upload failed on \(device.isEmpty ? "the other device" : device): \(why). Open Parlor there and tap Retry upload.", summary: "Upload failed on \(device)", symbol: "exclamationmark.icloud", tint: Palette.pink)
        case .failed(let why)?:
            ParlorNotice("\(why): open Parlor on the device that has this game so it can upload it.", summary: why, symbol: "icloud.slash", tint: Palette.pink)
        default: EmptyView()
        }
    }
}
