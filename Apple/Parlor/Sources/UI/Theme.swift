// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

enum Theme {
    static let bg = Color(red: 0.045, green: 0.03, blue: 0.125)
    static let panel = Color(red: 0.085, green: 0.06, blue: 0.21)
    static let pink = Color(red: 1.0, green: 0.24, blue: 0.6)
    static let cyan = Color(red: 0.18, green: 0.9, blue: 1.0)
    static let mint = Color(red: 0.24, green: 1.0, blue: 0.69)
    static let violet = Color(red: 0.6, green: 0.42, blue: 1.0)
}

/// Cover art, or a generated placeholder (system color + title) so the library is attractive offline.
struct CoverView: View {
    let game: Game
    var body: some View {
        ZStack {
            if let url = game.coverURL, let img = Self.load(url) {
                img.resizable().scaledToFill()
            } else {
                let c = game.system?.color ?? Theme.violet
                LinearGradient(colors: [c.opacity(0.95), c.opacity(0.35), Theme.bg], startPoint: .topLeading, endPoint: .bottomTrailing)
                VStack(spacing: 6) {
                    Text(game.system?.short ?? "").font(.system(size: 11, weight: .heavy, design: .monospaced)).padding(.horizontal, 6).padding(.vertical, 2).background(.black.opacity(0.35), in: Capsule())
                    Text(game.title).font(.system(.callout, design: .rounded, weight: .heavy)).multilineTextAlignment(.center).lineLimit(4).minimumScaleFactor(0.7).padding(.horizontal, 8)
                }
                .foregroundStyle(.white)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.14), lineWidth: 1))
        .accessibilityHidden(true)
    }

    private static func load(_ url: URL) -> Image? {
        #if os(macOS)
        NSImage(contentsOf: url).map(Image.init(nsImage:))
        #else
        UIImage(contentsOfFile: url.path).map(Image.init(uiImage:))
        #endif
    }
}
