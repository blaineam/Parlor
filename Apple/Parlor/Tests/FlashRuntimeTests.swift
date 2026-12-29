// SPDX-License-Identifier: AGPL-3.0-or-later
#if !os(tvOS)
import XCTest
import WebKit
@testable import Parlor

/// The Flash runtime's sealed web view: what its scheme handler will serve, what its page may connect to, and that the
/// bundled Ruffle is all there.
final class FlashRuntimeTests: XCTestCase {
    private func movie(_ signature: String) -> Data {
        var d = Data(signature.utf8); d.append(8)
        d.append(contentsOf: [64, 0, 0, 0]); d.append(Data(count: 60))
        return d
    }

    func testASwfWithTheRightSignatureIsFlashAndOneWithoutIsNot() {
        XCTAssertEqual(Importer.detectSystem(fileName: "game.swf", data: movie("FWS"))?.id, "flash")
        XCTAssertEqual(Importer.detectSystem(fileName: "GAME.SWF", data: movie("CWS"))?.id, "flash")
        XCTAssertNil(Importer.detectSystem(fileName: "page.swf", data: Data("<html>".utf8)), "an .swf that is a web page is not imported")
        XCTAssertNil(Importer.detectSystem(fileName: "empty.swf", data: Data()))
        XCTAssertEqual(GameSystem.byExtension("swf")?.id, "flash")
    }

    func testBundledRuntimeIsComplete() {
        XCTAssertTrue(FlashRuntime.isInstalled, "Resources/Flash/ruffle is missing a required file")
        XCTAssertNotNil(FlashRuntime.pageURL)
        XCTAssertTrue(FlashRuntime.licenceText("LICENSE_MIT")?.contains("Permission is hereby granted") == true)
        XCTAssertTrue(FlashRuntime.licenceText("LICENSE_APACHE")?.contains("Apache License") == true)
        XCTAssertNil(FlashRuntime.licenceText("../player.html"))
    }

    func testResolveStaysInsideTheRuntimeDirectory() throws {
        let dir = try XCTUnwrap(FlashRuntime.runtimeDirectory)
        XCTAssertNotNil(FlashSchemeHandler.resolve("ruffle.js", in: dir))
        XCTAssertNil(FlashSchemeHandler.resolve("../player.html", in: dir))
        XCTAssertNil(FlashSchemeHandler.resolve("ruffle.js/../../player.html", in: dir))
        XCTAssertNil(FlashSchemeHandler.resolve("/etc/passwd", in: dir))
        XCTAssertNil(FlashSchemeHandler.resolve("", in: dir))
        XCTAssertNil(FlashSchemeHandler.resolve(".", in: dir))
    }

    func testResolveRefusesASiblingWithTheSamePrefix() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("flash-resolve-\(UUID().uuidString)")
        let dir = root.appendingPathComponent("ruffle"), sibling = root.appendingPathComponent("ruffle-other")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sibling, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: sibling.appendingPathComponent("secret.txt"))
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertNil(FlashSchemeHandler.resolve("../ruffle-other/secret.txt", in: dir))
    }

    func testBlockedPolicyConnectsNowhereButItself() {
        let csp = FlashSchemeHandler.contentSecurityPolicy(network: .blocked)
        XCTAssertTrue(csp.contains("default-src 'none'"))
        XCTAssertTrue(csp.contains("connect-src parlor-flash: blob: data:"))
        XCTAssertFalse(csp.contains("https:"))
        XCTAssertFalse(csp.contains("http:"))
        XCTAssertFalse(csp.contains("ws"))
        XCTAssertTrue(csp.contains("frame-src 'none'"))
        XCTAssertTrue(csp.contains("form-action 'none'"))
    }

    func testAllowedPolicyOpensConnectionsOnly() {
        let csp = FlashSchemeHandler.contentSecurityPolicy(network: .allowed)
        XCTAssertTrue(csp.contains("connect-src parlor-flash: blob: data: https: http: wss: ws:"))
        XCTAssertTrue(csp.contains("frame-src 'none'"))
        XCTAssertTrue(csp.contains("object-src 'none'"))
    }

    func testContentRulesCompileAndBlockEveryNetworkScheme() async throws {
        let data = try XCTUnwrap(FlashContentRules.json.data(using: .utf8))
        let rules = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        let regexes = try rules.map { try NSRegularExpression(pattern: try XCTUnwrap(($0["trigger"] as? [String: Any])?["url-filter"] as? String)) }
        func blocked(_ url: String) -> Bool { regexes.contains { $0.firstMatch(in: url, range: NSRange(url.startIndex..., in: url)) != nil } }
        for url in ["http://a.example/x", "https://a.example/x", "ws://a.example", "wss://a.example", "ftp://a.example/f"] {
            XCTAssertTrue(blocked(url), url)
        }
        for url in ["parlor-flash://player/index.html", "blob:parlor-flash://player/1", "data:text/plain,hi"] {
            XCTAssertFalse(blocked(url), url)
        }
        let compiled = await FlashContentRules.compile()
        XCTAssertNotNil(compiled, "WebKit rejected the rule list")
    }

    func testNetworkPolicyIsPerGameAndDefaultsToBlocked() {
        let id = UUID()
        let suite = UserDefaults(suiteName: "flash-test-\(id)")!
        defer { UserDefaults.standard.removeObject(forKey: "flash.network.\(id)"); suite.removePersistentDomain(forName: "flash-test-\(id)") }
        XCTAssertEqual(FlashNetworkPolicy.load(game: id.uuidString, defaults: suite), .blocked)
        FlashNetworkPolicy.save(.allowed, game: id.uuidString, defaults: suite)
        XCTAssertEqual(FlashNetworkPolicy.load(game: id.uuidString, defaults: suite), .allowed)
        XCTAssertEqual(FlashNetworkPolicy.load(game: UUID().uuidString, defaults: suite), .blocked)
    }

    func testMimeTypes() {
        XCTAssertEqual(FlashSchemeHandler.mimeType(for: "wasm"), "application/wasm")
        XCTAssertEqual(FlashSchemeHandler.mimeType(for: "js"), "text/javascript")
        XCTAssertEqual(FlashSchemeHandler.mimeType(for: "html"), "text/html")
    }

    /// The pause menu's Mute switch is `$session.muted`: flipping it must change the player's state, be kept, and be what the
    /// next session of any Flash game starts with (the page then gets `muted` in its load config and `setMuted` while playing).
    /// A QA run once read "off" after a tap only because an earlier run had left it on: the setting persists by design.
    @MainActor func testMuteSwitchChangesTheStateAndSurvivesARelaunch() {
        let key = FlashSession.mutedKey
        let saved = UserDefaults.standard.object(forKey: key)
        defer { if let saved { UserDefaults.standard.set(saved, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) } }
        UserDefaults.standard.removeObject(forKey: key)
        let game = Game(title: "Mute test", systemID: "flash", fileName: "mute-test.swf")
        let first = FlashSession(game: game)
        XCTAssertFalse(first.muted, "sound is on by default")
        first.muted = true
        XCTAssertTrue(UserDefaults.standard.bool(forKey: key), "the switch is stored")
        XCTAssertTrue(FlashSession(game: game).muted, "a relaunch starts muted")
        first.muted.toggle()
        XCTAssertFalse(UserDefaults.standard.bool(forKey: key))
        XCTAssertFalse(FlashSession(game: game).muted)
    }

    /// A real movie of three frames: a 550 x 400 stage in one colour.
    private func realMovie() throws -> URL {
        func bits(_ v: Int, _ n: Int) -> String { let b = String(v, radix: 2); return String(repeating: "0", count: n - b.count) + b }
        var rect = bits(15, 5) + [0, 550 * 20, 0, 400 * 20].map { bits($0, 15) }.joined()
        while rect.count % 8 != 0 { rect += "0" }
        var body = Data(stride(from: 0, to: rect.count, by: 8).map { UInt8(rect.dropFirst($0).prefix(8), radix: 2)! })
        body.append(contentsOf: [0, 12, 3, 0, 0x43, 0x02, 30, 140, 90, 0x40, 0, 0x40, 0, 0x40, 0, 0, 0])   // 12 fps, 3 frames; background; ShowFrame x 3; End
        var file = Data("FWS".utf8); file.append(8)
        withUnsafeBytes(of: UInt32(8 + body.count).littleEndian) { file.append(contentsOf: $0) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("flash-start-\(UUID().uuidString).swf")
        try (file + body).write(to: url)
        return url
    }

    @MainActor private func start(takingTheGraphicsAway pages: Int) async throws -> FlashHost.Ready {
        let movie = try realMovie()
        defer { try? FileManager.default.removeItem(at: movie) }
        let host = try XCTUnwrap(FlashHost(movie: movie, saves: nil, network: .blocked, muted: true, scale: "showAll", rules: nil))
        // The first pages lose their WebGL picture as soon as they have one, the way a phone's GPU process takes it away.
        host.webView.configuration.userContentController.addUserScript(WKUserScript(source: """
        (() => { const n = +(sessionStorage.getItem("test.page") || 0); sessionStorage.setItem("test.page", n + 1); if (n >= \(pages)) return;
          const get = HTMLCanvasElement.prototype.getContext;
          HTMLCanvasElement.prototype.getContext = function (type, a) { const c = get.call(this, type, a);
            if (c && /webgl/.test(type)) setTimeout(() => { const x = c.getExtension("WEBGL_lose_context"); if (x) x.loseContext(); }, 0); return c; }; })();
        """, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let window = UIOrNSWindow.showing(host.webView)
        defer { host.shutdown(); withExtendedLifetime(window) {} }
        let done = expectation(description: "the movie starts"); done.assertForOverFulfill = false
        var ready: FlashHost.Ready?, failure: String?
        host.onReady = { ready = $0; done.fulfill() }
        host.onError = { failure = $0; done.fulfill() }
        await fulfillment(of: [done], timeout: 80)
        XCTAssertNil(failure)
        return try XCTUnwrap(ready)
    }

    /// Ruffle refuses every new player in a page where one crashed, so the next way to draw needs a fresh page: before this
    /// was so, one lost WebGL context meant "Can't start this game" for good.
    @MainActor func testAMovieStartsWhenTheGraphicsAreTakenAwayFromTheFirstPlayers() async throws {
        let ready = try await start(takingTheGraphicsAway: 2)
        XCTAssertEqual(ready.width, 550)
        XCTAssertEqual(ready.renderer, "canvas")
        XCTAssertEqual(ready.reasons.count, 2, "\(ready.reasons)")
    }

    @MainActor func testAMovieStarts() async throws {
        let ready = try await start(takingTheGraphicsAway: 0)
        XCTAssertEqual(ready.height, 400)
        print("flash start: \(ready)")
    }
}

/// The web view on screen: a page that is not in a window gets no animation frames.
@MainActor private enum UIOrNSWindow {
    #if os(iOS)
    static func showing(_ view: UIView) -> UIWindow {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map(UIWindow.init(windowScene:)) ?? UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = UIViewController()
        window.windowLevel = .alert
        window.isHidden = false
        view.frame = CGRect(x: 0, y: 100, width: 390, height: 300)
        window.addSubview(view)
        return window
    }
    #else
    static func showing(_ view: NSView) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 550, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        view.frame = window.contentView!.bounds
        window.contentView!.addSubview(view)
        window.orderFront(nil)
        return window
    }
    #endif
}
#endif
