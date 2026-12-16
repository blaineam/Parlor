// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest

struct FocusInfo { var id = ""; var label = ""; var y: CGFloat = 0
    var isHeader: Bool { id.hasPrefix("header.") }
    /// A game tile sits below the header and the chip row.
    var isTile: Bool { !label.isEmpty && y > 300 }
}

extension TVUITestCase {
    /// The button that has focus right now. `hasFocus` is true on the focus container inside a button, not on the button itself:
    /// find that container, then the button that holds it.
    func focused() -> FocusInfo {
        for o in app.descendants(matching: .any).allElementsBoundByIndex.prefix(500) where o.exists && o.hasFocus {
            let c = CGPoint(x: o.frame.midX, y: o.frame.midY)
            for b in app.buttons.allElementsBoundByIndex where b.exists && b.frame.contains(c) && !b.identifier.isEmpty { return FocusInfo(id: b.identifier, label: b.label, y: b.frame.minY) }
            // Tiles and rows are not buttons in the tree: identify them by where they are.
            return FocusInfo(id: "", label: "at \(Int(o.frame.midX)),\(Int(o.frame.midY))", y: o.frame.minY)
        }
        return FocusInfo()
    }
    /// Press `b` until the focused control satisfies `cond`; fails after `limit` presses.
    @discardableResult
    func move(_ b: XCUIRemote.Button, until cond: (FocusInfo) -> Bool, limit: Int = 8, file: StaticString = #filePath, line: UInt = #line) -> FocusInfo {
        for _ in 0..<limit {
            let f = focused()
            if cond(f) { return f }
            press(b)
        }
        let f = focused()
        XCTAssertTrue(cond(f), "focus never reached the target (now on '\(f.id)' / '\(f.label)' at y=\(f.y))", file: file, line: line)
        return f
    }
}

final class TVFocusUITests: TVUITestCase {
    /// Moving up from the shelf reaches the top-right buttons from anywhere, and moving down returns to the same tile.
    func testHeaderIsReachableFromTheShelfAndFocusReturns() throws {
        waitFor("header.settings")
        sleep(3)
        move(.down, until: { $0.isTile })
        press(.right, times: 2)
        let before = focused()
        XCTAssertTrue(before.isTile)
        shot("10-on-tile")
        move(.up, until: { $0.isHeader })
        shot("11-on-header")
        // Every header button can be focused, one after another.
        var seen = Set<String>([focused().id])
        for _ in 0..<6 { press(.right); seen.insert(focused().id) }
        XCTAssertTrue(seen.isSuperset(of: ["header.layout", "header.starter", "header.lobby", "header.join", "header.settings"]), "reached only \(seen)")
        shot("12-header-end")
        let back = move(.down, until: { $0.isTile })
        shot("13-back-on-tile")
        XCTAssertEqual(back.label, before.label, "focus should return to the tile it left")
    }

    func testSettingsRowsShowFocusAndNeverWhiteOnWhite() throws {
        waitFor("header.settings")
        move(.up, until: { $0.isHeader })
        move(.right, until: { $0.id == "header.settings" })
        press(.select)
        sleep(2)
        shot("20-settings-top")
        for i in 0..<14 { press(.down); if i % 3 == 2 { shot("21-settings-\(i)") } }
        shot("22-settings-bottom")
    }
}

/// Shelves holding a single game: it sits at the far left, the info button at the far right. Run on a freshly erased simulator
/// to get one-game rows (the library keeps whatever earlier runs installed; the check holds either way).
final class TVShortShelfUITests: TVUITestCase {
    override var extraArguments: [String] { ["--starter-ids", "annalog,gothicvania,tobu"] }

    func testDownFromShelfInfoLandsInItsOwnRow() throws {
        waitFor("header.settings")
        sleep(3)
        move(.down, until: { $0.isTile })
        move(.up, until: { !$0.isTile })
        press(.right, times: 6)
        let info = move(.down, until: { $0.id == "shelf.info" }, limit: 3)
        shot("30-on-info")
        press(.down)
        let tile = focused()
        shot("31-below-info")
        let system = info.label.replacingOccurrences(of: "About ", with: "")
        XCTAssertNotEqual(tile.id, "shelf.info", "skipped the row and went to the next info button")
        XCTAssertTrue(tile.label.hasSuffix(", \(system)"), "expected a game of \(system), focus is '\(tile.label)'")
    }
}

/// Cover grid: wide art must stay inside its tile (checked from the screenshot).
final class TVGridUITests: TVUITestCase {
    override var extraArguments: [String] { ["-library.layout", "Grid"] }

    func testGridShot() throws {
        waitFor("header.settings")
        sleep(3)
        move(.down, until: { $0.isTile })
        press(.down)
        shot("40-grid")
    }
}
