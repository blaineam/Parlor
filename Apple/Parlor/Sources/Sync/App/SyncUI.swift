// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

/// "Continue playing": the freshest resume point per game across all your devices.
struct ContinueShelf: View {
    @State private var sync = SyncService.shared
    let onResume: (ResumePoint) -> Void

    var body: some View {
        if !sync.resumePoints.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Continue playing").font(.system(.headline, design: .rounded, weight: .heavy)).padding(.horizontal, 16)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(sync.resumePoints.prefix(8)) { p in
                            Button { onResume(p) } label: { card(p) }.buttonStyle(.plain)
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
        switch sync.status {
        case .off: Text("iCloud sync is off.").foregroundStyle(.secondary)
        case .idle: Text(sync.lastSync.map { "Up to date · \($0.formatted(.relative(presentation: .named)))" } ?? "Ready").foregroundStyle(.secondary)
        case .syncing: HStack { ProgressView(); Text("Syncing…") }
        case .offline: Text("Offline. Everything still works; changes sync when you're back online\(sync.pending > 0 ? " (\(sync.pending) waiting)" : "").").foregroundStyle(.secondary)
        case .notSignedIn: Text("Sign in to iCloud in system settings to sync.").foregroundStyle(.secondary)
        case .problem(let m): Text(m).foregroundStyle(Theme.pink)
        }
    }
}

/// Settings section.
struct SyncSettingsSection: View {
    @State private var sync = SyncService.shared
    @AppStorage(SyncConfig.enabledKey) private var enabled = false
    @AppStorage(SyncConfig.romsKey) private var roms = true
    @AppStorage(SyncConfig.cellularKey) private var cellular = false

    var body: some View {
        Section {
            Toggle("Sync with iCloud", isOn: Binding(get: { enabled }, set: { enabled = $0; sync.setEnabled($0) }))
            SyncStatusLine().font(.footnote)
            if enabled {
                Toggle("Sync game files", isOn: $roms)
                #if os(iOS)
                Toggle("Use cellular data for game files", isOn: $cellular)
                #endif
                Button { Task { await sync.syncNow() } } label: { Label("Sync now", systemImage: "arrow.triangle.2.circlepath") }
                ForEach(sync.conflicts) { c in
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Two devices changed the same save", systemImage: "exclamationmark.triangle").font(.subheadline.weight(.semibold))
                        Text("Both copies are kept. Pick the one to continue with; the other stays recoverable from backups.").font(.caption).foregroundStyle(.secondary)
                        HStack {
                            Button("Keep newest") { sync.resolve(c, keepAlt: false) }
                            Button("Use older copy") { sync.resolve(c, keepAlt: true) }
                        }.buttonStyle(.bordered)
                    }
                }
            }
        } header: { Text("iCloud") } footer: {
            Text("Your library, saves and game files sync through your own iCloud account. Nothing is sent to us. Turning sync on or off fully applies the next time you open Parlor.")
        }
    }
}

struct CloudBadge: ViewModifier {
    let gameID: String
    @State private var sync = SyncService.shared
    func body(content: Content) -> some View {
        content.overlay(alignment: .topTrailing) {
            switch sync.romStates[gameID] {
            case .cloudOnly?: Image(systemName: "icloud.and.arrow.down").font(.caption).padding(5).background(.ultraThinMaterial, in: Circle()).padding(4)
            case .downloading(let p)?: ProgressView(value: p).progressViewStyle(.circular).padding(5).background(.ultraThinMaterial, in: Circle()).padding(4)
            case .uploading?: Image(systemName: "icloud.and.arrow.up").font(.caption).padding(5).background(.ultraThinMaterial, in: Circle()).padding(4)
            default: EmptyView()
            }
        }
    }
}
extension View { func syncBadge(_ gameID: UUID) -> some View { modifier(CloudBadge(gameID: gameID.uuidString)) } }

#if canImport(UIKit)
import UIKit
typealias PlatformImage = UIImage
extension Image { init(platform i: UIImage) { self.init(uiImage: i) } }
#else
import AppKit
typealias PlatformImage = NSImage
extension Image { init(platform i: NSImage) { self.init(nsImage: i) } }
#endif
