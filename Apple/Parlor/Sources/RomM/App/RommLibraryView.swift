// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftData
import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// The owner's RomM server inside the library: its platforms and games with RomM's own covers and details. A game that is not on
/// this device is cloud-only; tapping it downloads it from the owner's own server, then it plays like any other game.
struct RommLibraryView: View {
    /// Called with the game once it is on this device; the library starts it.
    var onPlay: (Game) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query private var games: [Game]
    @State private var service = RommService.shared
    @State private var message: String?
    @State private var detail: RommRom?
    @Namespace private var chipNS
    private struct LoadKey: Equatable { var platform: Int?; var search: String }

    private let columns = [GridItem(.adaptive(minimum: 128 * ten, maximum: 190 * ten), spacing: 14 * ten, alignment: .top)]

    var body: some View {
        NavigationStack {
            VStack(spacing: 10 * ten) {
                HStack(alignment: .top) {
                    ScreenHeader(title: "RomM", subtitle: RommConfig.parsedAddress?.display ?? RommConfig.address)
                    Button("Done") { dismiss() }.buttonStyle(.parlor(.secondary, compact: true))
                }
                #if !os(tvOS)
                searchField
                #endif
                if service.platforms.count > 0 { platformBar }
                content
            }
            .padding(.horizontal, 16 * ten).padding(.top, 14 * ten)
            .background(ParlorBackdrop())
            #if os(iOS)
            .toolbar(.hidden, for: .navigationBar)
            #endif
            .overlay(alignment: .bottom) { if let message { ParlorToast(text: message).padding(.bottom, 20).transition(.opacity) } }
            .parlorSheet(item: $detail) { rom in
                RommDetailSheet(rom: rom, onDevice: service.localGame(for: rom, in: games) != nil, progress: service.progress[rom.id]) { detail = nil; open(rom) }
                    .parlorSheetStyle()
            }
        }
        .task(id: LoadKey(platform: service.selectedPlatform, search: service.search)) {
            if service.platforms.isEmpty { await service.refreshPlatforms() }
            if !service.search.isEmpty { try? await Task.sleep(nanoseconds: 350_000_000) }   // let the typing settle
            if !Task.isCancelled, service.phase != .notConfigured { await service.loadItems() }
        }
    }

    // MARK: pieces

    #if !os(tvOS)
    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Palette.textMuted)
            TextField("Search RomM", text: $service.search).font(PFont.body).textFieldStyle(.plain).autocorrectionDisabled()
            if !service.search.isEmpty { Button { service.search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.textMuted) }.buttonStyle(.plain).accessibilityLabel("Clear search") }
        }
        .padding(.horizontal, 14).padding(.vertical, 10).background(Capsule().fill(Palette.booth))
    }
    #endif

    private var platformBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                NeonChip(title: String(localized: "All"), selected: service.selectedPlatform == nil, namespace: chipNS) { service.selectedPlatform = nil }
                ForEach(service.platforms) { p in
                    NeonChip(title: p.displayName, selected: service.selectedPlatform == p.id, namespace: chipNS) { service.selectedPlatform = p.id }
                }
            }.padding(.vertical, 4).padding(.horizontal, 2)
        }.scrollClipDisabled()
    }

    @ViewBuilder private var content: some View {
        switch service.phase {
        case .notConfigured:
            EmptyState(glyph: "glyph-empty-search", title: String(localized: "No RomM server yet"), message: String(localized: "Add your RomM server in Settings to see its games here."), tint: Palette.violet)
            Spacer()
        case .failed(let why):
            EmptyState(glyph: "glyph-empty-search", title: String(localized: "Can't reach RomM"), message: why, tint: Palette.violet, actionTitle: String(localized: "Try again")) { Task { await service.refreshPlatforms(); await service.loadItems() } }
            Spacer()
        case .loading where service.items.isEmpty:
            ProgressView().padding(.top, 40); Spacer()
        default:
            if service.items.isEmpty {
                EmptyState(glyph: "glyph-empty-search", title: String(localized: "Nothing to show"), message: service.search.isEmpty ? String(localized: "This server has no games for the systems Parlor can play.") : String(localized: "No games match your search."), tint: Palette.violet)
                Spacer()
            } else { grid }
        }
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 16 * ten) {
                ForEach(service.items) { rom in
                    let onDevice = service.localGame(for: rom, in: games) != nil
                    Button { open(rom) } label: { RommTile(rom: rom, onDevice: onDevice, progress: service.progress[rom.id], failed: service.failures[rom.id] != nil) }
                        .buttonStyle(.plain)
                        .contextMenu { Button("Details") { detail = rom } }
                        .onAppear { if rom.id == service.items.last?.id { Task { await service.loadMore() } } }
                }
            }
            if service.loadingMore { ProgressView().padding() }
            Text("Your server's games stay on your server. Parlor only copies the ones you open.").font(PFont.caption).foregroundStyle(Palette.textMuted).padding(.vertical, 14)
        }
    }

    // MARK: actions

    private func open(_ rom: RommRom) {
        if service.progress[rom.id] != nil { return }
        if let g = service.localGame(for: rom, in: games) { dismiss(); onPlay(g); return }
        flash(String(format: String(localized: "Downloading %@ from your RomM…"), rom.title))
        Task {
            do {
                let g = try await service.bringToDevice(rom, context: context, games: games)
                dismiss(); onPlay(g)
            } catch {
                if (error as? RommError) == .cancelled { return }
                let why = (error as? RommError)?.localizedText ?? (error as? RommDeviceError)?.localizedText ?? error.localizedDescription
                flash("\(rom.title): \(why)")
            }
        }
    }

    private func flash(_ t: String) {
        withAnimation { message = t }
        Task { try? await Task.sleep(nanoseconds: 4_000_000_000); withAnimation { if message == t { message = nil } } }
    }
}

/// One game from the server: its RomM cover, the title, and whether it is on this device or still on the server (cloud-only).
struct RommTile: View {
    let rom: RommRom
    let onDevice: Bool
    var progress: Double?
    var failed = false
    @State private var image: Image?

    var body: some View {
        VStack(alignment: .leading, spacing: 6 * ten) {
            ZStack {
                RoundedRectangle(cornerRadius: Metrics.rSmall).fill(Palette.booth)
                if let image { image.resizable().scaledToFill() }
                else { Text(rom.title).font(PFont.callout).multilineTextAlignment(.center).lineLimit(4).padding(8).foregroundStyle(Palette.text) }
                if let progress {
                    Color.black.opacity(0.55)
                    VStack(spacing: 6) { ProgressView(value: progress).tint(Palette.mint).frame(width: 80); Text("Downloading…").font(PFont.caption).foregroundStyle(Palette.text) }
                }
            }
            .aspectRatio(0.78, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: Metrics.rSmall))
            .overlay(alignment: .topTrailing) { badge.padding(6) }
            Text(rom.title).font(PFont.callout).foregroundStyle(Palette.text).lineLimit(2)
            Text(rom.platformDisplayName).font(PFont.caption).foregroundStyle(Palette.textMuted).lineLimit(1)
        }
        .contentShape(Rectangle())
        .task(id: rom.id) {
            guard image == nil, let d = await RommService.shared.cover(for: rom) else { return }
            #if canImport(UIKit)
            if let u = UIImage(data: d) { image = Image(uiImage: u) }
            #elseif canImport(AppKit)
            if let u = NSImage(data: d) { image = Image(nsImage: u) }
            #endif
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(rom.title), \(rom.platformDisplayName), \(onDevice ? String(localized: "On this device") : String(localized: "On your RomM server"))")
    }

    @ViewBuilder private var badge: some View {
        Image(systemName: failed ? "exclamationmark.triangle.fill" : (onDevice ? "checkmark.circle.fill" : "icloud.and.arrow.down"))
            .font(.system(size: 15 * ten, weight: .semibold))
            .foregroundStyle(failed ? Palette.pink : (onDevice ? Palette.mint : Palette.text))
            .padding(5).background(Circle().fill(Palette.ink.opacity(0.75)))
            .accessibilityHidden(true)
    }
}

/// The game's details from RomM, with the one action.
struct RommDetailSheet: View {
    let rom: RommRom
    let onDevice: Bool
    var progress: Double?
    var action: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12 * ten) {
                ScreenHeader(title: rom.title, subtitle: [rom.platformDisplayName, rom.releaseYear.map(String.init)].compactMap { $0 }.joined(separator: " · "))
                if !rom.summary.isEmpty { Text(rom.summary).font(PFont.body).foregroundStyle(Palette.text) }
                let facts = [rom.metadatum.genres.joined(separator: ", "), (rom.metadatum.developers + rom.metadatum.publishers + rom.metadatum.companies).first ?? "", rom.regions.joined(separator: ", ")].filter { !$0.isEmpty }
                ForEach(facts, id: \.self) { Text($0).font(PFont.callout).foregroundStyle(Palette.textMuted) }
                if rom.sizeBytes > 0 { Text(ByteCountFormatter.string(fromByteCount: Int64(rom.sizeBytes), countStyle: .file)).font(PFont.callout).foregroundStyle(Palette.textMuted) }
                Button(onDevice ? String(localized: "Play") : String(localized: "Download and play"), action: action).buttonStyle(.parlor()).disabled(progress != nil).padding(.top, 6)
            }
            .padding(20 * ten).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
