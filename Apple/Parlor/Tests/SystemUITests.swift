// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
import XCTest
@testable import Parlor

final class SystemUITests: XCTestCase {
    /// The screenshot rig passes `--layout shelf`; that once matched nothing and the cartridge shot showed the cabinet wall.
    func testLayoutLaunchArgumentNamesEveryLayout() {
        XCTAssertEqual(LibraryLayout(argument: "shelf"), .shelf)
        XCTAssertEqual(LibraryLayout(argument: "Shelves"), .shelf)
        for l in LibraryLayout.allCases {
            XCTAssertEqual(LibraryLayout(argument: "\(l)"), l)
            XCTAssertEqual(LibraryLayout(argument: l.rawValue), l)
        }
        XCTAssertNil(LibraryLayout(argument: "cartridges"))
    }

    func testGameSystemMirrorsRegistry() {
        XCTAssertEqual(GameSystem.all.map(\.id), SystemRegistry.systems.map(\.id))
        XCTAssertNil(GameSystem.all.first { $0.id == "parlor" })
        for s in SystemRegistry.systems { for e in s.extensions { XCTAssertEqual(GameSystem.byExtension(e.uppercased())?.id, s.id) } }
        XCTAssertEqual(GameSystem.byID("parlor")?.defaultCoreID, "bumperbash")  // legacy id resolves but is never listed
    }

    func testCoreInfoMirrorsRegistryAndCatalogHidesInternal() {
        XCTAssertEqual(CoreInfo.all.map(\.id), SystemRegistry.cores.map(\.id))
        XCTAssertNil(CoreCatalog.entries().first { $0.id == "bumperbash" })
    }

    /// The wall draws a handheld exactly for the systems whose era is handheld, a console set for every other system, and the
    /// cabinet only for the Parlor Arcade shelf and ids the table does not know.
    func testWallPieceFollowsEra() {
        for look in SystemLooks.all {
            let piece = WallPiece.of(systemID: look.id)
            if look.era == .handheld { XCTAssertEqual(piece, .handheld(HandheldForm.of(look)), look.id) } else { XCTAssertEqual(piece, .console(ConsoleForm.of(look)), look.id) }
            XCTAssertNotEqual(piece, .cabinet, "\(look.id) is a real system, not the arcade shelf")
        }
        XCTAssertEqual(WallPiece.of(systemID: "nes"), .console(.frontLoader))
        XCTAssertEqual(WallPiece.of(systemID: "psx"), .console(.discDeck))
        XCTAssertEqual(WallPiece.of(systemID: "parlor"), .cabinet)   // the Arcade shelf: the fallback look is "handheld" but is not a system
        XCTAssertEqual(WallPiece.of(systemID: "no-such-system"), .cabinet)
    }

    /// Every system in the registry has a piece of its own that is not a cabinet.
    func testEveryRegistrySystemHasAWallPiece() {
        for s in SystemRegistry.systems {
            XCTAssertNotEqual(WallPiece.of(systemID: s.id), .cabinet, s.id)
            XCTAssertNotNil(SystemLooks.look(s.id), s.id)
        }
    }

    /// Each shipped console gets its own body: no two systems share a silhouette (so none falls back to a common look).
    func testEveryShippedConsoleHasItsOwnBody() {
        let consoles = SystemLooks.all.filter { $0.era != .handheld }
        let forms = consoles.map { ConsoleForm.of($0) }
        XCTAssertEqual(Set(forms).count, forms.count, "every console has a body of its own")
        XCTAssertEqual(ConsoleForm.of(SystemLooks.look("nes")!), .frontLoader)
        XCTAssertEqual(ConsoleForm.of(SystemLooks.look("n64")!), .tripleLobe)
        XCTAssertEqual(ConsoleForm.of(SystemLooks.look("vb")!), .visor)
        XCTAssertEqual(ConsoleForm.of(SystemLooks.look("flash")!), .browser)
        XCTAssertEqual(ConsoleForm.of(SystemLooks.look("atari800")!), .keyboardComputer)
        // New systems fall back by media and era, never to the arcade cabinet.
        var disc = SystemLooks.look("psx")!; disc.id = "newdisc"
        XCTAssertEqual(ConsoleForm.of(disc), .discDeck)
        var web = SystemLooks.look("flash")!; web.id = "newweb"
        XCTAssertEqual(ConsoleForm.of(web), .browser)
        var old = SystemLooks.look("nes")!; old.id = "newcart"
        XCTAssertEqual(ConsoleForm.of(old), .frontLoader)
    }

    /// The drawings are data: every console and handheld body has one (and no drawing is left over), it stands on the floor of the wall cell
    /// and stays inside it, and the cover is inside the cell.
    func testDrawnPiecesFitTheWallCell() {
        let ids = ConsoleForm.allCases.map(\.artID) + HandheldForm.allCases.map(\.artID)
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertEqual(Set(ids), Set(ConsoleArt.all.keys))
        let cell = CGRect(origin: .zero, size: ConsoleArt.grid)
        for (id, art) in ConsoleArt.all {
            XCTAssertGreaterThan(art.back.count + art.front.count, 20, id)
            let all = art.extent
            XCTAssertTrue(cell.insetBy(dx: -1, dy: -1).contains(all), "\(id) \(all)")
            XCTAssertGreaterThan(all.maxY, 160, "\(id) stands on the floor")
            XCTAssertTrue(cell.contains(art.screen), id)
            XCTAssertGreaterThanOrEqual(art.screen.width / art.screen.height, 1, "\(id) has no upright picture")
        }
        XCTAssertEqual(ConsoleArt.grid.height, 100 / Double(CabinetView.aspect), accuracy: 0.01)
    }

    /// A wall of small machines needs no empty space above them; one cabinet among them keeps the full cell.
    @MainActor func testWallHeadroomIsTheTallestPiece() {
        XCTAssertEqual(WallPieceView.headroom(["psp"]), WallPieceView.room("psp"))
        XCTAssertGreaterThan(WallPieceView.room("psp"), 100)
        XCTAssertEqual(WallPieceView.headroom(["psp", "gb"]), WallPieceView.room("gb"))
        XCTAssertLessThan(WallPieceView.headroom(["psp", "n64"]), 20)
        XCTAssertEqual(WallPieceView.headroom(["psp", "parlor"]), 0)
        XCTAssertEqual(WallPieceView.headroom([]), 0)
    }

    func testConsoleArtPathsAndColours() {
        XCTAssertEqual(ConsoleArt.path("E10 20 4 2").boundingRect, CGRect(x: 6, y: 18, width: 8, height: 4))
        XCTAssertEqual(ConsoleArt.path("M0 0L10 0L10 -5.5Z").boundingRect, CGRect(x: 0, y: -5.5, width: 10, height: 5.5))
        XCTAssertEqual(ConsoleArt.color("#FF0000"), Color(.sRGB, red: 1, green: 0, blue: 0, opacity: 1))
        XCTAssertNil(ConsoleArt.decode("not a drawing"))
    }

    func testHandheldFormsMatchTheRealProportions() throws {
        let want: [(String, HandheldForm)] = [("gb", .gameBoy), ("gbc", .gameBoyColor), ("wswan", .wonderSwan), ("ngpc", .pocketColor), ("pokemini", .mini),
                                              ("gba", .advance), ("gg", .gameGear), ("lynx", .lynx), ("psp", .psp), ("nds", .clamshell)]
        for (id, form) in want {
            XCTAssertEqual(WallPiece.of(systemID: id), .handheld(form), id)
            XCTAssertEqual(form.artID, id)
        }
        XCTAssertEqual(Set(want.map(\.1)).count, HandheldForm.allCases.count, "every shipped handheld has a body of its own")
        // Real hardware: the brick is taller than wide, the Color narrower for its height, the Neo Geo Pocket Color is a landscape unit.
        func size(_ f: HandheldForm) throws -> CGSize { try XCTUnwrap(ConsoleArt.all[f.artID]).extent.size }
        func aspect(_ f: HandheldForm) throws -> Double { let s = try size(f); return s.width / s.height }
        XCTAssertLessThan(try aspect(.gameBoy), 1)
        XCTAssertLessThan(try aspect(.gameBoyColor), try aspect(.gameBoy))
        XCTAssertGreaterThan(try aspect(.pocketColor), 1.5)
        XCTAssertGreaterThan(try aspect(.advance), 1.5)
        XCTAssertGreaterThan(try aspect(.psp), try aspect(.advance))
        XCTAssertGreaterThan(try aspect(.lynx), try aspect(.gameGear))
        for f in HandheldForm.allCases where f != .mini { XCTAssertGreaterThan(try size(f).width, try size(.mini).width, "the Mini is the smallest") }
        // The pictures have the real screens' shapes.
        for (f, w, h) in [(HandheldForm.gameBoy, 160.0, 144.0), (.advance, 240, 160), (.clamshell, 256, 192), (.psp, 480, 272), (.lynx, 160, 102)] {
            let s = try XCTUnwrap(ConsoleArt.all[f.artID]).screen
            XCTAssertEqual(s.width / s.height, w / h, accuracy: 0.1, "\(f)")
        }
    }
}
