// SPDX-License-Identifier: AGPL-3.0-or-later
//
// WallPiece: which object the library wall draws for a game. Systems whose `Era` is `.handheld` are drawn as that handheld
// and every other system as its own console set on a TV with its pad (drawn by `ArtPieceView` in `Design/Console.swift`),
// and only the Parlor Arcade shelf (and any id the table does not know) keeps the arcade cabinet. Pure data, Foundation-only;
// the desktop app mirrors it in `crates/parlor-desktop/src/{handheld,console}.rs` and Android in `library/WallPiece.kt`.
//
import Foundation

// MARK: - Handhelds

/// One body per real device family, with the real machine's proportions, controls and colours. The drawings are data (`ConsoleArt`), made by
/// `scripts/console-art/gen.py` from the measurements in `docs/CONSOLE-SHAPES.md`; no logos and no wordmarks.
enum HandheldForm: String, CaseIterable, Sendable {
    /// Upright brick, screen over a d-pad and two round buttons in a tilted well, slanted start/select, six speaker slits, bottom-right swept round.
    case gameBoy
    /// Smaller and rounder than the brick, a dark curved lens round the screen, a round dotted speaker.
    case gameBoyColor
    /// Wide, pale grips, a screen between the controls, start and select under the d-pad, speaker slits on the right.
    case advance
    /// Two screens on a hinge: speaker grilles around the top one, d-pad, four buttons and start/select around the lower one.
    case clamshell
    /// Very wide, one big wide screen, four split keys over a nub on the left, four symbol buttons on the right.
    case psp
    /// Wide, a tapered lens between a round pad and two buttons, a start button above them.
    case gameGear
    /// Widest and shallowest, bulged grips, two pairs of buttons with the speaker between them.
    case lynx
    /// Landscape, two diamonds of keys on the left, two buttons low on the right.
    case wonderSwan
    /// Landscape, a near-square screen, a dished clicky stick on the left, two buttons and an option button on the right.
    case pocketColor
    /// Small and squat, an oval lens, a big cross, two buttons and a C button.
    case mini

    /// The system whose drawing this body uses in `data/console-art.json`.
    var artID: String {
        switch self {
        case .gameBoy: return "gb"
        case .gameBoyColor: return "gbc"
        case .advance: return "gba"
        case .clamshell: return "nds"
        case .psp: return "psp"
        case .gameGear: return "gg"
        case .lynx: return "lynx"
        case .wonderSwan: return "wswan"
        case .pocketColor: return "ngpc"
        case .mini: return "pokemini"
        }
    }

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
}

// MARK: - Consoles

/// One console set per real console family. The drawings are data (`ConsoleArt`), made by `scripts/console-art/gen.py` from the research in
/// `docs/CONSOLE-SHAPES.md`; recognisable by shape and era, with no wordmarks or logos.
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

    /// The system whose drawing this body uses in `data/console-art.json` (each body is one real console, its pad and a TV of its years).
    var artID: String {
        switch self {
        case .frontLoader: return "nes"
        case .softBox: return "snes"
        case .tripleLobe: return "n64"
        case .discDeck: return "psx"
        case .roundTop: return "genesis"
        case .wedge: return "sms"
        case .compactBox: return "sg1000"
        case .woodSide: return "atari2600"
        case .wideSlab: return "atari5200"
        case .keyboardComputer: return "atari800"
        case .blackSlab: return "atari7800"
        case .card: return "pce"
        case .tower: return "supergrafx"
        case .winged: return "jaguar"
        case .visor: return "vb"
        case .hexBoard: return "chip8"
        case .circuitBoard: return "uzebox"
        case .browser: return "flash"
        }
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
