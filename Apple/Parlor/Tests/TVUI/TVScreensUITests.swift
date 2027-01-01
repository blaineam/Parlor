// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest

/// Walks whole Apple TV screens with the Siri Remote and checks that everything on them can be brought into view.
/// On Apple TV a page only scrolls to follow focus: text with nothing focusable near it can never be read, and a page whose first button is
/// far below the fold does not move at all. Each check notes every piece of content that was fully inside its scroll view at some point.
class TVWalkTestCase: TVUITestCase {
    struct Piece: Hashable { var label: String; var id: String }
    struct Look { var visible = Set<Piece>(); var all: [Piece] = []; var focus: (label: String, id: String, frame: CGRect)?; var clipped: [Piece] = [] }

    /// One picture of the accessibility tree: what is on screen, what is not, and where focus is. `root` limits it to one screen.
    func look(_ root: String? = nil) -> Look {
        var out = Look()
        guard let top = try? app.snapshot() else { return out }
        let screen = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        var start: XCUIElementSnapshot = top
        if let root { func find(_ s: XCUIElementSnapshot) -> XCUIElementSnapshot? { if s.identifier == root { return s }; for c in s.children { if let f = find(c) { return f } }; return nil }
            if let f = find(top) { start = f } else { return out } }
        var buttons: [(label: String, frame: CGRect)] = [], inside: [(piece: Piece, frame: CGRect)] = []
        func walk(_ s: XCUIElementSnapshot, _ clip: CGRect) {
            var clip = clip
            if [.scrollView, .table, .collectionView].contains(s.elementType) { clip = clip.intersection(s.frame) }
            if s.hasFocus { out.focus = (s.label, s.identifier, s.frame) }
            if s.children.isEmpty || s.elementType == .button || s.elementType == .staticText, !s.label.isEmpty, s.frame.width > 1 {
                let p = Piece(label: s.label, id: s.identifier)
                if !out.all.contains(p) { out.all.append(p) }
                if s.elementType == .button { buttons.append((s.label, s.frame)) }
                if clip.insetBy(dx: -4, dy: -4).contains(s.frame) { inside.append((p, s.frame)) }
                if s.hasFocus { out.focus = (s.label, s.identifier, s.frame) }
                if s.elementType == .button { for c in s.children { walkFocus(c, s) } ; return }
            }
            for c in s.children { walk(c, clip) }
        }
        func walkFocus(_ c: XCUIElementSnapshot, _ button: XCUIElementSnapshot) {
            if c.hasFocus { out.focus = (button.label, button.identifier, button.frame) }
            for d in c.children { walkFocus(d, button) }
        }
        walk(start, screen)
        // A row the list has not laid out yet reports a stand-in frame near the top, on the very spot of its neighbours' stand-ins: it is not
        // on screen. Two different buttons never really start at the same point. Text and icons drawn over a button are left alone.
        for (piece, frame) in inside {
            let isButton = buttons.contains { $0.label == piece.label && $0.frame == frame }
            let stacked = buttons.contains { other in
                other.label != piece.label && abs(other.frame.minX - frame.minX) < 2 && abs(other.frame.minY - frame.minY) < 2
            }
            if !(isButton && stacked) { out.visible.insert(piece) }
        }
        return out
    }

    struct Walk { var seen = Set<Piece>(); var all: [Piece] = []; var stops: [String] = []
        var unseen: [String] { all.filter { !seen.contains($0) }.map(\.label) } }

    /// Presses `b` until focus stops moving, taking a picture on the way.
    @discardableResult
    func walk(_ b: XCUIRemote.Button = .down, _ name: String, root: String? = nil, into w: inout Walk, limit: Int = 60, every: Int = 3) -> Int {
        var still = 0, n = 0, last = "", lastSeen = Set<Piece>()
        func note() { let l = look(root); w.seen.formUnion(l.visible); for p in l.all where !w.all.contains(p) { w.all.append(p) }
            let f = l.focus.map { "\($0.id)|\($0.label.prefix(60))|\(Int($0.frame.minX)),\(Int($0.frame.minY)) \(Int($0.frame.width))x\(Int($0.frame.height))" } ?? "NO FOCUS"
            // Rows can look alike, so the page moves under a focus that seems to stay: four such steps in a row mean the end.
            if f == last, l.visible == lastSeen { still += 1 } else { still = 0; w.stops.append(f) }
            last = f; lastSeen = l.visible
            print("WALK \(name) \(b == .down ? "down" : "up") \(n): \(f)") }
        note(); still = 0
        shot("\(name)-\(b == .down ? "d" : "u")00")
        while n < limit, still < 4 {   // rows that look alike (Player 6, 7, 8) can scroll by without any visible change
            press(b); n += 1; note()
            if n % every == 0, still == 0 { shot("\(name)-\(b == .down ? "d" : "u")\(String(format: "%02d", n))") }
        }
        shot("\(name)-\(b == .down ? "d" : "u")end")
        return n
    }

    /// Down to the end and back up: everything must have been in view, and the top must come back.
    func check(_ name: String, root: String? = nil, ignoring: [String] = [], file: StaticString = #filePath, line: UInt = #line) {
        var w = Walk()
        let top = look(root)
        walk(.down, name, root: root, into: &w)
        walk(.up, name, root: root, into: &w)
        let back = look(root)
        // A section's small heading above the first row may stay under the screen title.
        let lost = top.visible.subtracting(back.visible).map(\.label).filter { l in l != l.uppercased() && !ignoring.contains { l.contains($0) } }
        let missing = w.unseen.filter { l in !ignoring.contains { l.contains($0) } }
        print("WALK \(name) stops=\(w.stops.count) unseen=\(missing)")
        XCTAssertNotNil(top.focus, "\(name): nothing has focus when the screen opens", file: file, line: line)
        XCTAssertTrue(missing.isEmpty, "\(name): the remote never brings these into view: \(missing)", file: file, line: line)
        XCTAssertTrue(lost.isEmpty, "\(name): moving back up does not bring back \(lost)", file: file, line: line)
    }
}

final class TVClubScreenUITests: TVWalkTestCase {
    override var extraArguments: [String] { ["--club-plans"] }
    override func setUpWithError() throws { try super.setUpWithError(); continueAfterFailure = true }

    func testClubFromSettings() throws {
        waitFor("header.settings"); sleep(3)
        move(.up, until: { $0.isHeader })
        move(.right, until: { $0.id == "header.settings" })
        press(.select); sleep(2)
        for _ in 0..<6 { if look().focus?.label.contains("Neon Club") == true { break }; press(.down) }
        shot("club-0settings")
        press(.select); sleep(2)
        check("club")

        // Every plan, the buy button, the bundles, the packs, restore and both legal pages take focus.
        let club = "SuiteOffer.com.blainemiller.parlor.club."
        onto(club + "yearly", .up, or: [club + "monthly", club + "lifetime"])
        press(.left, times: 2); expect(club + "monthly")
        press(.right, times: 2); expect(club + "lifetime")
        press(.select); shot("club-lifetime-chosen")
        XCTAssertTrue(el("PlansBuy.club").label.contains("$79.99"), "choosing a plan changes the button: \(el("PlansBuy.club").label)")
        press(.down); expect("PlansBuy.club"); shot("club-join")
        for row in ["playerWon", "ultimate", "packs"] { onto("PlansBuy.\(row)", .down); expect("PlansBuy.\(row)"); shot("club-\(row)") }
        for id in ["pack.tubes", "pack.daylight", "pack.pocket", "suite.playerwon.monthly", "suite.playerwon.yearly",
                   "suite.ultimate.monthly", "suite.ultimate.yearly", "suite.ultimate.lifetime"] {
            XCTAssertTrue(el("SuiteOffer.com.blainemiller.parlor.\(id)").exists, "\(id) is on the screen")
        }
        onto("ClubRestore", .down, or: ["ClubPrivacy", "ClubTerms"])
        press(.left, times: 2); expect("ClubRestore")
        press(.right); expect("ClubPrivacy"); press(.select); sleep(2)
        XCTAssertTrue(el("LegalDone").exists, "Privacy Policy opens"); shot("club-privacy"); press(.menu); sleep(2)
        expect("ClubPrivacy")
        press(.right); expect("ClubTerms"); press(.select); sleep(2)
        XCTAssertTrue(el("LegalDone").exists, "Terms of Use opens"); shot("club-terms"); press(.select); sleep(2)
        expect("ClubTerms")
        press(.menu); sleep(2)
        XCTAssertFalse(el("PlansBuy.club").exists, "Back leaves the club"); shot("club-back")
    }
    private func expect(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let f = look().focus
        print("FOCUS want \(id) have \(f?.id ?? "-")|\(f?.label ?? "-")")
        XCTAssertEqual(f?.id, id, "focus is on '\(f?.label ?? "nothing")'", file: file, line: line)
    }
    private func onto(_ id: String, _ b: XCUIRemote.Button, or others: [String] = []) {
        for _ in 0..<20 { if let f = look().focus?.id, f == id || others.contains(f) { return }; press(b) }
    }
}

/// The club opened from a locked row in the pause menu. The player ends its game when it disappears, so the club must not take it off screen.
final class TVClubOverAGameUITests: TVDirectScreenTestCase {
    func testClubFromThePauseMenu() {
        open("pauseover")
        var found = false
        for _ in 0..<30 { if look().focus?.label.contains("a Neon Club feature") == true { found = true; break }; press(.down) }
        XCTAssertTrue(found, "a locked row takes focus"); shot("game-locked-row")
        press(.select); sleep(3); shot("game-club")
        XCTAssertTrue(el("PlansBuy.club").exists, "the club opens")
        press(.menu); sleep(3); shot("game-club-closed")
        XCTAssertFalse(el("PlansBuy.club").exists, "Back closes the club")
        XCTAssertTrue(look().focus?.label.contains("a Neon Club feature") == true, "and returns to the row it came from")
        press(.menu); sleep(3); shot("game-resumed")
        XCTAssertEqual(el("PlayerState").label, "Player still here")
    }
}

/// A real game, in the core that ships in the app: the picture moves, Menu pauses it and Resume carries on. Skipped where no cores were built.
final class TVGameRunsUITests: TVWalkTestCase {
    override var extraArguments: [String] { ["--club-plans", "--autoplay", "Bumper Bash"] }
    private func moves() -> Bool {
        let a = XCUIScreen.main.screenshot().pngRepresentation; sleep(2)
        return a != XCUIScreen.main.screenshot().pngRepresentation
    }
    func testAGameRuns() throws {
        sleep(12); shot("game-running")
        let missing = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'not available on this device yet'")).firstMatch.exists
        try XCTSkipIf(missing, "this build has no cores")
        XCTAssertTrue(moves(), "the picture moves")
        press(.menu); sleep(3); shot("game-paused")
        XCTAssertTrue(look().all.contains { $0.label.contains("Resume") }, "Menu opens the pause menu")
        press(.menu); sleep(3); shot("game-resumed")
        XCTAssertTrue(moves(), "and closing it carries on")
    }
}

final class TVLobbyUITests: TVWalkTestCase {
    override func setUpWithError() throws { try super.setUpWithError(); continueAfterFailure = true }
    /// The real thing, over the relay: "Start a lobby" from the library.
    func testStartALobby() throws {
        waitFor("header.lobby"); sleep(3)
        move(.up, until: { $0.isHeader })
        move(.right, until: { $0.id == "header.lobby" })
        press(.select); sleep(12)
        check("lobby")
    }
}

/// Every other screen, opened directly with demo data.
class TVDirectScreenTestCase: TVWalkTestCase {
    func open(_ screen: String, _ more: [String] = []) {
        app.terminate()
        app.launchArguments = ["--screen", screen, "--club-plans"] + more
        app.launch(); sleep(4)
    }
    override func setUpWithError() throws { continueAfterFailure = true; app = XCUIApplication() }
}
final class TVEveryScreenUITests: TVDirectScreenTestCase {
    func testRoomPicking() { open("roompick"); check("roompick") }
    func testRoomReady() { open("room"); check("room") }
    func testOnboarding() { open("onboarding"); check("onboarding") }
    func testSettings() { open("settings"); check("settings") }
    func testControllers() { open("controllers"); check("controllers") }
    func testCheats() { open("cheats"); check("cheats") }
    func testAchievements() { open("achievements"); check("achievements") }
    func testSystems() { open("systems"); check("systems") }
    func testEditor() { open("editor"); check("editor") }
    func testJoin() { open("join"); check("join") }
    func testPicture() { open("picture"); check("picture") }
    func testCapture() { open("capture"); check("capture") }
    func testPause() { open("pause"); check("pause") }
}
final class TVLibrarySheetUITests: TVWalkTestCase {
    override func setUpWithError() throws { try super.setUpWithError(); continueAfterFailure = true }
    func testStarterSheet() throws {
        waitFor("header.starter"); sleep(3)
        move(.up, until: { $0.isHeader }); move(.right, until: { $0.id == "header.starter" })
        press(.select); sleep(2)
        check("starter", ignoring: ["Parlor Arcade", "Free games you can keep"])   // heading and intro, shown when the page opens
    }
}
final class TVSystemPageUITests: TVWalkTestCase {
    override var extraArguments: [String] { ["--starter-ids", "annalog,gothicvania,tobu"] }
    override func setUpWithError() throws { try super.setUpWithError(); continueAfterFailure = true }
    func testSystemPage() throws {
        waitFor("header.settings"); sleep(3)
        move(.down, until: { $0.isTile }); move(.up, until: { !$0.isTile }); press(.right, times: 6)
        move(.down, until: { $0.id == "shelf.info" }, limit: 3)
        press(.select); sleep(3)
        check("system")
    }
}
