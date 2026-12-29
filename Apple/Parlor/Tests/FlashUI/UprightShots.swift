import XCTest

/// Temporary, on tmp/upright-shell* only: the real player held upright, one bundled game per pad.
final class UprightShots: XCTestCase {
    private let out = URL(fileURLWithPath: "/tmp/shots", isDirectory: true)
    private func shot(_ name: String) {
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let tag = (try? String(contentsOfFile: "/tmp/shots-tag", encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "x"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: out.appendingPathComponent("\(tag)-\(name).png"))
    }
    func testUpright() {
        continueAfterFailure = true
        let games = [("n64", "Moonlap"), ("nes", "Annalog"), ("gba", "GRIMLIGHT"), ("gb", "Libbet"), ("sms", "Gem Grotto"), ("nds", "Fizzpop"), ("flash", "Band Test")]
        for (name, title) in games {
            XCUIDevice.shared.orientation = .portrait
            let app = XCUIApplication()
            app.launchArguments = ["--install-starter", "--import-folder", "/tmp/swf", "--autoplay", title]
            app.launch()
            sleep(name == "n64" ? 30 : 16)
            shot(name)
            if name == "n64" || name == "flash" {
                XCUIDevice.shared.orientation = .landscapeLeft; sleep(5); shot(name + "-sideways")
                XCUIDevice.shared.orientation = .portrait; sleep(5); shot(name + "-back")
            }
            app.terminate()
        }
    }
}
