// SPDX-License-Identifier: AGPL-3.0-or-later
import CoreText
import SwiftUI

/// Type. Everything is system rounded (Dynamic Type) with a small set of roles. One display face for one job: the Parlor wordmark is
/// set in Yellowtail (Apache-2.0, subset to ASCII, 17 KB, licence in Resources/Fonts), the brush script of mid-century pizzeria neon.
enum PFont {
    static func registerFonts() {
        guard let url = Bundle.main.url(forResource: "Yellowtail-Subset", withExtension: "ttf") else { return }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }

    /// Neon script wordmark. Fixed size (it is a logo, not body text).
    static func wordmark(_ size: CGFloat) -> Font { .custom("Yellowtail-Regular", fixedSize: size) }

    static var display: Font { .system(.largeTitle, design: .rounded, weight: .bold) }
    static var title: Font { .system(.title2, design: .rounded, weight: .bold) }
    static var headline: Font { .system(.headline, design: .rounded, weight: .semibold) }
    static var body: Font { .system(.body, design: .rounded, weight: .regular) }
    static var callout: Font { .system(.callout, design: .rounded, weight: .medium) }
    static var caption: Font { .system(.caption, design: .rounded, weight: .medium) }
    static var mono: Font { .system(.footnote, design: .monospaced, weight: .semibold) }
    /// Small tracked caps for section labels and status pills. Never below 11 pt.
    static func label(_ size: CGFloat = 11, relativeTo style: Font.TextStyle = .caption2) -> Font {
        .system(size: max(11, size + 2), weight: .semibold, design: .rounded)
    }
    /// Sign lettering for OPEN / LIVE: heavy rounded caps.
    static func sign(_ size: CGFloat) -> Font { .system(size: size, weight: .black, design: .rounded) }
}

#if os(tvOS)
/// 10-foot scale factor for paddings and icon sizes.
let ten: CGFloat = 1.6
#else
let ten: CGFloat = 1
#endif
