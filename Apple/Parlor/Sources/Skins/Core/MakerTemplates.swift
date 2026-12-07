// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Starting points for new skins, one per button layout. System ids may name systems the registry does not have yet.
enum MakerFamily: String, CaseIterable, Identifiable {
    case twoButton, threeButton, fourButton, shoulders, dualStick, n64, ds, psp, blank
    var id: String { rawValue }

    var title: String {
        switch self {
        case .twoButton: "Two buttons"
        case .threeButton: "Three buttons"
        case .fourButton: "Four buttons and shoulders"
        case .shoulders: "Two buttons and shoulders"
        case .dualStick: "Two sticks"
        case .n64: "Stick, D-pad and triggers"
        case .ds: "Two screens"
        case .psp: "Wide screen and stick"
        case .blank: "Blank"
        }
    }
    var detail: String {
        switch self {
        case .twoButton: "NES, Game Boy, Atari, PC Engine, Lynx"
        case .threeButton: "Genesis, Master System, Game Gear"
        case .fourButton: "SNES"
        case .shoulders: "Game Boy Advance"
        case .dualStick: "PlayStation"
        case .n64: "Nintendo 64"
        case .ds: "DS and 3DS style"
        case .psp: "PSP"
        case .blank: "Start from an empty screen"
        }
    }
    /// Parlor system ids the template suits. Some are not built yet; a skin may list systems ahead of their cores.
    var systems: [String] {
        switch self {
        case .twoButton: ["nes", "gb", "gbc", "atari2600", "atari7800", "atari5200", "atari800", "pce", "supergrafx", "lynx", "ngpc", "wswan", "pokemini"]
        case .threeButton: ["genesis", "sms", "gg", "sg1000"]
        case .fourButton: ["snes"]
        case .shoulders: ["gba"]
        case .dualStick: ["psx"]
        case .n64: ["n64"]
        case .ds: ["ds", "3ds"]
        case .psp: ["psp"]
        case .blank: []
        }
    }
    var aspect: Double { self == .psp ? 480.0 / 272.0 : self == .shoulders ? 1.5 : 4.0 / 3.0 }
}

enum MakerTemplates {
    private static func builtIn(_ f: MakerFamily) -> BuiltInSkins.Family {
        switch f {
        case .twoButton, .threeButton, .blank: .twoButton
        case .fourButton: .fourButton
        case .shoulders: .shoulders
        case .dualStick, .n64, .psp, .ds: .dualStick
        }
    }

    /// A new, unsaved skin for `family`, all four layouts (phone/pad × portrait/landscape) filled in.
    static func make(_ family: MakerFamily, palette: BuiltInSkins.Palette = BuiltInSkins.palettes[0], id: String = "user." + UUID().uuidString.lowercased().prefix(12), name: String = "My skin", author: String = "") -> Skin {
        var s = BuiltInSkins.skin(palette: palette, family: builtIn(family))
        s.id = id; s.name = name; s.author = author; s.origin = .installed
        s.systems = family.systems.isEmpty ? ["nes"] : family.systems
        s.layouts = s.layouts.map { adjust($0, family) }
        return s
    }

    private static func button(_ id: String, _ input: SkinInput, label: String, like c: SkinControl, shape: ControlShape = .circle, frame: SkinRect) -> SkinControl {
        var n = c; n.id = id; n.inputs = [input]; n.style.label = label; n.shape = shape; n.frame = frame
        return n
    }

    private static func adjust(_ l: SkinLayout, _ f: MakerFamily) -> SkinLayout {
        var l = l
        let m = l.mappingSize
        func has(_ id: String) -> SkinControl? { l.controls.first { $0.id == id } }
        func drop(_ ids: Set<String>) { l.controls.removeAll { ids.contains($0.id) } }
        let u = m.w > 900 || (m.w > 700 && m.h > 1000) ? 1.5 : 1.0
        switch f {
        case .blank:
            drop(["dpad", "a", "b", "select", "start", "l", "r", "l2", "r2"])
        case .threeButton:
            guard let a = has("a"), let b = has("b") else { break }
            drop(["a", "b"])
            let d = a.frame.w * 0.9, cx = (a.frame.x + a.frame.w / 2 + b.frame.x + b.frame.w / 2) / 2, cy = (a.frame.y + a.frame.h / 2 + b.frame.y + b.frame.h / 2) / 2
            for (i, (id, pad, label)) in [("a", PadID.y, "A"), ("b", .b, "B"), ("c", .a, "C")].enumerated() {
                let x = cx + Double(i - 1) * d * 1.08, y = cy + (i == 1 ? d * 0.18 : -d * 0.04)
                l.controls.append(button(id, .pad(pad), label: label, like: a, frame: SkinRect(x: x - d / 2, y: y - d / 2, w: d, h: d)))
            }
            // Keep the row inside the screen: slide it left if the last button spills over the edge.
            if let over = l.controls.suffix(3).map({ $0.frame.x + $0.frame.w }).max(), over > m.w - 8 {
                for i in l.controls.indices.suffix(3) { l.controls[i].frame.x -= over - (m.w - 8) }
            }
        case .n64:
            drop(["x", "y", "l2", "r2"])   // the right stick stands in for the C buttons
            if let r = has("r") {   // Z trigger under the shoulders
                l.controls.append(button("z", .pad(.l2), label: "Z", like: r, shape: .capsule, frame: SkinRect(x: r.frame.x, y: r.frame.y + r.frame.h + 6 * u, w: r.frame.w, h: r.frame.h * 0.8)))
            }
        case .psp:
            drop(["rstick", "l2", "r2"])
            let sw = l.screens[0].frame
            let h = sw.w / f.aspect
            l.screens[0].frame = SkinRect(x: sw.x, y: sw.y, w: sw.w, h: min(h, sw.h))
            if l.orientation == .landscape { l.screens[0].frame = SkinRect(x: sw.x, y: m.h / 2 - min(h, sw.h) / 2, w: sw.w, h: min(h, sw.h)) }
        case .ds:
            let top = l.screens[0]
            if l.orientation == .portrait {
                let screenH = min((m.w - 32 * u) * 0.375, (m.h * 0.45) / 2)
                let sw = screenH / 0.75
                let x = (m.w - sw) / 2
                l.screens = [SkinScreen(index: 0, frame: SkinRect(x: x, y: 56 * u, w: sw, h: screenH), source: SkinRect(x: 0, y: 0, w: 1, h: 0.5), anchor: top.anchor),
                             SkinScreen(index: 1, frame: SkinRect(x: x, y: 56 * u + screenH + 10 * u, w: sw, h: screenH), source: SkinRect(x: 0, y: 0.5, w: 1, h: 0.5), anchor: top.anchor)]
            } else {
                let gap = 8 * u, h = (m.h - 32 * u - gap) / 2, w = h / 0.75, x = (m.w - w) / 2
                l.screens = [SkinScreen(index: 0, frame: SkinRect(x: x, y: 16 * u, w: w, h: h), source: SkinRect(x: 0, y: 0, w: 1, h: 0.5), anchor: top.anchor),
                             SkinScreen(index: 1, frame: SkinRect(x: x, y: 16 * u + h + gap, w: w, h: h), source: SkinRect(x: 0, y: 0.5, w: 1, h: 0.5), anchor: top.anchor)]
            }
            drop(["lstick", "rstick", "l2", "r2"])
            // Face buttons: ABXY diamond with DS-style labels on the existing four.
            for (id, label) in [("x", "X"), ("b", "B"), ("y", "Y"), ("a", "A")] { if let i = l.controls.firstIndex(where: { $0.id == id }) { l.controls[i].style.label = label } }
            if let dp = has("dpad"), let i = l.controls.firstIndex(where: { $0.id == "dpad" }) {
                l.controls[i].frame = SkinRect(x: dp.frame.x, y: dp.frame.y + 24 * u, w: dp.frame.w, h: dp.frame.h)
            }
        default: break
        }
        if f == .psp || f == .ds || f == .n64 || f == .dualStick || f == .threeButton {
            for i in l.controls.indices { l.controls[i].anchor = SkinEditing.autoAnchor(l.controls[i].frame, mapping: m, orientation: l.orientation) }
        }
        return l
    }
}
