// SPDX-License-Identifier: AGPL-3.0-or-later
import CoreGraphics
import Foundation

/// Touch tuning after merging global, per-system and per-game overrides.
struct TouchSettings: Codable, Equatable, Sendable {
    var opacity = 0.85
    var scale = 1.0
    var haptics = true
    var hapticStrength = 0.7
    /// Fraction of a D-pad/stick radius that registers nothing.
    var deadZone = 0.18
    /// A finger that slides from one button onto another presses the new one.
    var slide = true
    /// While a controller is connected, hide the on-screen controls it can replace and give the picture the screen.
    var hideWithController = true
}

/// Sparse overrides; nil means "inherit".
struct TouchOverrides: Codable, Equatable, Sendable {
    var opacity: Double?
    var scale: Double?
    var haptics: Bool?
    var hapticStrength: Double?
    var deadZone: Double?
    var slide: Bool?
    var hideWithController: Bool?
    var skinID: String?

    func applying(to base: TouchSettings) -> TouchSettings {
        var s = base
        if let v = opacity { s.opacity = v }
        if let v = scale { s.scale = v }
        if let v = haptics { s.haptics = v }
        if let v = hapticStrength { s.hapticStrength = v }
        if let v = deadZone { s.deadZone = v }
        if let v = slide { s.slide = v }
        if let v = hideWithController { s.hideWithController = v }
        return s
    }

    /// game > system > global > built-in defaults.
    static func resolve(global: TouchOverrides?, system: TouchOverrides?, game: TouchOverrides?) -> (settings: TouchSettings, skinID: String?) {
        var s = TouchSettings()
        var skin: String?
        for o in [global, system, game].compactMap({ $0 }) {
            s = o.applying(to: s)
            if let id = o.skinID { skin = id }
        }
        return (s, skin)
    }
}

/// Result of routing the current set of touches.
struct TouchOutput: Equatable, Sendable {
    var mask: UInt16 = 0
    var actions: Set<HotkeyAction> = []
    var lx: Int16 = 0, ly: Int16 = 0, rx: Int16 = 0, ry: Int16 = 0
    /// Indices (into the resolved control array) currently pressed, for drawing.
    var pressedControls: Set<Int> = []
    /// Per-stick knob offsets in the stick's unit circle, keyed by control index.
    var stickOffsets: [Int: CGPoint] = [:]
}

/// Multi-touch hit testing with sliding, dead zones and captured sticks. Pure logic, no UIKit.
final class TouchRouter {
    private(set) var controls: [SkinLayout.ResolvedControl] = []
    var settings = TouchSettings()
    /// touch id -> control index it is captured by (sticks always capture; others only when sliding is off).
    private var captured: [Int: Int] = [:]
    private var known: Set<Int> = []

    func setControls(_ c: [SkinLayout.ResolvedControl]) { controls = c; releaseAll() }

    /// Forget every finger: the next `update` starts from nothing, so nothing can stay captured or pressed.
    func releaseAll() { captured.removeAll(); known.removeAll() }

    /// Control whose hit area contains the point. Overlaps resolve to the nearest centre.
    func control(at p: CGPoint) -> Int? {
        var best: (Int, CGFloat)?
        for c in controls where Self.contains(c.hitFrame, shape: c.control.shape, Self.unrotate(p, c), isDpad: c.control.kind != .button) {
            let d = hypot(p.x - c.frame.midX, p.y - c.frame.midY)
            if best == nil || d < best!.1 { best = (c.index, d) }
        }
        return best?.0
    }

    /// The point as the control sees it: rotated back by the control's angle about its centre.
    static func unrotate(_ p: CGPoint, _ c: SkinLayout.ResolvedControl) -> CGPoint {
        guard let deg = c.control.angle, deg != 0 else { return p }
        let a = -deg * .pi / 180, dx = p.x - c.frame.midX, dy = p.y - c.frame.midY
        return CGPoint(x: c.frame.midX + dx * cos(a) - dy * sin(a), y: c.frame.midY + dx * sin(a) + dy * cos(a))
    }

    static func contains(_ r: CGRect, shape: ControlShape, _ p: CGPoint, isDpad: Bool = false) -> Bool {
        guard r.contains(p) else { return false }
        switch shape {
        case .rect, .roundRect: return true
        case .circle:
            let rx = r.width / 2, ry = r.height / 2
            let dx = (p.x - r.midX) / rx, dy = (p.y - r.midY) / ry
            return dx * dx + dy * dy <= 1
        case .capsule:
            let rad = min(r.width, r.height) / 2
            let inner = r.insetBy(dx: rad, dy: 0)
            if r.width >= r.height {
                if p.x >= inner.minX && p.x <= inner.maxX { return true }
                let cx = p.x < inner.minX ? inner.minX : inner.maxX
                return hypot(p.x - cx, p.y - r.midY) <= rad
            } else {
                let innerV = r.insetBy(dx: 0, dy: rad)
                if p.y >= innerV.minY && p.y <= innerV.maxY { return true }
                let cy = p.y < innerV.minY ? innerV.minY : innerV.maxY
                return hypot(p.x - r.midX, p.y - cy) <= rad
            }
        }
    }

    /// Feed the full current set of touches (id -> location). Ended touches are simply absent.
    func update(touches: [Int: CGPoint]) -> TouchOutput {
        for id in known.subtracting(touches.keys) { captured[id] = nil }
        let began = Set(touches.keys).subtracting(known)
        known = Set(touches.keys)
        for id in began {
            guard let p = touches[id], let ci = control(at: p) else { continue }
            if controls[ci].control.kind == .stick || !settings.slide { captured[id] = ci }
        }
        var out = TouchOutput()
        for (id, p) in touches {
            let ci = captured[id] ?? control(at: p)
            guard let ci else { continue }
            // A touch captured by a button that has since slid off simply releases it (no re-press elsewhere).
            let c = controls[ci]
            switch c.control.kind {
            case .button:
                if captured[id] != nil, !Self.contains(c.hitFrame, shape: c.control.shape, Self.unrotate(p, c)) { continue }
                press(c.control.inputs, into: &out); out.pressedControls.insert(ci)
            case .dpad:
                if captured[id] != nil, !c.hitFrame.insetBy(dx: -c.hitFrame.width * 0.5, dy: -c.hitFrame.height * 0.5).contains(p) { continue }
                let dirs = Self.dpadDirections(at: p, in: c.frame, deadZone: settings.deadZone)
                for d in dirs { out.mask |= d.bit }
                if !dirs.isEmpty { out.pressedControls.insert(ci) }
            case .stick:
                var v = Self.stickVector(at: p, in: c.frame, deadZone: settings.deadZone)
                if c.control.digital == true {   // C buttons: eight directions, all the way
                    let dirs = Self.dpadDirections(at: p, in: c.frame, deadZone: settings.deadZone)
                    v = (dirs.contains(.right) ? 1 : dirs.contains(.left) ? -1 : 0, dirs.contains(.down) ? 1 : dirs.contains(.up) ? -1 : 0)
                }
                out.stickOffsets[ci] = CGPoint(x: v.x, y: v.y)
                let ax = Int16(max(-1, min(1, v.x)) * 32767), ay = Int16(max(-1, min(1, v.y)) * 32767)
                if c.control.rightStick { out.rx = ax; out.ry = ay } else { out.lx = ax; out.ly = ay }
                if c.control.mapsToDpad {
                    if v.x > 0.5 { out.mask |= PadID.right.bit } else if v.x < -0.5 { out.mask |= PadID.left.bit }
                    if v.y > 0.5 { out.mask |= PadID.down.bit } else if v.y < -0.5 { out.mask |= PadID.up.bit }
                }
                if v.x != 0 || v.y != 0 { out.pressedControls.insert(ci) }
            }
        }
        return out
    }

    private func press(_ inputs: [SkinInput], into out: inout TouchOutput) {
        for i in inputs {
            switch i { case .pad(let p): out.mask |= p.bit; case .action(let a): out.actions.insert(a) }
        }
    }

    /// 8-way D-pad direction from a point; the centre dead zone registers nothing.
    static func dpadDirections(at p: CGPoint, in f: CGRect, deadZone: Double) -> [PadID] {
        let dx = (p.x - f.midX) / (f.width / 2), dy = (p.y - f.midY) / (f.height / 2)
        let r = hypot(dx, dy)
        if r < deadZone { return [] }
        let angle = atan2(dy, dx) // 0 = right, +y = down
        var out: [PadID] = []
        // Each axis engages when the angle is within 67.5° of that axis, giving diagonals in the corners.
        let c = cos(angle), s = sin(angle)
        if c > 0.38 { out.append(.right) } else if c < -0.38 { out.append(.left) }
        if s > 0.38 { out.append(.down) } else if s < -0.38 { out.append(.up) }
        return out
    }

    /// Stick deflection in -1...1 per axis (y positive = down) with the dead zone rescaled out.
    static func stickVector(at p: CGPoint, in f: CGRect, deadZone: Double) -> (x: Double, y: Double) {
        let rad = min(f.width, f.height) / 2
        guard rad > 0 else { return (0, 0) }
        var dx = Double(p.x - f.midX) / Double(rad), dy = Double(p.y - f.midY) / Double(rad)
        let m = hypot(dx, dy)
        if m > 1 { dx /= m; dy /= m }
        let mag = min(m, 1)
        if mag <= deadZone { return (0, 0) }
        let scaled = (mag - deadZone) / (1 - deadZone)
        let k = m > 0 ? scaled / mag : 0
        return (dx * k, dy * k)
    }
}

/// Tracks which touches are down and gives each a stable id for `TouchRouter`. Pure logic (no UIKit) so release behaviour is testable:
/// a touch that has ended, was cancelled, or can no longer report a location is never reported as down.
struct TouchTracker<Key: Hashable> {
    private var ids: [Key: Int] = [:]
    private var next = 1

    var isEmpty: Bool { ids.isEmpty }
    var count: Int { ids.count }

    mutating func begin(_ keys: some Sequence<Key>) { for k in keys where ids[k] == nil { ids[k] = next; next += 1 } }
    mutating func end(_ keys: some Sequence<Key>) { for k in keys { ids[k] = nil } }
    /// Forget everything (app resigned, view left the window, layout changed, menu opened).
    mutating func reset() { ids.removeAll() }

    /// Current positions by id. `location` returns nil for a touch that is no longer down; it is dropped for good.
    mutating func snapshot(location: (Key) -> CGPoint?) -> [Int: CGPoint] {
        var out: [Int: CGPoint] = [:]
        for (k, id) in ids {
            if let p = location(k) { out[id] = p } else { ids[k] = nil }
        }
        return out
    }
}
