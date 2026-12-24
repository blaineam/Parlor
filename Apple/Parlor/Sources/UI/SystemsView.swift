// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftData
import SwiftUI

/// Systems and cores: what Parlor can play, which core runs it, and whether that core is built into this app.
/// Data comes from `SystemRegistry` (systems, status, summaries) and `CoreCatalog` (cores, licences, defaults).
struct SystemsView: View {
    #if os(tvOS)
    @Query private var games: [Game]   // Apple TV lists only the systems that have a game here
    private func shown(_ id: String) -> Bool { games.contains { $0.systemID == id } }
    #else
    private func shown(_ id: String) -> Bool { true }
    #endif
    var body: some View {
        List {
            ParlorSection("Systems", tint: Palette.cyan) {
                ForEach(SystemRegistry.systems.filter { shown($0.id) }) { s in
                    let core = CoreInfo.resolve(preferred: s.defaultCore, system: s.id)
                    if s.id == "flash" {
                        #if os(tvOS)
                        row(s, core)
                        #else
                        NavigationLink { FlashSettingsView() } label: { row(s, core) }
                        #endif
                    } else if let gs = GameSystem.byID(s.id) {
                        NavigationLink { SystemPictureView(system: gs) } label: { row(s, core) }
                    } else { row(s, core).parlorReadable(radius: Metrics.rSmall) }
                }
            } footer: { Text("Each core is a separate open source emulator with its own license. Parlor ships no games or BIOS files. Open a system to set its picture (scaling, filter, CRT or LCD look) and its core's own settings.") }
            ParlorSection("Cores", tint: Palette.pink) {
                ForEach(CoreCatalog.entries()) { c in
                    let row = ParlorRow(title: c.name, subtitle: "\(c.license) · Plays \(c.systemsSummary) · \(c.core.autoResume ? "Resumes where you left off" : "Battery saves and manual slots only")", symbol: c.isInstalled ? "checkmark.seal.fill" : "hammer", tint: Palette.cyan, value: c.isInstalled ? "Installed" : (c.core.bundled ? "Not built" : "Planned"))
                    if c.isInstalled, let info = CoreInfo.byID(c.id) {
                        #if !os(tvOS)
                        if info.isWebRuntime { NavigationLink { FlashSettingsView() } label: { row } } else { NavigationLink { CoreSettingsView(core: info) } label: { row } }
                        #else
                        NavigationLink { CoreSettingsView(core: info) } label: { row }
                        #endif
                    } else { row.parlorReadable(radius: Metrics.rSmall) }
                }
            }
        }
        .parlorList().parlorRows()
        .parlorScreen(tint: Palette.cyan, floor: false)
        .navigationTitle("Systems and cores")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func row(_ s: SystemInfo, _ core: CoreInfo?) -> some View {
        HStack(alignment: .top, spacing: 12 * ten) {
            Circle().fill(GameSystem.byID(s.id)?.neon ?? Palette.violet).frame(width: 9, height: 9).padding(.top, 7)
            VStack(alignment: .leading, spacing: 2) {
                Text(s.name).font(PFont.body).foregroundStyle(Palette.text)
                Text(s.summary).font(PFont.caption).foregroundStyle(Palette.textMuted).fixedSize(horizontal: false, vertical: true)
                Text(core.map { "Core: \($0.name)" } ?? "No core in this build").font(PFont.caption).foregroundStyle(Palette.textFaint)
            }
            Spacer(minLength: 8)
            NeonBadge(text: core == nil ? "SOON" : "READY", color: Palette.mint, lit: core != nil)
        }
        .accessibilityElement(children: .combine)
    }
}

/// One system's picture settings with a live preview rendered through the game's own Metal pass.
struct SystemPictureView: View {
    let system: GameSystem
    @State private var settings: DisplaySettings
    @State private var rewind: RewindLevel

    init(system: GameSystem) {
        self.system = system
        _settings = State(initialValue: DisplaySettings.load(system: system))
        _rewind = State(initialValue: RewindPolicy.level(system: system.id))
    }

    var body: some View {
        List {
            ParlorSection("Preview", tint: Palette.cyan) {
                PicturePreview(settings: settings, system: system)
            } footer: { Text("A test card drawn with the same filter the game uses. Changes apply to every \(system.name) game.") }
            ParlorSection("Picture", tint: Palette.violet) { DisplayOptions(settings: $settings) }
            ParlorSection("Rewind", tint: Palette.mint) {
                Picker("Rewind history", selection: $rewind) { ForEach(RewindLevel.allCases.filter { ClubStore.shared.isOpen || !ClubPolicy.requiresClub(rewindLevelIsLong: $0 == .long) }) { Text($0.title).tag($0) } }
                if !ClubStore.shared.isOpen {
                    ParlorRow(title: "Long rewind", symbol: "clock.arrow.circlepath", tint: Palette.pink).clubLocked(.longRewind, "Long rewind")
                }
            } footer: { Text(RewindPolicy.summary(system: system.id, level: rewind) + " Off in Hardcore achievements and remote play. Applies the next time a game starts.") }
            let cores = CoreCatalog.cores(for: system.id).compactMap { CoreInfo.byID($0.id) }.filter(\.isAvailable)
            if !cores.isEmpty {
                ParlorSection("Core settings", tint: Palette.cyan) {
                    ForEach(cores) { c in
                        NavigationLink { CoreSettingsView(core: c) } label: {
                            ParlorRow(title: c.name, subtitle: "The options this emulator offers, for every \(system.name) game", symbol: "slider.horizontal.3", tint: Palette.cyan)
                        }
                    }
                } footer: { Text("Parlor's own choices for each core are the starting point. Anything you change here is yours, and stays yours when Parlor updates.") }
            }
            if let online = OnlineSystem(systemID: system.id) {
                ParlorSection("Online play", tint: Palette.violet) {
                    NavigationLink { OnlinePlayView(system: online) } label: {
                        ParlorRow(title: "Online play", subtitle: "Community servers for \(online.shortName) multiplayer. Off until you turn it on.", symbol: "network", tint: Palette.violetText,
                                  value: OnlineStore.shared.isActive(online, coreInstalled: OnlineLauncher.coreInstalled(online)) ? "On" : "Off")
                    }
                }
            }
            ParlorSection("Reset", tint: Palette.red) {
                Button(role: .destructive) { settings = DisplaySettings.defaults(for: system) } label: { ParlorRow(title: "Reset to defaults", symbol: "arrow.counterclockwise", tint: Palette.red) }
            }
        }
        .parlorList().parlorRows()
        .parlorScreen(tint: Palette.violet, floor: false)
        .navigationTitle(system.name)
        .onChange(of: settings) { _, new in new.save(system: system) }
        .onChange(of: rewind) { _, new in RewindPolicy.setLevel(new, system: system.id) }
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}
