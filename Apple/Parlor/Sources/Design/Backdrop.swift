// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

/// The parlor at night: navy wall, coloured pools of neon light, and a checkered floor fading in from the bottom.
/// Drawn once (Canvas + gradients), no blur, no animation.
struct ParlorBackdrop: View {
    var tint: Color = Palette.pink
    var floor = true

    var body: some View {
        ZStack {
            Palette.floor
            RadialGradient(colors: [tint.opacity(0.20), .clear], center: .topLeading, startRadius: 0, endRadius: 520)
            RadialGradient(colors: [Palette.cyan.opacity(0.13), .clear], center: .topTrailing, startRadius: 0, endRadius: 460)
            if floor { CheckerFloor().frame(maxHeight: .infinity, alignment: .bottom) }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// Black-and-violet tile floor in rough perspective, masked to fade out upward. Used sparingly as texture.
struct CheckerFloor: View {
    var height: CGFloat = 220
    var body: some View {
        Canvas { ctx, size in
            let rows = 6
            var y: CGFloat = 0
            for r in 0..<rows {
                // rows get taller toward the viewer
                let t0 = CGFloat(r) / CGFloat(rows), t1 = CGFloat(r + 1) / CGFloat(rows)
                let y0 = size.height * t0 * t0, y1 = size.height * t1 * t1
                let cols = 8 + r * 2
                let cw = size.width / CGFloat(cols - 2)
                for c in -1..<cols where (c + r) % 2 == 0 {
                    let x0 = CGFloat(c) * cw - CGFloat(r) * 0.0, x1 = x0 + cw
                    ctx.fill(Path(CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)), with: .color(Palette.violet.opacity(0.10 + 0.10 * t1)))
                }
                y = y1
            }
            _ = y
        }
        .frame(height: height)
        .mask(LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom))
        .allowsHitTesting(false)
    }
}

extension View {
    /// Standard screen chrome: parlor backdrop behind everything, dark scheme, tinted controls.
    func parlorScreen(tint: Color = Palette.pink, floor: Bool = true) -> some View {
        background(ParlorBackdrop(tint: tint, floor: floor))
            .preferredColorScheme(.dark)
            .tint(Palette.cyan)
            .foregroundStyle(Palette.text)
    }

    /// For List/Form based screens: hide the system grouped background so the backdrop shows, tighten section chrome.
    func parlorList() -> some View {
        #if os(tvOS)
        return background(ParlorBackdrop(floor: false))
        #elseif os(macOS)
        return scrollContentBackground(.hidden).background(ParlorBackdrop(floor: false))
        #else
        return scrollContentBackground(.hidden).listSectionSpacing(.compact).background(ParlorBackdrop(floor: false))
        #endif
    }

    /// `listRowSeparator(.hidden)` where it exists (not tvOS).
    func hideRowSeparator() -> some View {
        #if os(tvOS)
        return self
        #else
        return listRowSeparator(.hidden)
        #endif
    }

    /// Dark parlor sheet.
    func parlorSheetStyle() -> some View {
        #if os(tvOS)
        return presentationBackground(Palette.navy)
        #else
        return presentationBackground(Palette.navy).presentationCornerRadius(28)
        #endif
    }
}
