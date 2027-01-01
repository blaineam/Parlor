// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftData
import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query private var games: [Game]
    @State private var status: String?
    @AppStorage("ui.haptics") private var haptics = true
    @AppStorage("ui.sounds") private var sounds = false
    #if !os(tvOS)
    @AppStorage(RemoteSeatFlag.key) private var remoteSeat = true
    #endif
    @AppStorage(AutosavePolicy.resumeKey) private var resumeWhereILeftOff = true
    @AppStorage(RewindPolicy.jumpKey) private var rewindJump = 30
    @AppStorage(LastFrame.coverModeKey) private var coverMode = LastFrame.Mode.artwork.rawValue
    @State private var cleared = false
    @State private var maintenance = LibraryMaintenance()

    var body: some View {
        NavigationStack {
            List {
                ParlorSection("Controls", tint: Palette.cyan) {
                    NavigationLink { ControllersView(systemID: nil, gameID: nil) } label: { ParlorRow(title: "Controllers and buttons", subtitle: "Players, remapping, hotkeys", glyph: "glyph-controller", tint: Palette.cyan) }
                    #if os(iOS)
                    NavigationLink { TouchControlsView(systemID: nil, gameID: nil) } label: { ParlorRow(title: "Touch controls and skins", subtitle: "Pick, import or tune a skin", glyph: "glyph-skin", tint: Palette.pink) }
                    NavigationLink { PackView() } label: { ParlorRow(title: "Colour packs", subtitle: "Optional extras for your touch controls", symbol: "paintpalette", tint: Palette.violet) }
                    #endif
                    NavigationLink { ClubView().navigationTitle("Neon Club") } label: { ParlorRow(title: "Neon Club", subtitle: "Optional membership", symbol: "sparkles", tint: Palette.pink) }
                }
                ParlorSection("Library", tint: Palette.pink) {
                    Button { Task { await maintenance.identify(games, context: context) } } label: { ParlorRow(title: "Identify unrecognized games", symbol: "magnifyingglass", tint: Palette.mint) }.disabled(maintenance.isRunning)
                    Button { Task { await maintenance.fetchArtwork(games, context: context) } } label: { ParlorRow(title: "Fetch missing artwork", symbol: "photo.stack", tint: Palette.sky) }.disabled(maintenance.isRunning)
                    if maintenance.isRunning {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("\(maintenance.phaseTitle): \(maintenance.done) of \(maintenance.total)").font(PFont.body)
                            ProgressView(value: maintenance.progress).tint(Palette.mint)
                            if !maintenance.current.isEmpty { Text(maintenance.current).font(PFont.caption).foregroundStyle(Palette.textMuted).lineLimit(1) }
                            Button("Stop") { maintenance.cancel() }.buttonStyle(.parlor(.secondary, compact: true))
                        }
                    }
                    if !maintenance.problems.isEmpty && !maintenance.isRunning {
                        NavigationLink { LibraryProblemsView(rows: maintenance.problems) } label: { ParlorRow(title: "Why some games were skipped", subtitle: "\(maintenance.problems.count) game\(maintenance.problems.count == 1 ? "" : "s")", symbol: "questionmark.circle", tint: Palette.pink) }
                    }
                    ParlorRow(title: "Games", symbol: "square.grid.2x2", tint: Palette.violetText, value: "\(games.count)")
                    NavigationLink { SystemsView() } label: { ParlorRow(title: "Systems, cores and picture", subtitle: "What Parlor can play, CRT and LCD looks", glyph: "glyph-family-hexagon", tint: Palette.violetText) }
                } footer: { if let t = maintenance.summary ?? status { Text(t) } }
                #if os(tvOS)
                ProfileSettingsSection()
                #endif
                SyncSettingsSection()
                MirrorSettingsSection()
                RommSettingsSection()
                RASettingsSection()
                ParlorSection("Look and feel", tint: Palette.mint) {
                    Toggle("Haptics", isOn: $haptics)
                    Toggle("Interface sounds", isOn: $sounds)
                } footer: { Text("Haptics are on by default; interface sounds are off.") }
                ParlorSection("Saving", tint: Palette.mint) {
                    Toggle("Resume where I left off", isOn: $resumeWhereILeftOff)
                    Picker("Back button goes back", selection: $rewindJump) { ForEach(RewindJumpStep.allCases.filter { ClubStore.shared.isOpen || !ClubPolicy.requiresClub(rewindJumpSeconds: $0.rawValue) }) { Text($0.title).tag($0.rawValue) } }
                    if !ClubStore.shared.isOpen {
                        ParlorRow(title: "60 second jump and long rewind", symbol: "clock.arrow.circlepath", tint: Palette.pink).clubLocked(.longRewind, "60 second jump and long rewind")
                    }
                } footer: { Text("On: Parlor saves your exact place every 30 seconds, when you pause, leave the app or quit, and puts you back there next time. Games that keep their own saves (memory cards, battery saves) are always kept. Off: games start fresh and no place is saved. Resume is skipped during remote play and Hardcore achievements, and a few systems cannot resume (see Systems and cores). Back (in the pause menu, on a skin, or Select and D-pad down) jumps the game back by the step you pick; rewind per system is under Systems and cores.") }
                #if !os(tvOS)
                ParlorSection("Friends", tint: Palette.violet) {
                    Toggle("Friends can play in a web browser", isOn: $remoteSeat)
                } footer: { Text("Adds \"Play with friends in a browser\" to a game's menu. Your friend opens a link on any phone or computer, no install and no account; this device streams the picture and sound straight to them over an encrypted connection. Some networks (school or work Wi-Fi, a few mobile carriers) can't connect, and a hot device lowers the quality.") }
                #endif
                ParlorSection("Game cards", tint: Palette.pink) {
                    Picker("Cover shows", selection: $coverMode) { ForEach(LastFrame.Mode.allCases) { Text($0.rawValue).tag($0.rawValue) } }
                    Button(role: .destructive) { LastFrame.clearAll(games); cleared = true } label: { ParlorRow(title: cleared ? "Last frames cleared" : "Clear saved last frames", symbol: "trash", tint: Palette.red) }
                } footer: { Text("Last frame needs Resume where I left off. The frame stays on this device, is never synced, and falls back to artwork when a game has no saved state.") }
                if ScreenScraperConfig.current != nil { MediaScanSettingsSection(games: games) }
                ParlorSection("About", tint: Palette.violet) {
                    Text("Parlor is free and open source (AGPL-3.0-or-later). It includes no games. Emulator cores keep their own licenses.").font(PFont.callout).foregroundStyle(Palette.text).fixedSize(horizontal: false, vertical: true)
                    Text("Game identification uses libretro-database (CC BY-SA 4.0). Cover art comes from libretro-thumbnails only when you ask. All trademarks belong to their owners; Parlor is not affiliated with any console maker or publisher. Wordmark lettering: Yellowtail (Apache-2.0).").font(PFont.caption).foregroundStyle(Palette.textMuted).fixedSize(horizontal: false, vertical: true)
                    NavigationLink { LicensesView() } label: { ParlorRow(title: "Licences and source code", subtitle: "Parlor, its cores and libraries", symbol: "doc.text", tint: Palette.violet) }
                }
            }
            .parlorList()
            .toggleStyle(.parlor).parlorRows()
            .navigationTitle("Settings")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .parlorScreen(tint: Palette.violet, floor: false)
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 600)
        #endif
    }
}

/// Settings > Licences and source code: Parlor's own source link and the bundled THIRD_PARTY_NOTICES.md.
struct LicensesView: View {
    static let source = URL(string: "https://github.com/blaineam/Parlor")!
    /// Paragraph by paragraph, so the megabyte of licence text is laid out only as it scrolls into view.
    @State private var paragraphs: [String] = []

    var body: some View {
        List {
            VStack(alignment: .leading, spacing: 6) {
                Text("Parlor is licensed AGPL-3.0-or-later. Its complete source code is public.").font(PFont.callout).foregroundStyle(Palette.text)
                #if os(tvOS)
                Text(Self.source.absoluteString).font(PFont.callout).foregroundStyle(Palette.textMuted)
                #else
                Link(Self.source.absoluteString, destination: Self.source).font(PFont.callout)
                #endif
            }
            ForEach(paragraphs.indices, id: \.self) { i in
                Text(verbatim: paragraphs[i]).font(PFont.caption).foregroundStyle(Palette.textMuted)
                    #if os(tvOS)
                    .focusable()   // the Siri Remote scrolls by moving focus
                    #endif
            }
        }
        .parlorList()
        .navigationTitle("Licences and source code")
        .task {
            guard let url = Bundle.main.url(forResource: "THIRD_PARTY_NOTICES", withExtension: "md"),
                  let text = try? String(contentsOf: url, encoding: .utf8) else { return }
            paragraphs = text.components(separatedBy: "\n\n").filter { !$0.isEmpty }
        }
    }
}

/// Every game the last Library run could not identify or find artwork for, with the reason.
struct LibraryProblemsView: View {
    let rows: [LibraryMaintenance.Row]
    var body: some View {
        List(rows) { r in
            VStack(alignment: .leading, spacing: 3) {
                Text(r.title).font(PFont.body).foregroundStyle(Palette.text)
                Text("\(r.system): \(r.reason)").font(PFont.caption).foregroundStyle(Palette.textMuted)
            }
        }
        .parlorList()
        .navigationTitle("Skipped games")
    }
}


/// Settings > Real cartridge and disc art (only in builds that carry ScreenScraper credentials).
struct MediaScanSettingsSection: View {
    let games: [Game]
    @Environment(\.modelContext) private var context
    @AppStorage(ScreenScraperConfig.enabledKey) private var on = false

    var body: some View {
        ParlorSection("Cartridge and disc art", tint: Palette.cyan) {
            Toggle("Real cartridge and disc art", isOn: Binding(get: { on }, set: { on = $0; if !$0 { MediaScanService.clearAll(games); try? context.save() } }))
        } footer: {
            Text(on ? "Parlor looks up a picture of each game's real cartridge or disc on screenscraper.fr and keeps one small copy on your devices. Turning this off removes the copies."
                    : "Off: cartridges and discs wear a label printed from the game's cover. On: Parlor sends each game's title, checksum and size to screenscraper.fr, a community database, to find a picture of the real cartridge or disc. Nothing else is sent, and Parlor collects nothing.")
        }
    }
}
