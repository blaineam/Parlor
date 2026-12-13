// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Layout generation for the built-in skins: one `Spec` per button family, drawn the same way in all four layouts
/// (phone/pad x portrait/landscape). Plain geometry and neutral labels only; no console marks.
extension BuiltInSkins {
    static func skin(palette p: Palette, family f: Family) -> Skin {
        let layouts = [
            portrait(p, f, W: 390, H: 844, u: 1, device: .phone),
            landscape(p, f, W: 844, H: 390, u: 1, device: .phone),
            portrait(p, f, W: 744, H: 1133, u: 1.5, device: .pad),
            landscape(p, f, W: 1133, H: 744, u: 1.5, device: .pad),
        ]
        return Skin(id: "\(p.idPrefix).\(p.key).\(f.rawValue)", name: p.name + f.suffix, author: "Parlor", systems: f.systems, translucent: true, layouts: layouts, origin: .builtIn)
    }

    /// Any built-in skin generated at a given size (foldables use the room they really have).
    static func layout(skinID: String, width: Double, height: Double, unit: Double, orientation: SkinOrientation, thumbLine: Double = 0.5) -> SkinLayout? {
        let device: SkinDevice = min(width, height) >= 600 ? .pad : .phone
        if let c = Classic.allCases.first(where: { $0.id == skinID }) {
            return classicLayout(c, W: width, H: height, u: unit, device: device, orientation: orientation, thumbLine: thumbLine)
        }
        for p in palettes + clubPalettes {
            for f in Family.allCases where "\(p.idPrefix).\(p.key).\(f.rawValue)" == skinID {
                return orientation == .portrait ? portrait(p, f, W: width, H: height, u: unit, device: device)
                    : landscape(p, f, W: width, H: height, u: unit, device: device, thumbLine: thumbLine)
            }
        }
        return nil
    }

    // MARK: Controls

    static func style(_ p: Palette, _ label: String?, fill: String? = nil) -> ControlStyle {
        ControlStyle(label: label, fill: fill ?? p.body, pressedFill: p.pressed, stroke: p.stroke, text: p.text)
    }

    static func circle(_ id: String, _ input: PadID, cx: Double, cy: Double, d: Double, label: String, p: Palette, anchor: SkinAnchor) -> SkinControl {
        SkinControl(id: id, kind: .button, inputs: [.pad(input)], frame: SkinRect(x: cx - d / 2, y: cy - d / 2, w: d, h: d), shape: .circle,
                    hitExtend: SkinInsets(top: d * 0.1, left: d * 0.1, bottom: d * 0.1, right: d * 0.1), style: style(p, label), haptic: .light, anchor: anchor)
    }
    static func pill(_ id: String, _ input: SkinInput, x: Double, y: Double, w: Double, h: Double, label: String, p: Palette, anchor: SkinAnchor, haptic: HapticStyle = .light) -> SkinControl {
        SkinControl(id: id, kind: .button, inputs: [input], frame: SkinRect(x: x, y: y, w: w, h: h), shape: .capsule,
                    hitExtend: SkinInsets(top: 8, left: 8, bottom: 8, right: 8), style: style(p, label), haptic: haptic, anchor: anchor)
    }
    static func dpad(x: Double, y: Double, d: Double, p: Palette, anchor: SkinAnchor) -> SkinControl {
        SkinControl(id: "dpad", kind: .dpad, frame: SkinRect(x: x, y: y, w: d, h: d), shape: .rect,
                    hitExtend: SkinInsets(top: 12, left: 12, bottom: 12, right: 12), style: style(p, nil), haptic: .rigid, anchor: anchor)
    }
    static func stick(_ id: String, right: Bool, label: String?, mapsToDpad: Bool, cx: Double, cy: Double, d: Double, p: Palette, anchor: SkinAnchor) -> SkinControl {
        SkinControl(id: id, kind: .stick, frame: SkinRect(x: cx - d / 2, y: cy - d / 2, w: d, h: d), shape: .circle,
                    hitExtend: SkinInsets(top: 10, left: 10, bottom: 10, right: 10), style: style(p, label), haptic: .soft, anchor: anchor, mapsToDpad: mapsToDpad, rightStick: right)
    }

    // MARK: What each family puts on screen

    /// A round face button, placed relative to the face cluster's centre (units, scaled by `u`).
    struct Face { let id: String, pad: PadID, label: String, dx: Double, dy: Double, d: Double }
    struct Shoulder { let id: String, pad: PadID, label: String, right: Bool }

    struct Spec {
        var aspect = 4.0 / 3.0
        /// Row nearest the face buttons (L R) and the row above it (L2 R2, Z).
        var rowA: [Shoulder] = []
        var rowB: [Shoulder] = []
        var face: [Face] = []
        var select: String? = "Select"
        var start: String? = "Start"
        /// Stick band: analog sticks sit under the D-pad and the face buttons.
        var leftStick = false, rightStick = false
        var rightStickLabel: String?
        var sticksMapToDpad = true
        var dpadSize = 150.0
        /// A single tall screen (two stacked screens in one picture).
        var tall = false
        var sticksBand: Bool { leftStick || rightStick }
    }

    static func spec(_ f: Family) -> Spec {
        let lr = [Shoulder(id: "l", pad: .l, label: "L", right: false), Shoulder(id: "r", pad: .r, label: "R", right: true)]
        let lr2 = [Shoulder(id: "l2", pad: .l2, label: "L2", right: false), Shoulder(id: "r2", pad: .r2, label: "R2", right: true)]
        func two(_ bl: String, _ al: String) -> [Face] {
            [Face(id: "b", pad: .b, label: bl, dx: -46, dy: 26, d: 70), Face(id: "a", pad: .a, label: al, dx: 40, dy: -22, d: 70)]
        }
        func diamond(_ n: [String], d: Double, r: Double) -> [Face] {   // top, bottom, left, right
            [Face(id: "x", pad: .x, label: n[0], dx: 0, dy: -r, d: d), Face(id: "b", pad: .b, label: n[1], dx: 0, dy: r, d: d),
             Face(id: "y", pad: .y, label: n[2], dx: -r, dy: 0, d: d), Face(id: "a", pad: .a, label: n[3], dx: r, dy: 0, d: d)]
        }
        var s = Spec()
        switch f {
        case .twoButton: s.face = two("B", "A")
        case .shoulders: s.face = two("B", "A"); s.rowA = lr
        case .fourButton: s.rowA = lr; s.face = diamond(["X", "B", "Y", "A"], d: 62, r: 50)
        case .dualStick:
            s.rowA = lr; s.rowB = lr2; s.leftStick = true; s.rightStick = true
            s.face = diamond(["△", "✕", "□", "○"], d: 54, r: 44); s.dpadSize = 120
        case .keypad:
            // The 16-key hex pad over a RetroPad: the D-pad is 5/7/8/9, Start 1, Select 3, the four shoulders 4, A, B, D and the faces the rest.
            s.rowA = [Shoulder(id: "l", pad: .l, label: "4", right: false), Shoulder(id: "r", pad: .r, label: "A", right: true)]
            s.rowB = [Shoulder(id: "l2", pad: .l2, label: "B", right: false), Shoulder(id: "r2", pad: .r2, label: "D", right: true)]
            s.face = [Face(id: "y", pad: .y, label: "2", dx: -54, dy: -34, d: 50), Face(id: "x", pad: .x, label: "C", dx: 0, dy: -34, d: 50), Face(id: "l3", pad: .l3, label: "E", dx: 54, dy: -34, d: 50),
                      Face(id: "b", pad: .b, label: "0", dx: -54, dy: 24, d: 50), Face(id: "a", pad: .a, label: "6", dx: 0, dy: 24, d: 50), Face(id: "r3", pad: .r3, label: "F", dx: 54, dy: 24, d: 50)]
            s.select = "3"; s.start = "1"
        case .ngp:
            // Two buttons and an Option button; the stick is the D-pad.
            s.face = two("B", "A"); s.select = nil; s.start = "Option"; s.aspect = 160.0 / 152.0
        case .wswan:
            // The core has one D-pad that works as the X or the Y cross, whichever way the game is held; Select turns the picture.
            s.face = two("B", "A"); s.select = "Turn"; s.aspect = 224.0 / 144.0
        case .vb:
            // Left D-pad is the D-pad; the right D-pad is the four small keys above the A and B buttons.
            s.rowA = lr; s.aspect = 384.0 / 224.0
            s.face = [Face(id: "b", pad: .b, label: "B", dx: -6, dy: 46, d: 54), Face(id: "a", pad: .a, label: "A", dx: 46, dy: 16, d: 54),
                      Face(id: "l2", pad: .l2, label: "▲", dx: -6, dy: -62, d: 32), Face(id: "l3", pad: .l3, label: "▼", dx: -6, dy: -6, d: 32),
                      Face(id: "r2", pad: .r2, label: "◀", dx: -40, dy: -34, d: 32), Face(id: "r3", pad: .r3, label: "▶", dx: 28, dy: -34, d: 32)]
        case .pokemini:
            s.face = two("B", "A"); s.select = "Power"; s.start = nil; s.aspect = 1.5
            s.rowA = [Shoulder(id: "l", pad: .l, label: "Shake", right: false), Shoulder(id: "r", pad: .r, label: "C", right: true)]
        case .jaguar:
            // The three lettered buttons in a slanted column; the numbered keys are four shoulder keys (1 to 4).
            s.face = [Face(id: "y", pad: .y, label: "C", dx: 30, dy: -52, d: 52), Face(id: "b", pad: .b, label: "B", dx: 0, dy: 2, d: 52), Face(id: "a", pad: .a, label: "A", dx: -30, dy: 56, d: 52)]
            s.rowA = [Shoulder(id: "l", pad: .l, label: "1", right: false), Shoulder(id: "r", pad: .r, label: "2", right: true)]
            s.rowB = [Shoulder(id: "l2", pad: .l2, label: "3", right: false), Shoulder(id: "r2", pad: .r2, label: "4", right: true)]
            s.select = "Pause"; s.start = "Option"
        case .flash:
            // A keyboard on a pad: the D-pad is the arrow keys, the four faces are the keys Flash games ask for most (Space, X, Z, C),
            // Select is Esc and Start is Enter. L turns the stick and D-pad into a mouse pointer and R clicks, for point-and-click games.
            s.aspect = 550.0 / 400.0
            s.rowA = [Shoulder(id: "l", pad: .l, label: "Cursor", right: false), Shoulder(id: "r", pad: .r, label: "Click", right: true)]
            s.face = [Face(id: "x", pad: .x, label: "Z", dx: 0, dy: -52, d: 58), Face(id: "b", pad: .b, label: "X", dx: 0, dy: 52, d: 58),
                      Face(id: "y", pad: .y, label: "C", dx: -52, dy: 0, d: 58), Face(id: "a", pad: .a, label: "Spc", dx: 52, dy: 0, d: 66)]
            s.select = "Esc"; s.start = "Enter"
        case .pce: s.face = two("Ⅱ", "Ⅰ"); s.start = "Run"   // the pad has II left, I right; RetroPad A is button I
        case .master: s.face = two("1", "2"); s.select = nil
        case .atari7800: s.face = two("1", "2"); s.start = "Pause"
        case .atari2600:
            s.face = [Face(id: "b", pad: .b, label: "Fire", dx: 0, dy: 0, d: 96)]
            s.start = "Reset"
        case .lynx:
            s.face = two("B", "A")
            s.rowA = [Shoulder(id: "l", pad: .l, label: "Opt 1", right: false), Shoulder(id: "r", pad: .r, label: "Opt 2", right: true)]
            s.select = nil; s.start = "Pause"; s.aspect = 1.6
        case .genesis6:
            s.face = [Face(id: "l", pad: .l, label: "X", dx: -54, dy: -34, d: 50), Face(id: "x", pad: .x, label: "Y", dx: 0, dy: -34, d: 50), Face(id: "r", pad: .r, label: "Z", dx: 54, dy: -34, d: 50),
                      Face(id: "y", pad: .y, label: "A", dx: -54, dy: 24, d: 50), Face(id: "b", pad: .b, label: "B", dx: 0, dy: 24, d: 50), Face(id: "a", pad: .a, label: "C", dx: 54, dy: 24, d: 50)]
            s.select = "Mode"
        case .genesis3:
            s.face = [Face(id: "y", pad: .y, label: "A", dx: -58, dy: 6, d: 54), Face(id: "b", pad: .b, label: "B", dx: 0, dy: 6, d: 54), Face(id: "a", pad: .a, label: "C", dx: 58, dy: 6, d: 54)]
            s.select = nil
        case .n64:
            s.rowA = lr; s.rowB = [Shoulder(id: "l2", pad: .l2, label: "Z", right: false)]
            s.face = [Face(id: "b", pad: .b, label: "A", dx: 32, dy: 14, d: 62), Face(id: "y", pad: .y, label: "B", dx: -34, dy: -26, d: 54)]
            s.leftStick = true; s.rightStick = true; s.rightStickLabel = "C"; s.sticksMapToDpad = false
            s.select = nil; s.dpadSize = 112
        case .psp:
            s.aspect = 480.0 / 272.0; s.rowA = lr
            s.face = diamond(["△", "✕", "□", "○"], d: 54, r: 44)
            s.leftStick = true; s.sticksMapToDpad = false; s.dpadSize = 120
        case .nds:
            s.rowA = lr; s.tall = true
            s.face = diamond(["X", "B", "Y", "A"], d: 62, r: 50)
        }
        return s
    }

    static func faces(_ s: Spec, _ p: Palette, cx: Double, cy: Double, u: Double, anchor: SkinAnchor) -> [SkinControl] {
        s.face.map { circle($0.id, $0.pad, cx: cx + $0.dx * u, cy: cy + $0.dy * u, d: $0.d * u, label: $0.label, p: p, anchor: anchor) }
    }

    // MARK: Layouts

    static func portrait(_ p: Palette, _ f: Family, W: Double, H: Double, u: Double, device: SkinDevice) -> SkinLayout {
        let s = spec(f)
        let bottom = SkinAnchor(h: .center, v: .bottom), top = SkinAnchor(h: .center, v: .top)
        let bandTop = H - 330 * u, bandTop2 = bandTop - 52 * u
        let limit = (s.rowB.isEmpty ? (s.rowA.isEmpty ? H - 290 * u : bandTop) : bandTop2) - 10 * u
        var sw = W - 32 * u, sh = sw / s.aspect
        if s.tall { sh = limit - 60 * u; sw = min(W - 32 * u, sh * 2.0 / 3.0); sh = sw * 1.5 }
        else if sh > limit - 60 * u { sh = limit - 60 * u; sw = sh * s.aspect }   // short canvas: shrink the picture, never cover controls
        let screen = SkinScreen(index: 0, frame: SkinRect(x: (W - sw) / 2, y: 60 * u, w: sw, h: sh), source: nil, anchor: top)
        var c: [SkinControl] = []
        c.append(pill("menu", .action(.menu), x: 16 * u, y: 14 * u, w: 70 * u, h: 32 * u, label: "Menu", p: p, anchor: top, haptic: .medium))
        if f != .flash { c.append(pill("ff", .action(.fastForwardToggle), x: W - 86 * u, y: 14 * u, w: 70 * u, h: 32 * u, label: "Fast", p: p, anchor: top, haptic: .medium)) }
        for (row, y) in [(s.rowA, bandTop), (s.rowB, bandTop2)] {
            for sh in row {
                let w = 130 * u
                c.append(pill(sh.id, .pad(sh.pad), x: sh.right ? W - 20 * u - w : 20 * u, y: y, w: w, h: 46 * u, label: sh.label, p: p, anchor: bottom))
            }
        }
        let faceCY: Double
        if s.sticksBand {
            c.append(dpad(x: 24 * u, y: H - 276 * u, d: s.dpadSize * u, p: p, anchor: bottom))
            if s.leftStick { c.append(stick("lstick", right: false, label: nil, mapsToDpad: s.sticksMapToDpad, cx: 70 * u, cy: H - 94 * u, d: 88 * u, p: p, anchor: bottom)) }
            if s.rightStick { c.append(stick("rstick", right: true, label: s.rightStickLabel, mapsToDpad: false, cx: W - 70 * u, cy: H - 94 * u, d: 88 * u, p: p, anchor: bottom)) }
            faceCY = H - 212 * u
        } else {
            c.append(dpad(x: 24 * u, y: H - 270 * u, d: 150 * u, p: p, anchor: bottom))
            faceCY = H - 195 * u
        }
        c.append(contentsOf: faces(s, p, cx: W - (s.face.count > 4 ? 104 : 96) * u, cy: faceCY, u: u, anchor: bottom))
        let pw = (s.sticksBand ? 70.0 : 88.0) * u
        if let sel = s.select, let st = s.start {
            c.append(pill("select", .pad(.select), x: W / 2 - 8 * u - pw, y: H - 72 * u, w: pw, h: 34 * u, label: sel, p: p, anchor: bottom))
            c.append(pill("start", .pad(.start), x: W / 2 + 8 * u, y: H - 72 * u, w: pw, h: 34 * u, label: st, p: p, anchor: bottom))
        } else if let st = s.start {
            c.append(pill("start", .pad(.start), x: W / 2 - pw / 2, y: H - 72 * u, w: pw, h: 34 * u, label: st, p: p, anchor: bottom))
        } else if let sel = s.select {
            c.append(pill("select", .pad(.select), x: W / 2 - pw / 2, y: H - 72 * u, w: pw, h: 34 * u, label: sel, p: p, anchor: bottom))
        }
        return SkinLayout(device: device, orientation: .portrait, mappingSize: SkinSize(w: W, h: H), fit: .safeArea, background: background(p), screens: [screen], controls: c)
    }

    /// `thumbLine` (0...1 of the height) is where the D-pad and face buttons are centred when there are no sticks. With
    /// sticks, a line below the middle moves the D-pad and face buttons down to sit just above them, within thumb reach.
    static func landscape(_ p: Palette, _ f: Family, W: Double, H: Double, u: Double, device: SkinDevice, thumbLine: Double = 0.5) -> SkinLayout {
        let s = spec(f)
        let lead = SkinAnchor(h: .leading, v: .center), trail = SkinAnchor(h: .trailing, v: .center)
        let gutter = 176 * u
        let sh = s.tall ? H - 32 * u : min(H - 32 * u, (W - 2 * gutter) / s.aspect)
        let sw = s.tall ? min(W - 2 * gutter, sh * 2.0 / 3.0) : sh * s.aspect
        let shh = s.tall ? sw * 1.5 : sh
        let screen = SkinScreen(index: 0, frame: SkinRect(x: (W - sw) / 2, y: (H - shh) / 2, w: sw, h: shh), source: nil, anchor: SkinAnchor())
        var c: [SkinControl] = []
        // Menu and Fast sit beside Select and Start at the bottom corners; shoulders take the top corners.
        c.append(pill("menu", .action(.menu), x: 114 * u, y: H - 46 * u, w: 56 * u, h: 32 * u, label: "Menu", p: p, anchor: lead, haptic: .medium))
        if f != .flash { c.append(pill("ff", .action(.fastForwardToggle), x: W - 170 * u, y: H - 46 * u, w: 56 * u, h: 32 * u, label: "Fast", p: p, anchor: trail, haptic: .medium)) }
        for (row, y) in [(s.rowA, 14.0), (s.rowB, 60.0)] {
            for sh in row {
                let w = 120 * u
                c.append(pill(sh.id, .pad(sh.pad), x: sh.right ? W - 20 * u - w : 20 * u, y: y * u, w: w, h: 40 * u, label: sh.label, p: p, anchor: sh.right ? trail : lead))
            }
        }
        let faceCX: Double, faceCY: Double
        if s.sticksBand {
            let top = s.rowB.isEmpty ? 70.0 : 106.0
            let low = thumbLine > 0.5
            c.append(dpad(x: 36 * u, y: low ? max(top * u, H - 270 * u) : top * u, d: min(s.dpadSize, 104) * u, p: p, anchor: lead))
            if s.leftStick { c.append(stick("lstick", right: false, label: nil, mapsToDpad: s.sticksMapToDpad, cx: 88 * u, cy: H - 112 * u, d: 88 * u, p: p, anchor: lead)) }
            if s.rightStick { c.append(stick("rstick", right: true, label: s.rightStickLabel, mapsToDpad: false, cx: W - 90 * u, cy: H - 96 * u, d: 76 * u, p: p, anchor: trail)) }
            let high = (s.rowA.isEmpty ? 120.0 : s.rowB.isEmpty ? 170 : 180) * u
            faceCX = W - 90 * u; faceCY = low ? max(high, H - 214 * u) : high
        } else {
            c.append(dpad(x: 18 * u, y: H * thumbLine - 62 * u, d: 140 * u, p: p, anchor: lead))
            faceCX = W - (s.face.count > 4 ? 86 : 90) * u; faceCY = H * thumbLine - 4 * u
        }
        c.append(contentsOf: faces(s, p, cx: faceCX, cy: faceCY, u: u, anchor: trail))
        if let sel = s.select { c.append(pill("select", .pad(.select), x: 20 * u, y: H - 46 * u, w: 88 * u, h: 32 * u, label: sel, p: p, anchor: lead)) }
        if let st = s.start { c.append(pill("start", .pad(.start), x: W - 108 * u, y: H - 46 * u, w: 88 * u, h: 32 * u, label: st, p: p, anchor: trail)) }
        return SkinLayout(device: device, orientation: .landscape, mappingSize: SkinSize(w: W, h: H), fit: .safeArea, background: background(p), screens: [screen], controls: c, overlayControls: true)
    }

    static func background(_ p: Palette) -> SkinBackground { SkinBackground(color: p.background, asset: nil) }
}
