// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest
@testable import ParlorSyncCore

final class DictBacking: KeyValueBacking, @unchecked Sendable {
    var d: [String: Any] = [:]
    func value(forKey key: String) -> Any? { d[key] }
    func set(_ value: Any?, forKey key: String) { if let value { d[key] = value } else { d[key] = nil } }
    func allKeys() -> [String] { Array(d.keys) }
}

final class SettingsSyncTests: XCTestCase {
    private var clock = Date(timeIntervalSince1970: 1_000)
    private func tick() -> Date { clock = clock.addingTimeInterval(10); return clock }

    private func device(cloud: DictBacking) -> (DictBacking, SettingsSyncEngine) {
        let local = DictBacking()
        return (local, SettingsSyncEngine(local: local, cloud: cloud, now: { [unowned self] in self.tick() }))
    }

    func testPolicySyncsPreferencesAndNeverPerDeviceThings() {
        for k in ["ui.haptics", "ui.sounds", "play.resumeWhereILeftOff", "library.layout", "capture.settings", "bind.model.Xbox", "bind.game.1.Xbox", "netplay.playerName"] {
            XCTAssertTrue(SettingsSyncPolicy.isSynced(k), k)
        }
        for k in ["remoteSeat.enabled", "remoteSeat.quality", "remoteSeat.wifiOnly", "mirror.bookmark", "sync.enabled", "sync.keepMode", "profile.owner",
                  "controllers.assigner", "onboarded", "starter.offered", "NSWindow Frame main", "settingsync.ts.ui.haptics", "stream.key", "netplay.relayURL"] {
            XCTAssertFalse(SettingsSyncPolicy.isSynced(k), k)
        }
    }

    func testChangeOnOneDeviceReachesTheOther() {
        let cloud = DictBacking()
        let (aLocal, a) = device(cloud: cloud)
        let (bLocal, b) = device(cloud: cloud)
        a.start(); b.start()
        aLocal.set(true, forKey: "ui.sounds"); a.localChanged()
        b.cloudChanged()
        XCTAssertEqual(bLocal.value(forKey: "ui.sounds") as? Bool, true)
    }

    func testNewestEditWins() {
        let cloud = DictBacking()
        let (aLocal, a) = device(cloud: cloud)
        let (bLocal, b) = device(cloud: cloud)
        a.start(); b.start()
        aLocal.set("Grid", forKey: "library.layout"); a.localChanged()
        bLocal.set("List", forKey: "library.layout"); b.localChanged()   // later
        a.cloudChanged()
        XCTAssertEqual(aLocal.value(forKey: "library.layout") as? String, "List")
        XCTAssertEqual(cloud.value(forKey: "library.layout") as? String, "List")
    }

    func testNewDeviceStartsFromWhatICloudHolds() {
        let cloud = DictBacking()
        let (aLocal, a) = device(cloud: cloud)
        a.start()
        aLocal.set(false, forKey: "ui.haptics"); aLocal.set(Data([1, 2, 3]), forKey: "bind.model.Pad"); a.localChanged()
        let (bLocal, b) = device(cloud: cloud)
        b.start()
        XCTAssertEqual(bLocal.value(forKey: "ui.haptics") as? Bool, false)
        XCTAssertEqual(bLocal.value(forKey: "bind.model.Pad") as? Data, Data([1, 2, 3]))
    }

    func testFirstDevicePublishesWhatItAlreadyHas() {
        let cloud = DictBacking()
        let local = DictBacking()
        local.set(true, forKey: "ui.sounds")
        SettingsSyncEngine(local: local, cloud: cloud, now: { Date(timeIntervalSince1970: 5) }).start()
        XCTAssertEqual(cloud.value(forKey: "ui.sounds") as? Bool, true)
    }

    func testPerDeviceKeysStayHome() {
        let cloud = DictBacking()
        let (aLocal, a) = device(cloud: cloud)
        let (bLocal, b) = device(cloud: cloud)
        a.start(); b.start()
        aLocal.set(false, forKey: "remoteSeat.enabled"); aLocal.set("NSWindow", forKey: "NSWindow Frame x"); aLocal.set("manual", forKey: "sync.keepMode")
        a.localChanged(); b.cloudChanged()
        XCTAssertNil(bLocal.value(forKey: "remoteSeat.enabled"))
        XCTAssertNil(cloud.value(forKey: "remoteSeat.enabled"))
        XCTAssertNil(cloud.value(forKey: "sync.keepMode"))
        XCTAssertNil(bLocal.value(forKey: "NSWindow Frame x"))
    }

    func testAResetOnOneDeviceClearsTheOther() {
        let cloud = DictBacking()
        let (aLocal, a) = device(cloud: cloud)
        let (bLocal, b) = device(cloud: cloud)
        a.start(); b.start()
        aLocal.set("Out", forKey: "bind.game.7.Pad"); a.localChanged(); b.cloudChanged()
        XCTAssertNotNil(bLocal.value(forKey: "bind.game.7.Pad"))
        aLocal.set(nil, forKey: "bind.game.7.Pad"); a.localChanged(); b.cloudChanged()
        XCTAssertNil(bLocal.value(forKey: "bind.game.7.Pad"))
    }

    func testOversizedValuesAreNotUploaded() {
        let cloud = DictBacking()
        let (aLocal, a) = device(cloud: cloud)
        a.start()
        aLocal.set(Data(count: SettingsSyncEngine.maxValueBytes + 1), forKey: "capture.settings"); a.localChanged()
        XCTAssertNil(cloud.value(forKey: "capture.settings"))
    }

    func testAnEchoOfOwnChangeDoesNotLoop() {
        let cloud = DictBacking()
        let (aLocal, a) = device(cloud: cloud)
        a.start()
        aLocal.set(true, forKey: "ui.sounds"); a.localChanged()
        let stamp = cloud.value(forKey: "ts.ui.sounds") as? Double
        a.cloudChanged(); a.localChanged(); a.localChanged()
        XCTAssertEqual(cloud.value(forKey: "ts.ui.sounds") as? Double, stamp)
    }
}
