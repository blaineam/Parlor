// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Original skins drawn by this project: plain geometry and RetroPad labels, no console marks or logos.
/// Layouts are generated per button family and palette, then exposed as ordinary `Skin` values.
enum BuiltInSkins {
    struct Palette {
        let key: String, name: String
        let background: String, body: String, pressed: String, text: String, stroke: String?
    }
    enum Family: String, CaseIterable {
        case twoButton, fourButton, shoulders, dualStick, sixButton, ds
        var systems: [String] {
            switch self {
            case .twoButton: ["nes", "gb", "gbc", "atari2600", "atari7800", "pce", "lynx", "sms", "gg"]
            case .fourButton: ["snes"]
            case .shoulders: ["gba"]
            case .dualStick: ["psx"]
            case .sixButton: ["genesis"]
            case .ds: ["nds"]
            }
        }
        var hasShoulders: Bool { self != .twoButton && self != .sixButton }
    }

    static let palettes: [Palette] = [
        .init(key: "slate", name: "Slate", background: "#0F1115", body: "#2B2F3A99", pressed: "#6C9BFF", text: "#E9ECF4", stroke: "#FFFFFF22"),
        .init(key: "paper", name: "Paper", background: "#E9E6E1", body: "#FFFFFFB8", pressed: "#E4685D", text: "#2A2724", stroke: "#00000022"),
        .init(key: "lagoon", name: "Lagoon", background: "#06232B", body: "#0E4A5599", pressed: "#4FD8B8", text: "#DDF7F1", stroke: "#8EF0DC33"),
    ]

    static let all: [Skin] = palettes.flatMap { p in Family.allCases.map { skin(palette: p, family: $0) } }

    static func skin(id: String) -> Skin? { all.first { $0.id == id } }
    static func skins(for system: String) -> [Skin] { all.filter { $0.supports(system: system) } }

    /// The skin to use when the user has not picked one.
    static func defaultSkin(for system: String) -> Skin? { skins(for: system).first }

    static func skin(palette p: Palette, family f: Family) -> Skin {
        let layouts = [
            portrait(p, f, W: 390, H: 844, u: 1, device: .phone),
            landscape(p, f, W: 844, H: 390, u: 1, device: .phone),
            portrait(p, f, W: 744, H: 1133, u: 1.5, device: .pad),
            landscape(p, f, W: 1133, H: 744, u: 1.5, device: .pad),
        ]
        return Skin(id: "parlor.\(p.key).\(f.rawValue)", name: p.name, author: "Parlor", systems: f.systems, translucent: true, layouts: layouts, origin: .builtIn)
    }

    // MARK: Layout generators

    private static func style(_ p: Palette, _ label: String?, fill: String? = nil) -> ControlStyle {
        ControlStyle(label: label, fill: fill ?? p.body, pressedFill: p.pressed, stroke: p.stroke, text: p.text)
    }

    private static func circle(_ id: String, _ input: PadID, cx: Double, cy: Double, d: Double, label: String, p: Palette, anchor: SkinAnchor) -> SkinControl {
        SkinControl(id: id, kind: .button, inputs: [.pad(input)], frame: SkinRect(x: cx - d / 2, y: cy - d / 2, w: d, h: d), shape: .circle,
                    hitExtend: SkinInsets(top: d * 0.1, left: d * 0.1, bottom: d * 0.1, right: d * 0.1), style: style(p, label), haptic: .light, anchor: anchor)
    }
    private static func pill(_ id: String, _ input: SkinInput, x: Double, y: Double, w: Double, h: Double, label: String, p: Palette, anchor: SkinAnchor, haptic: HapticStyle = .light) -> SkinControl {
        SkinControl(id: id, kind: .button, inputs: [input], frame: SkinRect(x: x, y: y, w: w, h: h), shape: .capsule,
                    hitExtend: SkinInsets(top: 8, left: 8, bottom: 8, right: 8), style: style(p, label), haptic: haptic, anchor: anchor)
    }
    private static func dpad(x: Double, y: Double, d: Double, p: Palette, anchor: SkinAnchor) -> SkinControl {
        SkinControl(id: "dpad", kind: .dpad, frame: SkinRect(x: x, y: y, w: d, h: d), shape: .rect,
                    hitExtend: SkinInsets(top: 12, left: 12, bottom: 12, right: 12), style: style(p, nil), haptic: .rigid, anchor: anchor)
    }
    private static func stick(_ id: String, right: Bool, cx: Double, cy: Double, d: Double, p: Palette, anchor: SkinAnchor) -> SkinControl {
        SkinControl(id: id, kind: .stick, frame: SkinRect(x: cx - d / 2, y: cy - d / 2, w: d, h: d), shape: .circle,
                    hitExtend: SkinInsets(top: 10, left: 10, bottom: 10, right: 10), style: style(p, nil), haptic: .soft, anchor: anchor, mapsToDpad: !right, rightStick: right)
    }

    /// Face buttons and (optionally) shoulders/sticks around a centre, shared by both orientations.
    private static func face(_ f: Family, _ p: Palette, cx: Double, cy: Double, u: Double, anchor: SkinAnchor) -> [SkinControl] {
        let d = 70 * u
        switch f {
        case .twoButton, .shoulders:
            return [circle("b", .b, cx: cx - 46 * u, cy: cy + 26 * u, d: d, label: "B", p: p, anchor: anchor),
                    circle("a", .a, cx: cx + 40 * u, cy: cy - 22 * u, d: d, label: "A", p: p, anchor: anchor)]
        case .sixButton:
            // Mega Drive pad: A B C along the bottom, X Y Z above (RetroPad Y B A / L X R, as the core's own descriptors say).
            let dd = 50 * u, sp = 56 * u
            func b(_ id: String, _ pad: PadID, _ label: String, _ col: Int, _ row: Int) -> SkinControl {
                circle(id, pad, cx: cx + Double(col) * sp, cy: cy + (row == 0 ? -sp * 0.55 : sp * 0.55) + (col == 0 ? 8 * u : col == 1 ? 0 : -8 * u), d: dd, label: label, p: p, anchor: anchor)
            }
            return [b("x", .l, "X", -1, 0), b("y", .x, "Y", 0, 0), b("z", .r, "Z", 1, 0),
                    b("a", .y, "A", -1, 1), b("b", .b, "B", 0, 1), b("c", .a, "C", 1, 1)]
        case .fourButton, .ds:
            let r = 50 * u, dd = 62 * u
            return [circle("x", .x, cx: cx, cy: cy - r, d: dd, label: "X", p: p, anchor: anchor),
                    circle("b", .b, cx: cx, cy: cy + r, d: dd, label: "B", p: p, anchor: anchor),
                    circle("y", .y, cx: cx - r, cy: cy, d: dd, label: "Y", p: p, anchor: anchor),
                    circle("a", .a, cx: cx + r, cy: cy, d: dd, label: "A", p: p, anchor: anchor)]
        case .dualStick:
            let r = 44 * u, dd = 54 * u
            return [circle("x", .x, cx: cx, cy: cy - r, d: dd, label: "△", p: p, anchor: anchor),
                    circle("b", .b, cx: cx, cy: cy + r, d: dd, label: "✕", p: p, anchor: anchor),
                    circle("y", .y, cx: cx - r, cy: cy, d: dd, label: "□", p: p, anchor: anchor),
                    circle("a", .a, cx: cx + r, cy: cy, d: dd, label: "○", p: p, anchor: anchor)]
        }
    }

    private static func background(_ p: Palette) -> SkinBackground { SkinBackground(color: p.background, asset: nil) }

    private static func portrait(_ p: Palette, _ f: Family, W: Double, H: Double, u: Double, device: SkinDevice) -> SkinLayout {
        let bottom = SkinAnchor(h: .center, v: .bottom), top = SkinAnchor(h: .center, v: .top)
        let aspect = 4.0 / 3.0
        let sw = W - 32 * u
        // DS: the box holds both screens (one frame), so it takes all the height above the controls.
        let screenH = f == .ds ? H - 330 * u - 8 * u - 60 * u : sw / aspect
        let screen = SkinScreen(index: 0, frame: SkinRect(x: 16 * u, y: 60 * u, w: sw, h: screenH), source: nil, anchor: top)
        var c: [SkinControl] = []
        c.append(pill("menu", .action(.menu), x: 16 * u, y: 14 * u, w: 70 * u, h: 32 * u, label: "Menu", p: p, anchor: top, haptic: .medium))
        c.append(pill("ff", .action(.fastForwardToggle), x: W - 86 * u, y: 14 * u, w: 70 * u, h: 32 * u, label: "Fast", p: p, anchor: top, haptic: .medium))
        let bandTop = H - 330 * u
        if f.hasShoulders {
            c.append(pill("l", .pad(.l), x: 20 * u, y: bandTop, w: 130 * u, h: 46 * u, label: "L", p: p, anchor: bottom))
            c.append(pill("r", .pad(.r), x: W - 150 * u, y: bandTop, w: 130 * u, h: 46 * u, label: "R", p: p, anchor: bottom))
        }
        if f == .dualStick {
            c.append(dpad(x: 24 * u, y: H - 276 * u, d: 120 * u, p: p, anchor: bottom))
            c.append(stick("lstick", right: false, cx: 70 * u, cy: H - 94 * u, d: 88 * u, p: p, anchor: bottom))
            c.append(stick("rstick", right: true, cx: W - 70 * u, cy: H - 94 * u, d: 88 * u, p: p, anchor: bottom))
            c.append(contentsOf: face(f, p, cx: W - 96 * u, cy: H - 212 * u, u: u, anchor: bottom))
        } else {
            c.append(dpad(x: 24 * u, y: H - 270 * u, d: 150 * u, p: p, anchor: bottom))
            c.append(contentsOf: face(f, p, cx: W - (f == .sixButton ? 106 : 96) * u, cy: H - 195 * u, u: u, anchor: bottom))
        }
        let pw = (f == .dualStick ? 70.0 : 88.0) * u
        c.append(pill("select", .pad(.select), x: W / 2 - 8 * u - pw, y: H - 72 * u, w: pw, h: 34 * u, label: "Select", p: p, anchor: bottom))
        c.append(pill("start", .pad(.start), x: W / 2 + 8 * u, y: H - 72 * u, w: pw, h: 34 * u, label: "Start", p: p, anchor: bottom))
        return SkinLayout(device: device, orientation: .portrait, mappingSize: SkinSize(w: W, h: H), fit: .safeArea, background: background(p), screens: [screen], controls: c)
    }

    private static func landscape(_ p: Palette, _ f: Family, W: Double, H: Double, u: Double, device: SkinDevice) -> SkinLayout {
        let lead = SkinAnchor(h: .leading, v: .center), trail = SkinAnchor(h: .trailing, v: .center)
        let gutter = 176 * u
        let aspect = 4.0 / 3.0
        let sh = f == .ds ? H - 32 * u : min(H - 32 * u, (W - 2 * gutter) / aspect), sw = f == .ds ? W - 2 * gutter : sh * aspect
        let screen = SkinScreen(index: 0, frame: SkinRect(x: (W - sw) / 2, y: (H - sh) / 2, w: sw, h: sh), source: nil, anchor: SkinAnchor())
        var c: [SkinControl] = []
        c.append(pill("menu", .action(.menu), x: 20 * u, y: f.hasShoulders ? 62 * u : 20 * u, w: 70 * u, h: 30 * u, label: "Menu", p: p, anchor: lead, haptic: .medium))
        c.append(pill("ff", .action(.fastForwardToggle), x: W - 90 * u, y: f.hasShoulders ? 62 * u : 20 * u, w: 70 * u, h: 30 * u, label: "Fast", p: p, anchor: trail, haptic: .medium))
        if f.hasShoulders {
            c.append(pill("l", .pad(.l), x: 20 * u, y: 14 * u, w: 120 * u, h: 40 * u, label: "L", p: p, anchor: lead))
            c.append(pill("r", .pad(.r), x: W - 140 * u, y: 14 * u, w: 120 * u, h: 40 * u, label: "R", p: p, anchor: trail))
        }
        if f == .dualStick {
            c.append(dpad(x: 36 * u, y: 98 * u, d: 104 * u, p: p, anchor: lead))
            c.append(stick("lstick", right: false, cx: 88 * u, cy: H - 112 * u, d: 88 * u, p: p, anchor: lead))
            c.append(stick("rstick", right: true, cx: W - 90 * u, cy: H - 100 * u, d: 80 * u, p: p, anchor: trail))
            c.append(contentsOf: face(f, p, cx: W - 90 * u, cy: 170 * u, u: u, anchor: trail))
        } else {
            c.append(dpad(x: 18 * u, y: H / 2 - 62 * u, d: 140 * u, p: p, anchor: lead))
            c.append(contentsOf: face(f, p, cx: W - (f == .sixButton ? 96 : 90) * u, cy: H / 2 - 4 * u, u: u, anchor: trail))
        }
        c.append(pill("select", .pad(.select), x: 40 * u, y: H - 46 * u, w: 88 * u, h: 32 * u, label: "Select", p: p, anchor: lead))
        c.append(pill("start", .pad(.start), x: W - 128 * u, y: H - 46 * u, w: 88 * u, h: 32 * u, label: "Start", p: p, anchor: trail))
        return SkinLayout(device: device, orientation: .landscape, mappingSize: SkinSize(w: W, h: H), fit: .safeArea, background: background(p), screens: [screen], controls: c)
    }
}
