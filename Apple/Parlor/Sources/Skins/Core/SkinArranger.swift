// SPDX-License-Identifier: AGPL-3.0-or-later
import CoreGraphics
import Foundation

/// Layouts for foldables, made for the room that is really there. Everything it returns is in view points (the mapping is
/// the whole canvas, edge to edge), so nothing is rescaled afterwards. It returns nil when a skin's own four layouts are
/// the right answer, which is every ordinary iPhone and iPad.
enum SkinArranger {
    /// Squarer than any phone and smaller than a full iPad: an iPhone Duo folded or unfolded, or a window of that shape.
    static func isCompactSquare(_ size: CGSize) -> Bool {
        let short = min(size.width, size.height), long = max(size.width, size.height)
        return short >= 420 && short < 720 && long / short < 1.7
    }

    /// The hinge when it separates a top half from a bottom half: it runs across the canvas near the middle.
    static func horizontalHinge(_ hinge: CGRect?, canvas: CGSize) -> CGRect? {
        guard let h = hinge, h.width >= canvas.width * 0.8, h.height < canvas.height * 0.2,
              h.midY > canvas.height * 0.3, h.midY < canvas.height * 0.7 else { return nil }
        return h
    }

    /// The hinge when it separates a left half from a right half (held like a book).
    static func verticalHinge(_ hinge: CGRect?, canvas: CGSize) -> CGRect? {
        guard let h = hinge, h.height >= canvas.height * 0.8, h.width < canvas.width * 0.2,
              h.midX > canvas.width * 0.3, h.midX < canvas.width * 0.7 else { return nil }
        return h
    }

    /// - Parameter hinge: the fold in canvas coordinates, only while the device is partly open; nil when flat or not a foldable.
    static func arrange(skin: Skin, canvas: CGSize, safe: SkinInsets, hinge: CGRect?, dualScreen: Bool) -> SkinLayout? {
        guard canvas.width > 0, canvas.height > 0 else { return nil }
        if let h = horizontalHinge(hinge, canvas: canvas) { return tabletop(skin: skin, canvas: canvas, safe: safe, hinge: h, dualScreen: dualScreen) }
        if let h = verticalHinge(hinge, canvas: canvas), skin.origin == .builtIn,
           let book = book(skin: skin, canvas: canvas, safe: safe, hinge: h, dualScreen: dualScreen) { return book }
        var out = skin.origin == .builtIn && isCompactSquare(canvas) ? compact(skin: skin, canvas: canvas, safe: safe, dualScreen: dualScreen) : nil
        if let h = verticalHinge(hinge, canvas: canvas) {
            out = out ?? flattened(skin: skin, canvas: canvas, safe: safe)
            if let l = out { out?.controls = l.controls.map { keepClear($0, of: h) } }
        }
        return out
    }

    // MARK: folded and unfolded

    /// A built-in skin generated at the canvas's own size.
    private static func compact(skin: Skin, canvas: CGSize, safe: SkinInsets, dualScreen: Bool) -> SkinLayout? {
        let w = canvas.width - safe.left - safe.right, h = canvas.height - safe.top - safe.bottom
        let upright = canvas.width <= canvas.height
        // A short, folded screen takes slightly smaller controls so the picture keeps its size.
        let u = upright ? min(1, max(0.85, h / 760)) : 1
        // Unfolded and held sideways, the thumbs rest below the middle.
        guard var l = BuiltInSkins.layout(skinID: skin.id, width: w, height: h, unit: u, orientation: upright ? .portrait : .landscape, thumbLine: 0.6) else { return nil }
        l = placed(l, at: CGPoint(x: safe.left, y: safe.top), in: canvas)
        // The DS's tall screen box stays as drawn: left to the picture rules, a wide strip above the pad would hold its two
        // screens side by side and leave dark bars at the edges.
        if dualScreen, upright, w >= 600 { l.pinnedPicture = true }
        return l
    }

    // MARK: held like a book, the crease runs up the middle

    /// The picture on one page and the controls on the other; nothing is drawn across the crease. A wide picture (3:2 and wider)
    /// would be small on a page of its own beside a whole pad, so the pad splits instead: D-pad side under the picture on the
    /// left page, button side on the right page. The DS puts one screen on each page.
    private static func book(skin: Skin, canvas: CGSize, safe: SkinInsets, hinge h: CGRect, dualScreen: Bool) -> SkinLayout? {
        let leftW = h.minX - safe.left, rightW = canvas.width - safe.right - h.maxX
        let height = canvas.height - safe.top - safe.bottom
        guard leftW > 250, rightW > 250, height > 300 else { return nil }
        let pageW = min(leftW, rightW), gap = 8.0
        let u = min(1, pageW / 390)
        func generate(_ width: Double) -> SkinLayout? {
            BuiltInSkins.layout(skinID: skin.id, width: width, height: height, unit: u, orientation: .portrait)
        }
        guard let probe = generate(pageW), let shape = probe.screens.first?.frame else { return nil }
        let wide = shape.w / max(1, shape.h) >= 1.45
        let strip: Set<String> = ["menu", "ff"]
        var l: SkinLayout
        if !wide && !dualScreen {
            guard let g = generate(rightW) else { return nil }
            l = placed(g, at: CGPoint(x: h.maxX, y: safe.top), in: canvas)
            // The picture sits in the middle of its page, at its own shape.
            let pw = leftW - gap, ph = min(height, pw * shape.h / shape.w)
            l.screens = [SkinScreen(index: 0, frame: SkinRect(x: safe.left, y: safe.top + (height - ph) / 2, w: pw, h: ph), source: nil, anchor: pin)]
        } else {
            guard let g = generate(2 * pageW) else { return nil }
            l = placed(g, at: CGPoint(x: safe.left, y: safe.top), in: canvas)
            let shift = canvas.width - safe.right - 2 * pageW - safe.left
            let centre = safe.left + pageW
            for i in l.controls.indices where l.controls[i].frame.cg.midX >= centre { l.controls[i].frame.x += shift }
            // The room above the left side's controls is the picture's.
            let rest = l.controls.filter { !strip.contains($0.id) && $0.frame.cg.midX < h.minX }
            let clusterTop = rest.map(\.frame.y).min() ?? canvas.height - safe.bottom
            let rectTop = safe.top + 56 * u, boxH = clusterTop - 10 - rectTop
            guard boxH > 120 else { return nil }
            let leftBox = SkinRect(x: safe.left, y: rectTop, w: leftW - gap, h: boxH)
            if dualScreen {
                l.screens = [SkinScreen(index: 0, frame: leftBox, source: SkinRect(x: 0, y: 0, w: 1, h: 0.5), anchor: pin),
                             SkinScreen(index: 1, frame: SkinRect(x: h.maxX + gap, y: rectTop, w: rightW - gap, h: boxH), source: SkinRect(x: 0, y: 0.5, w: 1, h: 0.5), anchor: pin)]
            } else {
                l.screens = [SkinScreen(index: 0, frame: leftBox, source: nil, anchor: pin)]
            }
            l.decor = nil   // shell shapes drawn for one wide pad would run across the crease
            for i in l.controls.indices { l.controls[i] = keepClear(l.controls[i], of: h) }
        }
        l.orientation = .landscape
        l.overlayControls = nil
        l.pictureLimit = nil
        l.pinnedPicture = true
        return l
    }

    /// The skin's ordinary layout turned into view points, so single controls can be moved.
    private static func flattened(skin: Skin, canvas: CGSize, safe: SkinInsets) -> SkinLayout? {
        let orientation: SkinOrientation = canvas.width > canvas.height ? .landscape : .portrait
        guard let l = skin.layout(device: min(canvas.width, canvas.height) >= 600 ? .pad : .phone, orientation: orientation),
              l.background.asset == nil else { return nil }
        let g = SkinGeometry(layout: l, container: canvas, safeInsets: safe)
        var out = l
        out.mappingSize = SkinSize(w: canvas.width, h: canvas.height); out.fit = .fullScreen
        out.screens = l.screens.map { var s = $0; s.frame = SkinRect(g.rect($0.frame, anchor: $0.anchor)); s.anchor = pin; return s }
        out.controls = l.controls.map { c in
            var n = c
            n.frame = SkinRect(g.rect(c.frame, anchor: c.anchor)); n.anchor = pin
            n.hitExtend = SkinInsets(top: c.hitExtend.top * g.scale, left: c.hitExtend.left * g.scale, bottom: c.hitExtend.bottom * g.scale, right: c.hitExtend.right * g.scale)
            return n
        }
        out.decor = l.decor?.map { var d = $0; d.frame = SkinRect(g.rect($0.frame, anchor: $0.anchor)); d.anchor = pin; return d }
        out.pictureLimit = l.pictureLimit.map { g.rect(SkinRect(x: 0, y: $0, w: 1, h: 1), anchor: SkinAnchor(h: .center, v: .bottom)).minY }
        return out
    }

    private static func keepClear(_ c: SkinControl, of hinge: CGRect) -> SkinControl {
        guard c.frame.cg.intersects(hinge) else { return c }
        var n = c
        n.frame.x = c.frame.cg.midX < hinge.midX ? hinge.minX - c.frame.w - 4 : hinge.maxX + 4
        return n
    }

    // MARK: half open, game above the fold, pad below

    private static func tabletop(skin: Skin, canvas: CGSize, safe: SkinInsets, hinge: CGRect, dualScreen: Bool) -> SkinLayout? {
        let top = CGRect(x: safe.left, y: safe.top, width: canvas.width - safe.left - safe.right, height: hinge.minY - safe.top)
        let deck = CGRect(x: safe.left, y: hinge.maxY, width: canvas.width - safe.left - safe.right, height: canvas.height - safe.bottom - hinge.maxY)
        guard top.height > 80, deck.height > 160, deck.width > 200 else { return nil }

        var l: SkinLayout
        if skin.origin == .builtIn {
            // Small enough that the highest shoulder row stays under Menu and Fast.
            let u = min(1, max(0.7, (deck.height - 52) / 382))
            guard var generated = BuiltInSkins.layout(skinID: skin.id, width: deck.width, height: deck.height, unit: u, orientation: .portrait) else { return nil }
            lift(&generated, unit: u)
            l = placed(generated, at: deck.origin, in: canvas)
        } else {
            // Another maker's skin: its sideways layout, fitted into the lower half. Art skins stay whole (their buttons are the art).
            guard let own = skin.layout(device: deck.width >= 900 ? .pad : .phone, orientation: .landscape), own.background.asset == nil else { return nil }
            let fitted = SkinEditing.adapt(own, to: SkinSize(w: deck.width, h: deck.height), device: own.device, orientation: .landscape)
            l = placed(fitted, at: deck.origin, in: canvas)
        }
        l.orientation = .portrait
        l.overlayControls = nil
        l.pictureLimit = nil
        l.pinnedPicture = true
        if dualScreen {
            // The two DS screens split at the fold: the top one above it, the touch screen between the thumbs below it.
            // Select and Start leave the middle for the sides, under the D-pad and under the face buttons.
            let dpad = l.controls.first { $0.id == "dpad" }?.frame.cg
            for i in l.controls.indices where abs(l.controls[i].frame.cg.midX - deck.midX) < 120 {
                let f = l.controls[i].frame
                switch l.controls[i].id {
                case "select": l.controls[i].frame.x = (dpad?.midX ?? deck.minX + 96) - f.w / 2
                case "start": l.controls[i].frame.x = deck.maxX - 96 - f.w / 2
                default: break
                }
            }
            let lower = clearColumn(l.controls, in: deck)
            l.screens = [SkinScreen(index: 0, frame: SkinRect(top), source: SkinRect(x: 0, y: 0, w: 1, h: 0.5), anchor: pin),
                         SkinScreen(index: 1, frame: SkinRect(lower), source: SkinRect(x: 0, y: 0.5, w: 1, h: 0.5), anchor: pin)]
        } else {
            l.screens = [SkinScreen(index: 0, frame: SkinRect(top), source: nil, anchor: pin)]
        }
        return l
    }

    /// Controls generated for a tall screen hug the bottom; on the lower half they sit a little higher, where the thumbs are.
    private static func lift(_ l: inout SkinLayout, unit u: Double) {
        let strip: Set<String> = ["menu", "ff"]
        guard let highest = l.controls.filter({ !strip.contains($0.id) }).map(\.frame.y).min() else { return }
        let free = highest - 56 * u
        guard free > 0 else { return }
        let by = free * 0.45
        for i in l.controls.indices where !strip.contains(l.controls[i].id) { l.controls[i].frame.y -= by }
        if let d = l.decor { l.decor = d.map { var s = $0; s.frame.y -= by; if s.frame.y + s.frame.h > l.mappingSize.h - by - 20 * u && s.shape == .rect { s.frame.h += by }; return s } }
    }

    /// The largest 4:3 box in the middle of the deck that no control touches. Select and Start move out of its way first.
    static func clearColumn(_ controls: [SkinControl], in deck: CGRect) -> CGRect {
        var left = deck.minX, right = deck.maxX
        for c in controls {
            let f = c.frame.cg
            if f.midX < deck.midX - 40 { left = max(left, f.maxX) } else if f.midX > deck.midX + 40 { right = min(right, f.minX) }
        }
        // Symmetric about the middle, so the touch screen lines up under the top one.
        let half = max(40, min(deck.midX - left, right - deck.midX) - 8)
        var w = half * 2, h = w * 0.75
        if h > deck.height - 12 { h = deck.height - 12; w = h / 0.75 }
        return CGRect(x: deck.midX - w / 2, y: deck.midY - h / 2, width: w, height: h)
    }

    // MARK: shared

    private static let pin = SkinAnchor(h: .leading, v: .top)

    /// Move a layout generated at its own size to `origin` inside the whole canvas.
    private static func placed(_ l: SkinLayout, at origin: CGPoint, in canvas: CGSize) -> SkinLayout {
        var out = l
        out.mappingSize = SkinSize(w: canvas.width, h: canvas.height); out.fit = .fullScreen
        out.screens = l.screens.map { var s = $0; s.frame.x += origin.x; s.frame.y += origin.y; s.anchor = pin; return s }
        out.controls = l.controls.map { var c = $0; c.frame.x += origin.x; c.frame.y += origin.y; c.anchor = pin; return c }
        out.decor = l.decor?.map { var d = $0; d.frame.x += origin.x; d.frame.y += origin.y; d.anchor = pin; return d }
        out.pictureLimit = l.pictureLimit.map { $0 + origin.y }
        return out
    }
}

/// Whether the library has room for a sidebar beside the games.
enum LibraryRoom {
    static func usesSidebar(_ size: CGSize, regularWidth: Bool) -> Bool {
        if size.width >= 700 { return true }
        // An unfolded iPhone Duo held upright is wide enough to count as regular, but a sidebar would leave the games a
        // phone's width: the shelves take the whole screen and the filters stay as chips.
        if size.width > 0, SkinArranger.isCompactSquare(size) { return false }
        return regularWidth
    }
}
