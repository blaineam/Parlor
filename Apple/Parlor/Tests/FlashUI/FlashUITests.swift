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
        var a = ["--import-folder", root.appendingPathComponent("games").path, "--import-report", out.appendingPathComponent("import.txt").path, "--install-starter", "--autoplay", game] + extra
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

    func testPlayTouchPauseMuteScaleRestartCapture() throws {
        launch(game: "Fixed Mole", probe: "probe-env.js", probeAfter: 4)
        XCTAssertTrue(movie.waitForExistence(timeout: 30), "the player's web view appeared")
        sleep(5)
        shot("01-playing-first-frame")
        // Touch anywhere the skin draws no control = a mouse click: starts the round.
        stagePoint(275, 200).tap()
        sleep(1)
        shot("02-after-start-tap")
        // The mole is always in the first burrow; tap it a lot.
        for _ in 0..<24 { stagePoint(110, 140).tap(); usleep(150_000) }
        shot("03-after-whacks")
        // Pause menu
        let pause = app.buttons["Menu"].firstMatch
        XCTAssertTrue(pause.waitForExistence(timeout: 5), "pause button")
        pause.tap(); sleep(2)
        shot("04-pause-menu")
        XCTAssertTrue(app.staticTexts["Paused"].exists || app.navigationBars["Paused"].exists, "pause menu is up")
        for name in ["Resume", "Restart game", "Mute", "Clean screenshot", "Record clean video"] {
            XCTAssertTrue(app.descendants(matching: .any)[name].firstMatch.exists, "menu row \(name)")
        }
        // Mute
        let mute = app.switches["Mute"].firstMatch
        if mute.exists { mute.tap(); sleep(1); XCTAssertEqual(mute.value as? String, "1", "mute switch on") ; shot("05-muted"); mute.tap() }
        // Scaling
        let scaling = app.buttons["Scaling"].firstMatch
        if scaling.exists { scaling.tap(); sleep(1); shot("06-scaling-menu"); for m in ["Fill (crop the edges)", "Stretch", "Fit"] { let b = app.buttons[m].firstMatch; if b.exists { b.tap(); sleep(1); } else { XCTFail("scaling option \(m)") }; if m != "Fit" { shot("07-scale-" + (m.hasPrefix("Fill") ? "fill" : "stretch")) }; if m != "Fit" { app.buttons["Scaling"].firstMatch.tap(); sleep(1) } } }
        // Screenshot + recording
        let shotRow = app.buttons["Clean screenshot"].firstMatch
        if !shotRow.isHittable { app.swipeUp(); }
        shotRow.tap(); sleep(2); shot("08-after-clean-screenshot")
        let rec = app.buttons["Record clean video"].firstMatch
        rec.tap(); sleep(6); shot("09-recording")
        let stop = app.buttons["Stop recording"].firstMatch
        if stop.exists { stop.tap(); sleep(4) } else { XCTFail("recording did not start (no Stop recording row)") }
        shot("10-after-recording")
        // Restart
        let restart = app.buttons["Restart game"].firstMatch
        if !restart.isHittable { app.swipeDown(); }
        restart.tap(); sleep(3)
        shot("11-after-restart")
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
        app.launchArguments = ["--import-folder", root.appendingPathComponent("games").path, "--install-starter"]
        app.launch()
        sleep(8)
        shot("30-library")
    }
}
