// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

/// Debug screens for screenshots and review (no library or ROM needed):
///   --systems-gallery wall|chips|detail|sidebar|sheet|frames   [--systems-concept media|screen|spine] [--systems-id nes] [--systems-era handheld]
///   frames = every wall piece (handhelds, console sets, the arcade cabinet): [--frames-group handhelds|consoles|all]
enum SystemsGallery {
    static var requested: String? {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: "--systems-gallery"), i + 1 < a.count else { return nil }
        return a[i + 1]
    }
    private static func arg(_ k: String) -> String? {
        let a = ProcessInfo.processInfo.arguments
        return a.firstIndex(of: k).flatMap { $0 + 1 < a.count ? a[$0 + 1] : nil }
    }

    @MainActor @ViewBuilder static func view(_ name: String) -> some View {
        let id = arg("--systems-id") ?? "nes"
        let era = arg("--systems-era").flatMap(Era.init)
        switch name {
        case "chips": ChipsGallery()
        case "detail": SystemDetailView(system: GameSystem.byID(id) ?? GameSystem.all[0], gameCount: 3)
        case "sidebar": SidebarGallery()
        case "sheet": SheetGallery()
        case "frames": ScrollView { FramesGallery(show: FramesGallery.Show(rawValue: arg("--frames-group") ?? "all") ?? .all) }.parlorScreen()
        default: WallGallery(era: era)
        }
    }

    /// Invented titles; no ROMs, no real game names.
    @MainActor static let games: [Game] = {
        let titles = ["Nova Drift", "Lantern Run", "Tidepool", "Neon Alley", "Moonwake", "Pocket Orchard", "Brick Harbor", "Starlane", "Ember Court", "Quill & Key", "Orbit Cafe", "Tiny Tundra"]
        var out: [Game] = []
        var t = 0
        for s in GameSystem.all where !NativeRuntime.isNative(s.id) {
            for _ in 0..<(s.look.media.size < 0.7 ? 4 : 3) { out.append(Game(title: titles[t % titles.count], systemID: s.id, fileName: "")); t += 1 }
        }
        return out
    }()
}

private struct WallGallery: View {
    let era: Era?
    @State private var selection: Era?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18 * ten) {
                NeonText("Parlor", font: PFont.wordmark(40 * ten), glow: 12).padding(.horizontal, 16 * ten)
                EraStrip(selection: $selection, available: Set(Era.allCases)).padding(.horizontal, 16 * ten)
                MediaShelves(games: SystemsGallery.games, era: selection, onPlay: { _ in }, onInfo: { _ in })
            }.padding(.vertical, 12)
        }
        .parlorScreen()
        .onAppear { selection = era }
    }
}

private struct ChipsGallery: View {
    @Namespace private var ns
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22 * ten) {
                Text("Filter chips").font(PFont.headline)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) { ForEach(GameSystem.all.filter { !NativeRuntime.isNative($0.id) }) { SystemChip(system: $0, selected: $0.id == "snes", namespace: ns) {} } }.padding(.vertical, 4)
                }
                Text("Icons at 20 pt and 40 pt (media silhouettes, flat)").font(PFont.headline)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150 * ten), spacing: 12)], alignment: .leading, spacing: 12) {
                    ForEach(GameSystem.all.filter { !NativeRuntime.isNative($0.id) }) { s in
                        HStack(spacing: 10) { SystemIcon(s, size: 20); SystemIcon(s, size: 40); Text(s.short).font(PFont.caption).foregroundStyle(Palette.textMuted) }
                    }
                }
                Text("Badges and headers").font(PFont.headline)
                ForEach(["nes", "psx", "gb", "nds"], id: \.self) { id in
                    if let s = GameSystem.byID(id) { VStack(alignment: .leading, spacing: 8) { SystemBadge(system: s); SystemShelfHeader(system: s, count: 3, onInfo: {}) } }
                }
            }.padding(16 * ten)
        }
        .parlorScreen()
    }
}

private struct SidebarGallery: View {
    @State private var sel: String? = "snes"
    var body: some View {
        List(selection: $sel) {
            SystemSidebarSections(systems: GameSystem.all.filter { !NativeRuntime.isNative($0.id) }) { s in
                HStack(spacing: 10) {
                    SystemIcon(s, size: 20)
                    Text(s.name).font(PFont.callout).foregroundStyle(Palette.text).lineLimit(1)
                    Spacer()
                    Text("\(3)").font(PFont.mono).foregroundStyle(Palette.textMuted)
                }.tag(s.id)
            }
        }
        #if os(tvOS)
        .parlorScreen()
        #else
        .listStyle(.sidebar).scrollContentBackground(.hidden).parlorScreen()
        #endif
    }
}

/// Contact sheet: every system's media object with a plain label, for docs.
private struct SheetGallery: View {
    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120 * ten), spacing: 18)], spacing: 22) {
                ForEach(GameSystem.all.filter { !NativeRuntime.isNative($0.id) }) { s in
                    VStack(spacing: 8) {
                        MediaObject(look: s.look, title: "Starlane").frame(height: 100 * ten * (0.55 + 0.45 * s.look.media.size)).frame(height: 100 * ten, alignment: .bottom)
                        SystemLabel(text: s.short, voice: s.look.voice, size: 15)
                        Text(s.look.years).font(PFont.mono).foregroundStyle(Palette.textFaint)
                    }
                }
            }.padding(20)
        }
        .parlorScreen()
    }
}
