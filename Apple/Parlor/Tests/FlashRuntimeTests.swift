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
}
#endif
