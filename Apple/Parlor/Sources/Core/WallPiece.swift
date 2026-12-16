// SPDX-License-Identifier: AGPL-3.0-or-later
//
// WallPiece: which object the library wall draws for a game. Systems whose `Era` is `.handheld` are drawn as that handheld
// (see `Design/Handheld.swift`), every other system as its own console set on a TV with its pad (see `Design/Console.swift`),
// and only the Parlor Arcade shelf (and any id the table does not know) keeps the arcade cabinet. Pure data, Foundation-only;
// the desktop app still mirrors the older table in `crates/parlor-desktop/src/handheld.rs` and Android has no wall.
//
import Foundation
import CoreGraphics

// MARK: - Handheld parts

/// How a small part is painted. `accent` is the system colour; the rest are neutral plastics.
enum PartTone: Sendable { case accent, accentDim, dark, light, recess, led }

/// One control or detail on a handheld, in the 100-wide design grid.
enum HandheldPart: Sendable, Equatable {
    /// A d-pad plus; `arm` is half its length.
    case cross(CGPoint, arm: Double)
    /// A recessed well (round d-pad or button-cluster surround).
    case ring(CGPoint, r: Double)
    /// A thumb stick or clicky pad: a dished disc.
    case stick(CGPoint, r: Double)
    case button(CGPoint, r: Double, tone: PartTone)
    /// A start/select pill or a tilted recess; `angle` in degrees.
    case pill(CGPoint, w: Double, h: Double, angle: Double, tone: PartTone)
    /// A speaker grille of parallel slits, `length` long, tilted `angle` degrees from vertical.
    case slits(CGPoint, count: Int, length: Double, angle: Double)
    /// A speaker grille of dots.
    case grille(CGPoint, cols: Int, rows: Int, pitch: Double)
    case lamp(CGPoint, r: Double)
    /// A dark slot or window (cartridge slot, IR window).
    case slot(CGRect, tone: PartTone)

    /// Pitch between slits of a `.slits` grille.
    static let slitPitch = 3.2

    /// The box the part occupies, generous for tilted parts: a part must stay inside its body.
    var footprint: CGRect {
        switch self {
        case .cross(let c, let arm): return CGRect(x: c.x - arm, y: c.y - arm, width: arm * 2, height: arm * 2)
        case .ring(let c, let r), .stick(let c, let r), .lamp(let c, let r), .button(let c, let r, _):
            return CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
        case .pill(let c, let w, let h, let angle, _):
            let a = angle * .pi / 180
            let hw = (abs(w * cos(a)) + abs(h * sin(a))) / 2, hh = (abs(w * sin(a)) + abs(h * cos(a))) / 2
            return CGRect(x: c.x - hw, y: c.y - hh, width: hw * 2, height: hh * 2)
        case .slits(let c, let count, let length, let angle):
            let a = angle * .pi / 180
            let hw = Double(count - 1) * Self.slitPitch / 2 + abs(length * sin(a)) / 2 + 1, hh = abs(length * cos(a)) / 2 + 1
            return CGRect(x: c.x - hw, y: c.y - hh, width: hw * 2, height: hh * 2)
        case .grille(let c, let cols, let rows, let pitch):
            let w = Double(cols - 1) * pitch + 1.6, h = Double(rows - 1) * pitch + 1.6
            return CGRect(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h)
        case .slot(let r, _): return r
        }
    }
}

/// Every part of a handheld in the 100-wide design grid. `screens[0]` holds the cover.
struct HandheldSpec: Sendable {
    var height: Double
    /// Corner radii of the first body: top-leading, top-trailing, bottom-trailing, bottom-leading. A second body (the DS lid) is the same flipped.
    var corners: [Double]
    var bodies: [CGRect]
    var bezels: [CGRect]
    var screens: [CGRect]
    /// The dark glass or plastic around each screen (`0xRRGGBB`, always a cool neutral).
    var bezelTone: UInt32
    var parts: [HandheldPart]
    var hinge: CGRect? = nil
    var stripe: CGRect? = nil
    var label: CGPoint? = nil
    /// Shoulder-button tabs along the top edge.
    var shoulders: [CGRect] = []
}

/// One body per real device family, each with its own proportions and control layout. Original, generic shapes: no logos, no console
/// silhouettes copied, no wordmarks; the system colour is the accent and the shell colour comes from `SystemLooks`.
enum HandheldForm: String, CaseIterable, Sendable {
    /// Upright brick, screen over a d-pad and two round buttons in a tilted well, slanted start/select, diagonal speaker slits, bottom-right swept round.
    case gameBoy
    /// Shorter and rounder than the brick, a power lamp beside the screen.
    case gameBoyColor
    /// Wide, round-ended, a screen between the controls, shoulder tabs on top, speaker slits under the d-pad.
    case advance
    /// Two screens on a hinge: speaker grilles around the top one, d-pad, four buttons and start/select around the lower one.
    case clamshell
    /// Very wide, one big wide screen, d-pad over a stick on the left, four symbol buttons on the right.
    case psp
    /// Wide, a large screen between a d-pad and two buttons, a start button on top.
    case gameGear
    /// Widest and shallowest, bulged grips, option buttons on the top edge.
    case lynx
    /// Landscape, screen between two button groups, a start button.
    case wonderSwan
    /// Landscape, a near-square screen, a dished clicky stick on the left, two buttons and an option button on the right.
    case pocketColor
    /// Small and squat with a rounded body, a cartridge slot on top and a C button.
    case mini

    /// Design grid: always 100 wide; this is its height.
    var gridHeight: Double { spec.height }
    /// Body width / height.
    var aspect: Double { 100 / gridHeight }
    /// Share of the wall cell's width the body takes: the upright ones are narrower so they stand about as tall as their neighbours,
    /// and the small ones (the Mini) really are smaller.
    var widthFraction: Double {
        switch self {
        case .gameBoy: return 0.78
        case .gameBoyColor: return 0.72
        case .mini: return 0.62
        default: return 1
        }
    }
    var spec: HandheldSpec { Self.specs[self]! }

    /// Explicit shapes for the shipped handhelds; anything new falls back to its native screen: two screens = clamshell,
    /// a wide screen = psp, a landscape one = advance, else the upright brick.
    static func of(_ look: SystemLook) -> HandheldForm {
        switch look.id {
        case "gb": return .gameBoy
        case "gbc": return .gameBoyColor
        case "gba": return .advance
        case "nds": return .clamshell
        case "psp": return .psp
        case "gg": return .gameGear
        case "lynx": return .lynx
        case "wswan": return .wonderSwan
        case "ngpc": return .pocketColor
        case "pokemini": return .mini
        default:
            if look.native.screens > 1 { return .clamshell }
            let r = Double(look.native.width) / Double(max(1, look.native.height))
            return r >= 1.7 ? .psp : r >= 1.3 ? .advance : .gameBoy
        }
    }

    private static func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }
    private static func r(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> CGRect { CGRect(x: x, y: y, width: w, height: h) }

        // 90 x 148 mm brick: the screen sits in a wide dark bezel, the buttons in a tilted well.
    private static let spec_gameBoy = HandheldSpec(
        height: 164, corners: [4, 4, 24, 4],
        bodies: [r(0, 0, 100, 164)], bezels: [r(9, 8, 82, 74)], screens: [r(19, 15, 62, 56)], bezelTone: 0x4A4B58,
        parts: [
            .lamp(p(14, 36), r: 1.5),
            .ring(p(27, 119), r: 12.5), .cross(p(27, 119), arm: 8),
            .pill(p(76, 112), w: 32, h: 17, angle: -24, tone: .recess),
            .button(p(84, 105), r: 6.2, tone: .accent), .button(p(69, 114), r: 6.2, tone: .accentDim),
            .pill(p(40, 143), w: 10, h: 3.4, angle: -25, tone: .dark), .pill(p(56, 140), w: 10, h: 3.4, angle: -25, tone: .dark),
            .slits(p(80, 148), count: 6, length: 13, angle: 32),
        ],
        stripe: r(14, 77, 72, 1.6), label: p(50, 94))
        // 75 x 133 mm: narrower and rounder, a power lamp left of the screen, no printed stripes.
    private static let spec_gameBoyColor = HandheldSpec(
        height: 178, corners: [7, 7, 18, 18],
        bodies: [r(0, 0, 100, 178)], bezels: [r(6, 6, 88, 70)], screens: [r(20, 12, 60, 54)], bezelTone: 0x1D1E26,
        parts: [
            .lamp(p(12.5, 38), r: 1.5),
            .ring(p(26, 118), r: 12), .cross(p(26, 118), arm: 7.5),
            .pill(p(74, 112), w: 31, h: 16, angle: -22, tone: .recess),
            .button(p(81, 105), r: 6, tone: .accent), .button(p(67, 113), r: 6, tone: .accentDim),
            .pill(p(40, 144), w: 10, h: 3.4, angle: -25, tone: .dark), .pill(p(56, 142), w: 10, h: 3.4, angle: -25, tone: .dark),
            .slits(p(80, 157), count: 6, length: 12, angle: 30),
        ],
        label: p(50, 90))
        // 144 x 82 mm: round-ended, shoulder tabs, the d-pad and speaker on the left, the buttons and start/select on the right.
    private static let spec_advance = HandheldSpec(
        height: 57, corners: [9, 9, 20, 20],
        bodies: [r(0, 0, 100, 57)], bezels: [r(22, 6, 56, 44)], screens: [r(28, 12.5, 44, 29.3)], bezelTone: 0x1A1B22,
        parts: [
            .lamp(p(25, 9), r: 0.9),
            .ring(p(12.5, 24), r: 8.5), .cross(p(12.5, 24), arm: 5.4),
            .slits(p(12, 44.5), count: 5, length: 7, angle: 30),
            .pill(p(88, 25.5), w: 16, h: 10, angle: -30, tone: .recess),
            .button(p(92.5, 22), r: 3.8, tone: .accent), .button(p(83.5, 28.5), r: 3.8, tone: .accentDim),
            .pill(p(83, 46), w: 6, h: 2.2, angle: -25, tone: .dark), .pill(p(92, 44), w: 6, h: 2.2, angle: -25, tone: .dark),
        ],
        shoulders: [r(3, 0, 19, 2.6), r(78, 0, 19, 2.6)])
        // Two screens on a hinge; the lower half carries the controls.
    private static let spec_clamshell = HandheldSpec(
        height: 111, corners: [12, 12, 4, 4],
        bodies: [r(0, 0, 100, 52), r(0, 59, 100, 52)], bezels: [r(21, 4, 58, 44), r(21, 63, 58, 44)],
        screens: [r(24, 6.5, 52, 39), r(24, 65.5, 52, 39)], bezelTone: 0x15161C,
        parts: [
            .grille(p(11, 22), cols: 3, rows: 6, pitch: 2.5), .grille(p(89, 22), cols: 3, rows: 6, pitch: 2.5),
            .lamp(p(7, 49), r: 0.9),
            .ring(p(10.5, 84), r: 7.6), .cross(p(10.5, 84), arm: 4.8),
            .button(p(89.5, 75.5), r: 2.9, tone: .accentDim), .button(p(83.5, 82), r: 2.9, tone: .accentDim),
            .button(p(95.5, 82), r: 2.9, tone: .accent), .button(p(89.5, 88.5), r: 2.9, tone: .accentDim),
            .pill(p(90.5, 97), w: 6, h: 2.2, angle: 0, tone: .dark), .pill(p(90.5, 101), w: 6, h: 2.2, angle: 0, tone: .dark),
            .lamp(p(9.5, 99), r: 1),
        ],
        hinge: r(8, 51, 84, 9))
        // 170 x 74 mm: gloss black, thin bezel round a wide screen.
    private static let spec_psp = HandheldSpec(
        height: 44, corners: [13, 13, 13, 13],
        bodies: [r(0, 0, 100, 44)], bezels: [r(20, 4, 60, 36)], screens: [r(22.5, 6.5, 55, 31)], bezelTone: 0x0A0B10,
        parts: [
            .grille(p(8, 6), cols: 3, rows: 2, pitch: 2), .grille(p(92, 6), cols: 3, rows: 2, pitch: 2),
            .ring(p(10.5, 16), r: 6.4), .cross(p(10.5, 16), arm: 4.2), .stick(p(11, 30), r: 3.2),
            .button(p(89.5, 11), r: 2.6, tone: .accentDim), .button(p(84.5, 16.5), r: 2.6, tone: .accentDim),
            .button(p(94.5, 16.5), r: 2.6, tone: .accent), .button(p(89.5, 22), r: 2.6, tone: .accentDim),
            .pill(p(85, 35), w: 5.5, h: 2, angle: 0, tone: .dark), .pill(p(93, 35), w: 5.5, h: 2, angle: 0, tone: .dark),
            .lamp(p(17.5, 38.5), r: 0.8),
        ])
        // 190 x 93 mm: wide body, a big screen, a d-pad left, two buttons right, start at the top right.
    private static let spec_gameGear = HandheldSpec(
        height: 50, corners: [9, 9, 9, 9],
        bodies: [r(0, 0, 100, 50)], bezels: [r(25, 3.5, 50, 42)], screens: [r(29.5, 6.5, 41, 36.9)], bezelTone: 0x15161B,
        parts: [
            .lamp(p(21.5, 9), r: 0.9),
            .ring(p(12, 24), r: 9), .cross(p(12, 24), arm: 5.8),
            .pill(p(88, 27.5), w: 19, h: 9, angle: -26, tone: .recess),
            .button(p(94, 25), r: 3.8, tone: .accent), .button(p(84.5, 30), r: 3.8, tone: .accentDim),
            .pill(p(90, 9), w: 6, h: 2.4, angle: 0, tone: .dark),
            .slits(p(86, 43), count: 4, length: 4.5, angle: 0),
        ])
        // 270 x 108 mm: the widest, bulged grips, option buttons along the top, A and B on the right.
    private static let spec_lynx = HandheldSpec(
        height: 42, corners: [7, 7, 14, 14],
        bodies: [r(0, 0, 100, 42)], bezels: [r(22, 3, 56, 35)], screens: [r(25.5, 5.5, 49, 30.9)], bezelTone: 0x0E0F13,
        parts: [
            .ring(p(11, 21), r: 8.2), .cross(p(11, 21), arm: 5.2),
            .button(p(92, 16.5), r: 4.3, tone: .accent), .button(p(83, 25), r: 4.3, tone: .accentDim),
            .pill(p(10, 5.5), w: 5.5, h: 2.2, angle: 0, tone: .dark), .pill(p(17, 5.5), w: 5.5, h: 2.2, angle: 0, tone: .dark),
            .pill(p(90, 5.5), w: 5.5, h: 2.2, angle: 0, tone: .dark),
            .slits(p(11, 35.5), count: 3, length: 3.6, angle: 0),
        ],
        shoulders: [r(0, 12, 4, 18), r(96, 12, 4, 18)])
        // 121 x 74 mm held sideways: two groups of buttons round the screen.
    private static let spec_wonderSwan = HandheldSpec(
        height: 62, corners: [10, 10, 10, 10],
        bodies: [r(0, 0, 100, 62)], bezels: [r(24, 7, 52, 36)], screens: [r(28, 10.5, 44, 28.3)], bezelTone: 0x2A2B32,
        parts: [
            .lamp(p(21, 11), r: 0.9),
            .button(p(12, 20), r: 2.3, tone: .dark), .button(p(6.5, 26), r: 2.3, tone: .dark),
            .button(p(17.5, 26), r: 2.3, tone: .dark), .button(p(12, 32), r: 2.3, tone: .dark),
            .button(p(89, 25), r: 3.7, tone: .accent), .button(p(81, 32), r: 3.7, tone: .accentDim),
            .pill(p(88, 48), w: 7, h: 2.6, angle: 0, tone: .dark),
            .grille(p(14, 50), cols: 4, rows: 2, pitch: 2.4),
        ],
        stripe: r(24, 46, 52, 1.4))
        // 128 x 75 mm held sideways: a dished clicky stick on the left, a near-square screen, two buttons and an option button.
    private static let spec_pocketColor = HandheldSpec(
        height: 58, corners: [9, 9, 16, 16],
        bodies: [r(0, 0, 100, 58)], bezels: [r(27, 5, 46, 44)], screens: [r(31, 8.5, 38, 36.2)], bezelTone: 0x16171C,
        parts: [
            .lamp(p(24, 9), r: 0.9),
            .ring(p(13.5, 26), r: 9.5), .stick(p(13.5, 26), r: 6),
            .pill(p(86, 29), w: 22, h: 11, angle: -26, tone: .recess),
            .button(p(91, 26), r: 4.2, tone: .accent), .button(p(81.5, 31.5), r: 4.2, tone: .accentDim),
            .pill(p(87, 47), w: 9, h: 3, angle: 0, tone: .dark),
            .slits(p(13, 48), count: 3, length: 4.5, angle: 0),
        ])
        // 58 x 74 mm: a rounded body, the cartridge sliding in at the top, a D-pad, A and B, a C button.
    private static let spec_mini = HandheldSpec(
        height: 128, corners: [24, 24, 24, 24],
        bodies: [r(0, 0, 100, 128)], bezels: [r(13, 13, 74, 52)], screens: [r(17, 17, 66, 44)], bezelTone: 0x2B2E3A,
        parts: [
            .slot(r(30, 0, 40, 4), tone: .dark),
            .ring(p(28, 93), r: 11), .cross(p(28, 93), arm: 7),
            .pill(p(72, 95), w: 28, h: 15, angle: -24, tone: .recess),
            .button(p(79, 89), r: 5.2, tone: .accent), .button(p(65, 98), r: 5.2, tone: .accentDim),
            .pill(p(50, 105), w: 9, h: 4, angle: 0, tone: .dark),
            .slits(p(50, 119), count: 5, length: 8, angle: 0),
        ],
        label: p(50, 73))

    static let specs: [HandheldForm: HandheldSpec] = [
        .gameBoy: spec_gameBoy,
        .gameBoyColor: spec_gameBoyColor,
        .advance: spec_advance,
        .clamshell: spec_clamshell,
        .psp: spec_psp,
        .gameGear: spec_gameGear,
        .lynx: spec_lynx,
        .wonderSwan: spec_wonderSwan,
        .pocketColor: spec_pocketColor,
        .mini: spec_mini,
    ]
}

// MARK: - Consoles

/// The TV a console is set up on.
enum TVStyle: String, Sendable, CaseIterable {
    /// Small chunky tube with side knobs and a rabbit-ear antenna.
    case tube8
    /// Bigger tube with a speaker strip.
    case tube16
    /// Late-90s flat-faced set.
    case slim
    /// A computer monitor on a stand (web games).
    case monitor
    /// No TV: the console is its own screen (the Virtual Boy visor).
    case none
}

/// The controller that sits in front of the console.
enum PadStyle: String, Sendable, CaseIterable {
    case rect, snes, trident, grips, boomerang, stick, keypad, tentacle, visor, mouse, none
}

/// One console body per real console family. Original silhouettes and layouts, no wordmarks or logos.
enum ConsoleForm: String, CaseIterable, Sendable {
    /// Grey top-loader box: a hinged front door, two pad ports, power and reset.
    case frontLoader
    /// Soft rounded box with a recessed slot, three buttons and two ports.
    case softBox
    /// Three-lobed wedge with a top cartridge slot and four front ports.
    case tripleLobe
    /// Slab with a round disc lid on top and ports and buttons down the front.
    case discDeck
    /// Black round-shouldered box with a ring round the slot, sliders and two ports.
    case roundTop
    /// Chamfered black wedge with a top slot, a card slot and a colour band.
    case wedge
    /// Small boxy console with two port bays and a slot.
    case compactBox
    /// Black body with a ridged top, a panel front and a row of switches.
    case woodSide
    /// Wide slab, a big top slot, four ports in a row.
    case wideSlab
    /// A computer: slot bay above a full key grid.
    case keyboardComputer
    /// Black slab with thin silver trim, a panel and four switches.
    case blackSlab
    /// Tiny pale box with a card slot, small footprint.
    case card
    /// Chunky glossy black tower with vent lines.
    case tower
    /// Black body with a lobe at each end and a round centre.
    case winged
    /// A visor on a tripod stand.
    case visor
    /// A hobbyist's keypad board.
    case hexBoard
    /// An open circuit board with chips and two ports.
    case circuitBoard
    /// A keyboard under a monitor window.
    case browser

    /// Explicit shapes for every shipped system; anything new falls back by media (a disc: the deck) or era.
    static func of(_ look: SystemLook) -> ConsoleForm {
        switch look.id {
        case "nes": return .frontLoader
        case "snes": return .softBox
        case "n64": return .tripleLobe
        case "psx": return .discDeck
        case "genesis": return .roundTop
        case "sms": return .wedge
        case "sg1000": return .compactBox
        case "atari2600": return .woodSide
        case "atari5200": return .wideSlab
        case "atari800": return .keyboardComputer
        case "atari7800": return .blackSlab
        case "pce": return .card
        case "supergrafx": return .tower
        case "jaguar": return .winged
        case "vb": return .visor
        case "chip8": return .hexBoard
        case "uzebox": return .circuitBoard
        case "flash": return .browser
        default:
            if look.era == .web { return .browser }
            if look.media.kind == .disc { return .discDeck }
            return look.era == .bit8 ? .frontLoader : .softBox
        }
    }

    /// Height of the console body itself in the 100-wide grid.
    var height: Double {
        switch self {
        case .frontLoader: return 36
        case .softBox: return 32
        case .tripleLobe: return 38
        case .discDeck: return 36
        case .roundTop: return 36
        case .wedge: return 34
        case .compactBox: return 30
        case .woodSide: return 38
        case .wideSlab: return 36
        case .keyboardComputer: return 44
        case .blackSlab: return 34
        case .card: return 28
        case .tower: return 40
        case .winged: return 38
        case .visor: return 112
        case .hexBoard: return 44
        case .circuitBoard: return 38
        case .browser: return 22
        }
    }

    var tv: TVStyle {
        switch self {
        case .frontLoader, .compactBox, .woodSide, .keyboardComputer, .hexBoard, .circuitBoard, .wideSlab, .blackSlab, .wedge: return .tube8
        case .softBox, .roundTop, .card, .tower: return .tube16
        case .tripleLobe, .discDeck, .winged: return .slim
        case .visor: return .none
        case .browser: return .monitor
        }
    }

    var pad: PadStyle {
        switch self {
        case .frontLoader, .wedge, .compactBox, .card, .tower: return .rect
        case .softBox, .circuitBoard: return .snes
        case .tripleLobe: return .trident
        case .discDeck: return .grips
        case .roundTop: return .boomerang
        case .woodSide, .blackSlab, .keyboardComputer: return .stick
        case .wideSlab: return .keypad
        case .winged: return .tentacle
        case .visor: return .visor
        case .hexBoard: return .none
        case .browser: return .mouse
        }
    }

    /// Where the pad's cable meets the console's front edge (x in the grid).
    var portX: Double {
        switch self {
        case .frontLoader: return 16
        case .softBox: return 24
        case .tripleLobe: return 22
        case .discDeck: return 16
        case .roundTop: return 22
        case .wedge: return 66
        case .compactBox: return 20
        case .wideSlab: return 20
        case .blackSlab: return 18
        case .circuitBoard: return 20
        default: return 40
        }
    }
}

/// Vertical budget of a console set on the wall cell (design grid, 168 tall): pad zone at the bottom, console above, TV on top.
enum ConsoleLayout {
    static let cellHeight = 168.0
    static let padZone = 28.0
    static let padHeight = 24.0
    static let antenna = 14.0

    static func tvHeight(_ s: TVStyle) -> Double {
        switch s { case .tube8, .tube16: return 72; case .slim: return 78; case .monitor: return 82; case .none: return 0 }
    }
    /// Space above the TV that the antenna takes.
    static func headroom(_ s: TVStyle) -> Double { s == .tube8 ? antenna : 0 }

    /// Total height the set takes, top of antenna to bottom of pad.
    static func totalHeight(_ f: ConsoleForm) -> Double {
        let pad = f.pad == .none ? 4 : padZone
        let tv = f.tv == .none ? 0 : ConsoleLayout.tvHeight(f.tv) - 1 + headroom(f.tv)
        return pad + f.height + tv
    }
}

// MARK: - Wall piece

enum WallPiece: Equatable, Sendable {
    case cabinet
    case handheld(HandheldForm)
    case console(ConsoleForm)

    /// A system the table does not know (and the Parlor Arcade shelf) stays a cabinet; a handheld era is a handheld; every other system
    /// is a console.
    static func of(systemID: String) -> WallPiece {
        guard let look = SystemLooks.look(systemID) else { return .cabinet }
        return look.era == .handheld ? .handheld(HandheldForm.of(look)) : .console(ConsoleForm.of(look))
    }
}
