// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest
@testable import Parlor

/// The identification and artwork pipeline with a fake network and a temporary cache: nothing real is downloaded.
final class LibraryIdentifyTests: XCTestCase {
    private var dir: URL!
    private var savedTransport: GameDatabase.Transport!
    private var savedArt: ArtworkService.Transport!

    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("parlor-identify-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        savedTransport = GameDatabase.transport; savedArt = ArtworkService.transport
        let d = dir!
        GameDatabase.directory = { d }
        ArtworkService.coversDirectory = { d }
    }
    override func tearDown() {
        GameDatabase.transport = savedTransport; ArtworkService.transport = savedArt
        GameDatabase.directory = { LibraryPaths.databases }; ArtworkService.coversDirectory = { LibraryPaths.covers }
        try? FileManager.default.removeItem(at: dir)
    }

    private static let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + Data(repeating: 1, count: 200)

    func testDiscDatComesFromRedumpWhenNoIntroHasNone() async {
        let requested = Box<[String]>([])
        GameDatabase.transport = { url in
            requested.value.append(url.path)
            if url.path.contains("/no-intro/") { return (Data(), 404) }
            return (Data("game (\n name \"Fake Disc (USA)\"\n rom ( name \"Fake Disc (USA).bin\" size 4 crc 0BADF00D serial \"SLUS-00001\" )\n)\n".utf8), 200)
        }
        let db = GameDatabase()
        let psx = GameSystem.byID("psx")!
        let r = await db.lookup(.init(serial: "SLUS_000.01"), system: psx, download: true)
        guard case .success(.some(let m)) = r else { return XCTFail("\(r)") }
        XCTAssertEqual(m.entry.name, "Fake Disc (USA)"); XCTAssertEqual(m.method, .serial)
        XCTAssertEqual(requested.value.count, 2)
        XCTAssertTrue(requested.value[0].hasSuffix("/metadat/no-intro/Sony - PlayStation.dat"))
        XCTAssertTrue(requested.value[1].hasSuffix("/metadat/redump/Sony - PlayStation.dat"))
        // Cached on disk: a fresh instance answers offline.
        GameDatabase.transport = { _ in throw URLError(.notConnectedToInternet) }
        let offline = await GameDatabase().lookup(.init(crcs: ["0BADF00D"]), system: psx, download: false)
        guard case .success(.some) = offline else { return XCTFail("cache not used: \(offline)") }
    }

    func testOfflineFailuresSayWhy() async {
        GameDatabase.transport = { _ in throw URLError(.notConnectedToInternet) }
        let gb = GameSystem.byID("gb")!
        let a = await GameDatabase().lookup(.init(crcs: ["1"]), system: gb, download: false)
        XCTAssertEqual(a.failure, .notDownloaded)
        let b = await GameDatabase().lookup(.init(crcs: ["1"]), system: gb, download: true)
        guard case .offline = b.failure else { return XCTFail("\(b)") }
        XCTAssertTrue(b.failure!.description.contains("Could not reach"))
    }

    func testArtworkFallsBackToMirrorAndOtherKinds() async {
        let tried = Box<[URL]>([])
        ArtworkService.transport = { url in
            tried.value.append(url)
            // The thumbnail server has nothing; the repository mirror has the title screen only.
            if url.host == "raw.githubusercontent.com", url.path.contains("Named_Titles") { return (Self.png, 200) }
            return (Data(), 404)
        }
        let gen = GameSystem.byID("genesis")!
        let r = await ArtworkService.fetch(system: gen, names: ["Fake Quest (USA, Europe)"])
        XCTAssertNotNil(r.data)
        XCTAssertEqual(tried.value.count, 4)   // boxart x2 hosts, then title x2 hosts
        XCTAssertEqual(tried.value[0].host, "thumbnails.libretro.com")
    }

    func testArtworkStopsQuicklyOffline() async {
        let count = Box(0)
        ArtworkService.transport = { _ in count.value += 1; throw URLError(.notConnectedToInternet) }
        let r = await ArtworkService.fetch(system: GameSystem.byID("gb")!, names: ["A", "B", "C"])
        XCTAssertNil(r.data)
        guard case .offline = r.outcome else { return XCTFail("\(r.outcome)") }
        XCTAssertEqual(count.value, 2)
    }

    func testRejectsNonImages() async {
        ArtworkService.transport = { _ in (Data("<html>not found</html>".utf8) + Data(repeating: 32, count: 200), 200) }
        let r = await ArtworkService.fetch(system: GameSystem.byID("gb")!, names: ["A"])
        XCTAssertNil(r.data)
        XCTAssertEqual(r.outcome, .notAvailable)
    }

    func testDSLayoutAutoFollowsRoom() {
        XCTAssertFalse(DSScreens.useSideBySide(.auto, viewSize: CGSize(width: 390, height: 844)))   // phone portrait
        XCTAssertTrue(DSScreens.useSideBySide(.auto, viewSize: CGSize(width: 844, height: 390)))    // phone landscape
        XCTAssertFalse(DSScreens.useSideBySide(.auto, viewSize: CGSize(width: 1024, height: 768)))  // iPad landscape: stacked is as large
        XCTAssertTrue(DSScreens.useSideBySide(.sideBySide, viewSize: CGSize(width: 390, height: 844)))
        XCTAssertFalse(DSScreens.useSideBySide(.stacked, viewSize: CGSize(width: 844, height: 390)))
        XCTAssertEqual(DSScreens.bottomScreen(sideBySide: false), CGRect(x: 0, y: 0.5, width: 1, height: 0.5))
        // Screen arrangement per core: melonDS DS has a list of layouts (Parlor uses one, no gap); melonDS 0.9.3 has one option.
        XCTAssertEqual(DSScreens.layoutOptions(core: "melonds_ds", sideBySide: false), ["melonds_number_of_screen_layouts": "1", "melonds_screen_layout1": "top-bottom", "melonds_screen_gap": "0"])
        XCTAssertEqual(DSScreens.layoutOptions(core: "melonds_ds", sideBySide: true)["melonds_screen_layout1"], "left-right")
        XCTAssertEqual(DSScreens.layoutOptions(core: "melonds", sideBySide: true), ["melonds_screen_layout": "Left/Right"])
    }

    func testPointerMapsThroughLetterboxAndTapsRegisterOnce() {
        let input = InputManager()
        XCTAssertNil(input.pointerSnapshot())
        input.pointerDown(x: 0.25, y: 0.75); input.pointerUp()     // a tap shorter than one frame
        let down = input.pointerSnapshot(), up = input.pointerSnapshot()
        XCTAssertEqual(down?.pressed, true); XCTAssertEqual(up?.pressed, false)
        XCTAssertNil(input.pointerSnapshot())
        input.pointerDown(x: 0.5, y: 0.5)
        XCTAssertEqual(input.pointerSnapshot()?.pressed, true)
        XCTAssertEqual(input.pointerSnapshot()?.pressed, true)     // held
        // 256x384 frame (stacked DS) aspect-fit into a wide 800x400 view: 267 px wide, centred.
        let sizes = GameRenderer.drawSize(view: (800, 400), texture: (256, 384), aspect: 256.0 / 384.0, scaling: .aspectFit)
        XCTAssertEqual(sizes.0, 400 * 256.0 / 384.0, accuracy: 0.01); XCTAssertEqual(sizes.1, 400, accuracy: 0.01)
    }
}

final class Box<T>: @unchecked Sendable { var value: T; init(_ v: T) { value = v } }

private extension Result {
    var failure: Failure? { if case .failure(let f) = self { return f }; return nil }
}
