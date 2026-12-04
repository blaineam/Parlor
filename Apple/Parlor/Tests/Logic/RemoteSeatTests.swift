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
