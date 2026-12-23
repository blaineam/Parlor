// SPDX-License-Identifier: AGPL-3.0-or-later
import AVFoundation
import CoreMedia
import XCTest

final class RemoteSeatTests: XCTestCase {
    // MARK: policy

    func testBalancedPlanIsSixtyFpsAndShrinksWithTableSize() {
        let p = RemoteSeatPolicy.plan(quality: .balanced, guests: 2, linkKbps: nil, encoderDrop: 0, thermal: 0, lowPower: false, device: .mac)
        XCTAssertEqual(p.fps, 60); XCTAssertEqual(p.kbps, 2500); XCTAssertNil(p.watchersFrom); XCTAssertFalse(p.refuseNew)
    }

    func testSlowestGuestSetsTheSharedBitrate() {
        let p = RemoteSeatPolicy.plan(quality: .auto, guests: 3, linkKbps: 1500, encoderDrop: 0, thermal: 0, lowPower: false, device: .mac)
        XCTAssertEqual(p.kbps, 1500); XCTAssertEqual(p.height, 480)
        let floor = RemoteSeatPolicy.plan(quality: .auto, guests: 3, linkKbps: 100, encoderDrop: 0, thermal: 0, lowPower: false, device: .mac)
        XCTAssertEqual(floor.kbps, RemoteSeatPolicy.floorKbps)
        XCTAssertNotNil(floor.note)
        let fresh = RemoteSeatPolicy.plan(quality: .auto, guests: 1, linkKbps: nil, encoderDrop: 0, thermal: 0, lowPower: false, device: .mac)
        XCTAssertEqual(fresh.height, 720, "an unmeasured link starts sharp"); XCTAssertEqual(fresh.fps, 60)
    }

    func testACleanLinkClimbsEvenWhileThePictureIsQuiet() {
        var l = RemoteLink(startKbps: 3000)
        for _ in 0..<60 { _ = l.step(lossPercent: 0, queueMS: 5, sentKbps: 150, ceiling: 6000) }
        XCTAssertEqual(l.kbps, 6000)
    }

    func testLossOrGrowingDelayBringsItDownAndOneBurstDoesNot() {
        var l = RemoteLink(startKbps: 3000)
        XCTAssertEqual(l.step(lossPercent: 20, queueMS: 0, sentKbps: 3000, ceiling: 6000), 3000, "one bad second is a burst")
        XCTAssertEqual(l.step(lossPercent: 0, queueMS: 0, sentKbps: 3000, ceiling: 6000), 3000)
        _ = l.step(lossPercent: 0, queueMS: 400, sentKbps: 3000, ceiling: 6000)
        XCTAssertEqual(l.step(lossPercent: 0, queueMS: 400, sentKbps: 3000, ceiling: 6000), 2100)
        for _ in 0..<40 { _ = l.step(lossPercent: 15, queueMS: 300, sentKbps: 400, ceiling: 6000) }
        XCTAssertEqual(l.kbps, RemoteSeatPolicy.floorKbps)
        // A pause menu on a link that struggled must not push the rate back up.
        for _ in 0..<30 { _ = l.step(lossPercent: 0, queueMS: 0, sentKbps: 60, ceiling: 6000) }
        XCTAssertEqual(l.kbps, RemoteSeatPolicy.floorKbps)
        for _ in 0..<6 { _ = l.step(lossPercent: 0, queueMS: 0, sentKbps: l.kbps, ceiling: 6000) }
        XCTAssertGreaterThan(l.kbps, RemoteSeatPolicy.floorKbps)
    }

    func testHeavyLossHalvesAtOnceAndTheClimbBackCreeps() {
        var l = RemoteLink(startKbps: 2200)
        XCTAssertEqual(l.step(lossPercent: 50, queueMS: 0, sentKbps: 2000, ceiling: 6000), 1100)
        for _ in 0..<5 { _ = l.step(lossPercent: 0, queueMS: 0, sentKbps: 1100, ceiling: 6000) }
        let climbing = l.kbps
        XCTAssertGreaterThan(climbing, 1100)
        for _ in 0..<20 { _ = l.step(lossPercent: 0, queueMS: 0, sentKbps: l.kbps, ceiling: 6000) }
        XCTAssertLessThan(l.kbps, 2400, "close to the rate that failed it creeps")
    }

    func testAThinLinkGetsASmallPicture() {
        for q in RemoteQuality.allCases {
            let p = RemoteSeatPolicy.plan(quality: q, guests: 1, linkKbps: 450, encoderDrop: 0, thermal: 0, lowPower: false, device: .iPhone)
            XCTAssertLessThanOrEqual(p.kbps, 450, "\(q)"); XCTAssertEqual(p.height, 240, "\(q)"); XCTAssertEqual(p.fps, 30, "\(q)")
        }
    }

    func testPictureSizeStepsDownAtOnceAndUpOnlyWithHeadroom() {
        let low = RemotePlan(fps: 30, kbps: 500, watchersFrom: nil, refuseNew: false, note: nil, height: 240)
        XCTAssertEqual(RemoteSeatPolicy.shape(kbps: 950, fps: 60, previous: low).height, 240, "not enough headroom yet")
        XCTAssertEqual(RemoteSeatPolicy.shape(kbps: 1200, fps: 60, previous: low).height, 480)
        XCTAssertEqual(RemoteSeatPolicy.shape(kbps: 3000, fps: 60, previous: low).height, 720)
        XCTAssertEqual(RemoteSeatPolicy.shape(kbps: 800, fps: 60, previous: low).fps, 30)
        XCTAssertEqual(RemoteSeatPolicy.shape(kbps: 800, fps: 60, previous: nil).fps, 60)
    }

    func testTimestampsKeepRisingWhenTheEncoderRestarts() {
        var t = RemoteTimeline()
        XCTAssertEqual(t.video(0), 0); XCTAssertEqual(t.video(40), 40); XCTAssertEqual(t.audio(40.01), 40.01)
        let v = t.video(0.1), a = t.audio(0.12)          // a new pipeline counts from zero
        XCTAssertGreaterThan(v, 40); XCTAssertGreaterThan(a, 40.01)
        XCTAssertEqual(a - v, 0.02, accuracy: 1e-9, "audio and video keep their spacing")
    }

    func testBrowserPadMatchesTheSystem() throws {
        func pad(_ id: String) throws -> [String: Any] { try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(try XCTUnwrap(RemoteSeatPad.json(forSystem: id)).utf8)) as? [String: Any]) }
        func labels(_ p: [String: Any], _ key: String) -> [String] { (p[key] as? [[String: Any]] ?? []).compactMap { $0["l"] as? String }.sorted() }
        let n64 = try pad("n64")
        XCTAssertEqual(labels(n64, "face"), ["A", "B"]); XCTAssertEqual(labels(n64, "sh"), ["L", "R", "Z"])
        XCTAssertEqual(n64["ls"] as? Bool, true); XCTAssertEqual(n64["rsLabel"] as? String, "C"); XCTAssertNil(n64["select"])
        let nes = try pad("nes")
        XCTAssertEqual(labels(nes, "face"), ["A", "B"]); XCTAssertEqual(labels(nes, "sh"), []); XCTAssertEqual(nes["ls"] as? Bool, false)
        XCTAssertNil(RemoteSeatPad.json(forSystem: "bumperbash"))
    }

    func testSeatMessageNamesTheSystemAndStaysReadableByOlderPages() throws {
        // A new host: the system id rides beside the layout name and the pad, so the page draws that system's own controller.
        let m = RemoteSeatPad.seatMessage(seat: 1, layout: "genesis", sys: "sms", title: "Alex Kidd", lib: true, pad: RemoteSeatPad.json(forSystem: "sms"))
        XCTAssertEqual(m["sys"] as? String, "sms", "the system, not the core's layout name (Genesis Plus GX plays Master System games and reports genesis)")
        XCTAssertEqual(m["layout"] as? String, "genesis"); XCTAssertEqual(m["seat"] as? Int, 1); XCTAssertEqual(m["t"] as? String, "seat")
        XCTAssertNotNil(m["pad"] as? [String: Any])
        // The app's own games have no console family: no `sys`, no `pad`: the page keeps its generic pad.
        let own = RemoteSeatPad.seatMessage(seat: nil, layout: "arcade", sys: RemoteSeatPad.systemName(forSystem: "bumperbash"), title: "Bumper Bash", lib: false, pad: RemoteSeatPad.json(forSystem: "bumperbash"))
        XCTAssertNil(own["sys"]); XCTAssertNil(own["pad"]); XCTAssertEqual(own["seat"] as? Int, -1)
        // Every key a page that predates `sys` reads is still there.
        for k in ["t", "seat", "layout", "title", "lib"] { XCTAssertNotNil(own[k], k) }
        // Only systems with a Classic skin are named; every one of them is in the page's skins.json.
        for id in ["nes", "snes", "genesis", "gba", "n64", "psx", "lynx", "ngpc", "wswan", "vb", "jaguar", "atari2600", "flash", "pce"] { XCTAssertEqual(RemoteSeatPad.systemName(forSystem: id), id) }
    }

    func testANewGuestsFirstKeyframeSkipsTheBackoff() throws {
        var k = RemoteKeyframeLimiter()
        var t = 0.0
        for _ in 0..<6 { let w = try XCTUnwrap(k.request(now: t)); k.fired(); t += w + 0.01 }
        XCTAssertGreaterThanOrEqual(k.gap(now: t), 4)
        XCTAssertGreaterThan(try XCTUnwrap(k.request(now: t)), 0, "an ordinary request is delayed")
        k.fired()
        k.requestFirst(now: t)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(k.request(now: t + 0.1)), 3, "after the first one everything is rate limited again")
    }

    func testAGuestStartsWithItsFirstKeyframeStillOwed() {
        XCTAssertFalse(RemoteGuest(id: 1, relayPeer: 1, name: "A").firstKeyDone)
    }

    /// The evidence for the "frame rate drops to zero until a button is pressed" report: when the core gives no new picture (a still
    /// screen, or a core that duplicates frames) the old tap encoded one picture every half second, and a keyframe requested by a guest
    /// that had lost a packet waited for it. Draws come at 60 Hz.
    func testAStillPictureKeepsStreamingAndAKeyframeRequestIsServedAtOnce() {
        func run(keepAlive: Double, newFrames: Bool, keyframeAt: Double? = nil, rule: (Bool, Double, Double, Bool) -> Bool) -> (emits: Int, keyframeServedAfter: Double?) {
            var last = 0.0, emits = 0, pending = false, served: Double?
            var t = 0.0
            while t < 5 {
                t += 1.0 / 60
                if let k = keyframeAt, t >= k, !pending, served == nil { pending = true }
                if rule(newFrames, t - last, keepAlive, pending) {
                    last = t; emits += 1
                    if pending { pending = false; served = t - (keyframeAt ?? 0) }
                }
            }
            return (emits, served)
        }
        // What the tap did before: new frame at the core's rate, otherwise a picture every 0.5 s, and no way to hurry for a keyframe.
        let old: (Bool, Double, Double, Bool) -> Bool = { newFrame, since, _, _ in (newFrame && since >= 0.85 / 60) || since > 0.5 }
        let before = run(keepAlive: 0.5, newFrames: false, keyframeAt: 2.1, rule: old)
        XCTAssertLessThanOrEqual(before.emits, 10, "a still picture reached guests at about 2 pictures a second")
        XCTAssertGreaterThan(before.keyframeServedAfter ?? 9, 0.3, "and a requested keyframe waited for the next keep-alive")
        // Now: a browser guest's keep-alive is a tenth of a second, and a keyframe request is served from the last picture at once.
        let now = { (n: Bool, s: Double, k: Double, p: Bool) in CaptureCadence.shouldEmit(newFrame: n, since: s, fps: 60, keepAlive: k, keyframePending: p) }
        let after = run(keepAlive: CaptureCadence.remoteKeepAlive, newFrames: false, keyframeAt: 2.1, rule: now)
        XCTAssertGreaterThanOrEqual(after.emits, 40, "a still picture streams at 10 pictures a second or more")
        XCTAssertLessThan(after.keyframeServedAfter ?? 9, 0.05, "a keyframe request is served within a draw or two")
        // Moving pictures are untouched: 60 a second for a 60 fps core, 30 for a plan of 30.
        XCTAssertEqual(run(keepAlive: 0.1, newFrames: true, rule: now).emits, 300, accuracy: 15)
        XCTAssertEqual(CaptureCadence.recordKeepAlive, 0.5, "recording and streaming keep their cadence")
    }

    func testPageHapticsNeedBothAppSwitches() {
        XCTAssertTrue(RemoteSeatPolicy.hapticsAllowed(global: true, touch: true))
        XCTAssertFalse(RemoteSeatPolicy.hapticsAllowed(global: false, touch: true))
        XCTAssertFalse(RemoteSeatPolicy.hapticsAllowed(global: true, touch: false))
    }

    func testLibraryListingIsPagedAndSmall() throws {
        let list = (0..<150).map { RemoteLibraryEntry(title: "Game \($0)", system: "NES") }
        let m = RemoteLibrary.messages(list)
        XCTAssertEqual(m.count, 3)
        XCTAssertEqual(m.map { $0["o"] as? Int }, [0, 60, 120])
        XCTAssertEqual(m.reduce(0) { $0 + (($1["g"] as? [[String]])?.count ?? 0) }, 150)
        for page in m { XCTAssertLessThan(try JSONSerialization.data(withJSONObject: page).count, 16_000) }
        XCTAssertEqual(RemoteLibrary.messages([]).count, 1)
    }

    func testHeatAndBusyEncoderHalveFrameRateBeforeAnythingElse() {
        let warm = RemoteSeatPolicy.plan(quality: .sharp, guests: 2, linkKbps: nil, encoderDrop: 0, thermal: 2, lowPower: false, device: .iPad)
        XCTAssertEqual(warm.fps, 30); XCTAssertLessThanOrEqual(warm.kbps, 1500); XCTAssertFalse(warm.refuseNew)
        let busy = RemoteSeatPolicy.plan(quality: .balanced, guests: 2, linkKbps: nil, encoderDrop: 0.3, thermal: 0, lowPower: false, device: .mac)
        XCTAssertEqual(busy.fps, 30)
        let lowPower = RemoteSeatPolicy.plan(quality: .balanced, guests: 1, linkKbps: nil, encoderDrop: 0, thermal: 0, lowPower: true, device: .iPhone)
        XCTAssertEqual(lowPower.fps, 30)
    }

    func testVeryHotDeviceKeepsOnlyTheFirstGuestPlaying() {
        let p = RemoteSeatPolicy.plan(quality: .balanced, guests: 3, linkKbps: nil, encoderDrop: 0, thermal: 3, lowPower: false, device: .iPhone)
        XCTAssertEqual(p.watchersFrom, 1); XCTAssertTrue(p.refuseNew)
    }

    func testDeviceCaps() {
        XCTAssertEqual(RemoteDevice.mac.maxGuests, 7); XCTAssertEqual(RemoteDevice.iPad.maxGuests, 6); XCTAssertEqual(RemoteDevice.iPhone.maxGuests, 4)
        XCTAssertTrue(RemoteSeatPolicy.plan(quality: .balanced, guests: 4, linkKbps: nil, encoderDrop: 0, thermal: 0, lowPower: false, device: .iPhone).refuseNew)
        XCTAssertFalse(RemoteSeatPolicy.plan(quality: .balanced, guests: 3, linkKbps: nil, encoderDrop: 0, thermal: 0, lowPower: false, device: .iPhone).refuseNew)
    }

    func testUplinkMath() {
        XCTAssertEqual(Double(RemoteSeatPolicy.uplinkKbps(guests: 7, videoKbps: 1700)), 14_100, accuracy: 100)
        XCTAssertLessThanOrEqual(RemoteSeatPolicy.uplinkKbps(guests: 7, videoKbps: RemoteSeatPolicy.uplinkBudgetKbps / 7), RemoteSeatPolicy.uplinkBudgetKbps * 12 / 10 + 1000)
    }

    func testSeatAssignmentSkipsHostSeatsAndTakenSeats() {
        XCTAssertEqual(RemoteSeatPolicy.nextSeat(taken: [], hostPlayers: 1, corePorts: 4), 1)
        XCTAssertEqual(RemoteSeatPolicy.nextSeat(taken: [1, 2], hostPlayers: 1, corePorts: 4), 3)
        XCTAssertNil(RemoteSeatPolicy.nextSeat(taken: [1, 2, 3], hostPlayers: 1, corePorts: 4))
        XCTAssertNil(RemoteSeatPolicy.nextSeat(taken: [], hostPlayers: 1, corePorts: 1), "a one-player game gives guests no seat: they watch")
        XCTAssertEqual(RemoteSeatPolicy.nextSeat(taken: [], hostPlayers: 2, corePorts: 4), 2)
    }

    /// Switching games mid-session: a one-player game leaves the guest watching, the next two-player game seats them again.
    func testGameChangeReseatsGuestsButNeverChosenWatchers() {
        var player = RemoteGuest(id: 1, relayPeer: 1, name: "A"); player.state = .live; player.seat = 1
        var watcher = RemoteGuest(id: 2, relayPeer: 2, name: "B"); watcher.state = .live; watcher.watchOnly = true
        let asking = RemoteGuest(id: 3, relayPeer: 3, name: "C")
        let one = RemoteSeatPolicy.reseat([1: player, 2: watcher, 3: asking], hostPlayers: 1, corePorts: 1)
        XCTAssertNil(one[1]?.seat); XCTAssertNil(one[2]?.seat)
        let two = RemoteSeatPolicy.reseat(one, hostPlayers: 1, corePorts: 4)
        XCTAssertEqual(two[1]?.seat, 1); XCTAssertNil(two[2]?.seat); XCTAssertNil(two[3]?.seat)
    }

    func testAppLinkOnlyEverLoadsTheRelaysSeatPage() {
        let relay = URL(string: "https://relay.example")!
        func page(_ s: String) -> String? { RemoteSeatPolicy.seatURL(fromAppLink: URL(string: s)!, relay: relay)?.absoluteString }
        XCTAssertEqual(page("neonparlor://seat?c=vc76j&s=275DHRGC"), "https://relay.example/seat/?c=VC76J#s=275DHRGC")
        XCTAssertEqual(page("neonparlor://seat?c=VC76J"), "https://relay.example/seat/?c=VC76J")
        XCTAssertNil(page("https://relay.example/seat/?c=VC76J"))
        XCTAssertNil(page("neonparlor://other?c=VC76J"))
        XCTAssertNil(page("neonparlor://seat?c=AB"))
        XCTAssertNil(page("neonparlor://seat?c=VC76J&s=a%23b%2F%2Fevil.example"))
        XCTAssertNil(page("neonparlor://seat?c=..%2Fx"))
    }

    func testCorePortCounts() {
        XCTAssertEqual(RemoteSeatPolicy.ports(forSystem: "gb"), 1)
        XCTAssertEqual(RemoteSeatPolicy.ports(forSystem: "nes"), 2)
        XCTAssertEqual(RemoteSeatPolicy.ports(forSystem: "n64"), 4)
        XCTAssertEqual(RemoteSeatPolicy.ports(forSystem: "unknown"), 2)
    }

    func testLayoutNames() {
        XCTAssertEqual(RemoteSeatPolicy.layout(forCore: "fceumm"), "nes")
        XCTAssertEqual(RemoteSeatPolicy.layout(forCore: "bsnes"), "snes")
        XCTAssertEqual(RemoteSeatPolicy.layout(forCore: "snes9x"), "snes")
        XCTAssertEqual(RemoteSeatPolicy.layout(forCore: "mgba"), "gba")
        XCTAssertEqual(RemoteSeatPolicy.layout(forCore: "bumperbash"), "arcade")
    }

    func testSecretIsLongRandomAndComparedExactly() {
        let a = RemoteSeatPolicy.makeSecret(), b = RemoteSeatPolicy.makeSecret()
        XCTAssertEqual(a.count, 16); XCTAssertNotEqual(a, b)
        XCTAssertTrue(RemoteSeatPolicy.secretMatches(a, a))
        XCTAssertFalse(RemoteSeatPolicy.secretMatches(a, b))
        XCTAssertFalse(RemoteSeatPolicy.secretMatches(a, String(a.dropLast())))
        XCTAssertFalse(RemoteSeatPolicy.secretMatches("", a))
        XCTAssertTrue(a.allSatisfy { "ABCDEFGHJKMNPQRSTUVWXYZ23456789".contains($0) })
    }

    // MARK: iPhone and iPad conditions

    func testMobileDataCapsTheBitrateAndSaysSo() {
        let wifi = RemoteSeatPolicy.plan(quality: .sharp, guests: 1, linkKbps: nil, encoderDrop: 0, thermal: 0, lowPower: false, device: .iPhone, network: .wifi)
        XCTAssertEqual(wifi.kbps, 5000)
        let cell = RemoteSeatPolicy.plan(quality: .sharp, guests: 1, linkKbps: nil, encoderDrop: 0, thermal: 0, lowPower: false, device: .iPhone, network: .cellular)
        XCTAssertEqual(cell.kbps, RemoteSeatPolicy.cellularCapKbps)
        XCTAssertNotNil(cell.note)
        let smooth = RemoteSeatPolicy.plan(quality: .smooth, guests: 1, linkKbps: nil, encoderDrop: 0, thermal: 0, lowPower: false, device: .iPhone, network: .cellular)
        XCTAssertEqual(smooth.kbps, 1000, "a choice below the cap is kept")
    }

    func testWifiOnlyRefusesGuestsOnMobileDataAndOffline() {
        XCTAssertTrue(RemoteSeatPolicy.networkAdvice(.wifi, wifiOnly: true, videoKbps: 2500).acceptGuests)
        XCTAssertTrue(RemoteSeatPolicy.networkAdvice(.wired, wifiOnly: true, videoKbps: 2500).acceptGuests)
        let blocked = RemoteSeatPolicy.networkAdvice(.cellular, wifiOnly: true, videoKbps: 2500)
        XCTAssertFalse(blocked.acceptGuests); XCTAssertNotNil(blocked.warning)
        let allowed = RemoteSeatPolicy.networkAdvice(.cellular, wifiOnly: false, videoKbps: 2500)
        XCTAssertTrue(allowed.acceptGuests); XCTAssertEqual(allowed.capKbps, RemoteSeatPolicy.cellularCapKbps)
        XCTAssertTrue(allowed.warning?.contains("MB an hour") == true)
        XCTAssertFalse(RemoteSeatPolicy.networkAdvice(.offline, wifiOnly: false, videoKbps: 2500).acceptGuests)
    }

    func testDataCostEstimateMatchesTheUplinkMaths() {
        // (1500 + 96) kbps * 1.12 headroom * 3600 s / 8 bits = about 804 MB
        XCTAssertEqual(RemoteSeatPolicy.megabytesPerHour(videoKbps: 1500), 804)
        XCTAssertEqual(RemoteSeatPolicy.megabytesPerHour(videoKbps: 1000), 552)
    }

    func testLowMemoryRefusesANewGuestButUnknownMemoryDoesNot() {
        XCTAssertTrue(RemoteSeatPolicy.memoryAllowsGuest(availableBytes: 0), "macOS reports nothing: do not refuse")
        XCTAssertTrue(RemoteSeatPolicy.memoryAllowsGuest(availableBytes: 400 * 1024 * 1024))
        XCTAssertFalse(RemoteSeatPolicy.memoryAllowsGuest(availableBytes: 60 * 1024 * 1024))
    }

    func testPauseMessagesNameTheReason() {
        XCTAssertTrue(RemoteSeatPolicy.pauseText(.background).contains("another app"))
        XCTAssertTrue(RemoteSeatPolicy.pauseText(.menu).lowercased().contains("paused"))
        XCTAssertTrue(RemoteSeatPolicy.pauseText(.interrupted).contains("call"))
        for r in [RemotePauseReason.background, .menu, .interrupted] { XCTAssertTrue(RemoteSeatPolicy.pauseText(r).hasPrefix("Host paused")) }   // the page keys its bar on this
    }

    // MARK: media

    /// A minimal AVCC sample (one IDR NAL, 4-byte length prefix) with real SPS/PPS in its format description.
    private func makeSample() -> CMSampleBuffer? {
        let sps: [UInt8] = [0x67, 0x42, 0xC0, 0x1F, 0xDA, 0x01, 0x40, 0x16, 0xE8, 0x06, 0xD0, 0xA1, 0x35]
        let pps: [UInt8] = [0x68, 0xCE, 0x06, 0xE2]
        var fmt: CMFormatDescription?
        let rc = sps.withUnsafeBufferPointer { s in pps.withUnsafeBufferPointer { p in
            var ptrs: [UnsafePointer<UInt8>] = [s.baseAddress!, p.baseAddress!]; var sizes = [sps.count, pps.count]
            return CMVideoFormatDescriptionCreateFromH264ParameterSets(allocator: nil, parameterSetCount: 2, parameterSetPointers: &ptrs, parameterSetSizes: &sizes, nalUnitHeaderLength: 4, formatDescriptionOut: &fmt)
        } }
        guard rc == noErr, let fmt else { return nil }
        let nal: [UInt8] = [0x65, 0x88, 0x84, 0x00, 0x10, 0xFF]
        var avcc: [UInt8] = [0, 0, 0, UInt8(nal.count)] + nal
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: avcc.count, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: avcc.count, flags: 0, blockBufferOut: &block) == noErr, let block,
              CMBlockBufferReplaceDataBytes(with: &avcc, blockBuffer: block, offsetIntoDestination: 0, dataLength: avcc.count) == noErr else { return nil }
        var sb: CMSampleBuffer?
        var size = avcc.count
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        guard CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: fmt, sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sb) == noErr else { return nil }
        return sb
    }

    func testAnnexBPutsParameterSetsBeforeKeyframesOnly() throws {
        let sb = try XCTUnwrap(makeSample())
        let key = try XCTUnwrap(AnnexB.convert(sb, isKeyframe: true))
        // start code + SPS, start code + PPS, start code + IDR
        XCTAssertEqual(Array(key.prefix(5)), [0, 0, 0, 1, 0x67])
        XCTAssertEqual(key.count, 4 + 13 + 4 + 4 + 4 + 6)
        XCTAssertEqual(Array(key.suffix(10)), [0, 0, 0, 1, 0x65, 0x88, 0x84, 0x00, 0x10, 0xFF])
        let delta = try XCTUnwrap(AnnexB.convert(sb, isKeyframe: false))
        XCTAssertEqual(delta, [0, 0, 0, 1, 0x65, 0x88, 0x84, 0x00, 0x10, 0xFF])
    }

    /// The remote seat's own pipeline settings (Constrained Baseline H.264, low latency, no B-frames) must produce Annex-B access units on the
    /// platform under test: this is the iPhone/iPad encode path, and the simulator needs the per-frame flush in `VideoEncoder`.
    func testRemotePipelineDeliversAnnexBVideoAndOpusAudio() throws {
        final class Sink: RemoteMediaSink, @unchecked Sendable {
            let lock = NSLock(); var video = [[UInt8]](); var pcm = 0
            func remoteVideo(_ s: CaptureSample) { if let au = AnnexB.convert(s.buffer, isKeyframe: s.isKeyframe) { lock.lock(); video.append(au); lock.unlock() } }
            func remotePCM(_ f: UnsafeBufferPointer<Float>, pts: Double) { lock.lock(); pcm += f.count / 2; lock.unlock() }
        }
        let cfg = CapturePipeline.Config(geometry: CaptureGeometry(canvasWidth: 640, canvasHeight: 480, contentWidth: 640, contentHeight: 480), codec: .h264, fps: 60, videoKbps: 2500, audioKbps: 96,
                                         coreSampleRate: 32_768, lowLatency: true, baseline: true)
        let p = try XCTUnwrap(CapturePipeline(config: cfg))
        let sink = Sink(); p.setRemoteSink(sink)
        let start = CapturePipeline.now
        for i in 0..<90 {
            while CapturePipeline.now < start + Double(i) / 60 { Thread.sleep(forTimeInterval: 0.001) }
            var pcm = [Int16](repeating: 0, count: 546 * 2)
            for k in 0..<546 { pcm[2 * k] = Int16((k * 40) % 8000); pcm[2 * k + 1] = pcm[2 * k] }
            pcm.withUnsafeBufferPointer { p.pushAudio($0.baseAddress!, frames: 546) }
            guard let pb = p.nextBuffer() else { continue }
            CVPixelBufferLockBaseAddress(pb, [])
            let base = CVPixelBufferGetBaseAddress(pb)!.assumingMemoryBound(to: UInt8.self)
            let bpr = CVPixelBufferGetBytesPerRow(pb)
            for y in 0..<CVPixelBufferGetHeight(pb) { for x in stride(from: 0, to: CVPixelBufferGetWidth(pb), by: 4) { let o = y * bpr + x * 4; base[o] = UInt8((x + i * 4) & 255); base[o + 1] = UInt8(y & 255); base[o + 2] = UInt8(i & 255); base[o + 3] = 255 } }
            CVPixelBufferUnlockBaseAddress(pb, [])
            p.submit(pb, host: CapturePipeline.now)
        }
        Thread.sleep(forTimeInterval: 0.6)
        p.shutdown()
        sink.lock.lock(); defer { sink.lock.unlock() }
        XCTAssertGreaterThan(sink.video.count, 20, "H.264 access units reached the remote sink")
        let first = try XCTUnwrap(sink.video.first)
        XCTAssertEqual(Array(first.prefix(4)), [0, 0, 0, 1]); XCTAssertEqual(first[4] & 0x1f, 7, "the first unit is a keyframe that starts with an SPS NAL")
        XCTAssertGreaterThan(sink.pcm, 48_000 / 2, "48 kHz PCM for Opus arrived (more than half a second)")
    }

    func testOpusEncoderProducesTwentyMillisecondPackets() throws {
        var packets = [([UInt8], Double)]()
        let enc = try XCTUnwrap(OpusEncoder(kbps: 96) { packets.append(($0, $1)) })
        let tone = (0..<(48_000 / 2)).flatMap { i -> [Float] in let v = sinf(Float(i) * 0.12) * 0.3; return [v, v] }   // 0.5 s
        tone.withUnsafeBufferPointer { enc.append($0, pts: 10.0) }
        XCTAssertEqual(packets.count, 25)                              // 0.5 s / 20 ms
        XCTAssertTrue(packets.allSatisfy { $0.0.count > 8 && $0.0.count < 1300 })
        XCTAssertEqual(packets[1].1 - packets[0].1, 0.02, accuracy: 1e-6)
        XCTAssertEqual(packets[0].1, 10.0, accuracy: 1e-6)
    }

    // MARK: host-side stream smoothness (keyframe limiter, fps governor, link ceiling)

    func testKeyframeLimiterAnswersAtMostOncePerSecondAndMergesTheRest() {
        var k = RemoteKeyframeLimiter()
        XCTAssertEqual(k.request(now: 100), 0, "the first goes at once")
        XCTAssertEqual(try XCTUnwrap(k.request(now: 100.2)), 0.8, accuracy: 1e-9, "inside the gap: delayed to its end")
        XCTAssertNil(k.request(now: 100.3), "one is already waiting: merged")
        XCTAssertNil(k.request(now: 100.9), "still merged")
        k.fired()
        XCTAssertEqual(try XCTUnwrap(k.request(now: 101.05)), 0.95, accuracy: 1e-9, "never less than a second between two keyframes")
    }

    func testKeyframeLimiterBacksOffWhileRequestsKeepComing() {
        var k = RemoteKeyframeLimiter()
        var t = 0.0
        var fired = [Double]()
        for _ in 0..<7 {
            let w = try! XCTUnwrap(k.request(now: t))
            fired.append(t + w); k.fired(); t = t + w + 0.01
        }
        let gaps = zip(fired.dropFirst(), fired).map { $0 - $1 }
        XCTAssertTrue(gaps.allSatisfy { $0 >= 1 - 1e-9 })
        XCTAssertGreaterThanOrEqual(gaps.last ?? 0, 4 - 0.1, "after five in ten seconds the gap is four seconds")
        // Quiet for the window: back to one second.
        XCTAssertEqual(k.gap(now: t + 60), 1)
        XCTAssertEqual(k.request(now: t + 60), 0)
    }

    func testFpsGovernorNeedsThreeBadSecondsAndFifteenCalmOnes() {
        var g = RemoteFpsGovernor()
        XCTAssertFalse(g.step(encoderDrop: 0.5, lossPercent: 0)); XCTAssertFalse(g.step(encoderDrop: 0.5, lossPercent: 0))
        XCTAssertFalse(g.step(encoderDrop: 0, lossPercent: 0), "a good second resets the count")
        for _ in 0..<2 { XCTAssertFalse(g.step(encoderDrop: 0, lossPercent: 12)) }
        XCTAssertTrue(g.step(encoderDrop: 0, lossPercent: 12), "three in a row: 30 fps")
        for _ in 0..<14 { XCTAssertTrue(g.step(encoderDrop: 0.01, lossPercent: 0.5)) }
        XCTAssertTrue(g.step(encoderDrop: 0.10, lossPercent: 0.5), "between calm and bad is not calm: still capped")
        for _ in 0..<14 { XCTAssertTrue(g.step(encoderDrop: 0, lossPercent: 0)) }
        XCTAssertFalse(g.step(encoderDrop: 0, lossPercent: 0), "fifteen calm seconds lift it")
    }

    func testFpsGovernorStaysDownLongerAfterARelapse() {
        var g = RemoteFpsGovernor()
        func cap() { for _ in 0..<3 { _ = g.step(encoderDrop: 0.5, lossPercent: 0) } }
        func calm(_ n: Int) -> Bool { var c = true; for _ in 0..<n { c = g.step(encoderDrop: 0, lossPercent: 0) }; return c }
        cap(); XCTAssertFalse(calm(15))
        cap(); XCTAssertTrue(g.capped)
        XCTAssertTrue(calm(15), "the second time fifteen seconds is not enough")
        XCTAssertFalse(calm(15), "thirty is")
    }

    func testGovernedPlanIgnoresTheInstantDropRuleButKeepsHeat() {
        let steady = RemoteSeatPolicy.plan(quality: .balanced, guests: 1, linkKbps: nil, encoderDrop: 0.3, thermal: 0, lowPower: false, device: .mac, fpsCapped: false)
        XCTAssertEqual(steady.fps, 60, "the governor, not one bad second, decides")
        let capped = RemoteSeatPolicy.plan(quality: .balanced, guests: 1, linkKbps: nil, encoderDrop: 0, thermal: 0, lowPower: false, device: .mac, fpsCapped: true)
        XCTAssertEqual(capped.fps, 30)
        let hot = RemoteSeatPolicy.plan(quality: .balanced, guests: 1, linkKbps: nil, encoderDrop: 0, thermal: 2, lowPower: false, device: .mac, fpsCapped: false)
        XCTAssertEqual(hot.fps, 30)
    }

    func testAutoLinkCeilingKeepsTheStreamNearThePlan() {
        XCTAssertEqual(RemoteSeatPolicy.linkCeiling(.auto), RemoteSeatPolicy.autoCeilingKbps)
        XCTAssertLessThan(RemoteSeatPolicy.autoCeilingKbps, 6000)
        XCTAssertEqual(RemoteSeatPolicy.linkCeiling(.balanced), 2500)
        var l = RemoteLink(startKbps: 2200)
        for _ in 0..<80 { _ = l.step(lossPercent: 0, queueMS: 0, sentKbps: l.kbps, ceiling: RemoteSeatPolicy.linkCeiling(.auto)) }
        XCTAssertEqual(l.kbps, RemoteSeatPolicy.autoCeilingKbps)
    }

    // MARK: a netplay room's members (docs/NETPLAY.md, "Anyone's library")

    func testAMembersPassOpensTheirOwnSeatAndHoldsItForThem() {
        let passes = [RemotePass(member: "ann", secret: "ANNSECRET1234567", seat: 2), RemotePass(member: "bob", secret: "BOBSECRET1234567", seat: 1), RemotePass(member: "wes", secret: "WESSECRET1234567")]
        XCTAssertEqual(RemoteSeatPolicy.pass(for: "ANNSECRET1234567", in: passes)?.member, "ann")
        XCTAssertNil(RemoteSeatPolicy.pass(for: "", in: passes)); XCTAssertNil(RemoteSeatPolicy.pass(for: "ANNSECRET123456", in: passes))
        // Someone with the plain invite link never gets a seat that is held for a member.
        XCTAssertEqual(RemoteSeatPolicy.nextSeat(taken: RemoteSeatPolicy.taken([], passes: passes), hostPlayers: 1, corePorts: 4), 3)
        var ann = RemoteGuest(id: 1, relayPeer: 1, name: "Ann"); ann.seat = 2
        XCTAssertFalse(RemoteSeatPolicy.seatOpen(2, guests: [ann], hostPlayers: 1, corePorts: 4))
        XCTAssertTrue(RemoteSeatPolicy.seatOpen(1, guests: [ann], hostPlayers: 1, corePorts: 4))
        XCTAssertFalse(RemoteSeatPolicy.seatOpen(0, guests: [], hostPlayers: 1, corePorts: 4), "the owner's own seat")
        XCTAssertFalse(RemoteSeatPolicy.seatOpen(4, guests: [], hostPlayers: 1, corePorts: 4))
    }
}
