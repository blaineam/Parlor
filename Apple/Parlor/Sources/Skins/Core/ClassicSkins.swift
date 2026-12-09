// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// The classic skins: one per system, each modelled on that system's own pad (button count and arrangement, D-pad style,
/// face colours, shell colour). Drawn from plain shapes only: no console or maker names, logos or wordmarks, and no yellow,
/// gold or amber (where the hardware used it, such as the N64 C buttons, a neutral colour stands in). They start from the
/// same generated layouts as the palette skins (`BuiltInLayouts.swift`) and then restyle and rearrange them.
extension BuiltInSkins {
    enum Classic: String, CaseIterable {
        case nes, snes, n64, psx, psp, genesis6, genesis3, sms, gg, atari2600, atari7800, lynx, gb, gbc, gba, nds, pce, sg1000, atari800, atari5200, chip8, uzebox, supergrafx, ngpc, wswan, vb, pokemini, jaguar, flash

        var systems: [String] {
            switch self {
            case .genesis6, .genesis3: ["genesis"]
            default: [rawValue]
            }
        }
        var family: Family {
            switch self {
            case .nes, .gb, .gbc: .twoButton
            case .snes: .fourButton
            case .gba: .shoulders
            case .psx: .dualStick
            case .n64: .n64
            case .psp: .psp
            case .genesis6: .genesis6
            case .genesis3: .genesis3
            case .sms, .gg, .sg1000: .master
            case .atari2600, .atari800: .atari2600
            case .atari7800, .atari5200: .atari7800
            case .lynx: .lynx
            case .nds: .nds
            case .pce: .pce
            case .chip8: .keypad
            case .uzebox: .fourButton
            case .supergrafx: .pce
            case .ngpc: .ngp
            case .wswan: .wswan
            case .vb: .vb
            case .pokemini: .pokemini
            case .jaguar: .jaguar
            case .flash: .flash
            }
        }
        var id: String { "parlor.classic.\(rawValue)" }
        var name: String {
            switch self { case .genesis6: "Classic 6-button"; case .genesis3: "Classic 3-button"; default: "Classic" }
        }
        /// Light shells get dark lettering for Menu and Fast.
        var lightShell: Bool { [.nes, .snes, .psx, .gb, .nds, .pce, .wswan].contains(self) }
        /// (top, bottom) of the shell.
        var shell: (String, String) {
            switch self {
            case .nes: ("#C4C3C1", "#B2B1AF")
            case .snes: ("#C6C4CB", "#B1AEB8")
            case .n64: ("#6C6F78", "#4E5058")
            case .psx: ("#B4B5BB", "#999AA1")
            case .psp: ("#1B1C22", "#050507")
            case .genesis6, .genesis3: ("#17171B", "#0B0B0D")
            case .sms: ("#151518", "#0C0C0E")
            case .sg1000: ("#1D2740", "#111A30")
            case .gg: ("#1B1C22", "#101116")
            case .atari2600: ("#171718", "#0E0E0F")
            case .atari7800: ("#26272D", "#18191D")
            case .atari800: ("#2B2D36", "#1B1D24")
            case .atari5200: ("#1E2433", "#121724")
            case .chip8: ("#1C2B2A", "#101A1A")
            case .uzebox: ("#1B2A21", "#0F1A14")
            case .supergrafx: ("#24262E", "#14151B")
            case .ngpc: ("#2B3F73", "#1C2A52")
            case .wswan: ("#E4E1DD", "#CFCBC6")
            case .vb: ("#241619", "#140B0D")
            case .pokemini: ("#4A86C4", "#316AA6")
            case .jaguar: ("#2A2B30", "#17181B")
            case .flash: ("#2A2340", "#161226")
            case .lynx: ("#34353B", "#212226")
            case .gb: ("#CBCAC7", "#B9B8B5")
            case .gbc: ("#0F808C", "#0A5F69")
            case .gba: ("#443C8E", "#2F2968")
            case .nds: ("#C3C7CF", "#A4A8B2")
            case .pce: ("#E7E7E5", "#CFCFCD")
            }
        }
    }

    static func classic(_ c: Classic) -> Skin {
        let layouts = [
            classicLayout(c, W: 390, H: 844, u: 1, device: .phone, orientation: .portrait),
            classicLayout(c, W: 844, H: 390, u: 1, device: .phone, orientation: .landscape),
            classicLayout(c, W: 744, H: 1133, u: 1.5, device: .pad, orientation: .portrait),
            classicLayout(c, W: 1133, H: 744, u: 1.5, device: .pad, orientation: .landscape),
        ]
        return Skin(id: c.id, name: c.name, author: "Parlor", systems: c.systems, translucent: true, layouts: layouts, origin: .builtIn)
    }

    static func classicLayout(_ c: Classic, W: Double, H: Double, u: Double, device: SkinDevice, orientation: SkinOrientation, thumbLine: Double = 0.5) -> SkinLayout {
        let base = orientation == .portrait
            ? portrait(palettes[0], c.family, W: W, H: H, u: u, device: device)
            : landscape(palettes[0], c.family, W: W, H: H, u: u, device: device, thumbLine: thumbLine)
        var d = Dresser(layout: base, look: c, u: u, low: thumbLine > 0.5)
        d.dress()
        return d.layout
    }
}

/// Restyles one generated layout into a classic one. Positions are in mapping units; `u` is the layout's unit (1 phone, 1.5 iPad).
private struct Dresser {
    var layout: SkinLayout
    let look: BuiltInSkins.Classic
    let u: Double
    /// A tall sideways room (an unfolded screen): clusters that normally sit high come down to the thumbs.
    let low: Bool
    var W: Double { layout.mappingSize.w }
    var H: Double { layout.mappingSize.h }
    var upright: Bool { layout.orientation == .portrait }

    // MARK: finding and moving

    private func index(_ id: String) -> Int? { layout.controls.firstIndex { $0.id == id } }
    func frame(_ id: String) -> SkinRect? { index(id).map { layout.controls[$0].frame } }
    func centre(_ id: String) -> (x: Double, y: Double) {
        let f = frame(id) ?? SkinRect(x: 0, y: 0, w: 0, h: 0)
        return (f.x + f.w / 2, f.y + f.h / 2)
    }
    /// Centre of the box around several controls.
    func middle(_ ids: [String]) -> (x: Double, y: Double) {
        let f = ids.compactMap { frame($0) }
        guard !f.isEmpty else { return (0, 0) }
        return ((f.map(\.x).min()! + f.map { $0.x + $0.w }.max()!) / 2, (f.map(\.y).min()! + f.map { $0.y + $0.h }.max()!) / 2)
    }

    mutating func place(_ id: String, _ cx: Double, _ cy: Double, w: Double? = nil, h: Double? = nil) {
        guard let i = index(id) else { return }
        let f = layout.controls[i].frame
        let nw = w ?? f.w, nh = h ?? f.h
        layout.controls[i].frame = SkinRect(x: min(max(0, cx - nw / 2), W - nw), y: min(max(0, cy - nh / 2), H - nh), w: nw, h: nh)
    }

    // MARK: styling

    /// Style a control. `caption` prints the name on the shell under it (portrait only; landscape floats over the picture, so
    /// the name stays inside the button there).
    mutating func style(_ id: String, _ fill: String, pressed: String, text: String = "#F2F2F4", stroke: String? = nil,
                        look: ControlLook, shape: ControlShape? = nil, label: String? = nil, caption: String? = nil, captionColor: String? = nil, angle: Double? = nil) {
        guard let i = index(id) else { return }
        var c = layout.controls[i]
        var st = c.style
        st.fill = fill; st.pressedFill = pressed; st.text = text; st.look = look.rawValue
        // Floating over the picture, every control needs a light rim to stay visible on black.
        st.stroke = upright ? stroke : (stroke ?? "#FFFFFF4D")
        if let label { st.label = label }
        st.caption = upright ? caption : nil
        st.captionColor = captionColor
        c.style = st
        if let shape { c.shape = shape }
        c.angle = angle
        layout.controls[i] = c
    }

    /// A small button keeps a comfortable touch area whatever it looks like.
    mutating func comfort() {
        let minimum = 46 * u
        for i in layout.controls.indices where layout.controls[i].kind == .button {
            let f = layout.controls[i].frame
            let x = max(layout.controls[i].hitExtend.left, (minimum - f.w) / 2), y = max(layout.controls[i].hitExtend.top, (minimum - f.h) / 2)
            layout.controls[i].hitExtend = SkinInsets(top: y, left: x, bottom: y, right: x)
        }
    }

    // MARK: shell shapes (portrait only: in landscape the picture has the whole screen)

    mutating func shell(_ shape: ControlShape, x: Double, y: Double, w: Double, h: Double, _ fill: String, fill2: String? = nil, stroke: String? = nil, angle: Double? = nil) {
        guard upright, w >= 1, h >= 1 else { return }
        layout.decor = (layout.decor ?? []) + [SkinDecor(shape: shape, frame: SkinRect(x: x, y: y, w: w, h: h), fill: fill, fill2: fill2, stroke: stroke, angle: angle)]
    }
    mutating func disc(_ cx: Double, _ cy: Double, _ d: Double, _ fill: String, stroke: String? = nil) {
        shell(.circle, x: cx - d / 2, y: cy - d / 2, w: d, h: d, fill, stroke: stroke)
    }
    mutating func bar(_ cx: Double, _ cy: Double, w: Double, h: Double, _ fill: String, angle: Double? = nil, stroke: String? = nil) {
        shell(.capsule, x: cx - w / 2, y: cy - h / 2, w: w, h: h, fill, stroke: stroke, angle: angle)
    }
    /// A capsule-shaped groove joining two controls, at their angle.
    mutating func groove(_ a: String, _ b: String, thickness: Double, _ fill: String) {
        guard frame(a) != nil, frame(b) != nil else { return }
        let p = centre(a), q = centre(b)
        let length = hypot(q.x - p.x, q.y - p.y) + thickness
        bar((p.x + q.x) / 2, (p.y + q.y) / 2, w: length, h: thickness, fill, angle: atan2(q.y - p.y, q.x - p.x) * 180 / .pi)
    }
    /// A speaker grille: slanted slots in the lower right corner.
    mutating func slots(_ n: Int, x: Double, y: Double, length: Double, _ fill: String, angle: Double = -60) {
        for i in 0..<n { bar(x + Double(i) * 11 * u, y, w: length, h: 5 * u, fill, angle: angle) }
    }
    mutating func dots(cx: Double, cy: Double, columns: Int, rows: Int, _ fill: String) {
        for r in 0..<rows { for c in 0..<columns { disc(cx + (Double(c) - Double(columns - 1) / 2) * 8 * u, cy + (Double(r) - Double(rows - 1) / 2) * 8 * u, 4 * u, fill) } }
    }
    func dpadCentre() -> (x: Double, y: Double) { centre("dpad") }
    var dpadSize: Double { frame("dpad")?.w ?? 150 * u }

    /// Top edge of the pad: the highest control that is not in the top strip.
    var padTop: Double { layout.controls.filter { $0.id != "menu" && $0.id != "ff" }.map(\.frame.y).min() ?? H }

    // MARK: shared parts

    mutating func menuButtons() {
        let light = look.lightShell && upright
        for id in ["menu", "ff"] {
            style(id, light ? "#0000001C" : "#FFFFFF1A", pressed: light ? "#00000055" : "#FFFFFF55", text: light ? "#2C2C31" : "#E6E6EA", stroke: light ? "#00000022" : "#FFFFFF1F", look: .rubber)
        }
    }

    /// Select and Start as small pills, optionally slanted; in portrait they print their names underneath.
    mutating func systemPills(_ fill: String, pressed: String, w: Double, h: Double, angle: Double = 0, names: (String, String), ink: String, text: String = "#F2F2F4") {
        for (id, name) in [("select", names.0), ("start", names.1)] {
            guard frame(id) != nil else { continue }
            let c = centre(id)
            place(id, c.x, c.y - (upright ? 8 * u : 0), w: (upright ? w : max(w, 66)) * u, h: (upright ? h : max(h, 28)) * u)
            style(id, fill, pressed: pressed, text: text, look: .rubber, shape: .capsule, caption: name, captionColor: ink, angle: upright && angle != 0 ? angle : nil)
        }
    }

    mutating func faces(_ fill: String, pressed: String, text: String = "#FFFFFF", stroke: String? = nil, ids: [String] = ["a", "b", "x", "y", "l", "r"], captions: String? = nil) {
        for id in ids {
            guard let i = index(id), layout.controls[i].shape == .circle else { continue }
            let name = layout.controls[i].style.label
            style(id, fill, pressed: pressed, text: text, stroke: stroke, look: .dome, caption: captions == nil ? nil : name, captionColor: captions)
        }
    }

    mutating func shoulders(_ fill: String, pressed: String, text: String, ids: [String] = ["l", "r", "l2", "r2"]) {
        for id in ids {
            guard let i = index(id), layout.controls[i].shape == .capsule else { continue }
            style(id, fill, pressed: pressed, text: text, look: .rubber, shape: .roundRect)
        }
    }

    // MARK: each system

    mutating func dress() {
        layout.background = SkinBackground(color: upright ? look.shell.0 : "#0B0B0F", color2: upright ? look.shell.1 : nil, asset: nil)
        menuButtons()
        switch look {
        case .nes: nes()
        case .snes: snes()
        case .n64: n64()
        case .psx: psx()
        case .psp: psp()
        case .genesis3, .genesis6: genesis()
        case .sms: sms()
        case .sg1000: sg1000()
        case .gg: gg()
        case .atari2600: atari2600()
        case .atari7800: atari7800()
        case .atari800: atari800()
        case .atari5200: atari5200()
        case .lynx: lynx()
        case .gb: gb()
        case .gbc: gbc()
        case .gba: gba()
        case .nds: nds()
        case .pce: pce()
        case .chip8: chip8()
        case .flash: flash()
        case .uzebox: uzebox()
        case .supergrafx: supergrafx()
        case .ngpc: ngpc()
        case .wswan: wswan()
        case .vb: vb()
        case .pokemini: pokemini()
        case .jaguar: jaguar()
        }
        comfort()
        if upright { layout.pictureLimit = padTop - 10 * u }
    }

    /// Two face buttons about the cluster's centre: `slant` 0 is a level row, positive lifts the right one.
    private mutating func pair(left: String, right: String, spread: Double, slant: Double, d: Double) {
        var m = middle([left, right])
        m.x = min(m.x, W - (spread / 2 + d / 2 + 10) * u)
        place(left, m.x - spread / 2 * u, m.y + slant / 2 * u, w: d * u, h: d * u)
        place(right, m.x + spread / 2 * u, m.y - slant / 2 * u, w: d * u, h: d * u)
    }

    private mutating func nes() {
        pair(left: "b", right: "a", spread: 80, slant: 0, d: 68)
        let ink = "#C2142C"
        // The black face plate, three grey bands behind Select and Start, and the pale squares around B and A.
        shell(.roundRect, x: 8 * u, y: padTop - 4 * u, w: W - 16 * u, h: H - padTop - 2 * u, "#1B1B1E", stroke: "#00000066")
        let s = centre("select").y - 8 * u
        for i in 0..<3 { bar(W / 2, s - 40 * u - Double(i) * 15 * u, w: 104 * u, h: 9 * u, "#8E8E93") }
        for id in ["b", "a"] {
            let c = centre(id)
            shell(.roundRect, x: c.x - 39 * u, y: c.y - 39 * u, w: 78 * u, h: 78 * u, "#D9D8D5")
        }
        bar(W / 2, s - 8 * u, w: 204 * u, h: 44 * u, "#B9B8B6")
        style("dpad", "#25252A", pressed: "#55555E", stroke: "#FFFFFF2E", look: .cross)
        faces("#BE1730", pressed: "#8A0F21", ids: ["a", "b"], captions: ink)
        systemPills("#2C2C31", pressed: "#6A6A72", w: 58, h: 20, names: ("SELECT", "START"), ink: upright ? "#9C0F22" : ink)
    }

    private mutating func snes() {
        let face = ["a", "b", "x", "y"]
        let m = middle(face), c = dpadCentre()
        disc(m.x, m.y, 188 * u, "#6F6C78", stroke: "#00000033")
        groove("y", "x", thickness: 66 * u, "#8D8A97")
        groove("b", "a", thickness: 66 * u, "#8D8A97")
        disc(c.x, c.y, dpadSize + 20 * u, "#B0ADB8", stroke: "#00000022")
        style("dpad", "#403F47", pressed: "#77757F", stroke: "#00000044", look: .cross)
        faces("#4A2C86", pressed: "#2F1B59", ids: ["a", "b"])
        faces("#9C8DCB", pressed: "#6F61A0", ids: ["x", "y"])
        shoulders("#96939F", pressed: "#6A6775", text: "#1F1E25")
        systemPills("#4C4A53", pressed: "#85828F", w: 56, h: 18, angle: -32, names: ("SELECT", "START"), ink: "#3F3A63")
    }

    private mutating func n64() {
        let stickD = 104 * u, cD = 108 * u
        let ax: Double, ay: Double, bx: Double, by: Double, cx: Double, cy: Double
        if upright {
            ax = W - 86 * u; ay = H - 94 * u; bx = W - 158 * u; by = H - 138 * u; cx = W - 72 * u; cy = H - 218 * u
            place("lstick", 96 * u, H - 92 * u, w: stickD, h: stickD)
            place("dpad", 78 * u, H - 218 * u, w: 112 * u, h: 112 * u)
            place("start", W / 2, H - 200 * u, w: 40 * u, h: 40 * u)
        } else {
            ax = W - 72 * u; ay = H - 108 * u; bx = W - 136 * u; by = H - 146 * u; cx = W - 76 * u; cy = low ? max(164 * u, H - 240 * u) : 164 * u
            place("lstick", 88 * u, H - 112 * u, w: 94 * u, h: 94 * u)
            place("start", W - 46 * u, H - 30 * u, w: 40 * u, h: 40 * u)
        }
        place("b", ax, ay, w: 66 * u, h: 66 * u)
        place("y", bx, by, w: 54 * u, h: 54 * u)
        place("rstick", cx, cy, w: cD, h: cD)
        if let i = layout.controls.firstIndex(where: { $0.id == "rstick" }) { layout.controls[i].digital = true }
        let s = centre("lstick")
        disc(s.x, s.y, stickD + 24 * u, "#53555D", stroke: "#00000044")
        disc(cx, cy, cD + 14 * u, "#5C5F68")
        style("dpad", "#2F3137", pressed: "#5D606A", stroke: "#00000055", look: .cross)
        style("lstick", "#C9CBD1", pressed: "#9A9DA6", text: "#2A2B30", look: .octagon)
        style("rstick", "#CDD1DA", pressed: "#8F93A0", text: "#22232A", look: .cButtons)
        style("b", "#2257C4", pressed: "#173B86", look: .dome)       // A
        style("y", "#1E8A4B", pressed: "#135C32", look: .dome)       // B
        style("start", "#BF2733", pressed: "#861B24", look: .dome, shape: .circle, label: "Start")
        shoulders("#8B8E97", pressed: "#5F626B", text: "#17181C", ids: ["l", "r"])
        shoulders("#33353C", pressed: "#6A6D77", text: "#F2F2F4", ids: ["l2"])
    }

    private mutating func psx() {
        let face = ["a", "b", "x", "y"]
        let m = middle(face), c = dpadCentre()
        disc(m.x, m.y, 164 * u, "#A3A4AB", stroke: "#0000001F")
        disc(c.x, c.y, dpadSize + 30 * u, "#A3A4AB", stroke: "#0000001F")
        for id in ["lstick", "rstick"] where frame(id) != nil { disc(centre(id).x, centre(id).y, 106 * u, "#8D8E95", stroke: "#00000026") }
        style("dpad", "#3C3D44", pressed: "#74767F", text: "#B9BBC4", stroke: "#00000044", look: .split)
        for (id, ink) in [("x", "#43C79A"), ("a", "#EC6A6F"), ("b", "#86A6F2"), ("y", "#E09AD6")] {
            style(id, "#35363D", pressed: "#1C1D22", text: ink, look: .dome)
        }
        shoulders("#6F7178", pressed: "#494B52", text: "#F4F4F6")
        for id in ["lstick", "rstick"] { style(id, "#2F3036", pressed: "#565863", look: .thumb) }
        systemPills("#4C4E56", pressed: "#82858F", w: 52, h: 18, names: ("SELECT", "START"), ink: "#33353D")
    }

    private mutating func psp() {
        let silver = "#C9CCD6"
        if upright {
            // Select and Start sit low on the right, under the face buttons.
            place("select", W - 134 * u, H - 40 * u)
            place("start", W - 54 * u, H - 40 * u)
        }
        bar(W / 2, padTop - 9 * u, w: W - 48 * u, h: 2 * u, "#8B8F9C66")
        style("dpad", "#2B2C33", pressed: "#575A66", text: silver, stroke: "#C9CCD655", look: .split)
        for id in ["a", "b", "x", "y"] { style(id, "#24252C", pressed: "#555866", text: silver, stroke: "#C9CCD666", look: .dome) }
        shoulders("#3B3D46", pressed: "#6A6D7A", text: "#E4E6EE")
        style("lstick", "#6E717C", pressed: "#989BA8", look: .nub)
        for (id, name) in [("select", "SELECT"), ("start", "START")] {
            place(id, centre(id).x, centre(id).y, w: (upright ? 60 : 74) * u, h: (upright ? 18 : 28) * u)
            style(id, "#2C2D35", pressed: "#5C5F6C", stroke: "#C9CCD655", look: .rubber, caption: name, captionColor: "#A9ACB8")
        }
        slots(4, x: W / 2 - 22 * u, y: H - 20 * u, length: 16 * u, "#3C3E48", angle: 90)
    }

    private mutating func genesis() {
        let six = look == .genesis6
        let ids = ["y", "b", "a"], upper = ["l", "x", "r"]
        let base = middle(six ? ids + upper : ids)
        // Sideways the buttons sit tighter so the row stays out of the picture.
        let cx = upright ? min(base.x, W - 98 * u) : W - 86 * u, cy = base.y
        let step = (upright ? (six ? 60.0 : 62.0) : 56.0) * u
        let d = (upright ? (six ? 54.0 : 58.0) : 52.0) * u
        for (i, id) in ids.enumerated() {   // A B C rise to the right
            place(id, cx + Double(i - 1) * step, cy + (six ? 28 : 8) * u - Double(i - 1) * 14 * u, w: d, h: d)
        }
        if six {
            for (i, id) in upper.enumerated() { place(id, cx + Double(i - 1) * (step - 4 * u) - 2 * u, cy - 34 * u - Double(i - 1) * 14 * u, w: 46 * u, h: 46 * u) }
        }
        let p = dpadCentre()
        bar(cx, cy + (six ? 2 : 6) * u, w: 202 * u, h: (six ? 148 : 100) * u, "#222228", angle: -13, stroke: "#3A3A43")
        disc(p.x, p.y, dpadSize + 18 * u, "#222228", stroke: "#3F3F49")
        bar(W / 2, padTop - 9 * u, w: W - 40 * u, h: 3 * u, "#B4232F")
        style("dpad", "#33333B", pressed: "#66666F", stroke: "#FFFFFF26", look: .cross)
        for id in ids + (six ? upper : []) { style(id, "#2E2E36", pressed: "#6B6B76", stroke: "#8C8C98", look: .dome) }
        systemPills("#34343D", pressed: "#6E6E7A", w: 62, h: 20, angle: -13, names: ("MODE", "START"), ink: "#D7D7DE")
    }

    private mutating func sms() {
        let ink = "#E0404A"
        pair(left: "b", right: "a", spread: 82, slant: 0, d: 68)
        let m = middle(["a", "b"])
        shell(.roundRect, x: m.x - 94 * u, y: m.y - 52 * u, w: 188 * u, h: 118 * u, "#1F1F24", stroke: "#3A3A42")
        for i in 0..<2 { bar(W / 2, padTop - 12 * u - Double(i) * 5 * u, w: W * 2, h: 2 * u, "#B4232F") }
        let c = dpadCentre()
        shell(.rect, x: c.x - dpadSize / 2 - 8 * u, y: c.y - dpadSize / 2 - 8 * u, w: dpadSize + 16 * u, h: dpadSize + 16 * u, "#26262C", stroke: "#4A4A54")
        style("dpad", "#34343C", pressed: "#66666F", text: "#C8C8D0", stroke: "#6A6A76", look: .square)
        for id in ["a", "b"] {
            style(id, "#24242A", pressed: "#8E2028", stroke: ink, look: .dome, shape: .roundRect, caption: id == "b" ? "1" : "2", captionColor: ink)
        }
        systemPills("#2F2F36", pressed: "#6A6A74", w: 66, h: 20, names: ("", "START"), ink: ink)
    }

    /// The SG-1000 joypad: a flat slab, a square D-pad on the left, two round red buttons on the right; Pause sits on the console.
    private mutating func sg1000() {
        let ink = "#E9A9BF"
        pair(left: "b", right: "a", spread: 78, slant: 20, d: 66)
        let m = middle(["a", "b"])
        shell(.roundRect, x: m.x - 90 * u, y: m.y - 58 * u, w: 180 * u, h: 116 * u, "#2A3556", stroke: "#4B5985")
        bar(W / 2, padTop - 12 * u, w: W * 2, h: 2 * u, "#C24F72")
        bar(W / 2, padTop - 6 * u, w: W * 2, h: 2 * u, "#E9A9BF")
        let c = dpadCentre()
        disc(c.x, c.y, dpadSize + 18 * u, "#2A3556", stroke: "#4B5985")
        style("dpad", "#141A2E", pressed: "#5663A0", text: "#C7CEEB", stroke: "#6B79B5", look: .cross)
        for id in ["a", "b"] {
            style(id, "#C24F72", pressed: "#8E3550", stroke: "#00000055", look: .dome, caption: id == "b" ? "1" : "2", captionColor: ink)
        }
        systemPills("#1A2038", pressed: "#5663A0", w: 66, h: 20, names: ("", "PAUSE"), ink: ink)
    }

    private mutating func gg() {
        pair(left: "b", right: "a", spread: 76, slant: 34, d: 66)
        let m = middle(["a", "b"]), c = dpadCentre()
        disc(c.x, c.y, dpadSize + 18 * u, "#262831", stroke: "#3E414F")
        groove("b", "a", thickness: 82 * u, "#262831")
        bar(W / 2, padTop - 10 * u, w: W - 48 * u, h: 3 * u, "#2F5FCB")
        style("dpad", "#101116", pressed: "#4A4D5C", stroke: "#FFFFFF2E", look: .cross)
        faces("#0F1015", pressed: "#33407A", stroke: "#4C505F", ids: ["a", "b"])
        // Start is a slanted pill low on the right.
        if upright { place("start", m.x + 14 * u, H - 58 * u) }
        systemPills("#0F1015", pressed: "#2F5FCB", w: 62, h: 20, angle: -28, names: ("", "START"), ink: "#C9CCD8")
    }

    private mutating func walnut(from y: Double) {
        shell(.rect, x: -W / 2, y: y, w: W * 2, h: H - y + 60 * u, "#3A2017", fill2: "#241410")
        for i in 0..<6 { bar(W / 2, y + 6 * u + Double(i) * 8 * u, w: W * 2, h: 1.5 * u, i % 2 == 0 ? "#51301F" : "#1C0F0A") }
        bar(W / 2, y, w: W * 2, h: 3 * u, "#B9BBC0")
    }

    private mutating func atari2600() {
        let c = dpadCentre()
        if upright { walnut(from: H - 94 * u) }
        place("dpad", c.x + 4 * u, c.y - 8 * u)
        let p = dpadCentre()
        disc(p.x, p.y, dpadSize + 18 * u, "#202022", stroke: "#343437")
        style("dpad", "#1D1D1F", pressed: "#45454A", text: "#D6D6DA", stroke: "#4A4A50", look: .joystick, captionColor: "#C63A2D")
        let f = centre("b")
        disc(f.x, f.y, 124 * u, "#222224", stroke: "#38383B")
        style("b", "#C8321F", pressed: "#8E2215", look: .dome, label: "Fire")
        // The console's Select and Reset switches.
        for (id, name) in [("select", "SELECT"), ("start", "RESET")] {
            place(id, centre(id).x, centre(id).y - (upright ? 6 * u : 0), w: (upright ? 52 : 74) * u, h: 28 * u)
            style(id, "#BFC1C6", pressed: "#85878D", text: "#1A1A1C", stroke: "#00000066", look: .rubber, shape: .roundRect, caption: name, captionColor: "#E4E4E7")
        }
    }

    private mutating func atari7800() {
        let silver = "#AEB1BC"
        let m = middle(["a", "b"])
        let x = min(m.x, W - 84 * u)
        place("b", x - 38 * u, m.y, w: 58 * u, h: 100 * u)
        place("a", x + 38 * u, m.y, w: 58 * u, h: 100 * u)
        for i in 0..<3 { bar(W / 2, padTop - 8 * u - Double(i) * 6 * u, w: W * 2, h: 2 * u, "#9B9EA8") }
        let c = dpadCentre()
        disc(c.x, c.y, dpadSize + 16 * u, "#17181C", stroke: silver)
        style("dpad", "#101013", pressed: "#45454E", text: "#D6D8E0", stroke: silver, look: .joystick, captionColor: "#8F93A0")
        for id in ["a", "b"] { style(id, "#A92A27", pressed: "#731B19", stroke: "#00000066", look: .dome, shape: .capsule) }
        systemPills("#15161A", pressed: "#55576A", w: 64, h: 20, names: ("SELECT", "PAUSE"), ink: "#D2D4DC")
    }

    /// The computers' joystick: a black stick on a square base, one red fire button, the console's Select and Start keys on a grey deck.
    private mutating func atari800() {
        let c = dpadCentre()
        if upright { shell(.rect, x: -W / 2, y: H - 94 * u, w: W * 2, h: 120 * u, "#8E93A3", fill2: "#737889"); bar(W / 2, H - 94 * u, w: W * 2, h: 3 * u, "#2B2D36") }
        place("dpad", c.x + 4 * u, c.y - 8 * u)
        let p = dpadCentre()
        disc(p.x, p.y, dpadSize + 18 * u, "#15161B", stroke: "#3A3D4A")
        style("dpad", "#101116", pressed: "#454957", text: "#D6D8E0", stroke: "#50556A", look: .joystick, captionColor: "#6B8FB5")
        let f = centre("b")
        disc(f.x, f.y, 124 * u, "#1B1D24", stroke: "#3A3D4A")
        style("b", "#C23B3B", pressed: "#8A2828", look: .dome, label: "Fire")
        for (id, name) in [("select", "SELECT"), ("start", "START")] {
            place(id, centre(id).x, centre(id).y - (upright ? 6 * u : 0), w: (upright ? 54 : 74) * u, h: 28 * u)
            style(id, "#2B2D36", pressed: "#5B6075", text: "#E4E6EE", stroke: "#00000066", look: .rubber, shape: .roundRect, caption: name, captionColor: "#1A1B22")
        }
    }

    /// The 5200 controller: a wide slab, the stick on the left, a fire button on each side of the face, Pause and Start keys.
    private mutating func atari5200() {
        let m = middle(["a", "b"])
        let x = min(m.x, W - 84 * u)
        place("b", x - 38 * u, m.y, w: 58 * u, h: 100 * u)
        place("a", x + 38 * u, m.y, w: 58 * u, h: 100 * u)
        shell(.roundRect, x: x - 86 * u, y: m.y - 62 * u, w: 172 * u, h: 124 * u, "#2C3550", stroke: "#4B5985")
        for i in 0..<3 { bar(W / 2, padTop - 8 * u - Double(i) * 6 * u, w: W * 2, h: 2 * u, "#B2506C") }
        let c = dpadCentre()
        disc(c.x, c.y, dpadSize + 16 * u, "#141824", stroke: "#4B5985")
        style("dpad", "#0D1019", pressed: "#454D6B", text: "#D6D8E0", stroke: "#4B5985", look: .joystick, captionColor: "#C9617F")
        for id in ["a", "b"] { style(id, "#C9617F", pressed: "#8F3E57", stroke: "#00000066", look: .dome, shape: .capsule) }
        systemPills("#141824", pressed: "#454D6B", w: 64, h: 20, names: ("PAUSE", "START"), ink: "#E8A8BA")
    }

    private mutating func lynx() {
        pair(left: "b", right: "a", spread: 78, slant: 36, d: 66)
        let c = dpadCentre()
        disc(c.x, c.y, dpadSize + 18 * u, "#25262B", stroke: "#4A4B53")
        groove("b", "a", thickness: 84 * u, "#25262B")
        style("dpad", "#121215", pressed: "#4A4B55", stroke: "#FFFFFF26", look: .cross)
        faces("#141417", pressed: "#4B4D59", stroke: "#585A64", ids: ["a", "b"])
        // Option 1, Pause and Option 2: three small round buttons in a row.
        let d = 34 * u
        if upright {
            place("l", W / 2 - 56 * u, H - 48 * u, w: d, h: d)
            place("start", W / 2, H - 48 * u, w: d, h: d)
            place("r", W / 2 + 56 * u, H - 48 * u, w: d, h: d)
        }
        for (id, name) in [("l", "OPT 1"), ("start", "PAUSE"), ("r", "OPT 2")] {
            style(id, "#141417", pressed: "#8E2028", stroke: "#5A5C66", look: .dome, shape: upright ? .circle : .capsule,
                  label: upright ? name.capitalized : nil, caption: name, captionColor: "#C9CAD2")
        }
        slots(5, x: W / 2 - 22 * u, y: padTop - 12 * u, length: 14 * u, "#17181B", angle: 90)
    }

    private mutating func gb() {
        let ink = "#252B72"
        pair(left: "b", right: "a", spread: 76, slant: 36, d: 68)
        bar(W / 2, padTop - 14 * u, w: W - 44 * u, h: 4 * u, "#8A1D52")
        bar(W / 2, padTop - 6 * u, w: W - 44 * u, h: 4 * u, ink)
        groove("b", "a", thickness: 82 * u, "#BBB9B6")
        if upright { slots(6, x: W - 98 * u, y: H - 40 * u, length: 38 * u, "#98979B") }
        style("dpad", "#1F1F24", pressed: "#55555F", stroke: "#00000055", look: .cross)
        faces("#8C1C53", pressed: "#611138", ids: ["a", "b"], captions: ink)
        if upright {
            place("select", W / 2 - 64 * u, H - 52 * u)
            place("start", W / 2 + 6 * u, H - 52 * u)
        }
        systemPills("#85848A", pressed: "#55545C", w: 54, h: 17, angle: -26, names: ("SELECT", "START"), ink: ink)
    }

    private mutating func gbc() {
        pair(left: "b", right: "a", spread: 76, slant: 28, d: 66)
        let m = middle(["a", "b"])
        shell(.roundRect, x: 10 * u, y: padTop - 12 * u, w: W - 20 * u, h: 5 * u, "#0B3F46")
        disc(dpadCentre().x, dpadCentre().y, dpadSize + 16 * u, "#0B6A74")
        if upright { dots(cx: m.x + 30 * u, cy: H - 40 * u, columns: 6, rows: 4, "#07444B") }
        style("dpad", "#17181C", pressed: "#4C4E58", stroke: "#FFFFFF1F", look: .cross)
        faces("#1C1D22", pressed: "#565965", stroke: "#00000066", ids: ["a", "b"], captions: "#F2FBFC")
        systemPills("#17181C", pressed: "#565965", w: 52, h: 16, names: ("SELECT", "START"), ink: "#E9F8FA")
    }

    private mutating func gba() {
        pair(left: "b", right: "a", spread: 80, slant: 22, d: 66)
        let m = middle(["a", "b"]), c = dpadCentre()
        disc(c.x, c.y, dpadSize + 18 * u, "#363077", stroke: "#5C54AA")
        groove("b", "a", thickness: 80 * u, "#363077")
        if upright {
            // Start above Select, two small round buttons between the pad's two halves.
            place("start", W / 2 + 2 * u, H - 96 * u, w: 30 * u, h: 30 * u)
            place("select", W / 2 + 2 * u, H - 44 * u, w: 30 * u, h: 30 * u)
            slots(5, x: m.x, y: H - 44 * u, length: 30 * u, "#1F1A4C")
            for (id, name) in [("start", "START"), ("select", "SELECT")] {
                style(id, "#CFCEDB", pressed: "#8C8AA8", text: "#241F55", stroke: "#00000044", look: .dome, shape: .circle, caption: name, captionColor: "#E8E7F6")
            }
        } else {
            systemPills("#CFCEDB", pressed: "#8C8AA8", w: 66, h: 28, names: ("SELECT", "START"), ink: "#E8E7F6", text: "#241F55")
        }
        style("dpad", "#23222B", pressed: "#56546A", stroke: "#FFFFFF1F", look: .cross)
        faces("#D2D1DE", pressed: "#9896B4", text: "#27215C", stroke: "#00000044", ids: ["a", "b"])
        shoulders("#C6C5D4", pressed: "#8C8AA8", text: "#221D52")
    }

    private mutating func nds() {
        let m = middle(["a", "b", "x", "y"]), c = dpadCentre()
        disc(m.x, m.y, 176 * u, "#B3B7C0", stroke: "#FFFFFF88")
        disc(c.x, c.y, dpadSize + 14 * u, "#B3B7C0", stroke: "#FFFFFF88")
        style("dpad", "#EBECF0", pressed: "#A9ADB8", text: "#4A4D57", stroke: "#00000040", look: .cross)
        faces("#EBECF0", pressed: "#A9ADB8", text: "#33353E", stroke: "#00000040", ids: ["a", "b", "x", "y"])
        shoulders("#DDDFE5", pressed: "#9DA1AD", text: "#2D2F37")
        // Start above Select, small and round, low on the right.
        let d = 28 * u
        place("start", W - 38 * u, H - 92 * u, w: d, h: d)
        place("select", W - 38 * u, H - 44 * u, w: d, h: d)
        for (id, name) in [("start", "START"), ("select", "SELECT")] {
            style(id, "#EBECF0", pressed: "#A9ADB8", text: "#33353E", stroke: "#00000040", look: .dome, shape: .circle, label: name.capitalized, caption: name, captionColor: "#3A3D47")
        }
        if !upright {
            // Over the picture the names go inside, so the buttons are pills.
            for (id, y) in [("start", H - 62 * u), ("select", H - 24 * u)] { place(id, W - 56 * u, y, w: 72 * u, h: 30 * u) }
            for id in ["start", "select"] { if let i = layout.controls.firstIndex(where: { $0.id == id }) { layout.controls[i].shape = .capsule } }
        }
        if upright { dots(cx: c.x, cy: H - 56 * u, columns: 6, rows: 4, "#7E828D") }
    }

    /// A bare hex keypad: sixteen square-ish keys that carry their digit, on a dark teal board.
    private mutating func chip8() {
        let ink = "#8FD6CB"
        let c = dpadCentre()
        shell(.roundRect, x: 8 * u, y: padTop - 10 * u, w: W - 16 * u, h: 3 * u, "#2FA595")
        disc(c.x, c.y, dpadSize + 18 * u, "#142120", stroke: "#2F4A47")
        style("dpad", "#0E1918", pressed: "#2FA595", text: "#CDEAE5", stroke: "#2F4A47", look: .cross)
        faces("#E2F2EF", pressed: "#8FD6CB", text: "#0E1918", ids: ["y", "x", "l3", "b", "a", "r3"], captions: nil)
        shoulders("#2B4543", pressed: "#2FA595", text: "#E2F2EF")
        systemPills("#2B4543", pressed: "#2FA595", w: 52, h: 24, names: ("3", "1"), ink: ink, text: "#E2F2EF")
    }

    /// The Uzebox pad is the familiar four-button layout on a dark green board with round green caps.
    private mutating func uzebox() {
        let face = ["a", "b", "x", "y"]
        let m = middle(face), c = dpadCentre()
        disc(m.x, m.y, 188 * u, "#16241B", stroke: "#2E4A38")
        disc(c.x, c.y, dpadSize + 20 * u, "#16241B", stroke: "#2E4A38")
        style("dpad", "#0C150F", pressed: "#4FA66B", text: "#CDEAD6", stroke: "#2E4A38", look: .cross)
        faces("#4FA66B", pressed: "#2A6B45", text: "#06110A", ids: ["a", "b", "x", "y"])
        shoulders("#2A4234", pressed: "#4FA66B", text: "#E6F2EA")
        systemPills("#2A4234", pressed: "#4FA66B", w: 56, h: 18, names: ("SELECT", "START"), ink: "#9BD4AF", text: "#E6F2EA")
    }

    private mutating func supergrafx() {
        let ink = "#C94F6B"
        pair(left: "b", right: "a", spread: 82, slant: 12, d: 66)
        let c = dpadCentre()
        shell(.roundRect, x: 8 * u, y: padTop - 8 * u, w: W - 16 * u, h: 4 * u, ink)
        disc(c.x, c.y, dpadSize + 18 * u, "#1B1C22", stroke: "#3A3C48")
        groove("b", "a", thickness: 84 * u, "#1B1C22")
        style("dpad", "#0F1015", pressed: "#5A5D6B", stroke: "#FFFFFF2E", look: .cross)
        faces("#0F1015", pressed: "#8E3250", stroke: "#4C505F", ids: ["a", "b"], captions: "#F4E9EC")
        systemPills("#0F1015", pressed: "#8E3250", w: 60, h: 18, names: ("SELECT", "RUN"), ink: "#E9D3D9", text: "#F4E9EC")
    }

    /// A small clicker stick, two round buttons and the Option strip, on a deep blue shell.
    private mutating func ngpc() {
        pair(left: "b", right: "a", spread: 72, slant: 30, d: 64)
        let c = dpadCentre()
        shell(.roundRect, x: 10 * u, y: padTop - 12 * u, w: W - 20 * u, h: 4 * u, "#A7C8EE")
        disc(c.x, c.y, dpadSize + 20 * u, "#1D2C57", stroke: "#4C6DB5")
        groove("b", "a", thickness: 80 * u, "#1D2C57")
        style("dpad", "#0E1630", pressed: "#4C8FD6", stroke: "#FFFFFF2E", look: .cross)
        faces("#EEF3FA", pressed: "#A7C8EE", text: "#1D2C57", ids: ["a", "b"], captions: "#C6D8F2")
        if upright { place("start", W / 2, H - 52 * u) }
        systemPills("#0E1630", pressed: "#4C8FD6", w: 72, h: 20, names: ("", "OPTION"), ink: "#C6D8F2", text: "#E8F0FA")
    }

    /// A light grey grip, a slightly raised cross, two round buttons and Start; Select is the Turn key.
    private mutating func wswan() {
        let ink = "#D9694A"
        pair(left: "b", right: "a", spread: 76, slant: 24, d: 64)
        let c = dpadCentre()
        shell(.roundRect, x: 10 * u, y: padTop - 12 * u, w: W - 20 * u, h: 4 * u, ink)
        disc(c.x, c.y, dpadSize + 16 * u, "#D3CFCA", stroke: "#00000022")
        style("dpad", "#2B2A2E", pressed: "#7A7880", stroke: "#00000044", look: .cross)
        faces("#35333A", pressed: "#7A7880", ids: ["a", "b"], captions: ink)
        systemPills("#6A6770", pressed: "#9A98A2", w: 54, h: 18, names: ("TURN", "START"), ink: "#35333A")
    }

    /// Two crosses: the left one is the D-pad, the right one is four small keys; A and B sit under it, L and R on top.
    private mutating func vb() {
        let ink = "#D8344A"
        let c = dpadCentre()
        shell(.roundRect, x: 8 * u, y: padTop - 8 * u, w: W - 16 * u, h: 3 * u, ink)
        disc(c.x, c.y, dpadSize + 18 * u, "#1C1013", stroke: "#4A1D26")
        style("dpad", "#0E0709", pressed: "#8E1D2E", stroke: "#FFFFFF2E", look: .cross)
        faces("#150A0D", pressed: "#8E1D2E", text: "#F3C9D0", stroke: "#5A2530", ids: ["a", "b", "l2", "l3", "r2", "r3"])
        shoulders("#2A1519", pressed: "#8E1D2E", text: "#F3C9D0")
        systemPills("#2A1519", pressed: "#8E1D2E", w: 54, h: 18, names: ("SELECT", "START"), ink: "#F3C9D0", text: "#F3C9D0")
    }

    /// A small blue shell with a round D-pad and A, B on the right; Shake and C ride on the shoulders.
    private mutating func pokemini() {
        pair(left: "b", right: "a", spread: 74, slant: 22, d: 62)
        let c = dpadCentre()
        shell(.roundRect, x: 10 * u, y: padTop - 12 * u, w: W - 20 * u, h: 4 * u, "#F2F6FB")
        disc(c.x, c.y, dpadSize + 16 * u, "#2D5E96", stroke: "#8DB9E4")
        style("dpad", "#13263F", pressed: "#8DB9E4", stroke: "#FFFFFF33", look: .cross)
        faces("#F2F6FB", pressed: "#B3D6EE", text: "#13263F", ids: ["a", "b"], captions: "#F2F6FB")
        shoulders("#13263F", pressed: "#8DB9E4", text: "#F2F6FB")
        systemPills("#13263F", pressed: "#8DB9E4", w: 56, h: 18, names: ("POWER", ""), ink: "#F2F6FB", text: "#F2F6FB")
    }

    /// A wide dark pad: the cross on the left, three lettered buttons in a slanted column, Pause and Option pills, the 1 to 4 keys on top.
    private mutating func jaguar() {
        let ink = "#D04A3A"
        let c = dpadCentre()
        shell(.roundRect, x: 8 * u, y: padTop - 8 * u, w: W - 16 * u, h: 4 * u, ink)
        disc(c.x, c.y, dpadSize + 18 * u, "#202126", stroke: "#3D3F48")
        style("dpad", "#0E0F12", pressed: "#8E3228", stroke: "#FFFFFF2E", look: .cross)
        faces("#B33C2F", pressed: "#7A281F", text: "#FFFFFF", ids: ["a", "b", "y"])
        shoulders("#33343B", pressed: "#8E3228", text: "#F3E8E6")
        systemPills("#33343B", pressed: "#8E3228", w: 58, h: 18, names: ("PAUSE", "OPTION"), ink: "#F3E8E6", text: "#F3E8E6")
    }

    /// A keyboard on a pad: violet board, round key caps carrying the key they send. Flash movies cannot rewind or fast-forward, so
    /// the Fast button is taken off the layout rather than left dead.
    private mutating func flash() {
        let ink = "#E6A5D6"
        layout.controls.removeAll { $0.id == "ff" }
        let c = dpadCentre()
        shell(.roundRect, x: 8 * u, y: padTop - 8 * u, w: W - 16 * u, h: 4 * u, "#C44DA8")
        disc(c.x, c.y, dpadSize + 18 * u, "#1D1832", stroke: "#3E3560")
        style("dpad", "#120E22", pressed: "#C44DA8", stroke: "#FFFFFF2E", look: .cross)
        faces("#3B2F63", pressed: "#C44DA8", text: "#F3E7F0", ids: ["a", "b", "x", "y"])
        shoulders("#3B2F63", pressed: "#C44DA8", text: "#F3E7F0", ids: ["l", "r"])
        systemPills("#3B2F63", pressed: "#C44DA8", w: 56, h: 22, names: ("ESC", "ENTER"), ink: ink, text: "#F3E7F0")
    }

    private mutating func pce() {
        let ink = "#C22B30"
        pair(left: "b", right: "a", spread: 82, slant: 12, d: 66)
        let c = dpadCentre()
        shell(.roundRect, x: 8 * u, y: padTop - 8 * u, w: W - 16 * u, h: 4 * u, ink)
        disc(c.x, c.y, dpadSize + 18 * u, "#CBCBC9", stroke: "#00000022")
        groove("b", "a", thickness: 84 * u, "#C6C6C4")
        style("dpad", "#2A2B30", pressed: "#60626B", stroke: "#00000055", look: .cross)
        faces("#2D2E34", pressed: "#62646E", ids: ["a", "b"], captions: ink)
        systemPills("#43444B", pressed: "#7A7C86", w: 60, h: 18, names: ("SELECT", "RUN"), ink: "#2D2E34")
    }
}
