// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

// MARK: - Concept switch (debug)

/// Three presentation directions were prototyped; `media` is the shipped one. The others compile in Debug builds only
/// (`--systems-concept screen|spine` or the `debug.systemsConcept` default) and are stripped from Release.
enum SystemsConcept: String, CaseIterable {
    case media, screen, spine
    static var current: SystemsConcept {
        #if DEBUG
        let a = ProcessInfo.processInfo.arguments
        if let i = a.firstIndex(of: "--systems-concept"), i + 1 < a.count, let c = SystemsConcept(rawValue: a[i + 1]) { return c }
        return UserDefaults.standard.string(forKey: "debug.systemsConcept").flatMap(SystemsConcept.init) ?? .media
        #else
        return .media
        #endif
    }
}

// MARK: - Marks (chips, badges, headers)

/// Small system mark for rows and tags: the media icon and the short name.
struct SystemBadge: View {
    let system: GameSystem
    var body: some View {
        HStack(spacing: 5) {
            SystemMark(system: system, size: 14)
            Text(system.short).font(PFont.caption).foregroundStyle(Palette.textMuted)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The per-concept leading mark: media silhouette (media), native-aspect screen swatch (screen), spine bar (spine).
struct SystemMark: View {
    let system: GameSystem
    var size: CGFloat = 20
    var body: some View {
        switch SystemsConcept.current {
        case .media: SystemIcon(system, size: size)
        #if DEBUG
        case .screen:
            let l = system.look
            let a = CGFloat(l.native.width) / CGFloat(l.native.height * l.native.screens)
            RoundedRectangle(cornerRadius: 2).fill(Tone.color(l.palette[min(2, l.palette.count - 1)]))
                .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(.white.opacity(0.5), lineWidth: 1))
                .frame(width: a >= 1 ? size : size * a, height: a >= 1 ? size / a : size).frame(width: size, height: size)
        case .spine:
            RoundedRectangle(cornerRadius: 2).fill(system.look.iconTone).frame(width: size * 0.42, height: size).frame(width: size, height: size)
        #else
        default: SystemIcon(system, size: size)
        #endif
        }
    }
}

/// Filter chip for a system: media icon and short name; selected = the same pink state as every other chip.
struct SystemChip: View {
    let system: GameSystem
    var selected: Bool
    var namespace: Namespace.ID?
    var action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: { Feedback.play(.select); action() }) {
            HStack(spacing: 7) {
                SystemMark(system: system, size: 18 * ten)
                SystemLabel(text: system.short, voice: system.look.voice, size: 14 * ten, color: selected ? Palette.text : Palette.textMuted)
            }
            .padding(.horizontal, 12 * ten).padding(.vertical, 7 * ten)
            .background {
                ZStack {
                    Capsule().fill(Palette.booth)
                    if selected {
                        if let namespace { Capsule().fill(Palette.pink.opacity(0.22)).overlay(Capsule().strokeBorder(Palette.pink, lineWidth: 1.5)).matchedGeometryEffect(id: "chip.sel", in: namespace) }
                        else { Capsule().fill(Palette.pink.opacity(0.22)).overlay(Capsule().strokeBorder(Palette.pink, lineWidth: 1.5)) }
                    }
                }
            }
            .frame(minHeight: 44).contentShape(Capsule())
        }
        .buttonStyle(FocusLiftStyle())
        .animation(reduceMotion ? .easeOut(duration: 0.12) : Motion.press, value: selected)
        .accessibilityLabel(system.name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Header above a system's row of games: media icon, the name in the system's own voice, years, count, and an info button.
struct SystemShelfHeader: View {
    let system: GameSystem
    let count: Int
    var onInfo: (() -> Void)?

    /// Store screenshots keep console names short (guideline 2.3.7): `--short-system-names`, Debug builds only.
    #if DEBUG
    private static let shortNames = ProcessInfo.processInfo.arguments.contains("--short-system-names")
    #else
    private static let shortNames = false
    #endif

    var body: some View {
        let look = system.look
        HStack(spacing: 10 * ten) {
            SystemMark(system: system, size: 24 * ten)
            if look.voice == .bitmap {
                // Pixel capitals are wide: letter the short name, keep the full name in plain type.
                SystemLabel(text: system.short, voice: .bitmap, size: 17 * ten)
                if !Self.shortNames { Text(system.name).font(PFont.caption).foregroundStyle(Palette.textMuted).lineLimit(1) }
            } else {
                SystemLabel(text: Self.shortNames ? system.short : system.name, voice: look.voice, size: 17 * ten)
                Text(look.years).font(PFont.mono).foregroundStyle(Palette.textFaint).lineLimit(1)
            }
            Spacer(minLength: 4)
            Text("\(count)").font(PFont.mono).foregroundStyle(Palette.textMuted)
            if let onInfo {
                Button(action: onInfo) { Image(systemName: "info.circle").font(.system(size: 17 * ten)).foregroundStyle(Palette.textMuted).frame(minWidth: 32, minHeight: 32) }
                    .buttonStyle(FocusLiftStyle(shape: .circle)).accessibilityLabel("About \(system.name)").accessibilityIdentifier("shelf.info")
            }
        }
        .accessibilityElement(children: .contain).accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Era timeline

/// Timeline filter: a rule with a dot per era (8-bit, 16-bit, 32/64-bit, handheld) and "All". Only eras present are shown.
struct EraStrip: View {
    @Binding var selection: Era?
    let available: Set<Era>

    var body: some View {
        HStack(spacing: 0) {
            item(nil, "All")
            ForEach(Era.allCases.filter(available.contains)) { item($0, $0.title) }
        }
        .accessibilityElement(children: .contain)
    }

    private func item(_ era: Era?, _ title: String) -> some View {
        let on = selection == era
        return Button { Feedback.play(.select); selection = era } label: {
            VStack(spacing: 5) {
                ZStack {
                    Rectangle().fill(Palette.line).frame(height: 2)
                    Circle().fill(on ? Palette.pink : Palette.line).frame(width: on ? 10 : 7, height: on ? 10 : 7)
                }
                Text(title).font(PFont.caption).foregroundStyle(on ? Palette.text : Palette.textMuted).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(FocusLiftStyle(lift: 1.04))
        .accessibilityLabel(era.map { "\($0.title) era" } ?? "All eras")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct EraHeader: View {
    let era: Era
    var body: some View {
        HStack(spacing: 10) {
            Text(era.title.uppercased()).font(PFont.label(10 * ten)).tracking(1.6).foregroundStyle(Palette.text)
            Text(era.span).font(PFont.mono).foregroundStyle(Palette.textFaint)
            Rectangle().fill(Palette.line).frame(height: 1)
        }
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Game tile (the object on the shelf)

/// A game as its media: cartridge, card, disc or caddy with the game's own cover on the label. `screen` and `spine` are debug concepts.
struct GameTile: View {
    let game: Game
    /// Height of the standing area (objects share a baseline); the title sits below.
    var stand: CGFloat = 124

    private var look: SystemLook { game.system?.look ?? SystemLooks.fallback }
    private var art: AnyView? {
        _ = ArtworkRevision.shared.value
        guard let u = game.coverURL, FileManager.default.fileExists(atPath: u.path) else { return nil }
        return AnyView(CoverView(game: game, radius: 0, allowLastFrame: false))
    }

    var body: some View {
        switch SystemsConcept.current {
        case .media: mediaTile
        #if DEBUG
        case .screen: screenTile
        case .spine: spineTile
        #else
        default: mediaTile
        #endif
        }
    }

    /// Room for a two-line title (the 10-foot caption is taller than the rest of the tile scales).
    private var titleHeight: CGFloat {
        #if os(tvOS)
        42 * ten
        #else
        34
        #endif
    }

    private var objectHeight: CGFloat { stand * (0.55 + 0.45 * look.media.size) }
    private var objectWidth: CGFloat { objectHeight * look.media.aspect }

    private var mediaTile: some View {
        VStack(spacing: 8) {
            MediaObject(look: look, art: art, title: game.title, accent: art == nil ? nil : LabelColors.accent(for: game),
                        scan: ScreenScraperConfig.userEnabled ? MediaScanService.image(for: game) : nil)
                .frame(width: objectWidth, height: objectHeight)
                .frame(height: stand, alignment: .bottom)
            Text(game.title).font(PFont.caption).foregroundStyle(Palette.text).lineLimit(2).multilineTextAlignment(.center)
                .frame(width: max(objectWidth, stand * 0.72), height: titleHeight, alignment: .top)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(game.title), \(game.system?.name ?? "")")
        .accessibilityAddTraits(.isButton)
    }

    #if DEBUG
    private var screenTile: some View {
        let n = look.native
        let a = CGFloat(n.width) / CGFloat(n.height * n.screens)
        let w = min(stand * 1.25, stand * 0.9 * a), h = w / a
        return VStack(spacing: 8) {
            ZStack {
                Rectangle().fill(look.plate)
                if let art { art.frame(width: w, height: h).clipped() } else { GeneratedLabel(title: game.title, look: look) }
                Canvas { ctx, size in
                    var y: CGFloat = 1
                    while y < size.height { ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1)), with: .color(.black.opacity(0.2))); y += 3 }
                }
            }
            .frame(width: w, height: h).clipShape(RoundedRectangle(cornerRadius: 6)).overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(look.shade, lineWidth: 3))
            .frame(height: stand, alignment: .bottom)
            Text(game.title).font(PFont.caption).foregroundStyle(Palette.text).lineLimit(2).multilineTextAlignment(.center).frame(width: max(w, stand * 0.72), height: 34 * ten, alignment: .top)
        }
    }

    private var spineTile: some View {
        let k = look.media.kind
        let w = stand * (k == .disc ? 0.13 : (k == .caddy ? 0.15 : (k == .card ? 0.10 : 0.2)))
        let h = stand * (k == .card ? 0.78 : 0.96)
        return ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 3).fill(LinearGradient(colors: [look.body, Tone.color(look.shell.body, -0.2)], startPoint: .leading, endPoint: .trailing))
            VStack(spacing: 0) {
                Rectangle().fill(look.plate).frame(height: h * 0.14)
                Text(game.title.uppercased()).font(.system(size: max(8, w * 0.46), weight: .heavy, design: .rounded)).lineLimit(1).minimumScaleFactor(0.5)
                    .foregroundStyle(look.ink).frame(width: h * 0.8, height: w).rotationEffect(.degrees(-90)).frame(width: w, height: h * 0.8)
            }.clipShape(RoundedRectangle(cornerRadius: 3))
        }
        .frame(width: w, height: h).frame(height: stand + 34 * ten, alignment: .bottom)
        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.black.opacity(0.35)))
    }
    #endif
}

// MARK: - Shelves

/// Games grouped by era, then by system, each row standing on a shelf board. The shelf is the library's "Shelves" layout.
struct MediaShelves: View {
    let games: [Game]
    var era: Era?
    var onPlay: (Game) -> Void
    var onInfo: ((GameSystem) -> Void)?
    var menu: (Game) -> AnyView = { _ in AnyView(EmptyView()) }
    var stand: CGFloat = 124 * ten

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 26 * ten) {
            ForEach(Era.allCases.filter { era == nil || era == $0 }) { e in
                let systems = GameSystem.all.filter { sys in sys.look.era == e && games.contains(where: { g in g.systemID == sys.id }) }
                if !systems.isEmpty {
                    VStack(alignment: .leading, spacing: 16 * ten) {
                        EraHeader(era: e).padding(.horizontal, 16 * ten)
                        ForEach(systems) { s in row(s, games.filter { $0.systemID == s.id }) }
                    }
                }
            }
        }
    }

    private func row(_ s: GameSystem, _ rows: [Game]) -> some View {
        VStack(alignment: .leading, spacing: 10 * ten) {
            SystemShelfHeader(system: s, count: rows.count, onInfo: onInfo.map { f in { f(s) } }).padding(.horizontal, 16 * ten)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14 * ten) {
                    ForEach(rows) { g in
                        Button { onPlay(g) } label: { GameTile(game: g, stand: stand).syncBadge(g) }
                            .buttonStyle(FocusLiftStyle()).tileFocus(g.id).contextMenu { menu(g) }
                    }
                }
                .padding(.horizontal, 16 * ten).padding(.vertical, 6)
            }
            // The plank runs the whole width, however few games stand on it.
            .background(alignment: .top) { ShelfBoard(color: s.look.shade).offset(y: stand + 6 + 3) }
            // Apple TV: the info button is at the far right and a short row sits at the left, so down from it would skip the row.
            .parlorFocusSection()
        }
    }
}

/// The plank under a row: a thin lit top edge and a darker front, one flat gradient.
struct ShelfBoard: View {
    var color: Color
    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(.white.opacity(0.10)).frame(height: 1)
            Rectangle().fill(LinearGradient(colors: [color.opacity(0.55), Palette.ink.opacity(0.0)], startPoint: .top, endPoint: .bottom)).frame(height: 7)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Sidebar

/// Era-grouped system sections for the Mac and iPad sidebar. Rows keep the system's name in plain type (legibility first); the
/// media icon carries the identity. `row` supplies the full row so the host keeps its own selection and count styling.
struct SystemSidebarSections<Row: View>: View {
    let systems: [GameSystem]
    @ViewBuilder var row: (GameSystem) -> Row
    var body: some View {
        ForEach(Era.allCases) { e in
            let inEra = systems.filter { $0.look.era == e }
            if !inEra.isEmpty {
                Section {
                    ForEach(inEra) { row($0) }
                } header: { Text("\(e.title)  \(e.span)").font(PFont.label(9)).foregroundStyle(Palette.textMuted) }
            }
        }
    }
}
