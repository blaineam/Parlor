// SPDX-License-Identifier: AGPL-3.0-or-later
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

    /// The wall draws a handheld exactly for the systems whose era is handheld, a cabinet for everything else.
    func testWallPieceFollowsEra() {
        for look in SystemLooks.all {
            let piece = WallPiece.of(systemID: look.id)
            if look.era == .handheld { XCTAssertEqual(piece, .handheld(HandheldForm.of(look)), look.id) } else { XCTAssertEqual(piece, .cabinet, look.id) }
        }
        XCTAssertEqual(WallPiece.of(systemID: "nes"), .cabinet)
        XCTAssertEqual(WallPiece.of(systemID: "psx"), .cabinet)
        XCTAssertEqual(WallPiece.of(systemID: "parlor"), .cabinet)   // the Arcade shelf: the fallback look is "handheld" but is not a system
        XCTAssertEqual(WallPiece.of(systemID: "no-such-system"), .cabinet)
    }

    func testHandheldFormsMatchTheRealProportions() {
        let want: [(String, HandheldForm)] = [("gb", .gameBoy), ("gbc", .gameBoyColor), ("wswan", .wonderSwan), ("ngpc", .pocketColor), ("pokemini", .mini),
                                              ("gba", .advance), ("gg", .gameGear), ("lynx", .lynx), ("psp", .psp), ("nds", .clamshell)]
        for (id, form) in want { XCTAssertEqual(WallPiece.of(systemID: id), .handheld(form), id) }
        XCTAssertEqual(Set(want.map(\.1)).count, want.count, "every shipped handheld has a body of its own")
        XCTAssertLessThan(HandheldForm.gameBoy.aspect, 1)
        XCTAssertLessThan(HandheldForm.pocketColor.aspect, HandheldForm.gameBoy.aspect)
        XCTAssertGreaterThan(HandheldForm.advance.aspect, 1.5)
        XCTAssertGreaterThan(HandheldForm.psp.aspect, HandheldForm.advance.aspect)
    }

    /// A handheld never taller than its cabinet cell (rows stay aligned), and every part sits inside its body.
    func testHandheldPartsFitTheirBodiesAndTheCell() {
        let cellHeight = 100 / Double(CabinetView.aspect)
        let bounds = CGRect(x: 0, y: 0, width: 100, height: 0)
        for form in HandheldForm.allCases {
            let s = form.spec
            XCTAssertLessThanOrEqual(s.height * form.widthFraction, cellHeight, "\(form)")
            let body = CGRect(x: 0, y: 0, width: bounds.width, height: s.height)
            for r in s.bezels + s.screens + s.bodies { XCTAssertTrue(body.contains(r), "\(form) \(r)") }
            for (i, scr) in s.screens.enumerated() { XCTAssertTrue(s.bezels[i].contains(scr), "\(form) screen \(i)") }
            for p in s.buttons + s.pills + s.dots + [s.dpad] { XCTAssertTrue(body.contains(p), "\(form) \(p)") }
        }
    }
}
