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
        XCTAssertEqual(WallPiece.of(systemID: "gb"), .handheld(.portrait))
        XCTAssertEqual(WallPiece.of(systemID: "gbc"), .handheld(.portrait))
        XCTAssertEqual(WallPiece.of(systemID: "wswan"), .handheld(.portrait))
        XCTAssertEqual(WallPiece.of(systemID: "gba"), .handheld(.landscape))
        XCTAssertEqual(WallPiece.of(systemID: "gg"), .handheld(.landscape))
        XCTAssertEqual(WallPiece.of(systemID: "lynx"), .handheld(.landscape))
        XCTAssertEqual(WallPiece.of(systemID: "psp"), .handheld(.wide))
        XCTAssertEqual(WallPiece.of(systemID: "nds"), .handheld(.clamshell))
        XCTAssertLessThan(HandheldForm.portrait.aspect, 1)
        XCTAssertGreaterThan(HandheldForm.landscape.aspect, 1.5)
        XCTAssertGreaterThan(HandheldForm.wide.aspect, HandheldForm.landscape.aspect)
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
