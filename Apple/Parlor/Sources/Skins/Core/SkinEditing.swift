// SPDX-License-Identifier: AGPL-3.0-or-later
import CoreGraphics
import Foundation

/// Bounded undo/redo of whole values. The skin maker snapshots the skin before every edit.
struct UndoStack<T> {
    private(set) var past: [T] = []
    private(set) var future: [T] = []
    var limit = 100
    var canUndo: Bool { !past.isEmpty }
    var canRedo: Bool { !future.isEmpty }
    mutating func record(_ value: T) { past.append(value); if past.count > limit { past.removeFirst() }; future.removeAll() }
    mutating func undo(current: T) -> T? { guard let p = past.popLast() else { return nil }; future.append(current); return p }
    mutating func redo(current: T) -> T? { guard let f = future.popLast() else { return nil }; past.append(current); return f }
}

/// A control the maker can add. Everything maps onto the existing skin format.
struct ControlPreset: Identifiable, Equatable {
    enum Group: String, CaseIterable { case pad = "Pad", shoulders = "Shoulders", system = "Start and menu", sticks = "Sticks", hotkeys = "Hotkeys" }
    let id: String
    let title: String
    let group: Group
    let kind: ControlKind
    let inputs: [SkinInput]
    let shape: ControlShape
    let size: SkinSize
    let label: String?

    private static func b(_ id: String, _ pad: PadID, _ g: Group = .pad, label: String? = nil, shape: ControlShape = .circle, w: Double = 70, h: Double = 70) -> ControlPreset {
        .init(id: id, title: pad.title, group: g, kind: .button, inputs: [.pad(pad)], shape: shape, size: SkinSize(w: w, h: h), label: label ?? pad.title)
    }
    private static func hk(_ a: HotkeyAction, _ label: String) -> ControlPreset {
        .init(id: a.rawValue, title: a.title, group: .hotkeys, kind: .button, inputs: [.action(a)], shape: .capsule, size: SkinSize(w: 76, h: 34), label: label)
    }
    static let all: [ControlPreset] = [
        .init(id: "dpad", title: "D-pad", group: .pad, kind: .dpad, inputs: [], shape: .rect, size: SkinSize(w: 140, h: 140), label: nil),
        b("a", .a), b("b", .b), b("x", .x), b("y", .y),
        b("l", .l, .shoulders, shape: .capsule, w: 120, h: 44), b("r", .r, .shoulders, shape: .capsule, w: 120, h: 44),
        b("l2", .l2, .shoulders, shape: .capsule, w: 120, h: 44), b("r2", .r2, .shoulders, shape: .capsule, w: 120, h: 44),
        b("start", .start, .system, shape: .capsule, w: 84, h: 34), b("select", .select, .system, shape: .capsule, w: 84, h: 34),
        hk(.menu, "Menu"),
        .init(id: "lstick", title: "Left stick", group: .sticks, kind: .stick, inputs: [], shape: .circle, size: SkinSize(w: 96, h: 96), label: nil),
        .init(id: "rstick", title: "Right stick", group: .sticks, kind: .stick, inputs: [], shape: .circle, size: SkinSize(w: 96, h: 96), label: nil),
        hk(.saveState, "Save"), hk(.loadState, "Load"), hk(.fastForwardToggle, "Fast"), hk(.fastForward, "Hold fast"), hk(.rewind, "Rewind"), hk(.jumpBack, "Back"),
        hk(.nextSlot, "Slot +"), hk(.previousSlot, "Slot -"),
    ]
}

enum SkinEditing {
    struct Guide: Equatable { enum Axis { case vertical, horizontal }; var axis: Axis; var position: Double }
    struct Warning: Equatable, Identifiable {
        enum Kind: String { case smallTarget, lowContrast, overlap, outside }
        var controlID: String; var kind: Kind; var message: String
        var id: String { "\(controlID).\(kind.rawValue)" }
    }

    static let minTarget = 44.0   // mapping units are ~points at 1x; Apple's minimum comfortable touch size
    static let minSize = 20.0

    // MARK: Ids and adding

    static func uniqueID(_ base: String, in layout: SkinLayout) -> String {
        let used = Set(layout.controls.map(\.id))
        if !used.contains(base) { return base }
        let stem = String(base.reversed().drop(while: \.isNumber).reversed())
        let root = stem.isEmpty ? base : stem
        var n = 2; while used.contains("\(root)\(n)") { n += 1 }
        return "\(root)\(n)"
    }

    /// Where leftover space goes: bottom-heavy portrait controls hug the bottom, landscape ones the nearest side.
    static func autoAnchor(_ f: SkinRect, mapping: SkinSize, orientation: SkinOrientation) -> SkinAnchor {
        let cx = (f.x + f.w / 2) / mapping.w, cy = (f.y + f.h / 2) / mapping.h
        if orientation == .portrait { return SkinAnchor(h: .center, v: cy < 0.4 ? .top : cy > 0.6 ? .bottom : .center) }
        return SkinAnchor(h: cx < 0.35 ? .leading : cx > 0.65 ? .trailing : .center, v: .center)
    }

    /// The look new controls inherit: the first button's style (so additions match the skin).
    static func houseStyle(_ layout: SkinLayout) -> ControlStyle {
        var s = layout.controls.first { $0.kind == .button }?.style ?? ControlStyle()
        s.label = nil; s.hidden = false
        return s
    }

    @discardableResult
    static func add(_ p: ControlPreset, to layout: inout SkinLayout) -> String {
        let id = uniqueID(p.id, in: layout)
        let m = layout.mappingSize
        var f = SkinRect(x: m.w / 2 - p.size.w / 2, y: m.h * 0.7 - p.size.h / 2, w: p.size.w, h: p.size.h)
        // Nudge off anything already there so a new control is never hidden under another.
        while layout.controls.contains(where: { abs($0.frame.x - f.x) < 4 && abs($0.frame.y - f.y) < 4 }) { f.x += 18; f.y += 18 }
        var style = houseStyle(layout); style.label = p.label
        let e = p.kind == .button ? 8.0 : 12.0
        layout.controls.append(SkinControl(id: id, kind: p.kind, inputs: p.inputs, frame: f, shape: p.shape,
                                           hitExtend: SkinInsets(top: e, left: e, bottom: e, right: e), style: style,
                                           haptic: p.kind == .stick ? .soft : p.kind == .dpad ? .rigid : .light,
                                           anchor: autoAnchor(f, mapping: m, orientation: layout.orientation),
                                           mapsToDpad: p.id == "lstick", rightStick: p.id == "rstick"))
        return id
    }

    @discardableResult
    static func duplicate(_ id: String, in layout: inout SkinLayout) -> String? {
        guard let c = layout.controls.first(where: { $0.id == id }) else { return nil }
        var n = c
        n.id = uniqueID(id, in: layout)
        n.frame.x += 16; n.frame.y += 16
        layout.controls.append(n)
        return n.id
    }

    // MARK: Geometry

    static func clamp(_ f: SkinRect, to m: SkinSize) -> SkinRect {
        var r = f
        r.w = min(max(r.w, minSize), m.w); r.h = min(max(r.h, minSize), m.h)
        r.x = min(max(r.x, 0), m.w - r.w); r.y = min(max(r.y, 0), m.h - r.h)
        return r
    }

    static func snap(_ v: Double, grid: Double) -> Double { grid > 0 ? (v / grid).rounded() * grid : v }

    /// Move `f` towards `proposed` (its new top-left), snapping edges and centres to the canvas edges, canvas centre
    /// and other controls when within `threshold`; otherwise to the grid. Returns the new frame and the guides to show.
    static func move(_ f: SkinRect, to proposed: CGPoint, others: [SkinRect], mapping m: SkinSize, grid: Double, threshold: Double) -> (SkinRect, [Guide]) {
        var r = f; r.x = proposed.x; r.y = proposed.y
        var guides: [Guide] = []
        func fit(origin: Double, size: Double, targets: [Double]) -> (Double, Double)? {
            var best: (Double, Double)?   // (delta, guide position)
            for edge in [0.0, size / 2, size] {
                for t in targets {
                    let d = t - (origin + edge)
                    if abs(d) <= threshold, best == nil || abs(d) < abs(best!.0) { best = (d, t) }
                }
            }
            return best
        }
        let xs: [Double] = [0, m.w / 2, m.w] + others.flatMap { (o: SkinRect) -> [Double] in [o.x, o.x + o.w / 2, o.x + o.w] }
        let ys: [Double] = [0, m.h / 2, m.h] + others.flatMap { (o: SkinRect) -> [Double] in [o.y, o.y + o.h / 2, o.y + o.h] }
        if let (d, g) = fit(origin: r.x, size: r.w, targets: xs) { r.x += d; guides.append(Guide(axis: .vertical, position: g)) }
        else if grid > 0 { r.x = snap(r.x, grid: grid) }
        if let (d, g) = fit(origin: r.y, size: r.h, targets: ys) { r.y += d; guides.append(Guide(axis: .horizontal, position: g)) }
        else if grid > 0 { r.y = snap(r.y, grid: grid) }
        return (clamp(r, to: m), guides)
    }

    /// New frame when the bottom-right handle is dragged to `corner`. Square shapes stay square.
    static func resize(_ f: SkinRect, corner: CGPoint, square: Bool, mapping m: SkinSize, grid: Double) -> SkinRect {
        let maxW = max(minSize, m.w - f.x), maxH = max(minSize, m.h - f.y)
        var w = max(minSize, corner.x - f.x), h = max(minSize, corner.y - f.y)
        if grid > 0 { w = max(minSize, snap(w, grid: grid)); h = max(minSize, snap(h, grid: grid)) }
        if square { let s = min(max(w, h), maxW, maxH); w = s; h = s }
        return SkinRect(x: f.x, y: f.y, w: min(w, maxW), h: min(h, maxH))
    }

    /// Re-fit a layout to another mapping size (for example phone portrait to iPad portrait).
    static func adapt(_ l: SkinLayout, to size: SkinSize, device: SkinDevice, orientation: SkinOrientation) -> SkinLayout {
        var out = l
        let sx = size.w / l.mappingSize.w, sy = size.h / l.mappingSize.h, su = min(sx, sy)
        func f(_ r: SkinRect) -> SkinRect {
            let w = r.w * su, h = r.h * su
            let cx = (r.x + r.w / 2) * sx, cy = (r.y + r.h / 2) * sy
            return clamp(SkinRect(x: cx - w / 2, y: cy - h / 2, w: w, h: h), to: size)
        }
        out.device = device; out.orientation = orientation; out.mappingSize = size
        out.screens = l.screens.map { var s = $0; s.frame = f($0.frame); s.anchor = autoAnchor(s.frame, mapping: size, orientation: orientation); return s }
        out.controls = l.controls.map { var c = $0; c.frame = f($0.frame); c.anchor = autoAnchor(c.frame, mapping: size, orientation: orientation); return c }
        // Shell shapes follow the same scaling; a picture limit means nothing on another canvas.
        out.decor = l.decor?.map { var d = $0; d.frame = f($0.frame); d.anchor = autoAnchor(d.frame, mapping: size, orientation: orientation); return d }
        out.pictureLimit = nil
        return out
    }

    // MARK: Accessibility audit

    /// WCAG contrast ratio of `fg` over `bg` (both composited onto `backdrop` when translucent).
    static func contrast(_ fg: RGBA, _ bg: RGBA, backdrop: RGBA) -> Double {
        func over(_ top: RGBA, _ under: RGBA) -> RGBA {
            RGBA(r: top.r * top.a + under.r * (1 - top.a), g: top.g * top.a + under.g * (1 - top.a), b: top.b * top.a + under.b * (1 - top.a))
        }
        func lum(_ c: RGBA) -> Double {
            func ch(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b)
        }
        let base = over(bg, backdrop), text = over(fg, base)
        let a = lum(text), b = lum(base)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    static func audit(_ l: SkinLayout) -> [Warning] {
        var out: [Warning] = []
        let bounds = CGRect(x: 0, y: 0, width: l.mappingSize.w, height: l.mappingSize.h)
        let backdrop = RGBA(hex: l.background.color) ?? RGBA(r: 0, g: 0, b: 0)
        func hit(_ c: SkinControl) -> CGRect {
            CGRect(x: c.frame.x - c.hitExtend.left, y: c.frame.y - c.hitExtend.top,
                   width: c.frame.w + c.hitExtend.left + c.hitExtend.right, height: c.frame.h + c.hitExtend.top + c.hitExtend.bottom)
        }
        for c in l.controls {
            let h = hit(c)
            if min(h.width, h.height) < minTarget {
                out.append(Warning(controlID: c.id, kind: .smallTarget, message: "Touch area is \(Int(min(h.width, h.height))) wide; at least \(Int(minTarget)) is comfortable."))
            }
            if !bounds.insetBy(dx: -1, dy: -1).contains(c.frame.cg) {
                out.append(Warning(controlID: c.id, kind: .outside, message: "Sits partly outside the screen area."))
            }
            if let label = c.style.label, !label.isEmpty, !c.style.hidden, c.kind == .button,
               let fg = RGBA(hex: c.style.text), let bg = RGBA(hex: c.style.fill) {
                let r = contrast(fg, bg, backdrop: backdrop)
                if r < 3 { out.append(Warning(controlID: c.id, kind: .lowContrast, message: String(format: "Label contrast is %.1f:1; 3:1 is the minimum.", r))) }
            }
        }
        for (i, a) in l.controls.enumerated() {
            for b in l.controls[(i + 1)...] where a.kind != .stick && b.kind != .stick {
                let ra = a.frame.cg, rb = b.frame.cg
                let inter = ra.intersection(rb)
                if !inter.isNull, inter.width * inter.height > 0.3 * min(ra.width * ra.height, rb.width * rb.height) {
                    out.append(Warning(controlID: a.id, kind: .overlap, message: "Overlaps \(b.id); presses may land on the wrong one."))
                }
            }
        }
        return out
    }
}
