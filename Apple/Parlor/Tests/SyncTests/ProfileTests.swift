// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest
@testable import ParlorSyncCore

final class FakeProfileProvider: ProfileProvider, @unchecked Sendable {
    var identity: ProfileIdentity
    private var cont: AsyncStream<ProfileIdentity>.Continuation?
    init(_ id: ProfileIdentity) { identity = id }
    func current() -> ProfileIdentity { identity }
    func changes() -> AsyncStream<ProfileIdentity> { AsyncStream { self.cont = $0 } }
    func switchTo(_ id: ProfileIdentity) { identity = id; cont?.yield(id) }
}

@MainActor
final class ProfileTests: XCTestCase {
    let anne = ProfileIdentity.account(fingerprint: String(repeating: "a1", count: 16))
    let mei = ProfileIdentity.account(fingerprint: String(repeating: "b2", count: 16))

    private func tmp() -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("prof-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    private func defaults() -> UserDefaults { let d = UserDefaults(suiteName: "prof-\(UUID().uuidString)")!; return d }

    func testGateDecisions() {
        XCTAssertEqual(ProfileGate.decide(storedOwner: nil, current: anne), .adopt)
        XCTAssertEqual(ProfileGate.decide(storedOwner: anne.namespace, current: anne), .keep)
        XCTAssertEqual(ProfileGate.decide(storedOwner: anne.namespace, current: mei), .resetThenAdopt)
        XCTAssertEqual(ProfileGate.decide(storedOwner: anne.namespace, current: .signedOut), .ephemeral)
    }

    func testTwoProfilesGetDisjointRootsAndFingerprintsAreStable() {
        let base = tmp()
        let a = ProfileLayout.root(base: base, identity: anne), m = ProfileLayout.root(base: base, identity: mei)
        XCTAssertNotEqual(a, m)
        XCTAssertFalse(a.path.hasPrefix(m.path)); XCTAssertFalse(m.path.hasPrefix(a.path))
        let f = ProfileIdentity.fingerprint(of: Data("token".utf8))
        XCTAssertEqual(f, ProfileIdentity.fingerprint(of: Data("token".utf8)))
        XCTAssertNotEqual(f, ProfileIdentity.fingerprint(of: Data("other".utf8)))
        XCTAssertEqual(f.count, 64)
    }

    func testLeftoverSettingsOfAnotherProfileArePurged() {
        let d = defaults(); d.set(anne.namespace, forKey: ProfileGate.ownerKey); d.set("annes-token", forKey: "ra.user")
        var purged = 0
        let m = ProfileModel(provider: FakeProfileProvider(mei), defaults: d) { purged += 1; d.removeObject(forKey: "ra.user") }
        m.start()
        XCTAssertEqual(m.decision, .resetThenAdopt); XCTAssertEqual(purged, 1)
        XCTAssertNil(d.string(forKey: "ra.user")); XCTAssertEqual(d.string(forKey: ProfileGate.ownerKey), mei.namespace)
    }

    func testSameProfileKeepsSettingsAndFirstRunAdopts() {
        let d = defaults(); var purged = 0
        let first = ProfileModel(provider: FakeProfileProvider(anne), defaults: d) { purged += 1 }
        first.start(); XCTAssertEqual(first.decision, .adopt)
        let again = ProfileModel(provider: FakeProfileProvider(anne), defaults: d) { purged += 1 }
        again.start(); XCTAssertEqual(again.decision, .keep); XCTAssertEqual(purged, 0)
    }

    func testGuestIsEphemeralAndNeverClaimsOwnership() {
        let d = defaults()
        let m = ProfileModel(provider: FakeProfileProvider(.signedOut), defaults: d) { }
        m.start()
        XCTAssertEqual(m.phase, .signedOut); XCTAssertEqual(m.decision, .ephemeral)
        XCTAssertNil(d.string(forKey: ProfileGate.ownerKey)); XCTAssertTrue(m.firstLoadDone)
        XCTAssertEqual(m.title(name: "Anne"), "Guest"); XCTAssertEqual(m.loadingMessage(name: "Anne"), "Loading")
    }

    func testScreensUseTheTypedName() {
        let m = ProfileModel(provider: FakeProfileProvider(anne), defaults: defaults()) { }
        XCTAssertEqual(m.loadingMessage(name: "Blaine"), "Loading Blaine’s games")
        XCTAssertEqual(m.title(name: " Blaine "), "Blaine")
    }

    /// Owner report: the Apple TV said "Loading Profile CA01’s games". Without a name the words leave it out.
    func testNoNameNeverShowsAnIdentifier() {
        let id = ProfileIdentity.account(fingerprint: "ca01" + String(repeating: "9f", count: 30))
        let m = ProfileModel(provider: FakeProfileProvider(id), defaults: defaults()) { }
        for stored in [nil, "", "   ", "Player", "host"] as [String?] {
            XCTAssertEqual(m.loadingMessage(name: stored), "Loading your games")
            XCTAssertEqual(m.title(name: stored), "This profile")
        }
        XCTAssertEqual(ProfileModel.switchingMessage(to: id), "Switching profiles")
        XCTAssertEqual(ProfileModel.switchingMessage(to: .signedOut), "Switching to a guest")
    }

    func testTypedNameIsKeptWhileTypingAndForgottenWhenCleared() {
        XCTAssertEqual(ProfileName.storable("Mary "), "Mary ")
        XCTAssertNil(ProfileName.storable("")); XCTAssertNil(ProfileName.storable("  "))
        XCTAssertEqual(ProfileName.storable(String(repeating: "a", count: 40))?.count, ProfileName.limit)
        XCTAssertTrue(SettingsSyncPolicy.isSynced(ProfileName.key), "a name typed on the iPhone reaches the Apple TV")
    }

    func testSwitchMidSessionFreezesDataThenRecovers() async {
        let p = FakeProfileProvider(anne)
        let m = ProfileModel(provider: p, defaults: defaults()) { }
        m.start(); XCTAssertTrue(m.isDataSafe)
        p.switchTo(mei)
        for _ in 0..<50 where m.isDataSafe { try? await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(m.phase, .changed(mei)); XCTAssertFalse(m.isDataSafe)
        p.switchTo(anne)   // signing back in restores the launch profile
        for _ in 0..<50 where !m.isDataSafe { try? await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(m.phase, .ready)
    }

    func testClearCacheRemovesOnlyDownloadsAndReportsUsage() throws {
        let base = tmp(); let root = ProfileLayout.root(base: base, identity: anne)
        for (dir, n) in [("ROMs", 4096), ("Covers", 4096), ("Saves", 4096), ("States", 4096)] {
            let u = root.appendingPathComponent(dir, isDirectory: true)
            try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
            try Data(count: n).write(to: u.appendingPathComponent("f"))
        }
        let other = ProfileLayout.root(base: base, identity: mei).appendingPathComponent("ROMs", isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try Data(count: 4096).write(to: other.appendingPathComponent("f"))
        XCTAssertEqual(ProfileLayout.usage(base: base).count, 2)
        XCTAssertGreaterThan(ProfileLayout.clearCache(root: root), 0)
        let fm = FileManager.default
        XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent("ROMs/f").path))
        XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent("Covers/f").path))
        XCTAssertTrue(fm.fileExists(atPath: root.appendingPathComponent("Saves/f").path))
        XCTAssertTrue(fm.fileExists(atPath: root.appendingPathComponent("States/f").path))
        XCTAssertTrue(fm.fileExists(atPath: other.appendingPathComponent("f").path), "another profile is never touched")
    }
}
