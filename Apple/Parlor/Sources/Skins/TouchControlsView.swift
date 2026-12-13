// SPDX-License-Identifier: AGPL-3.0-or-later
#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers

/// Skin picker, skin import and touch tuning, at global, per-system or per-game level.
struct TouchControlsView: View {
    let systemID: String?
    let gameID: String?
    private enum Level: Hashable { case global, system, game }
    @State private var level: Level
    @State private var pickedSystem: String
    @State private var overrides = TouchOverrides()
    @State private var importing = false
    @State private var error: String?
    @State private var store = SkinStore.shared
    @State private var maker: MakerRoute?
    @State private var showPacks = false
    @State private var showClub = false
    private var packs: PackStore { PackStore.shared }
    private struct MakerRoute: Identifiable { let id = UUID(); let start: SkinMakerRoot.Start }
    private let prefs = TouchPrefs()

    init(systemID: String?, gameID: String?) {
        self.systemID = systemID; self.gameID = gameID
        _level = State(initialValue: gameID != nil ? .game : systemID != nil ? .system : .global)
        _pickedSystem = State(initialValue: systemID ?? "snes")
    }

    private var system: String { systemID ?? pickedSystem }
    private var scope: TouchPrefs.Scope {
        switch level {
        case .global: .global
        case .system: .system(system)
        case .game: .game(gameID ?? "")
        }
    }
    /// What this level inherits from the levels above it.
    private var inherited: (settings: TouchSettings, skinID: String?) {
        let g = prefs.overrides(.global)
        let s = prefs.overrides(.system(system))
        switch level {
        case .global: return TouchOverrides.resolve(global: nil, system: nil, game: nil)
        case .system: return TouchOverrides.resolve(global: g, system: nil, game: nil)
        case .game: return TouchOverrides.resolve(global: g, system: s, game: nil)
        }
    }
    private var effective: TouchSettings { overrides.applying(to: inherited.settings) }

    var body: some View {
        List {
            ParlorSection(title: "Applies to", tint: Palette.cyan) {
                Picker("Applies to", selection: $level) {
                    Text("All games").tag(Level.global)
                    if systemID != nil || gameID == nil { Text("System").tag(Level.system) }
                    if gameID != nil { Text("This game").tag(Level.game) }
                }
                .pickerStyle(.segmented)
                if systemID == nil {
                    Picker("System", selection: $pickedSystem) { ForEach(GameSystem.all.filter { !NativeRuntime.isNative($0.id) }) { Text($0.name).tag($0.id) } }
                }
            } footer: { Text("More specific settings win: game, then system, then all games.") }

            ParlorSection("Skin", tint: Palette.pink) {
                skinRow(id: nil, title: level == .global ? "Automatic" : "Inherit", subtitle: nil, skin: nil)
                skinRow(id: "none", title: "No skin", subtitle: "Plain full-screen game", skin: nil)
                ForEach(store.skins(for: system)) { s in
                    skinRow(id: s.id, title: s.name, subtitle: subtitle(for: s), skin: s)
                        .swipeActions { if s.origin != .builtIn { Button("Delete", role: .destructive) { store.delete(s); if overrides.skinID == s.id { overrides.skinID = nil } } } }
                }
                Button { maker = MakerRoute(start: .new(system: system)) } label: { ParlorRow(title: "Make a skin…", symbol: "paintbrush.pointed", tint: Palette.cyan) }.parlorRows()
                    .clubLocked(.customization, "Make a skin")
                Button { importing = true } label: { ParlorRow(title: "Import skin…", symbol: "square.and.arrow.down", tint: Palette.mint) }.parlorRows()
                    .clubLocked(.customization, "Import a skin")
                if let error { Text(error).font(PFont.caption).foregroundStyle(Palette.red) }
            }

            ParlorSection("Controls", tint: Palette.cyan) {
                slider("Opacity", value: bind(\.opacity, effective.opacity), range: 0.2...1)
                slider("Size", value: bind(\.scale, effective.scale), range: 0.7...1.3)
                slider("Dead zone", value: bind(\.deadZone, effective.deadZone), range: 0...0.5)
                Toggle("Haptics", isOn: bind(\.haptics, effective.haptics))
                if effective.haptics { slider("Haptic strength", value: bind(\.hapticStrength, effective.hapticStrength), range: 0.1...1) }
                Toggle("Slide between buttons", isOn: bind(\.slide, effective.slide))
                Toggle("Hide controls a connected controller has", isOn: bind(\.hideWithController, effective.hideWithController))
                Text("With a controller connected, the picture fills the screen. Controls it cannot replace, such as a missing Select button, stay.").font(PFont.caption).foregroundStyle(Palette.textMuted)
            }
            ParlorSection("Reset", tint: Palette.red) { Button(role: .destructive) { overrides = TouchOverrides() } label: { ParlorRow(title: "Reset this level", symbol: "arrow.counterclockwise", tint: Palette.red) }.parlorRows() }
        }
        .parlorList().toggleStyle(.parlor)
        .parlorScreen(tint: Palette.pink, floor: false)
        .navigationTitle("Touch controls")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { overrides = prefs.overrides(scope) ?? TouchOverrides() }
        .onChange(of: level) { _, _ in overrides = prefs.overrides(scope) ?? TouchOverrides() }
        .onChange(of: pickedSystem) { _, _ in overrides = prefs.overrides(scope) ?? TouchOverrides() }
        .onChange(of: overrides) { _, new in prefs.save(new == TouchOverrides() ? nil : new, scope: scope) }
        .sheet(isPresented: $showPacks) { PackSheet() }
        .sheet(isPresented: $showClub) { ClubSheet() }
        .fullScreenCover(item: $maker) { r in SkinMakerRoot(start: r.start) { maker = nil; store.reload() } }
        .fileImporter(isPresented: $importing, allowedContentTypes: Self.skinTypes, allowsMultipleSelection: true) { r in
            switch r {
            case .success(let urls):
                error = nil
                SkinInbox.shared.message = nil
                for u in urls { do { try store.importSkin(from: u) } catch { self.error = error.localizedDescription } }
            case .failure(let e): error = e.localizedDescription
            }
        }
    }

    private func subtitle(for s: Skin) -> String {
        if let pack = PackCatalog.pack(forSkinID: s.id) { return pack.title + (packs.entitlements.isUnlocked(pack) ? "" : " pack") }
        return s.origin == .builtIn ? "Included" : s.origin == .importedForeign ? "Imported" : "Installed"
    }

    static var skinTypes: [UTType] {
        [UTType(filenameExtension: "deltaskin"), .parlorSkin, .zip].compactMap { $0 }
    }

    private func skinRow(id: String?, title: String, subtitle: String?, skin: Skin?) -> some View {
        let locked = skin.map { !SkinAccess.allows($0) } ?? false
        let needsClub = skin.map { packs.entitlements.allowsSkin(id: $0.id) && !SkinAccess.allows($0) } ?? false
        return Button { if needsClub { showClub = true } else if locked { showPacks = true } else { overrides.skinID = id } } label: {
            HStack(spacing: 12) {
                if let skin, let img = SkinRenderer.preview(skin: skin, orientation: .portrait, size: CGSize(width: 54, height: 117)) {
                    Image(uiImage: img).resizable().frame(width: 54, height: 117).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(overrides.skinID == id ? Palette.pink : Palette.line, lineWidth: 1.5))
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading) { Text(title).font(PFont.body).foregroundStyle(Palette.text); if let subtitle { Text(subtitle).font(PFont.caption).foregroundStyle(Palette.textMuted) } }
                Spacer()
                if locked { Image(systemName: "lock.fill").foregroundStyle(Palette.textMuted).accessibilityLabel(needsClub ? "Locked, part of the Neon Club" : "Locked, part of a pack") }
                if overrides.skinID == id { Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.pink).neonGlow(Palette.pink, radius: 6, strength: 0.6) }
            }
        }
        .parlorRows()
        .accessibilityAddTraits(overrides.skinID == id ? .isSelected : [])
        .contextMenu {
            if let skin, SkinAccess.allows(skin), ClubStore.shared.isOpen {
                if skin.origin != .builtIn { Button { maker = MakerRoute(start: .edit(skin)) } label: { Label("Edit", systemImage: "slider.horizontal.3") } }
                Button { maker = MakerRoute(start: .duplicate(skin)) } label: { Label(skin.origin == .builtIn ? "Customise a copy" : "Duplicate", systemImage: "plus.square.on.square") }
                if skin.origin != .builtIn { ShareLink(item: SkinFile(skin: skin), preview: SharePreview(skin.name)) { Label("Share…", systemImage: "square.and.arrow.up") } }
            }
        }
    }

    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading) { Text("\(title): \(Int(value.wrappedValue * 100))%").font(PFont.body); Slider(value: value, in: range).tint(Palette.pink) }
    }
    private func bind<T>(_ key: WritableKeyPath<TouchOverrides, T?>, _ current: T) -> Binding<T> {
        Binding(get: { overrides[keyPath: key] ?? current }, set: { overrides[keyPath: key] = $0 })
    }
}
#endif
