// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest

/// Apple TV UI checks drive the real app with the Siri Remote (`XCUIRemote`) in the tvOS simulator.
/// Debug builds only: `--install-starter` fills a scratch (guest) library with the bundled starter games.
class TVUITestCase: XCTestCase {
    var app: XCUIApplication!
    let remote = XCUIRemote.shared

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["--install-starter"] + extraArguments
        app.launch()
    }
    var extraArguments: [String] { [] }

    /// Where `shot` writes PNGs (set TEST_RUNNER_PARLOR_SHOT_DIR when running xcodebuild); also attached to the result bundle.
    func shot(_ name: String) {
        let s = XCUIScreen.main.screenshot()
        let a = XCTAttachment(screenshot: s); a.name = name; a.lifetime = .keepAlways; add(a)
        if let dir = ProcessInfo.processInfo.environment["PARLOR_SHOT_DIR"] {
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try? s.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
    }

    func press(_ b: XCUIRemote.Button, times: Int = 1) {
        for _ in 0..<times { remote.press(b); RunLoop.current.run(until: Date().addingTimeInterval(0.45)) }
    }

    /// The element carrying this accessibility identifier, whatever its type.
    func el(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }
    func waitFor(_ id: String, timeout: TimeInterval = 30, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(el(id).waitForExistence(timeout: timeout), "\(id) never appeared", file: file, line: line)
    }
}
