// SPDX-License-Identifier: AGPL-3.0-or-later
import CoreText
import SwiftUI

/// Type scale. Body copy is the system rounded face (Dynamic Type everywhere); "arcade" is Press Start 2P
/// (SIL OFL 1.1, subset to ASCII, ~19 KB, see Resources/Fonts/OFL-PressStart2P.txt) used only for short labels, never paragraphs.
enum PFont {
    static func registerFonts() {
        guard let url = Bundle.main.url(forResource: "PressStart2P-Subset", withExtension: "ttf") else { return }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }

    /// Short arcade label. Scales with Dynamic Type relative to `style`.
    static func arcade(_ size: CGFloat, relativeTo style: Font.TextStyle = .caption) -> Font {
        .custom("PressStart2P-Regular", size: size * ten, relativeTo: style)
    }

    // Rounded system scale
    static var display: Font { .system(.largeTitle, design: .rounded, weight: .heavy) }
    static var title: Font { .system(.title2, design: .rounded, weight: .heavy) }
    static var headline: Font { .system(.headline, design: .rounded, weight: .bold) }
    static var body: Font { .system(.body, design: .rounded, weight: .medium) }
    static var callout: Font { .system(.callout, design: .rounded, weight: .semibold) }
    static var caption: Font { .system(.caption, design: .rounded, weight: .semibold) }
    static var mono: Font { .system(.footnote, design: .monospaced, weight: .bold) }
    /// Neon sign lettering: big, heavy, rounded, tracked.
    static func sign(_ size: CGFloat) -> Font { .system(size: size, weight: .black, design: .rounded) }
}

#if os(tvOS)
/// 10-foot scale factor for paddings and icon sizes.
let ten: CGFloat = 1.6
#else
let ten: CGFloat = 1
#endif
