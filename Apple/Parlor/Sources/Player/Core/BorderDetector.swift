// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Measures the black bands along the edges of one BGRA frame. Only the bands are scanned (a row or column stops at its first lit
/// pixel), so a frame with no borders costs a handful of reads.
enum BorderDetector {
    /// A pixel counts as black when every colour channel is at or below this (dim noise and dithering stay "black").
    static let blackLevel: UInt8 = 10

    struct Bands: Equatable, Sendable {
        var left = 0, top = 0, right = 0, bottom = 0
    }

    /// nil when the whole frame is black (a fade or a black scene): that says nothing about borders.
    static func measure(bgra: UnsafeBufferPointer<UInt8>, width w: Int, height h: Int, level: UInt8 = blackLevel) -> Bands? {
        guard w > 0, h > 0, bgra.count >= w * h * 4, let base = bgra.baseAddress else { return nil }
        @inline(__always) func lit(_ x: Int, _ y: Int) -> Bool {
            let i = (y * w + x) * 4
            return base[i] > level || base[i + 1] > level || base[i + 2] > level
        }
        func rowLit(_ y: Int) -> Bool { for x in 0..<w where lit(x, y) { return true }; return false }
        var top = 0
        while top < h, !rowLit(top) { top += 1 }
        if top == h { return nil }
        var bottom = 0
        while bottom < h - top - 1, !rowLit(h - 1 - bottom) { bottom += 1 }
        func colLit(_ x: Int) -> Bool { for y in top..<(h - bottom) where lit(x, y) { return true }; return false }
        var left = 0
        while left < w, !colLit(left) { left += 1 }
        if left == w { return nil }
        var right = 0
        while right < w - left - 1, !colLit(w - 1 - right) { right += 1 }
        return Bands(left: left, top: top, right: right, bottom: bottom)
    }

    static func measure(bgra: [UInt8], width: Int, height: Int, level: UInt8 = blackLevel) -> Bands? {
        bgra.withUnsafeBufferPointer { measure(bgra: $0, width: width, height: height, level: level) }
    }
}

/// Turns per-frame measurements into a crop that never flickers and never eats real picture.
///
/// - A band is only trimmed after it has been black on every one of `window` consecutive samples (the smallest band seen is used).
/// - The moment anything lights up inside the trimmed area, that edge is released at once (the measurement always looks at the
///   whole frame, so this is immediate), and its window starts over.
/// - A band wider than the system's limit is treated as a dark scene, not a border: that edge is not trimmed at all.
/// - A fully black frame is ignored.
/// - A new resolution starts everything over.
/// Bands always touch the frame's edge, so a trimmed band is either symmetric with its opposite or a one-sided margin; both are
/// borders. Black areas that do not reach an edge are never touched.
struct BorderTracker: Sendable {
    var limit: Float
    /// Measure once every this many frames.
    var every: Int
    /// Samples a band must stay black before it is trimmed (about 5 seconds at the defaults and 60 fps).
    var window: Int
    /// Smallest change worth making, in pixels (avoids one-pixel twitching).
    var minStep = 2

    private(set) var applied = CropInsets.zero
    private var dims = (w: 0, h: 0)
    private var counter = 0
    private var pending = [0, 0, 0, 0]       // left, top, right, bottom: smallest band in the current run
    private var runs = [0, 0, 0, 0]          // samples in the run
    private var cooldown = 0

    init(limit: Float, every: Int = 3, window: Int = 100) {
        self.limit = limit; self.every = max(1, every); self.window = max(1, window)
    }

    mutating func reset() {
        applied = .zero; counter = 0; pending = [0, 0, 0, 0]; runs = [0, 0, 0, 0]; cooldown = 0
    }

    /// Feed every frame; it samples on its own schedule. Returns the crop to use now.
    @discardableResult
    mutating func feed(bgra: UnsafeBufferPointer<UInt8>, width w: Int, height h: Int) -> CropInsets {
        if (w, h) != dims { dims = (w, h); reset() }
        guard limit > 0 else { return .zero }
        counter += 1
        guard counter >= every else { return applied }
        counter = 0
        sample(BorderDetector.measure(bgra: bgra, width: w, height: h), width: w, height: h)
        return applied
    }

    /// One measurement (nil = all-black frame). Exposed so the logic can be tested without pixel buffers.
    mutating func sample(_ bands: BorderDetector.Bands?, width w: Int, height h: Int) {
        guard let b = bands else {
            // A black scene: nothing learned, nothing to release, and any run in progress cannot be trusted.
            runs = [0, 0, 0, 0]; cooldown = max(cooldown, window / 2)
            return
        }
        let maxX = Int(Float(w) * limit), maxY = Int(Float(h) * limit)
        // A band over the limit is a dark scene, not a border.
        let seen = [b.left > maxX ? 0 : b.left, b.top > maxY ? 0 : b.top, b.right > maxX ? 0 : b.right, b.bottom > maxY ? 0 : b.bottom]
        var cur = [applied.left, applied.top, applied.right, applied.bottom]
        var released = false
        for i in 0..<4 {
            if seen[i] < cur[i] {                 // light inside the trimmed band: give it back immediately
                cur[i] = seen[i]; runs[i] = 0; pending[i] = seen[i]; released = true
            } else if seen[i] - cur[i] >= minStep {
                pending[i] = runs[i] == 0 ? seen[i] : min(pending[i], seen[i])
                runs[i] += 1
            } else {
                runs[i] = 0; pending[i] = cur[i]
            }
        }
        if released { cooldown = window }
        else if cooldown > 0 { cooldown -= 1 }
        if cooldown == 0 {
            for i in 0..<4 where runs[i] >= window {
                cur[i] = pending[i]; runs[i] = 0
            }
        }
        applied = CropInsets(left: cur[0], top: cur[1], right: cur[2], bottom: cur[3]).clamped(width: w, height: h, fraction: limit)
    }
}
