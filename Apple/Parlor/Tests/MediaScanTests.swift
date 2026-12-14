// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest
import SwiftUI
import SwiftData
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import Parlor

/// Printed labels (colour from the cover) and the opt-in ScreenScraper cartridge/disc scans.
final class Counter: @unchecked Sendable { private let l = NSLock(); private var n = 0; func bump() -> Int { l.lock(); defer { l.unlock() }; n += 1; return n }; var value: Int { l.lock(); defer { l.unlock() }; return n } }

@MainActor
final class MediaScanTests: XCTestCase {
    // Shape of a screenscraper.fr jeuInfos.php answer (trimmed to what Parlor reads).
    nonisolated static let fixture = """
    {"header":{"APIversion":"2.0"},"response":{"jeu":{"id":"3","noms":[{"region":"us","text":"Example Land"}],
     "medias":[
      {"type":"box-2D","parent":"jeu","url":"https://www.screenscraper.fr/medias/4/3/box-2D(us).png","region":"us","format":"png"},
      {"type":"support-2D","parent":"jeu","url":"https://www.screenscraper.fr/medias/4/3/support-2D(jp).png","region":"jp","format":"png"},
      {"type":"support-2D","parent":"jeu","url":"https://www.screenscraper.fr/medias/4/3/support-2D(us).png","region":"us","format":"png"},
      {"type":"support-texture","parent":"jeu","url":"https://www.screenscraper.fr/medias/4/3/support-texture(us).png","region":"us","format":"png"}
     ]}}}
    """.data(using: .utf8)!

    private func png(_ w: Int, _ h: Int, rgb: (UInt8, UInt8, UInt8)) -> Data {
        var px = [UInt8](); for _ in 0..<(w * h) { px += [rgb.0, rgb.1, rgb.2, 255] }
        let ctx = px.withUnsafeMutableBytes { CGContext(data: $0.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)! }
        let out = NSMutableData()
        let d = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(d, ctx.makeImage()!, nil); CGImageDestinationFinalize(d)
        return out as Data
    }

    // MARK: label colours

    func testAccentFollowsTheDominantColourfulHue() {
        var px = [UInt8]()
        for _ in 0..<200 { px += [20, 20, 22, 255] }            // near-black border: ignored
        for _ in 0..<120 { px += [30, 90, 230, 255] }           // blue picture
        for _ in 0..<10 { px += [220, 40, 40, 255] }            // a little red
        let a = LabelColors.accent(rgba: px)
        XCTAssertEqual(a.hue, 0.6, accuracy: 0.05, "blue wins")
        XCTAssertGreaterThanOrEqual(a.brightness, 0.62)
    }

    func testAccentNeverLandsOnYellowOrGold() {
        var px = [UInt8]()
        for _ in 0..<100 { px += [240, 200, 20, 255] }          // gold
        let a = LabelColors.accent(rgba: px)
        XCTAssertFalse(a.hue > 0.09 && a.hue < 0.21, "got hue \(a.hue)")
        for h in stride(from: 0.0, through: 1.0, by: 0.01) { let m = LabelColors.avoidingYellow(h); XCTAssertFalse(m > 0.09 && m < 0.21) }
    }

    func testGreyOrEmptyCoverFallsBack() {
        XCTAssertEqual(LabelColors.accent(rgba: []), LabelColors.fallback)
        XCTAssertEqual(LabelColors.accent(rgba: [UInt8](repeating: 128, count: 400)), LabelColors.fallback)
    }

    func testAccentReadsACoverFile() throws {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("lc-\(UUID().uuidString).png")
        try png(32, 32, rgb: (200, 30, 40)).write(to: u); defer { try? FileManager.default.removeItem(at: u) }
        let a = LabelColors.accent(contentsOf: u)
        XCTAssertTrue(a.hue < 0.05 || a.hue > 0.95, "red, got \(a.hue)")
    }

    func testLabelLayoutFollowsProportionAndVoice() {
        XCTAssertEqual(LabelLayout.make(aspect: 1.4, voice: .bitmap), LabelLayout(band: .top, bandFraction: 0.17, titleStrip: true, stripes: .steps))
        XCTAssertEqual(LabelLayout.make(aspect: 0.5, voice: .round).band, .leading)
        XCTAssertFalse(LabelLayout.make(aspect: 0.9, voice: .clean).titleStrip)
    }

    // MARK: ScreenScraper

    func testResponseParsingPicksTheLabelScanInRegionOrder() throws {
        let u = try XCTUnwrap(ScreenScraperClient.mediaURL(in: Self.fixture))
        XCTAssertTrue(u.absoluteString.contains("support-2D(us)"), "support-2D, US before Japan; never the box or texture")
    }

    func testParsingRejectsOtherHostsAndEmptyAnswers() {
        let evil = #"{"response":{"jeu":{"medias":[{"type":"support-2D","region":"us","url":"https://evil.example/x.png"}]}}}"#.data(using: .utf8)!
        XCTAssertNil(ScreenScraperClient.mediaURL(in: evil))
        let lookalike = #"{"response":{"jeu":{"medias":[{"type":"support-2D","region":"us","url":"https://evilscreenscraper.fr/x.png"}]}}}"#.data(using: .utf8)!
        XCTAssertNil(ScreenScraperClient.mediaURL(in: lookalike), "a host that merely ends in the service's name is not the service")
        XCTAssertTrue(ScreenScraperClient.isScreenScraperHost("neoclone.screenscraper.fr"))
        XCTAssertNil(ScreenScraperClient.mediaURL(in: Data("Erreur : Jeu non trouvée".utf8)))
        XCTAssertNil(ScreenScraperClient.mediaURL(in: Data(#"{"response":{"jeu":{"medias":[]}}}"#.utf8)))
    }

    func testLookupURLCarriesTheGameAndCredentialsOnlyForKnownSystems() throws {
        let cfg = ScreenScraperConfig(devID: "dev", devPassword: "pw", softName: "Soft")
        let u = try XCTUnwrap(ScreenScraperClient.lookupURL(config: cfg, systemID: "gba", title: "Example Land", fileName: "x.gba", crc32: "abcd1234", sha1: "", size: 1024))
        let q = URLComponents(url: u, resolvingAgainstBaseURL: false)!.queryItems!.reduce(into: [String: String]()) { $0[$1.name] = $1.value }
        XCTAssertEqual(q["systemeid"], "12"); XCTAssertEqual(q["crc"], "ABCD1234"); XCTAssertEqual(q["romnom"], "Example Land"); XCTAssertEqual(q["devid"], "dev")
        XCTAssertNil(ScreenScraperClient.lookupURL(config: cfg, systemID: "parlor", title: "A", fileName: "a", crc32: "", sha1: "", size: 0), "native games are never looked up")
        XCTAssertEqual(Set(ScreenScraperClient.systemIDs.keys), Set(SystemLooks.all.map(\.id)).subtracting(["chip8", "flash"]), "every system with a look has a ScreenScraper id, except CHIP-8 and Flash, which ScreenScraper has no system for")
    }

    func testConfigNeedsAllThreeAndNeverComesFromTheRepo() {
        XCTAssertNil(ScreenScraperConfig.parse(json: Data(#"{"devid":"a","devpassword":"b"}"#.utf8)))
        XCTAssertEqual(ScreenScraperConfig.parse(json: Data(#"{"devid":"a","devpassword":"b","softname":"c"}"#.utf8))?.softName, "c")
        XCTAssertNil(ScreenScraperConfig.from(environment: ["SCREENSCRAPER_DEVID": "a"]))
        XCTAssertNotNil(ScreenScraperConfig.from(environment: ["SCREENSCRAPER_DEVID": "a", "SCREENSCRAPER_DEVPASSWORD": "b", "SCREENSCRAPER_SOFTNAME": "c"]))
    }

    func testNormalizeShrinksToTheBudgetAndRejectsNonImages() throws {
        let big = png(1500, 900, rgb: (10, 120, 200))
        let out = try XCTUnwrap(ScreenScraperClient.normalize(big))
        let src = CGImageSourceCreateWithData(out as CFData, nil)!
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as! [CFString: Any]
        XCTAssertLessThanOrEqual(props[kCGImagePropertyPixelWidth] as! Int, ScreenScraperClient.maxPixel)
        XCTAssertNil(ScreenScraperClient.normalize(Data("not an image".utf8)))
    }

    // MARK: backfill

    private var savedTransport: ScreenScraperClient.Transport!
    private var savedInterval: TimeInterval = 0
    private var savedRetry: TimeInterval = 0
    private let cfg = ScreenScraperConfig(devID: "d", devPassword: "p", softName: "s")

    override func setUp() {
        savedTransport = ScreenScraperClient.transport; savedInterval = ScreenScraperClient.minInterval; savedRetry = MediaScanService.retryAfter
        ScreenScraperClient.minInterval = 0; MediaScanService.pausedUntil = .distantPast
    }
    override func tearDown() {
        ScreenScraperClient.transport = savedTransport; ScreenScraperClient.minInterval = savedInterval; MediaScanService.retryAfter = savedRetry
    }
    private func game(_ title: String = "Example \(UUID().uuidString.prefix(4))") -> Game {
        let g = Game(title: title, systemID: "gba", fileName: "a.gba", crc32: "AA11BB22", sizeBytes: 100)
        g.databaseTitle = title; g.identified = true
        return g
    }

    func testBackfillStoresAScanAndSkipsWhenOff() async {
        let image = png(40, 40, rgb: (200, 40, 40))
        ScreenScraperClient.transport = { url in url.host == "api.screenscraper.fr" ? (Self.fixture, 200) : (image, 200) }
        let g = game()
        let off = await MediaScanService.backfill([g], config: cfg, enabled: false)
        XCTAssertEqual(off, 0); XCTAssertNil(g.mediaScanData, "off means no request")
        let none = await MediaScanService.backfill([g], config: nil, enabled: true)
        XCTAssertEqual(none, 0, "no credentials means no request")
        let n = await MediaScanService.backfill([g], config: cfg, enabled: true)
        XCTAssertEqual(n, 1); XCTAssertNotNil(g.mediaScanData)
        XCTAssertFalse(MediaScanService.needsScan(g))
        XCTAssertNotNil(MediaScanService.image(for: g))
    }

    func testMissIsRememberedAndNotRetriedWithinAMonth() async {
        let calls = Counter()
        ScreenScraperClient.transport = { _ in _ = calls.bump(); return (Data("Erreur".utf8), 200) }
        let g = game()
        _ = await MediaScanService.backfill([g], config: cfg, enabled: true)
        XCTAssertNotNil(g.mediaScanMissAt); XCTAssertEqual(calls.value, 1)
        XCTAssertFalse(MediaScanService.needsScan(g))
        XCTAssertTrue(MediaScanService.needsScan(g, now: Date().addingTimeInterval(MediaScanService.missMemory + 60)), "a month later it may be looked up again")
        _ = await MediaScanService.backfill([g], config: cfg, enabled: true)
        XCTAssertEqual(calls.value, 1)
    }

    func testTransientFailureIsRetriedAndOfflineStopsQuietly() async {
        let attempts = Counter()
        let image = png(20, 20, rgb: (50, 50, 200))
        ScreenScraperClient.transport = { url in
            if url.host == "api.screenscraper.fr" { if attempts.bump() == 1 { return (Data(), 500) }; return (Self.fixture, 200) }
            return (image, 200)
        }
        MediaScanService.retryAfter = 0
        let g = game()
        let first = await MediaScanService.backfill([g], config: cfg, enabled: true)
        XCTAssertEqual(first, 0); XCTAssertNil(g.mediaScanMissAt, "a server error is not a verdict on the game")
        let second = await MediaScanService.backfill([g], config: cfg, enabled: true)
        XCTAssertEqual(second, 1, "retried and found")

        ScreenScraperClient.transport = { _ in throw URLError(.notConnectedToInternet) }
        let h = game()
        let off = await MediaScanService.backfill([h, game(), game()], config: cfg, enabled: true)
        XCTAssertEqual(off, 0); XCTAssertNil(h.mediaScanMissAt, "offline never counts as a miss")
    }

    func testQuotaPausesTheWholeBackfill() async {
        let calls = Counter()
        ScreenScraperClient.transport = { _ in _ = calls.bump(); return (Data(), 430) }
        let a = await MediaScanService.backfill([game(), game(), game()], config: cfg, enabled: true)
        XCTAssertEqual(a, 0); XCTAssertEqual(calls.value, 1, "stops at the first limit answer")
        let b = await MediaScanService.backfill([game()], config: cfg, enabled: true)
        XCTAssertEqual(b, 0); XCTAssertEqual(calls.value, 1, "and stays paused")
    }

    func testClearAllRemovesScansAndMisses() {
        let g = game(); g.mediaScanData = Data([1]); g.mediaScanMissAt = Date()
        MediaScanService.clearAll([g])
        XCTAssertNil(g.mediaScanData); XCTAssertNil(g.mediaScanMissAt)
    }

    /// Renders the printed label for a cart, a wide cart, a handheld and a disc, so a regression shows as a blank or crashing render.
    func testPrintedLabelsRender() throws {
        let cover = AnyView(LinearGradient(colors: [.blue, .red], startPoint: .top, endPoint: .bottom))
        let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["PARLOR_LABEL_RENDER_DIR"] ?? NSTemporaryDirectory())
        for id in ["nes", "snes", "gba", "psx", "psp", "n64", "sms"] {
            let look = try XCTUnwrap(GameSystem.byID(id)).look
            let v = MediaObject(look: look, art: cover, title: "Example Land", accent: LabelColors.accent(rgba: [30, 90, 230, 255, 30, 90, 230, 255]))
                .frame(width: 260, height: 260 / look.media.aspect).padding(20).background(Color(white: 0.12))
            let r = ImageRenderer(content: v); r.scale = 2
            let img = try XCTUnwrap(r.cgImage, id)
            XCTAssertGreaterThan(img.width, 100)
            if let png = ImageRenderer(content: v).uiImage?.pngData() { try? png.write(to: dir.appendingPathComponent("label-\(id).png")) }
        }
    }
}
