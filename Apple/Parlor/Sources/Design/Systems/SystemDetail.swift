// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

/// Plain-language facts about a system, composed from the registry and the look table. Pure, so tests and the Android/web
/// ports can produce the same sentences from the same JSON.
enum SystemFacts {
    struct Fact: Identifiable, Equatable { var id: String { label }; let label: String; let text: String }

    static func aspectText(_ a: Float) -> String {
        let table: [(Float, String)] = [(4.0 / 3, "4:3"), (16.0 / 9, "16:9"), (1.5, "3:2"), (2.0 / 3, "2:3, two stacked screens"), (10.0 / 9, "10:9"), (1.5686, "16:10")]
        return table.min { abs($0.0 - a) < abs($1.0 - a) }?.1 ?? String(format: "%.2f:1", a)
    }

    static func performanceLine(_ p: Performance) -> String {
        let rows: [(String, PerfRating)] = [("iPhone", p.baseline), ("newer iPhones and iPad", p.newer), ("Mac", p.mac), ("Apple TV", p.appleTV)]
        if Set(rows.map(\.1)).count == 1 { return "\(p.baseline.label) on every device." }
        var out: [String] = []
        for r in PerfRating.allCases {
            let names = rows.filter { $0.1 == r }.map(\.0)
            if !names.isEmpty { out.append("\(r.label) on \(names.joined(separator: " and "))") }
        }
        return out.joined(separator: "; ") + "."
    }

    static func facts(for id: String) -> [Fact] {
        guard let s = SystemRegistry.system(id) else { return [] }
        let look = SystemLooks.look(id) ?? SystemLooks.fallback
        var f: [Fact] = [
            Fact(label: "Era", text: "\(look.years) · \(look.era.title)"),
            Fact(label: "Screen", text: "\(look.native.text) native, shown at \(aspectText(s.aspect))"),
        ]
        if let c = SystemRegistry.core(s.defaultCore) { f.append(Fact(label: "Core", text: "\(c.name) (\(c.license))")) }
        f.append(Fact(label: "Speed", text: performanceLine(s.performance)))
        f.append(Fact(label: "BIOS", text: s.bios.kind == .none ? "None needed." : s.bios.note))
        if !s.extensions.isEmpty { f.append(Fact(label: "Files", text: s.extensions.map { ".\($0)" }.joined(separator: " "))) }
        if s.status != .shipping, !s.statusNote.isEmpty { f.append(Fact(label: s.status == .planned ? "Planned" : "Experimental", text: s.statusNote)) }
        return f
    }
}

/// System detail: a boot screen you can replay, the media object, and one-line facts from the registry.
struct SystemDetailView: View {
    let system: GameSystem
    var gameCount = 0
    @Environment(\.dismiss) private var dismiss
    @AppStorage(BootChime.defaultsKey) private var chime = false

    var body: some View {
        let look = system.look
        ScrollView {
            VStack(alignment: .leading, spacing: 20 * ten) {
                VStack(alignment: .leading, spacing: 4) {
                    SystemLabel(text: system.name, voice: look.voice, size: 26 * ten)
                    Text(system.info?.summary ?? "").font(PFont.body).foregroundStyle(Palette.textMuted)
                }
                #if os(tvOS)
                HStack(alignment: .center, spacing: 60) { hero(look); mediaCard(look).frame(width: 420) }
                #else
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 20) { hero(look); mediaCard(look).frame(width: 190) }
                    VStack(spacing: 16) { hero(look); mediaCard(look).frame(height: 160) }
                }
                #endif
                VStack(spacing: 0) {
                    ForEach(SystemFacts.facts(for: system.id)) { fact in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(fact.label.uppercased()).font(PFont.label(10)).tracking(0.8).foregroundStyle(Palette.textMuted).frame(width: 76 * ten, alignment: .leading)
                            Text(fact.text).font(PFont.callout).foregroundStyle(Palette.text).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.vertical, 11 * ten).accessibilityElement(children: .combine)
                        .parlorReadable(radius: 12)
                        Rectangle().fill(Palette.line.opacity(0.6)).frame(height: 1)
                    }
                }
                .padding(.horizontal, 14 * ten).background(RoundedRectangle(cornerRadius: Metrics.rCard, style: .continuous).fill(Palette.booth.opacity(0.7)))
                Toggle(isOn: $chime) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Boot chime").font(PFont.callout)
                        Text("A short original tone when the boot screen plays. Follows the silent switch.").font(PFont.caption).foregroundStyle(Palette.textMuted)
                    }
                }
                #if os(tvOS)
                .toggleStyle(.parlor)
                #else
                .tint(Palette.pink)
                #endif
                if gameCount > 0 { Text("\(gameCount) in your library").font(PFont.caption).foregroundStyle(Palette.textMuted) }
                Text(SystemArt.footer).font(PFont.caption).foregroundStyle(Palette.textFaint).parlorReadable(radius: 8)
            }
            .padding(Metrics.gutter * ten)
            .frame(maxWidth: Self.pageWidth)
            .frame(maxWidth: .infinity)
        }
        .parlorScreen()
        #if !os(tvOS)
        .overlay(alignment: .topTrailing) { Button { dismiss() } label: { Image(systemName: "xmark") }.buttonStyle(.parlorIcon()).padding(12).accessibilityLabel("Close") }
        #endif
    }

    #if os(tvOS)
    private static let pageWidth: CGFloat = 1400
    #else
    private static let pageWidth: CGFloat = 760
    #endif

    private func hero(_ look: SystemLook) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            BootPlayer(look: look, label: system.short).frame(maxWidth: 420 * ten)
            Text("Tap the screen to replay its boot. Original art, not a copy of any console's start-up.").font(PFont.caption).foregroundStyle(Palette.textFaint)
        }
    }

    private func mediaCard(_ look: SystemLook) -> some View {
        VStack(spacing: 8) {
            MediaObject(look: look, title: system.short).frame(maxHeight: 150 * ten)
            Text(look.media.kind == .disc ? "Disc" : look.media.kind == .caddy ? "Disc in caddy" : look.media.kind == .card ? "Card" : "Cartridge")
                .font(PFont.label(10)).tracking(0.8).foregroundStyle(Palette.textMuted)
        }
        .frame(maxWidth: .infinity).padding(14 * ten)
    }
}

enum SystemArt {
    static let footer = "Names appear as plain text so you can tell systems apart. Parlor is not affiliated with or endorsed by any console maker; all artwork here was drawn for Parlor."
}
