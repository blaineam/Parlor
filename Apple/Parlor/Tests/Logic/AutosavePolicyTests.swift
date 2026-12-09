// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest

final class AutosavePolicyTests: XCTestCase {
    typealias P = AutosavePolicy

    func testPlainSingleplayerSavesAndResumes() {
        XCTAssertNil(P.stateWriteBlocked(.init()))
        XCTAssertNil(P.resumeBlocked(.init()))
    }

    func testNetplayAndHardcoreNeverSaveOrLoadStates() {
        XCTAssertEqual(P.stateWriteBlocked(.init(netplay: true)), .netplay)
        XCTAssertEqual(P.resumeBlocked(.init(netplay: true)), .netplay)
        XCTAssertEqual(P.stateWriteBlocked(.init(hardcore: true)), .hardcore)
        XCTAssertEqual(P.resumeBlocked(.init(hardcore: true)), .hardcore)
        // Netplay wins over everything else, so the reason shown is the one that cannot be fixed by the player.
        XCTAssertEqual(P.stateWriteBlocked(.init(netplay: true, hardcore: true, resumeEnabled: false, coreCanResume: false)), .netplay)
    }

    func testSettingsSwitchAndCoreCapability() {
        XCTAssertEqual(P.stateWriteBlocked(.init(resumeEnabled: false)), .userOff)
        XCTAssertEqual(P.stateWriteBlocked(.init(coreCanResume: false)), .coreCannotResume)
    }

    func testBatterySavesOnlyStopForNetplay() {
        XCTAssertTrue(P.sramWriteAllowed(netplay: false))
        XCTAssertFalse(P.sramWriteAllowed(netplay: true))
    }

    func testStateSizeSanity() {
        XCTAssertFalse(P.isPlausibleState(bytes: 0))
        XCTAssertFalse(P.isPlausibleState(bytes: P.minStateBytes - 1))
        XCTAssertTrue(P.isPlausibleState(bytes: 100_000_000), "a PSP state is around 100 MB")
        XCTAssertTrue(P.isPlausibleState(bytes: 17_000_000), "an N64 state")
        XCTAssertFalse(P.isPlausibleState(bytes: P.maxStateBytes + 1))
        XCTAssertTrue(P.isPlausibleState(bytes: 5000, expected: 5000))
        XCTAssertFalse(P.isPlausibleState(bytes: 4096, expected: 5000), "short write against the core's own size")
        XCTAssertTrue(P.isPlausibleState(bytes: 4096, expected: 0), "an unknown expected size does not veto")
        XCTAssertFalse(P.isPlausibleStoredState(bytes: 10), "a truncated file on disk is ignored at launch")
    }

    func testIntervals() {
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertFalse(P.stateDue(lastSave: t0, now: t0.addingTimeInterval(29.9)))
        XCTAssertTrue(P.stateDue(lastSave: t0, now: t0.addingTimeInterval(30)))
        XCTAssertFalse(P.sramDue(lastSave: t0, now: t0.addingTimeInterval(19)))
        XCTAssertTrue(P.sramDue(lastSave: t0, now: t0.addingTimeInterval(20)))
        // A fast core keeps the 30 s cadence; a slow one (a 100 MB PSP state taking 2 s) backs off, but never past 5 minutes.
        XCTAssertEqual(P.nextStateDelay(lastSaveSeconds: 0.05), 30)
        XCTAssertEqual(P.nextStateDelay(lastSaveSeconds: 2), 120)
        XCTAssertEqual(P.nextStateDelay(lastSaveSeconds: 60), 300)
        XCTAssertFalse(P.stateDue(lastSave: t0, now: t0.addingTimeInterval(60), lastSaveSeconds: 2))
        XCTAssertTrue(P.stateDue(lastSave: t0, now: t0.addingTimeInterval(120), lastSaveSeconds: 2))
    }

    func testStateTagsAreBackwardCompatible() {
        // Format 1 is the bare core id (what earlier builds stored and other devices compare), so nothing already saved is lost.
        XCTAssertEqual(P.stateTag(core: "mupen64plus_next"), "mupen64plus_next")
        XCTAssertTrue(P.canLoad(storedTag: "mupen64plus_next", core: "mupen64plus_next"))
        XCTAssertTrue(P.canLoad(storedTag: "", core: "ppsspp"), "written before tags existed")
        XCTAssertFalse(P.canLoad(storedTag: "mgba", core: "fceumm"), "a state from another core is never fed to this one")
        XCTAssertFalse(P.canLoad(storedTag: "mupen64plus_next#2", core: "mupen64plus_next"), "a newer format than this build knows")
    }

    func testResumeSwitchDefaultsOn() {
        let d = UserDefaults.standard
        let saved = d.object(forKey: P.resumeKey)
        defer { if let saved { d.set(saved, forKey: P.resumeKey) } else { d.removeObject(forKey: P.resumeKey) } }
        d.removeObject(forKey: P.resumeKey)
        XCTAssertTrue(P.resumeEnabled)
        P.resumeEnabled = false
        XCTAssertFalse(P.resumeEnabled)
    }

    // MARK: the registry audit (docs/CORE-QA.md, "Autosave")

    /// Every bundled core resumes except the ones listed here, each with a recorded reason. Adding a core that cannot resume
    /// means adding it here on purpose; flipping one to resume means removing it after proving a fresh-process restore.
    static let knownCannotResume: [String: String] = [
        "clownmdemu": "save states do not restore into a fresh process (picture stays black)",
        "ruffle": "a web runtime has no save state; the movie's own saves (SharedObject) are kept and restored per game instead (docs/FLASH.md)",
    ]

    func testEveryCoreResumesUnlessDocumented() {
        for c in SystemRegistry.cores {
            if let why = Self.knownCannotResume[c.id] {
                XCTAssertFalse(c.autoResume, "\(c.id) is documented as unable to resume (\(why)); remove it from the list if it can now")
            } else {
                XCTAssertTrue(c.autoResume, "\(c.id) must auto-resume or be listed in knownCannotResume with a reason")
            }
        }
    }

    func testEverySystemsDefaultCoreResumes() {
        // A player who never touches the core picker must get Resume on every system (Genesis ships ClownMDEmu: manual slots only,
        // and the alternate BlastEm resumes; that choice is surfaced in Systems and cores).
        for s in SystemRegistry.systems {
            guard let c = SystemRegistry.cores.first(where: { $0.id == s.defaultCore }) else { XCTFail("\(s.id) default core missing"); continue }
            if !c.autoResume { XCTAssertNotNil(Self.knownCannotResume[c.id], "\(s.id) default core \(c.id) cannot resume without a recorded reason") }
        }
    }

    func testHeavyHardwareCoresAreEnabled() {
        for id in ["mupen64plus_next", "ppsspp", "melonds", "pcsx_rearmed", "mgba", "fceumm"] {
            XCTAssertEqual(SystemRegistry.cores.first { $0.id == id }?.autoResume, true, "\(id) should resume")
        }
    }

    /// Reported from a game with friends: the table came back to a fresh game. Nothing may delete a save outright, and
    /// leaving normally within seconds of a resume is not a crash.
    func testResumeStateIsNeverThrownAway() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let state = dir.appendingPathComponent("auto.state")
        let fm = FileManager.default
        try Data("race".utf8).write(to: state)

        ResumeGuard.restoring(state); ResumeGuard.survived(state)       // resumed, then paused or quit
        ResumeGuard.setAsideIfCrashed(state)
        XCTAssertEqual(try Data(contentsOf: state), Data("race".utf8))

        ResumeGuard.restoring(state)                                    // the app died mid-restore
        ResumeGuard.setAsideIfCrashed(state)
        XCTAssertFalse(fm.fileExists(atPath: state.path), "not tried again")
        XCTAssertEqual(try Data(contentsOf: ResumeGuard.earlier(state)), Data("race".utf8), "but kept")

        try Data("fresh".utf8).write(to: state)                          // a later autosave leaves the earlier spot alone
        ResumeGuard.setAsideIfCrashed(state)
        XCTAssertEqual(try Data(contentsOf: ResumeGuard.earlier(state)), Data("race".utf8))
    }
}
