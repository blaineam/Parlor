// SPDX-License-Identifier: AGPL-3.0-or-later
import GameController
import SwiftData
import SwiftUI

/// Launch arguments used by `scripts/ux-shots.sh` to open any screen directly with demo data:
///   --screen onboarding|plans|room|roompick|settings|controllers|remap|keyboard|touch|cheats|achievements|systems|editor|join|pause|pauseover|frames
///   --virtual-pad (iPhone and iPad, debug builds): connect the system's on-screen virtual controller, for checks without hardware
///   --club-plans (debug builds): the plans screen shows stand-in prices for everything on sale, for simulators without StoreKit products
///   --plans-focus <product id> (with --screen plans): opens the plans screen on that purchase, for App Review pictures
///   --layout wall|grid|list|shelf   --filter <systemID>   --sheet settings|editor|join   --seed-demo
enum DebugScreen: String {
    case onboarding, plans, room, roompick, settings, controllers, remap, keyboard, touch, cheats, achievements, systems, editor, join, pause, pauseover, picture, capture, frames, profile, profileLoading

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
                                              ("Tidepool", "gba", false), ("Neon Alley", "genesis", false), ("Moonwake", "psx", false), ("Pocket Orchard", "gbc", false),
                                              ("Harbor Lights", "psp", false), ("Two Lanterns", "nds", false), ("Pixel Bay", "gg", false),
                                              ("Iron Trail", "lynx", false), ("Cobalt Run", "wswan", false), ("Dune Pocket", "ngpc", false), ("Tiny Orbit", "pokemini", false)]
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

#if DEBUG
/// `--club-plans`: stand-in prices for checks and screenshots (a simulator run from the command line has no StoreKit products). Nothing can be bought.
enum DebugClub {
    /// `--plans-focus <product id>`
    static var focus: String? {
        let a = ProcessInfo.processInfo.arguments
        return a.firstIndex(of: "--plans-focus").flatMap { $0 + 1 < a.count ? a[$0 + 1] : nil }
    }
    @MainActor static func applyIfRequested() {
        guard ProcessInfo.processInfo.arguments.contains("--club-plans") else { return }
        ClubStore.shared.captureOpen = false
        ClubStore.shared.capturePlans = [ClubPlan(id: ClubProductID.monthly, price: Decimal(string: "4.99")!, displayPrice: "$4.99"),
                                         ClubPlan(id: ClubProductID.yearly, price: Decimal(string: "39.99")!, displayPrice: "$39.99"),
                                         ClubPlan(id: ClubProductID.lifetime, price: Decimal(string: "79.99")!, displayPrice: "$79.99")]
        for pack in PackID.allCases { PackStore.shared.capturePrices[pack] = "$1.99" }
        PackStore.shared.captureSuitePlans = [("playerwon.monthly", "7.00"), ("playerwon.yearly", "70.00"), ("ultimate.monthly", "8.00"),
                                              ("ultimate.yearly", "80.00"), ("ultimate.lifetime", "800.00")].map { id, price in
            SuitePlan(id: "\(PackCatalog.bundleID).suite.\(id)", price: Decimal(string: price)!, displayPrice: "$" + price)
        }
    }
}

/// `--scroll-y <points>`: the library opens scrolled down by that much (store screenshots of long shelves).
struct DebugScrollOffset: ViewModifier {
    func body(content: Content) -> some View {
        let a = ProcessInfo.processInfo.arguments
        if #available(iOS 18, macOS 15, tvOS 18, *), let i = a.firstIndex(of: "--scroll-y"), i + 1 < a.count, let y = Double(a[i + 1]) {
            content.modifier(Apply(y: y))
        } else { content }
    }
    @available(iOS 18, macOS 15, tvOS 18, *)
    private struct Apply: ViewModifier {
        let y: Double
        @State private var pos = ScrollPosition()
        func body(content: Content) -> some View {
            content.scrollPosition($pos).task { try? await Task.sleep(for: .seconds(4)); pos.scrollTo(y: y) }
        }
    }
}

/// Store-screenshot rows for systems whose homebrew is not in the starter pack: `<dir>/index.json` is a list of
/// `{title, system, cover, author}` and the covers sit beside it. Rows have no ROM, so they only fill shelves.
enum DebugSeedExtra {
    private struct Row: Decodable { let title: String; let system: String; let cover: String; let author: String? }
    @MainActor static func install(from dir: URL, into context: ModelContext) {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("index.json")),
              let rows = try? JSONDecoder().decode([Row].self, from: data) else { return }
        try? FileManager.default.createDirectory(at: ArtworkService.coversDirectory(), withIntermediateDirectories: true)
        for r in rows {
            let g = Game(title: r.title, systemID: r.system, fileName: "")
            let name = "seed-\(r.system)-\(r.cover)"
            if let d = try? Data(contentsOf: dir.appendingPathComponent(r.cover)) {
                try? d.write(to: ArtworkService.coversDirectory().appendingPathComponent(name), options: .atomic)
                g.coverFileName = name
                g.coverIsCustom = true
            }
            g.publisher = r.author ?? ""
            g.identified = true
            context.insert(g)
        }
        try? context.save()
    }
}
#endif

private struct DebugHost: View {
    let screen: DebugScreen
    @Environment(\.modelContext) private var context
    @Query private var games: [Game]
    @State private var name = "Alex"
    @State private var couch = 1

    var body: some View {
        Group {
            if games.isEmpty { Color.clear.onAppear { DebugSeed.insert(into: context) } }
            else { screenView }
        }
        #if DEBUG && os(iOS)
        .task { await DebugVirtualPad.connectIfRequested() }
        #endif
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
        case .plans:
            #if DEBUG
            PlansSheet(focus: DebugClub.focus)
            #else
            PlansSheet()
            #endif
        case .room: RoomView(state: .demo(), name: $name, couch: $couch).parlorScreen()
        case .roompick: RoomView(state: .demoPicking(), name: $name, couch: $couch).parlorScreen()
        case .settings: SettingsView()
        case .controllers: NavigationStack { ControllersView(systemID: nil, gameID: nil) }
        case .remap: DebugRemap()
        case .keyboard:
            #if os(tvOS)
            Text("No keyboard screen on Apple TV")
            #else
            NavigationStack { KeyboardSettingsView() }
            #endif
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
        case .frames: ScrollView { FramesGallery() }.parlorScreen()
        case .pauseover: DebugPauseOver(game: game)
        case .pause: PauseMenu(session: PlayerSession(game: game), onQuit: {})
        case .profile, .profileLoading:
            #if os(tvOS)
            DebugProfile(loading: screen == .profileLoading)
            #else
            Text("Apple TV only")
            #endif
        }
    }
}

#if os(tvOS)
/// A signed-in Apple TV profile, which the simulator cannot have. `-netplay.playerName Blaine` gives it a name.
private struct DebugProfile: View {
    let loading: Bool
    @AppStorage(ProfileName.key) private var name: String?
    @State private var model = ProfileModel(provider: SignedIn()) { }

    var body: some View {
        if loading {
            ProfileCard(title: model.loadingMessage(name: name), message: "Fetching this profile’s library from iCloud. You can wait or keep browsing.", progress: true)
        } else {
            NavigationStack { List { ProfileSettingsSection(model: model) }.parlorList().navigationTitle("Settings") }.parlorScreen(tint: Palette.violet, floor: false)
        }
    }
    private struct SignedIn: ProfileProvider {
        func current() -> ProfileIdentity { .account(fingerprint: ProfileIdentity.fingerprint(of: Data("demo".utf8))) }
        func changes() -> AsyncStream<ProfileIdentity> { AsyncStream { $0.finish() } }
    }
}
#endif

/// The pause menu presented the way the player presents it. The player ends its game when it disappears, so nothing opened from the menu may
/// take it off screen: the line underneath says whether that happened.
private struct DebugPauseOver: View {
    let game: Game
    @State private var open = true
    @State private var gone = 0
    var body: some View {
        Button(gone == 0 ? "Player still here" : "Player disappeared") { open = true }.buttonStyle(.parlor()).accessibilityIdentifier("PlayerState")
            .frame(maxWidth: .infinity, maxHeight: .infinity).parlorScreen()
            .sheet(isPresented: $open) { PauseMenu(session: PlayerSession(game: game), onQuit: { open = false }).parlorSheetStyle() }
            .onDisappear { gone += 1 }
    }
}

/// The first connected controller's own screen.
private struct DebugRemap: View {
    @State private var hub = ControllerHub.shared
    var body: some View {
        NavigationStack {
            if let c = hub.controllers.first { RemapView(controllerKey: c.key, systemID: "psx", gameID: nil) } else { Text("Waiting for a controller") }
        }
    }
}

#if DEBUG && os(iOS)
enum DebugVirtualPad {
    @MainActor private static var pad: GCVirtualController?
    @MainActor static func connectIfRequested() async {
        guard pad == nil, ProcessInfo.processInfo.arguments.contains("--virtual-pad") else { return }
        _ = ControllerHub.shared
        let config = GCVirtualController.Configuration()
        // The system allows one directional control per side: the left stick here.
        config.elements = [GCInputButtonA, GCInputButtonB, GCInputButtonX, GCInputButtonY, GCInputLeftShoulder, GCInputRightShoulder,
                           GCInputLeftTrigger, GCInputRightTrigger, GCInputLeftThumbstick, GCInputRightThumbstick]
        let v = GCVirtualController(configuration: config)
        pad = v
        try? await v.connect()
    }
}
#endif

enum ScreenshotHooks {
    @MainActor static func apply(layout: Binding<LibraryLayout>, showSettings: Binding<Bool>, showJoin: Binding<Bool>, editing: Binding<Game?>, games: [Game], selection: Binding<SidebarItem?>) {
        let a = ProcessInfo.processInfo.arguments
        func arg(_ k: String) -> String? { a.firstIndex(of: k).flatMap { $0 + 1 < a.count ? a[$0 + 1] : nil } }
        if let l = arg("--layout") {
            if let v = LibraryLayout(argument: l) { layout.wrappedValue = v }
            // The layout is persisted, so an ignored value silently leaves the previous run's layout in a screenshot.
            else { assertionFailure("unknown --layout \(l)") }
        }
        if let f = arg("--filter") { selection.wrappedValue = f == "favorites" ? .favorites : .system(f) }
        switch arg("--sheet") {
        case "settings": showSettings.wrappedValue = true
        case "join": showJoin.wrappedValue = true
        case "editor": editing.wrappedValue = games.first
        default: break
        }
    }
}

#if DEBUG && os(macOS)
import MetalKit
/// Debug builds: the live game views, so `--snapshot` can paint the game picture into its rect (a Metal layer is blank in `cacheDisplay`).
enum DebugMetalViews {
    private struct Entry { weak var view: MTKView?; let renderer: GameRenderer }
    nonisolated(unsafe) private static var entries: [Entry] = []
    static func register(_ v: MTKView, _ r: GameRenderer) { entries.append(Entry(view: v, renderer: r)) }
    /// `base` (a `cacheDisplay` of `root`) with each live game view's picture painted into its rect, as the window presents it.
    @MainActor static func composite(_ base: NSBitmapImageRep, of root: NSView) -> CGImage? {
        guard let cg = base.cgImage else { return nil }
        let w = cg.width, h = cg.height
        let sx = CGFloat(w) / root.bounds.width, sy = CGFloat(h) / root.bounds.height
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: srgb,
                                  bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var drew = false
        for e in entries {
            guard let v = e.view, v.window != nil, v.bounds.width > 40 else { continue }
            let r = v.convert(v.bounds, to: root)
            let pw = Int((r.width * sx).rounded()), ph = Int((r.height * sy).rounded())
            guard pw > 0, ph > 0, var bytes = e.renderer.debugPresentedBGRA(width: pw, height: ph) else { continue }
            let y = (root.isFlipped ? root.bounds.height - r.maxY : r.minY) * sy
            let rectPx = CGRect(x: r.minX * sx, y: y, width: CGFloat(pw), height: CGFloat(ph))
            bytes.withUnsafeMutableBytes { raw in
                guard let c = CGContext(data: raw.baseAddress, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: pw * 4, space: srgb,
                                        bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue), let img = c.makeImage() else { return }
                ctx.draw(img, in: rectPx); drew = true
            }
        }
        guard drew else { return nil }
        return ctx.makeImage()
    }
}
#endif

#if os(macOS)
import AppKit
extension ScreenshotHooks {
    /// A cache-display bitmap for `v`, always at 2x (a Mac on a non-Retina display still renders the 2880x1800 store size).
    static func retinaRep(_ v: NSView) -> NSBitmapImageRep? {
        let k = max(2, Int((v.window?.backingScaleFactor ?? 2).rounded()))
        let w = Int(v.bounds.width) * k, h = Int(v.bounds.height) * k
        guard w > 0, h > 0, let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        r.size = v.bounds.size
        return r
    }
    /// `--snapshot <png path>` (run an unsandboxed copy, see scripts/ux-shots-mac.sh): once a window has been up a few seconds,
    /// writes it (or the sheet on top) to a PNG and quits. Needs no screen-recording permission. Retries while the machine is busy.
    static func scheduleMacSnapshot() {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: "--snapshot"), i + 1 < a.count else { return }
        let path = a[i + 1]
        func arg(_ k: String) -> String? { a.firstIndex(of: k).flatMap { $0 + 1 < a.count ? a[$0 + 1] : nil } }
        var attempts = 0
        var resized = false
        func attempt() {
            attempts += 1
            #if DEBUG
            FileHandle.standardError.write(Data("SNAPSHOT attempt \(attempts): \(NSApp.windows.map { "\($0.isVisible ? "v" : "h") \(Int($0.frame.width))x\(Int($0.frame.height))" })\n".utf8))
            #endif
            let wins = NSApp.windows.filter { $0.isVisible && $0.contentView != nil && $0.frame.width > 200 }.sorted { $0.frame.width * $0.frame.height > $1.frame.width * $1.frame.height }
            let sheet = ProcessInfo.processInfo.environment["PARLOR_SNAPSHOT_MAIN"] != nil ? nil : NSApp.windows.first { $0.isSheet && $0.isVisible }
            #if DEBUG
            // `--compose-sheet`: store-size shot of the whole window with the sheet drawn over it (a sheet is its own window, so it is composited by hand).
            let compose = a.contains("--compose-sheet")
            #else
            let compose = false
            #endif
            // `--window-size 1440x900` (points) sizes the main window first, so a Retina Mac renders the 2880x1800 store size.
            if sheet == nil || compose, !resized, let w = wins.first, let d = arg("--window-size")?.split(separator: "x").compactMap({ Double($0) }), d.count == 2 {
                resized = true
                w.setContentSize(CGSize(width: d[0], height: d[1])); w.center()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { attempt() }
                return
            }
            #if DEBUG
            if compose, let sh = sheet, let parent = sh.sheetParent, !(resized == false && arg("--window-size") != nil),
               let pv = parent.contentView?.superview ?? parent.contentView, let sv = sh.contentView?.superview ?? sh.contentView,
               var prep = retinaRep(pv), let srep = retinaRep(sv) {
                pv.cacheDisplay(in: pv.bounds, to: prep)
                sv.cacheDisplay(in: sv.bounds, to: srep)
                if let out = MainActor.assumeIsolated({ DebugMetalViews.composite(prep, of: pv) }) { prep = NSBitmapImageRep(cgImage: out) }
                if let base = prep.cgImage, let top = srep.cgImage {
                    let k = CGFloat(base.width) / pv.bounds.width
                    let ctx = CGContext(data: nil, width: base.width, height: base.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                        bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)!
                    ctx.draw(base, in: CGRect(x: 0, y: 0, width: base.width, height: base.height))
                    ctx.setFillColor(CGColor(gray: 0, alpha: 0.4)); ctx.fill(CGRect(x: 0, y: 0, width: base.width, height: base.height))
                    let r = CGRect(x: (sh.frame.minX - parent.frame.minX) * k, y: (sh.frame.minY - parent.frame.minY) * k, width: sh.frame.width * k, height: sh.frame.height * k)
                    ctx.draw(top, in: r)
                    if let img = ctx.makeImage() { try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path)) }
                    NSApp.terminate(nil)
                    return
                }
            }
            #endif
            if let w = sheet ?? wins.first, let v = w.contentView?.superview ?? w.contentView, var rep = retinaRep(v) {
                v.cacheDisplay(in: v.bounds, to: rep)
                #if DEBUG
                if let out = MainActor.assumeIsolated({ DebugMetalViews.composite(rep, of: v) }) { rep = NSBitmapImageRep(cgImage: out) }   // a Metal layer is blank in cacheDisplay: paint the game picture into its rect
                #endif
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                NSApp.terminate(nil)
            } else if attempts < 20 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { attempt() }
            } else { NSApp.terminate(nil) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + (arg("--snapshot-after").flatMap(Double.init) ?? 6)) { attempt() }
    }
}
#endif
