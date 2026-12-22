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

    /// A console set (TV, console, pad) is data: every form has one, it stands on the floor of the wall cell and stays inside it, and
    /// nothing solid in the front layer covers the picture.
    func testConsoleSetsFitTheWallCell() {
        XCTAssertEqual(ConsoleArt.all.count, ConsoleForm.allCases.count)
        XCTAssertEqual(Set(ConsoleForm.allCases.map(\.artID)).count, ConsoleForm.allCases.count)
        let cell = CGRect(origin: .zero, size: ConsoleArt.grid)
        for form in ConsoleForm.allCases {
            guard let art = ConsoleArt.of(form) else { XCTFail("no drawing for \(form)"); continue }
            XCTAssertGreaterThan(art.back.count + art.front.count, 50, "\(form)")
            let all = (art.back + art.front).reduce(CGRect.null) { $0.union($1.bounds) }
            XCTAssertTrue(cell.insetBy(dx: -1, dy: -1).contains(all), "\(form) \(all)")
            XCTAssertGreaterThan(all.maxY, 160, "\(form) stands on the floor")
            XCTAssertTrue(cell.contains(art.screen), "\(form)")
            XCTAssertGreaterThan(art.screen.width / art.screen.height, 1.2, "\(form) has a landscape picture")
        }
        XCTAssertEqual(ConsoleArt.grid.height, 100 / Double(CabinetView.aspect), accuracy: 0.01)
    }

    func testConsoleArtPathsAndColours() {
        XCTAssertEqual(ConsoleArt.path("E10 20 4 2").boundingRect, CGRect(x: 6, y: 18, width: 8, height: 4))
        XCTAssertEqual(ConsoleArt.path("M0 0L10 0L10 -5.5Z").boundingRect, CGRect(x: 0, y: -5.5, width: 10, height: 5.5))
        XCTAssertEqual(ConsoleArt.color("#FF0000"), Color(.sRGB, red: 1, green: 0, blue: 0, opacity: 1))
        XCTAssertTrue(ConsoleArt.decode("not json").isEmpty)
    }

    func testHandheldFormsMatchTheRealProportions() {
        let want: [(String, HandheldForm)] = [("gb", .gameBoy), ("gbc", .gameBoyColor), ("wswan", .wonderSwan), ("ngpc", .pocketColor), ("pokemini", .mini),
                                              ("gba", .advance), ("gg", .gameGear), ("lynx", .lynx), ("psp", .psp), ("nds", .clamshell)]
        for (id, form) in want { XCTAssertEqual(WallPiece.of(systemID: id), .handheld(form), id) }
        XCTAssertEqual(Set(want.map(\.1)).count, want.count, "every shipped handheld has a body of its own")
        // Real hardware: the brick is taller than wide, the Color is narrower and taller still, the Neo Geo Pocket Color is a landscape unit.
        XCTAssertLessThan(HandheldForm.gameBoy.aspect, 1)
        XCTAssertLessThan(HandheldForm.gameBoyColor.aspect, HandheldForm.gameBoy.aspect)
        XCTAssertGreaterThan(HandheldForm.pocketColor.aspect, 1.5)
        XCTAssertGreaterThan(HandheldForm.advance.aspect, 1.5)
        XCTAssertGreaterThan(HandheldForm.psp.aspect, HandheldForm.advance.aspect)
        XCTAssertGreaterThan(HandheldForm.lynx.aspect, HandheldForm.gameGear.aspect)
        XCTAssertLessThan(HandheldForm.mini.widthFraction, HandheldForm.gameBoy.widthFraction, "the Mini is the smallest")
        // Screens: the wide ones are wide, the DS has two.
        for form in HandheldForm.allCases {
            let s = form.spec
            XCTAssertEqual(s.screens.count, form == .clamshell ? 2 : 1, "\(form)")
            XCTAssertEqual(s.bodies.count, s.screens.count, "\(form)")
            XCTAssertEqual(s.corners.count, 4, "\(form)")
        }
        let psp = HandheldForm.psp.spec.screens[0]
        XCTAssertEqual(psp.width / psp.height, 16.0 / 9.0, accuracy: 0.15)
        let gb = HandheldForm.gameBoy.spec.screens[0]
        XCTAssertEqual(gb.width / gb.height, 160.0 / 144.0, accuracy: 0.05)
    }

    /// A handheld never taller than its cabinet cell (rows stay aligned), and every part sits inside its body, every screen inside its bezel.
    func testHandheldPartsFitTheirBodiesAndTheCell() {
        let cellHeight = 100 / Double(CabinetView.aspect)
        for form in HandheldForm.allCases {
            let s = form.spec
            XCTAssertLessThanOrEqual(s.height * form.widthFraction, cellHeight, "\(form)")
            let body = CGRect(x: 0, y: 0, width: 100, height: s.height)
            for r in s.bezels + s.screens + s.bodies + s.shoulders { XCTAssertTrue(body.contains(r), "\(form) \(r)") }
            for (i, scr) in s.screens.enumerated() { XCTAssertTrue(s.bezels[i].contains(scr), "\(form) screen \(i)") }
            for part in s.parts { XCTAssertTrue(body.contains(part.footprint), "\(form) \(part)") }
            // No control sits on a screen.
            for part in s.parts { for bez in s.bezels where part.footprint.intersects(bez) { if case .lamp = part { continue }; if case .grille = part { continue }; XCTFail("\(form) \(part) overlaps a bezel") } }
        }
    }
}
