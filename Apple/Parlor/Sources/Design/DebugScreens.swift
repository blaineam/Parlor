// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftData
import SwiftUI

/// Launch arguments used by `scripts/ux-shots.sh` to open any screen directly with demo data:
///   --screen onboarding|room|settings|controllers|touch|cheats|achievements|systems|editor|join|pause
///   --layout wall|grid|list|shelf   --filter <systemID>   --sheet settings|editor|join   --seed-demo
enum DebugScreen: String {
    case onboarding, room, settings, controllers, touch, cheats, achievements, systems, editor, join, pause, picture, capture

    static var requested: DebugScreen? {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: "--screen"), i + 1 < a.count else { return nil }
        return DebugScreen(rawValue: a[i + 1])
    }
    static func view(_ s: DebugScreen) -> some View { DebugHost(screen: s) }
}

/// Demo library for screenshots (`--seed-demo`): invented titles, no ROM files.
enum DebugSeed {
    @MainActor static func insert(into context: ModelContext) {
        guard ((try? context.fetchCount(FetchDescriptor<Game>())) ?? 0) == 0 else { return }
        let rows: [(String, String, Bool)] = [("Bumper Bash", NativeRuntime.systemID, true), ("Tobu Tobu Girl", "gb", false), ("Nova Drift", "nes", false), ("Lantern Run", "snes", false),
                                              ("Tidepool", "gba", false), ("Neon Alley", "genesis", false), ("Moonwake", "psx", false), ("Pocket Orchard", "gbc", false)]
        for (i, r) in rows.enumerated() {
            let g = Game(title: r.0, systemID: r.1, fileName: "")
            if r.2 { g.collection = GameCollection.arcade }
            if i < 3 { g.lastPlayedAt = Date().addingTimeInterval(Double(-i) * 3600) }
            g.isFavorite = i == 1
            context.insert(g)
        }
        try? context.save()
    }
}

private struct DebugHost: View {
    let screen: DebugScreen
    @Environment(\.modelContext) private var context
    @Query private var games: [Game]
    @State private var name = "Blaine"
    @State private var couch = 1

    var body: some View {
        Group {
            if games.isEmpty { Color.clear.onAppear { DebugSeed.insert(into: context) } }
            else { screenView }
        }
    }

    private var game: Game { games.first { $0.systemID == "gb" } ?? games[0] }

    /// `--look crt|lcd` presets the look so screenshots can show a filter.
    private func pictureDebug() -> some View {
        let sys = GameSystem.byID("nes") ?? GameSystem.byID("gb")!
        let a = ProcessInfo.processInfo.arguments
        if let i = a.firstIndex(of: "--look"), i + 1 < a.count {
            var d = DisplaySettings.defaults(for: sys)
            d.look = a[i + 1] == "crt" ? .crt : (a[i + 1] == "lcd" ? .lcd : .clean); d.curvature = a[i + 1] == "crt" ? 0.4 : 0
            d.save(system: sys)
        }
        return NavigationStack { SystemPictureView(system: sys) }
    }

    @ViewBuilder private var screenView: some View {
        switch screen {
        case .onboarding: OnboardingView { }
        case .room: RoomView(state: .demo(), name: $name, couch: $couch).parlorScreen()
        case .settings: SettingsView()
        case .controllers: NavigationStack { ControllersView(systemID: nil, gameID: nil) }
        case .touch:
            #if os(iOS)
            NavigationStack { TouchControlsView(systemID: "gb", gameID: nil) }
            #else
            Text("iOS only")
            #endif
        case .cheats: NavigationStack { CheatManagerView(game: game) }
        case .achievements: NavigationStack { AchievementsView(game: game) }
        case .systems: NavigationStack { SystemsView() }
        case .editor: GameEditor(game: game)
        case .join: NetplayFlow(entry: .join)
        case .picture: pictureDebug()
        case .capture: NavigationStack { CaptureSettingsView(capture: CaptureController()) }
        case .pause: PauseMenu(session: PlayerSession(game: game), onQuit: {})
        }
    }
}

enum ScreenshotHooks {
    @MainActor static func apply(layout: Binding<LibraryLayout>, showSettings: Binding<Bool>, showJoin: Binding<Bool>, editing: Binding<Game?>, games: [Game], selection: Binding<SidebarItem?>) {
        let a = ProcessInfo.processInfo.arguments
        func arg(_ k: String) -> String? { a.firstIndex(of: k).flatMap { $0 + 1 < a.count ? a[$0 + 1] : nil } }
        if let l = arg("--layout"), let v = LibraryLayout.allCases.first(where: { $0.rawValue.lowercased().hasPrefix(l) }) { layout.wrappedValue = v }
        if let f = arg("--filter") { selection.wrappedValue = f == "favorites" ? .favorites : .system(f) }
        switch arg("--sheet") {
        case "settings": showSettings.wrappedValue = true
        case "join": showJoin.wrappedValue = true
        case "editor": editing.wrappedValue = games.first
        default: break
        }
    }
}

#if os(macOS)
import AppKit
extension ScreenshotHooks {
    /// `--snapshot <png path>` (run an unsandboxed copy, see scripts/ux-shots-mac.sh): once a window has been up a few seconds,
    /// writes it (or the sheet on top) to a PNG and quits. Needs no screen-recording permission. Retries while the machine is busy.
    static func scheduleMacSnapshot() {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: "--snapshot"), i + 1 < a.count else { return }
        let path = a[i + 1]
        var attempts = 0
        func attempt() {
            attempts += 1
            let wins = NSApp.windows.filter { $0.isVisible && $0.contentView != nil && $0.frame.width > 200 }.sorted { $0.frame.width * $0.frame.height > $1.frame.width * $1.frame.height }
            let sheet = ProcessInfo.processInfo.environment["PARLOR_SNAPSHOT_MAIN"] != nil ? nil : NSApp.windows.first { $0.isSheet && $0.isVisible }
            if let w = sheet ?? wins.first, let v = w.contentView?.superview ?? w.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                NSApp.terminate(nil)
            } else if attempts < 20 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { attempt() }
            } else { NSApp.terminate(nil) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { attempt() }
    }
}
#endif
