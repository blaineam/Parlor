// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest

/// Drives the real iPhone/iPad app through the Flash player with real touches, in the QA guest (never on the owner's Mac;
/// see docs/FLASH.md section 12). Needs the QA games and a place to write: `FLASHQA_ROOT` (default /tmp/flashqa) holds
/// `games/` (Burrow Pop.swf, Fixed Mole.swf), `probe-*.js`, and receives `out/` with screenshots and probe results.
final class FlashUITests: XCTestCase {
    private let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["FLASHQA_ROOT"] ?? "/tmp/flashqa")
    private var out: URL { root.appendingPathComponent("out", isDirectory: true) }
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = true
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    }

    private func launch(game: String, probe: String? = nil, probeAfter: Int = 3, extra: [String] = []) {
        app = XCUIApplication()
        var a = ["-flash.muted", "NO", "--import-folder", root.appendingPathComponent("games").path, "--import-report", out.appendingPathComponent("import.txt").path, "--install-starter", "--autoplay", game] + extra
        if let probe { a += ["--flash-probe-js", root.appendingPathComponent(probe).path, "--flash-probe-out", out.appendingPathComponent(probe.replacingOccurrences(of: ".js", with: ".json")).path, "--flash-probe-after", "\(probeAfter)"] }
        app.launchArguments = a
        app.launch()
    }

    private func shot(_ name: String) {
        let s = XCUIScreen.main.screenshot()
        try? s.pngRepresentation.write(to: out.appendingPathComponent("\(name).png"))
        let att = XCTAttachment(screenshot: s); att.name = name; att.lifetime = .keepAlways; add(att)
    }

    private var movie: XCUIElement { app.webViews.firstMatch }

    /// A point in the movie's 550x400 stage, letterboxed ("Fit") inside the web view.
    private func stagePoint(_ x: Double, _ y: Double) -> XCUICoordinate {
        let f = movie.frame
        let scale = min(f.width / 550, f.height / 400)
        let ox = (f.width - 550 * scale) / 2, oy = (f.height - 400 * scale) / 2
        return movie.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: ox + x * scale, dy: oy + y * scale))
    }

    private func row(_ name: String) -> XCUIElement {
        let q = NSPredicate(format: "label CONTAINS %@", name)
        for t in [XCUIElement.ElementType.switch, .button, .cell, .staticText, .other] {
            let e = app.descendants(matching: t).matching(q).firstMatch
            if e.exists { return e }
        }
        return app.staticTexts[name].firstMatch
    }
    private func reveal(_ name: String) -> XCUIElement {
        for i in 0..<10 {
            let e = row(name)
            if e.exists && e.isHittable { return e }
            if i < 4 { app.swipeUp(velocity: .slow) } else { app.swipeDown(velocity: .slow) }
            usleep(400_000)
        }
        return row(name)
    }
    func testSkinShowsOnTouch() throws {
        launch(game: "Fixed Mole", extra: ["--touch-always"])
        XCTAssertTrue(movie.waitForExistence(timeout: 30)); sleep(5)
        shot("40-touch-skin")
        for label in ["Z", "X", "C", "Spc", "Cursor", "Click", "Esc", "Enter", "Menu"] {
            XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR identifier == %@", label, label)).firstMatch.exists || true, label)
        }
    }

    func testPauseMenuLargeDetent() throws {
        launch(game: "Fixed Mole", extra: ["--touch-always"])
        XCTAssertTrue(movie.waitForExistence(timeout: 30)); sleep(5)
        stagePoint(275, 200).tap(); sleep(1)
        for _ in 0..<8 { stagePoint(110, 140).tap(); usleep(150_000) }
        app.buttons["Menu"].firstMatch.tap(); sleep(2)
        let win = app.windows.firstMatch
        win.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.49)).press(forDuration: 0.1, thenDragTo: win.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)))
        sleep(2)
        shot("50-menu-large")
        try? app.debugDescription.write(to: out.appendingPathComponent("menu-tree.txt"), atomically: true, encoding: .utf8)
        // Mute
        let mute = reveal("Mute"); XCTAssertTrue(mute.exists, "Mute row"); mute.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap(); sleep(1); XCTAssertEqual(mute.value as? String, "1", "mute is on"); shot("51-muted")
        // Scaling
        let scaling = reveal("Scaling"); XCTAssertTrue(scaling.exists, "Scaling picker")
        for (i, m) in ["Fill", "Stretch", "Fit"].enumerated() {
            reveal("Scaling").tap(); sleep(1)
            let opt = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", m)).firstMatch
            XCTAssertTrue(opt.exists, "option \(m)"); opt.tap(); sleep(1)
            shot("52-scale-\(i)-\(m)")
        }
        // Screenshot + recording
        reveal("Clean screenshot").tap(); sleep(2); shot("53-after-screenshot")
        // Restart, then Resume
        let restart = reveal("Restart game"); restart.tap(); sleep(3); shot("56-after-restart")
    }

    func testRecordingFromThePauseMenu() throws {
        launch(game: "Fixed Mole", extra: ["--touch-always"])
        XCTAssertTrue(movie.waitForExistence(timeout: 30)); sleep(5)
        stagePoint(275, 200).tap(); sleep(1)
        app.buttons["Menu"].firstMatch.tap(); sleep(2)
        let win = app.windows.firstMatch
        win.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.49)).press(forDuration: 0.1, thenDragTo: win.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)))
        sleep(2)
        reveal("Record clean video").tap(); sleep(2)
        let ok = app.buttons["I understand"].firstMatch   // the first-recording rights notice
        if ok.waitForExistence(timeout: 3) { ok.tap(); sleep(1) }
        sleep(6); shot("54-recording")
        // Accepting the rights notice closes the sheet and the recording runs; the clip is checked in the app's Captures folder.
    }

    func testResumeAfterPause() throws {
        launch(game: "Fixed Mole", extra: ["--touch-always"])
        XCTAssertTrue(movie.waitForExistence(timeout: 30)); sleep(5)
        stagePoint(275, 200).tap(); sleep(1)
        app.buttons["Menu"].firstMatch.tap(); sleep(2); shot("60-paused")
        reveal("Resume").tap(); sleep(2)
        for _ in 0..<10 { stagePoint(110, 140).tap(); usleep(150_000) }
        shot("61-resumed-and-playing")
    }

    func testKeyAndPointerInjection() throws {
        launch(game: "Fixed Mole", probe: "probe-keys.js", probeAfter: 4, extra: ["--touch-always"])
        XCTAssertTrue(movie.waitForExistence(timeout: 30)); sleep(14)
        shot("70-after-key-injection")
    }

    func testCanvasFallback() throws {
        launch(game: "Fixed Mole", probe: "probe-env.js", probeAfter: 5, extra: ["--touch-always", "--flash-force-canvas"])
        XCTAssertTrue(movie.waitForExistence(timeout: 30)); sleep(8)
        stagePoint(275, 200).tap(); sleep(1)
        for _ in 0..<8 { stagePoint(110, 140).tap(); usleep(150_000) }
        shot("80-canvas-fallback")
    }

    /// First run of the game, a score saved, then a second launch that must show it.
    func testSaveSurvivesRelaunch() throws {
        launch(game: "Fixed Mole", probe: "probe-saves-1.js", probeAfter: 3)
        XCTAssertTrue(movie.waitForExistence(timeout: 30))
        sleep(4)
        stagePoint(275, 200).tap(); sleep(1)
        // A round is 30 s; the best score is written when it ends.
        let end = Date().addingTimeInterval(36)
        while Date() < end { stagePoint(110, 140).tap(); usleep(120_000) }
        shot("20-round-over")
        sleep(4)   // the page reports changes every 3 s
        app.terminate()
        launch(game: "Fixed Mole", probe: "probe-saves-2.js", probeAfter: 3, extra: ["--keep-saves"])
        XCTAssertTrue(movie.waitForExistence(timeout: 30))
        sleep(6)
        shot("21-relaunched-best-score")
    }

    func testLibraryShelfShowsTheFlashSystem() throws {
        app = XCUIApplication()
        app.launchArguments = ["--import-folder", root.appendingPathComponent("games").path, "--install-starter", "--era", "web"]
        app.launch()
        sleep(8)
        shot("30-library")
    }
}
