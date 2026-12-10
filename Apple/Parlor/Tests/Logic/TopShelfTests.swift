// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest

final class TopShelfTests: XCTestCase {
    private func game(_ t: String, played: TimeInterval? = nil, fave: Bool = false, sys: String = "NES") -> TopShelfCandidate {
        TopShelfCandidate(id: UUID(), title: t, systemName: sys, lastPlayedAt: played.map { Date(timeIntervalSince1970: $0) }, isFavorite: fave)
    }

    func testContinuePlayingIsNewestFirstAndOnlyPlayedGames() {
        let a = game("A", played: 100), b = game("B", played: 300), c = game("C"), d = game("D", played: 200)
        let s = TopShelfBuilder.snapshot(from: [a, b, c, d]) { _ in nil }
        XCTAssertEqual(s.continuePlaying.map(\.title), ["B", "D", "A"])
        XCTAssertTrue(s.favorites.isEmpty)
    }

    func testListsAreCapped() {
        let many = (0..<30).map { game("G\($0)", played: Double($0), fave: true) }
        let s = TopShelfBuilder.snapshot(from: many) { _ in nil }
        XCTAssertEqual(s.continuePlaying.count, TopShelfShared.maxContinue)
        XCTAssertEqual(s.favorites.count, TopShelfShared.maxFavorites)
        XCTAssertEqual(s.continuePlaying.first?.title, "G29")
    }

    func testFavoritesAreByTitleAndCarrySystemAndImage() {
        let z = game("Zed", fave: true, sys: "SNES"), a = game("apple", fave: true), n = game("Not a favorite")
        let s = TopShelfBuilder.snapshot(from: [z, n, a]) { $0.title == "Zed" ? "z.jpg" : nil }
        XCTAssertEqual(s.favorites.map(\.title), ["apple", "Zed"])
        XCTAssertEqual(s.favorites[1].subtitle, "SNES")
        XCTAssertEqual(s.favorites[1].image, "z.jpg")
        XCTAssertNil(s.favorites[0].image)
    }

    func testNothingIsShownForAnEmptyLibrary() {
        let s = TopShelfBuilder.snapshot(from: []) { _ in nil }
        XCTAssertTrue(s.isEmpty)
        XCTAssertTrue(TopShelfContentModel.sections(from: s) { _ in nil }.isEmpty)
    }

    func testSectionsOrderActionsAndMissingImages() {
        let a = game("A", played: 5, fave: true), b = game("B", played: 9)
        let s = TopShelfBuilder.snapshot(from: [a, b]) { $0.title == "A" ? "a.jpg" : "gone.jpg" }
        let sections = TopShelfContentModel.sections(from: s) { name in name == "a.jpg" ? URL(fileURLWithPath: "/x/a.jpg") : nil }
        XCTAssertEqual(sections.map(\.title), ["Continue playing", "Favorites"])
        XCTAssertEqual(sections[0].entries.map(\.title), ["B", "A"])
        XCTAssertNil(sections[0].entries[0].imageFile, "a picture that is not on disk is dropped, the item stays")
        XCTAssertEqual(sections[0].entries[1].imageFile?.lastPathComponent, "a.jpg")
        XCTAssertEqual(TopShelfLink.gameID(from: sections[1].entries[0].action), a.id)
    }

    func testLinkRoundTripAndRefusals() {
        let id = UUID()
        let url = TopShelfLink.url(forGame: id.uuidString)!
        XCTAssertEqual(url.absoluteString, "neonparlor://play?id=\(id.uuidString)")
        XCTAssertEqual(TopShelfLink.gameID(from: url), id)
        XCTAssertNil(TopShelfLink.url(forGame: "not-a-uuid"))
        XCTAssertNil(TopShelfLink.gameID(from: URL(string: "https://play?id=\(id.uuidString)")!))
        XCTAssertNil(TopShelfLink.gameID(from: URL(string: "neonparlor://seat?id=\(id.uuidString)")!))
        XCTAssertNil(TopShelfLink.gameID(from: URL(string: "neonparlor://play?id=zzz")!))
    }

    func testSnapshotFileRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("topshelf-\(UUID())")
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertNil(TopShelfShared.read(from: dir))
        let s = TopShelfBuilder.snapshot(from: [game("A", played: 1, fave: true)]) { _ in "a.jpg" }
        try TopShelfShared.write(s, to: dir)
        XCTAssertEqual(TopShelfShared.read(from: dir), s)
    }
}
