// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

/// What a printed cartridge or disc label looks like, chosen from the label's proportions and the system's lettering voice.
/// Original artwork only: bands, stripes and the game's own cover; no logos or maker marks.
struct LabelLayout: Equatable {
    enum BandEdge { case top, leading }
    var band: BandEdge
    /// Fraction of the label taken by the colour band.
    var bandFraction: Double
    /// A title strip under the picture (tall labels only).
    var titleStrip: Bool
    var stripes: Stripes

    enum Stripes: Equatable { case steps, slant, thick, hairline }

    /// `aspect` = label height / label width.
    static func make(aspect: Double, voice: Voice) -> LabelLayout {
        let stripes: Stripes = switch voice { case .bitmap: .steps; case .round: .slant; case .chunk: .thick; case .clean: .hairline }
        if aspect > 0.95 { return LabelLayout(band: .top, bandFraction: 0.17, titleStrip: true, stripes: stripes) }     // NES, Atari: tall
        if aspect < 0.8 { return LabelLayout(band: .leading, bandFraction: 0.15, titleStrip: false, stripes: stripes) } // SNES, Mega Drive: wide
        return LabelLayout(band: .top, bandFraction: 0.15, titleStrip: false, stripes: stripes)                         // handhelds: near square
    }
}

/// The label printed on a cartridge or card: system plate, an accent band taken from the cover, the cover in a framed window,
/// and (on tall labels) the title in the system's voice.
struct PrintedLabel: View {
    let art: AnyView
    let title: String
    let look: SystemLook
    var accent: LabelColors.Accent = LabelColors.fallback

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            let layout = LabelLayout.make(aspect: h / max(w, 1), voice: look.voice)
            let bandW = layout.band == .leading ? w * layout.bandFraction : w
            let bandH = layout.band == .top ? h * layout.bandFraction : h
            let pad = min(w, h) * 0.045
            let stripH = layout.titleStrip ? h * 0.15 : 0
            let winX = layout.band == .leading ? bandW + pad : pad
            let winY = layout.band == .top ? bandH + pad : pad
            let winW = w - winX - pad, winH = h - winY - pad - stripH
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [look.plate, Tone.color(look.shell.plate, -0.18)], startPoint: .top, endPoint: .bottom)
                // Colour band with the era's stripe pattern.
                ZStack {
                    LinearGradient(colors: [accent.color, accent.deep], startPoint: layout.band == .top ? .top : .leading, endPoint: layout.band == .top ? .bottom : .trailing)
                    Canvas { ctx, size in Self.stripes(layout.stripes, ctx: &ctx, size: size, vertical: layout.band == .leading, ink: look.ink) }
                }
                .frame(width: bandW, height: bandH)
                // The cover, in a window with a thin printed frame.
                art.frame(width: max(1, winW), height: max(1, winH)).clipped()
                    .clipShape(RoundedRectangle(cornerRadius: pad * 0.5, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: pad * 0.5, style: .continuous).strokeBorder(look.ink.opacity(0.55), lineWidth: max(0.5, pad * 0.18)))
                    .offset(x: winX, y: winY)
                if layout.titleStrip, !title.isEmpty {
                    Text(Self.styled(title, voice: look.voice)).font(Self.font(look.voice, size: max(5, h * 0.075))).lineLimit(1).minimumScaleFactor(0.45)
                        .foregroundStyle(look.ink).tracking(look.voice == .clean ? h * 0.012 : 0)
                        .frame(width: w - pad * 2, height: stripH, alignment: .center)
                        .offset(x: pad, y: h - stripH - pad * 0.3)
                }
                // Printed gloss: a faint highlight sweeping the top, so the label sits under the plastic.
                LinearGradient(colors: [.white.opacity(0.14), .clear], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.45)).allowsHitTesting(false)
            }
        }
    }

    static func styled(_ s: String, voice: Voice) -> String { voice == .clean || voice == .bitmap ? s.uppercased() : s }
    static func font(_ v: Voice, size: CGFloat) -> Font {
        switch v {
        case .bitmap: .system(size: size, weight: .heavy, design: .monospaced)
        case .round: .system(size: size, weight: .black, design: .rounded).italic()
        case .chunk: .system(size: size, weight: .heavy).width(.expanded)
        case .clean: .system(size: size * 0.9, weight: .light)
        }
    }

    private static func stripes(_ kind: LabelLayout.Stripes, ctx: inout GraphicsContext, size: CGSize, vertical: Bool, ink: Color) {
        let long = vertical ? size.height : size.width, thin = vertical ? size.width : size.height
        let unit = max(1, thin * 0.1)
        func bar(_ along: CGFloat, _ across: CGFloat, _ len: CGFloat, _ thick: CGFloat, _ op: Double) {
            let r = vertical ? CGRect(x: across, y: along, width: thick, height: len) : CGRect(x: along, y: across, width: len, height: thick)
            ctx.fill(Path(r), with: .color(ink.opacity(op)))
        }
        switch kind {
        case .steps:   // stepped pixels, like the era's own screens
            var x: CGFloat = 0, i = 0
            while x < long { bar(x, thin * (i % 2 == 0 ? 0.62 : 0.74), unit * 2, unit, 0.5); x += unit * 2; i += 1 }
        case .slant:
            var x: CGFloat = -thin
            while x < long {
                var p = Path()
                if vertical { p.move(to: CGPoint(x: 0, y: x)); p.addLine(to: CGPoint(x: thin, y: x + thin * 0.6)); p.addLine(to: CGPoint(x: thin, y: x + thin * 0.6 + unit)); p.addLine(to: CGPoint(x: 0, y: x + unit)) }
                else { p.move(to: CGPoint(x: x, y: thin)); p.addLine(to: CGPoint(x: x + thin * 0.6, y: 0)); p.addLine(to: CGPoint(x: x + thin * 0.6 + unit, y: 0)); p.addLine(to: CGPoint(x: x + unit, y: thin)) }
                p.closeSubpath(); ctx.fill(p, with: .color(ink.opacity(0.4))); x += unit * 3
            }
        case .thick:
            bar(0, thin * 0.58, long, unit * 1.8, 0.55); bar(0, thin * 0.8, long, unit * 0.7, 0.4)
        case .hairline:
            bar(0, thin * 0.66, long, max(0.5, unit * 0.25), 0.7); bar(0, thin * 0.8, long, max(0.5, unit * 0.25), 0.4)
        }
    }
}

/// A disc's printed face: an accent ring with data ticks, the cover as the centre picture. The hub hole is cut by the caller.
struct PrintedDiscLabel: View {
    let art: AnyView
    let look: SystemLook
    var accent: LabelColors.Accent = LabelColors.fallback

    var body: some View {
        GeometryReader { g in
            let d = min(g.size.width, g.size.height)
            ZStack {
                Circle().fill(LinearGradient(colors: [look.plate, Tone.color(look.shell.plate, -0.2)], startPoint: .top, endPoint: .bottom))
                Circle().strokeBorder(AngularGradient(colors: [accent.color, accent.deep, accent.color, accent.deep, accent.color], center: .center), lineWidth: d * 0.12)
                Canvas { ctx, size in
                    let c = CGPoint(x: size.width / 2, y: size.height / 2), r = size.width * 0.435
                    for i in 0..<48 {
                        let a = Double(i) / 48 * 2 * .pi
                        var p = Path(); p.move(to: CGPoint(x: c.x + CGFloat(cos(a)) * r, y: c.y + CGFloat(sin(a)) * r)); p.addLine(to: CGPoint(x: c.x + CGFloat(cos(a)) * (r - size.width * 0.02), y: c.y + CGFloat(sin(a)) * (r - size.width * 0.02)))
                        ctx.stroke(p, with: .color(look.ink.opacity(0.35)), lineWidth: max(0.5, size.width * 0.004))
                    }
                }
                art.frame(width: d * 0.74, height: d * 0.74).clipped().clipShape(Circle())
                    .overlay(Circle().strokeBorder(look.ink.opacity(0.5), lineWidth: max(0.5, d * 0.008)))
            }
            .frame(width: d, height: d)
        }
    }
}
