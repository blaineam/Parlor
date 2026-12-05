// SPDX-License-Identifier: AGPL-3.0-or-later
import CoreGraphics
import Foundation
import ImageIO
import SwiftUI

/// The accent colour a printed label takes from a game's cover: the most colourful hue in the picture, pulled to a label-safe
/// brightness. Pure maths on RGBA pixels so it is testable; the project's rule applies: never yellow or gold.
enum LabelColors {
    struct Accent: Equatable, Sendable {
        var hue: Double, saturation: Double, brightness: Double
        var color: Color { Color(hue: hue, saturation: saturation, brightness: brightness) }
        /// Same hue, deep: the label's dark band.
        var deep: Color { Color(hue: hue, saturation: min(1, saturation + 0.1), brightness: brightness * 0.42) }
    }

    /// Used when there is no cover or it is grey: a calm violet.
    static let fallback = Accent(hue: 0.74, saturation: 0.55, brightness: 0.80)

    /// Hues 0.09 to 0.21 read as yellow or gold; they move to the nearer edge (orange-red or green).
    static func avoidingYellow(_ h: Double) -> Double {
        guard h > 0.09 && h < 0.21 else { return h }
        return h < 0.15 ? 0.06 : 0.27
    }

    /// `rgba` is tightly packed 8-bit RGBA, `count` pixels.
    static func accent(rgba: [UInt8]) -> Accent {
        let bins = 24
        var weight = [Double](repeating: 0, count: bins), sat = [Double](repeating: 0, count: bins), val = [Double](repeating: 0, count: bins)
        var i = 0
        while i + 3 < rgba.count {
            let a = Double(rgba[i + 3]) / 255
            let r = Double(rgba[i]) / 255, g = Double(rgba[i + 1]) / 255, b = Double(rgba[i + 2]) / 255
            i += 4
            let mx = max(r, g, b), mn = min(r, g, b), d = mx - mn
            guard a > 0.5, mx > 0.18, d > 0.12 else { continue }      // skip transparent, near-black, grey and white
            let s = d / mx
            var h: Double
            if mx == r { h = ((g - b) / d).truncatingRemainder(dividingBy: 6) } else if mx == g { h = (b - r) / d + 2 } else { h = (r - g) / d + 4 }
            h /= 6; if h < 0 { h += 1 }
            let k = min(bins - 1, Int(h * Double(bins)))
            let w = s * mx
            weight[k] += w; sat[k] += s * w; val[k] += mx * w
        }
        guard let best = weight.indices.max(by: { weight[$0] < weight[$1] }), weight[best] > 0 else { return fallback }
        let hue = avoidingYellow((Double(best) + 0.5) / Double(bins))
        let s = sat[best] / weight[best], v = val[best] / weight[best]
        return Accent(hue: hue, saturation: min(0.85, max(0.45, s)), brightness: min(0.92, max(0.62, v)))
    }

    /// Reads a cover file at 24 px and derives its accent.
    static func accent(contentsOf url: URL) -> Accent {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let img = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 24] as CFDictionary) else { return fallback }
        let w = img.width, h = img.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let ok = px.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? accent(rgba: px) : fallback
    }

    nonisolated(unsafe) private static var cache: [String: Accent] = [:]
    /// Cached per cover file; a new cover has a new file name.
    @MainActor static func accent(for game: Game) -> Accent {
        guard let u = game.coverURL else { return fallback }
        if let c = cache[game.coverFileName] { return c }
        let a = accent(contentsOf: u)
        cache[game.coverFileName] = a
        return a
    }
}
