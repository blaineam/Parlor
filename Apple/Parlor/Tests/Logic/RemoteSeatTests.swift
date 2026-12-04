// SPDX-License-Identifier: AGPL-3.0-or-later
import AVFoundation
import CoreMedia
import XCTest

final class RemoteSeatTests: XCTestCase {
    // MARK: policy

    func testBalancedPlanIsSixtyFpsAndShrinksWithTableSize() {
        let p = RemoteSeatPolicy.plan(quality: .balanced, guests: 2, minBweKbps: nil, encoderDrop: 0, thermal: 0, lowPower: false, device: .mac)
        XCTAssertEqual(p.fps, 60); XCTAssertEqual(p.kbps, 2500); XCTAssertNil(p.watchersFrom); XCTAssertFalse(p.refuseNew)
    }

    func testSlowestGuestSetsTheSharedBitrate() {
        let p = RemoteSeatPolicy.plan(quality: .auto, guests: 3, minBweKbps: 1500, encoderDrop: 0, thermal: 0, lowPower: false, device: .mac)
        XCTAssertEqual(p.kbps, 1200)      // 80 % of the slowest estimate
        let floor = RemoteSeatPolicy.plan(quality: .auto, guests: 3, minBweKbps: 300, encoderDrop: 0, thermal: 0, lowPower: false, device: .mac)
        XCTAssertEqual(floor.kbps, RemoteQuality.auto.minKbps)
        XCTAssertNotNil(floor.note)
    }

    func testHeatAndBusyEncoderHalveFrameRateBeforeAnythingElse() {
        let warm = RemoteSeatPolicy.plan(quality: .sharp, guests: 2, minBweKbps: nil, encoderDrop: 0, thermal: 2, lowPower: false, device: .iPad)
        XCTAssertEqual(warm.fps, 30); XCTAssertLessThanOrEqual(warm.kbps, 1500); XCTAssertFalse(warm.refuseNew)
        let busy = RemoteSeatPolicy.plan(quality: .balanced, guests: 2, minBweKbps: nil, encoderDrop: 0.3, thermal: 0, lowPower: false, device: .mac)
        XCTAssertEqual(busy.fps, 30)
        let lowPower = RemoteSeatPolicy.plan(quality: .balanced, guests: 1, minBweKbps: nil, encoderDrop: 0, thermal: 0, lowPower: true, device: .iPhone)
        XCTAssertEqual(lowPower.fps, 30)
    }

    func testVeryHotDeviceKeepsOnlyTheFirstGuestPlaying() {
        let p = RemoteSeatPolicy.plan(quality: .balanced, guests: 3, minBweKbps: nil, encoderDrop: 0, thermal: 3, lowPower: false, device: .iPhone)
        XCTAssertEqual(p.watchersFrom, 1); XCTAssertTrue(p.refuseNew)
    }

    func testDeviceCaps() {
        XCTAssertEqual(RemoteDevice.mac.maxGuests, 7); XCTAssertEqual(RemoteDevice.iPad.maxGuests, 6); XCTAssertEqual(RemoteDevice.iPhone.maxGuests, 4)
        XCTAssertTrue(RemoteSeatPolicy.plan(quality: .balanced, guests: 4, minBweKbps: nil, encoderDrop: 0, thermal: 0, lowPower: false, device: .iPhone).refuseNew)
        XCTAssertFalse(RemoteSeatPolicy.plan(quality: .balanced, guests: 3, minBweKbps: nil, encoderDrop: 0, thermal: 0, lowPower: false, device: .iPhone).refuseNew)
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
        let wifi = RemoteSeatPolicy.plan(quality: .sharp, guests: 1, minBweKbps: nil, encoderDrop: 0, thermal: 0, lowPower: false, device: .iPhone, network: .wifi)
        XCTAssertEqual(wifi.kbps, 5000)
        let cell = RemoteSeatPolicy.plan(quality: .sharp, guests: 1, minBweKbps: nil, encoderDrop: 0, thermal: 0, lowPower: false, device: .iPhone, network: .cellular)
        XCTAssertEqual(cell.kbps, RemoteSeatPolicy.cellularCapKbps)
        XCTAssertNotNil(cell.note)
        let smooth = RemoteSeatPolicy.plan(quality: .smooth, guests: 1, minBweKbps: nil, encoderDrop: 0, thermal: 0, lowPower: false, device: .iPhone, network: .cellular)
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
}
