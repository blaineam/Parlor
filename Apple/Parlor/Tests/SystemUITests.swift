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
}
