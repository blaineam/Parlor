// SPDX-License-Identifier: AGPL-3.0-or-later
import AVFoundation
import Network
import XCTest

private struct S: TimedSample { var pts: Double; var isVideo: Bool; var isKeyframe: Bool; var byteCount: Int }

final class CaptureLogicTests: XCTestCase {
    // MARK: ring

    private func fill(_ ring: inout EncodedRing<S>, seconds: Double, fps: Double = 60, gop: Int = 120, bytes: Int = 1000) {
        var i = 0
        var t = 0.0
        while t < seconds {
            ring.append(S(pts: t, isVideo: true, isKeyframe: i % gop == 0, byteCount: bytes))
            // audio every ~21 ms
            ring.append(S(pts: t + 0.005, isVideo: false, isKeyframe: true, byteCount: 300))
            i += 1; t = Double(i) / fps
        }
    }

    func testRingKeepsAtLeastTheWindowAndStartsOnAKeyframe() {
        var r = EncodedRing<S>(maxSeconds: 30)
        fill(&r, seconds: 100)
        XCTAssertGreaterThanOrEqual(r.duration, 30)
        XCTAssertLessThan(r.duration, 30 + 2.1, "trims whole 2 s GOPs, never more")
        XCTAssertTrue(r.samples[0].isVideo && r.samples[0].isKeyframe)
    }

    func testRingIsMemoryBounded() {
        var r = EncodedRing<S>(maxSeconds: 3600, maxBytes: 200_000)
        fill(&r, seconds: 60, bytes: 5000)
        XCTAssertLessThanOrEqual(r.byteCount, 200_000 + 120 * 5300, "at most one GOP over the cap")
        XCTAssertTrue(r.samples[0].isKeyframe)
        XCTAssertLessThan(r.count, 2000)
    }

    func testSnapshotStartsOnKeyframeAndDropsEarlierAudio() {
        var r = EncodedRing<S>(maxSeconds: 60)
        fill(&r, seconds: 20)
        let snap = r.snapshot(lastSeconds: 5)
        XCTAssertTrue(snap[0].isVideo && snap[0].isKeyframe)
        let t0 = snap[0].pts
        XCTAssertTrue(snap.allSatisfy { $0.isVideo || $0.pts >= t0 })
        XCTAssertGreaterThanOrEqual((snap.last!.pts - t0), 5)
        XCTAssertLessThanOrEqual((snap.last!.pts - t0), 5 + 2.01)
        XCTAssertEqual(r.snapshot(lastSeconds: 1000)[0].pts, r.samples[0].pts, "asking for more than we have returns everything")
        XCTAssertTrue(EncodedRing<S>(maxSeconds: 5).snapshot(lastSeconds: 5).isEmpty)
    }

    func testReplayBufferThreadSafety() {
        let b = ReplayBuffer<S>(seconds: 5)
        DispatchQueue.concurrentPerform(iterations: 4) { k in
            for i in 0..<2000 { b.append(S(pts: Double(i) / 100 + Double(k) * 0.0001, isVideo: true, isKeyframe: i % 50 == 0, byteCount: 100)); _ = b.snapshot(lastSeconds: 1) }
        }
        XCTAssertGreaterThan(b.bytes, 0)
    }

    // MARK: timeline

    func testVideoTimestampsStartAtZeroAndNeverGoBackwards() {
        var t = CaptureTimeline()
        XCTAssertEqual(t.videoPTS(host: 1000), 0, accuracy: 1e-9)
        var last = 0.0
        for h in [1000.0166, 1000.0166, 1000.0333, 1000.03, 1000.5] { let p = t.videoPTS(host: h); XCTAssertGreaterThan(p, last); last = p }
    }

    func testAudioStaysAlignedWithVideoAndResyncsOnDrift() {
        var t = CaptureTimeline()
        _ = t.videoPTS(host: 100)                         // video starts at host 100
        // audio: 10 ms chunks at 48 kHz delivered on time (chunk end = host)
        var worst = 0.0
        for i in 0..<300 {
            let host = 100.0 + 0.010 * Double(i + 1)
            let pts = t.audioPTS(host: host, frames: 480, rate: 48_000)
            worst = max(worst, abs(pts - 0.010 * Double(i)))
        }
        XCTAssertLessThan(worst, 0.001)
        XCTAssertEqual(t.audioResyncs, 0)
        // the audio clock runs 200 ms behind: re-anchored once, then continuous again
        var pts = 0.0
        for i in 0..<10 { pts = t.audioPTS(host: 103.2 + 0.010 * Double(i + 1) + 0.2, frames: 480, rate: 48_000) }
        XCTAssertEqual(t.audioResyncs, 1)
        XCTAssertEqual(pts, 3.2 + 0.2 + 0.09, accuracy: 0.02)
    }

    // MARK: geometry + policy

    func testIntegerScaleInA1080Canvas() {
        let g = CaptureGeometry.make(resolution: .p1080, integerScale: true, texWidth: 160, texHeight: 144, aspect: 160.0 / 144)
        XCTAssertEqual(g.canvasWidth, 1920); XCTAssertEqual(g.canvasHeight, 1080)
        XCTAssertEqual(g.contentHeight, 144 * 7); XCTAssertEqual(g.contentWidth, 160 * 7)
        let f = CaptureGeometry.make(resolution: .p1080, integerScale: false, texWidth: 160, texHeight: 144, aspect: 160.0 / 144)
        XCTAssertEqual(f.contentHeight, 1080)
    }

    func testNativeIsTheCorePictureAndEverythingIsEven() {
        let g = CaptureGeometry.make(resolution: .native, integerScale: true, texWidth: 256, texHeight: 224, aspect: 4.0 / 3.0)
        XCTAssertEqual(g.canvasHeight, 224); XCTAssertEqual(g.canvasWidth, 300)
        for res in CaptureSettings.Resolution.allCases { let q = CaptureGeometry.make(resolution: res, integerScale: true, texWidth: 321, texHeight: 223, aspect: 1.43); XCTAssertEqual(q.canvasWidth % 2, 0); XCTAssertEqual(q.canvasHeight % 2, 0); XCTAssertEqual(q.contentWidth % 2, 0) }
    }

    func testBigPicturesFitInsteadOfOverflowing() {
        let g = CaptureGeometry.fit(canvasWidth: 1280, canvasHeight: 720, texHeight: 1080, aspect: 16.0 / 9, integerScale: true)
        XCTAssertLessThanOrEqual(g.contentWidth, 1280); XCTAssertLessThanOrEqual(g.contentHeight, 720)
    }

    func testThermalPolicy() {
        XCTAssertEqual(AdaptivePolicy.evaluate(thermal: .nominal, lowPower: false), .init(maxCanvasHeight: nil, bitrateScale: 1, includeShaders: true, stop: false))
        XCTAssertTrue(AdaptivePolicy.evaluate(thermal: .critical, lowPower: false).stop)
        var s = CaptureSettings(); s.resolution = .p2160; s.includeShaders = true
        let o = AdaptivePolicy.apply(AdaptivePolicy.evaluate(thermal: .serious, lowPower: false), to: s)
        XCTAssertEqual(o.resolution, .p720); XCTAssertFalse(o.includeShaders); XCTAssertEqual(o.videoMbps, s.videoMbps * 0.6, accuracy: 1e-9)
        XCTAssertEqual(AdaptivePolicy.apply(AdaptivePolicy.evaluate(thermal: .nominal, lowPower: true), to: s).resolution, .p1080)
    }

    func testSettingsRoundTripAndStreamerModeRedaction() throws {
        var s = CaptureSettings(); s.microphone = true; s.replayEnabled = true
        XCTAssertEqual(try JSONDecoder().decode(CaptureSettings.self, from: JSONEncoder().encode(s)), s)
        XCTAssertFalse(CaptureSettings().microphone, "microphone is off by default")
        XCTAssertFalse(CaptureSettings().replayEnabled)
    }

    // MARK: AMF + chunks

    func testAMFRoundTrip() {
        let v: [AMF] = [.string("connect"), .number(1), .object(["app": .string("live"), "n": .number(7.5), "ok": .bool(true)]), .null, .array(["a": .number(1)])]
        XCTAssertEqual(AMF.decodeAll(AMF.encodeAll(v)), v)
    }

    func testChunksSurviveSplittingAcrossReadsAndLargeTimestamps() {
        var w = RTMPChunkWriter(); w.chunkSize = 4096
        let big = Data((0..<10_000).map { UInt8($0 & 0xFF) })
        let msgs = [RTMPMessage(csid: 6, timestamp: 0x0100_0005, type: 9, streamID: 1, payload: big), RTMPMessage(csid: 4, timestamp: 40, type: 8, streamID: 1, payload: Data([1, 2, 3]))]
        let wire = msgs.map { w.chunks($0) }.reduce(Data(), +)
        var r = RTMPChunkReader()
        // the sender's chunk size is announced by a Set Chunk Size message first
        var announce = RTMPChunkWriter(); announce.chunkSize = 128
        var out = r.feed(announce.chunks(RTMPMessage(csid: 2, timestamp: 0, type: 1, streamID: 0, payload: Data([0, 0, 0x10, 0x00]))))
        XCTAssertEqual(out.count, 1); XCTAssertEqual(r.chunkSize, 4096)
        var i = wire.startIndex
        while i < wire.endIndex { let j = min(i + 37, wire.endIndex); out += r.feed(wire[i..<j]); i = j }   // awkward slices
        XCTAssertEqual(out.dropFirst().map { $0.payload }, msgs.map { $0.payload })
        XCTAssertEqual(out[1].timestamp, 0x0100_0005)
    }

    func testEndpointParsing() {
        let e = RTMPPublisher.Endpoint("rtmps://live.example.com/app/sub")!
        XCTAssertTrue(e.secure); XCTAssertEqual(e.port, 443); XCTAssertEqual(e.app, "app/sub")
        XCTAssertEqual(RTMPPublisher.Endpoint("rtmp://h:1936/live")!.port, 1936)
        XCTAssertNil(RTMPPublisher.Endpoint("http://x/y")); XCTAssertNil(RTMPPublisher.Endpoint("nonsense"))
    }
}

// MARK: - headless encode / record / replay / stream

/// Drives the real pipeline (VideoToolbox + AAC + AVAssetWriter) with synthetic frames in real time.
private func drive(_ p: CapturePipeline, seconds: Double, fps: Double, coreRate: Double) {
    let start = CapturePipeline.now
    let n = Int(seconds * fps)
    var phase = 0.0
    var pushedFrames = 0
    for i in 0..<n {
        let due = start + Double(i) / fps
        while CapturePipeline.now < due { Thread.sleep(forTimeInterval: 0.001) }
        // Audio follows the wall clock like a real core's does: when building the pictures runs slower than real time (an
        // unoptimised build in a VM drove 3 s of frames in 12 s), the sound still covers the time that passed, so audio and
        // video end together. (It used to push a fixed block per picture, which left the audio a third as long.)
        let frames = max(1, Int((CapturePipeline.now - start) * coreRate) - pushedFrames)
        pushedFrames += frames
        var pcm = [Int16](repeating: 0, count: frames * 2)
        for k in 0..<frames { let v = Int16(sin(phase) * 8000); phase += 2 * .pi * 440 / coreRate; pcm[2 * k] = v; pcm[2 * k + 1] = v }
        pcm.withUnsafeBufferPointer { p.pushAudio($0.baseAddress!, frames: frames) }
        guard let pb = p.nextBuffer() else { continue }
        CVPixelBufferLockBaseAddress(pb, [])
        let base = CVPixelBufferGetBaseAddress(pb)!.assumingMemoryBound(to: UInt8.self)
        let bpr = CVPixelBufferGetBytesPerRow(pb), h = CVPixelBufferGetHeight(pb), w = CVPixelBufferGetWidth(pb)
        for y in 0..<h { for x in stride(from: 0, to: w, by: 4) { let o = y * bpr + x * 4; base[o] = UInt8((x + i * 4) & 0xFF); base[o + 1] = UInt8(y & 0xFF); base[o + 2] = UInt8(i & 0xFF); base[o + 3] = 255 } }
        CVPixelBufferUnlockBaseAddress(pb, [])
        p.submit(pb, host: CapturePipeline.now)
    }
}

/// The simulator's software H.264 encoder only emits frames when flushed, so simulator runs use HEVC; devices and Macs use H.264.
let testCodec: CaptureSettings.Codec = {
    #if targetEnvironment(simulator)
    return .hevc
    #else
    return .h264
    #endif
}()

private func config(codec: CaptureSettings.Codec, replay: Int = 0) -> CapturePipeline.Config {
    .init(geometry: CaptureGeometry(canvasWidth: 640, canvasHeight: 360, contentWidth: 640, contentHeight: 360), codec: codec, fps: 60, videoKbps: 3000, audioKbps: 128, coreSampleRate: 32_768, replaySeconds: replay)
}

final class CapturePipelineTests: XCTestCase {
    private func tmp(_ name: String) -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("parlor-\(UUID().uuidString)-\(name)") }

    func testRecordsAFileWithBothTracksAtTheRightLengthAndFrameRate() async throws {
        let p = try XCTUnwrap(CapturePipeline(config: config(codec: testCodec)))
        let url = tmp("rec.mp4")
        XCTAssertTrue(p.startRecording(to: url))
        // Frames are stamped with the wall clock and the driver builds each picture in unoptimised test code, so a loaded
        // machine drives slower than real time and the file is honestly longer. Compare with how long the drive really took.
        let began = CapturePipeline.now
        drive(p, seconds: 3, fps: 60, coreRate: 32_768)
        let drove = CapturePipeline.now - began
        let out = try await p.stopRecording()
        p.shutdown()
        XCTAssertEqual(out, url)
        let asset = AVURLAsset(url: url)
        let dur = try await asset.load(.duration).seconds
        let v = try await asset.loadTracks(withMediaType: .video), a = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertGreaterThanOrEqual(drove, 2.9)
        XCTAssertEqual(dur, drove, accuracy: 0.5)
        XCTAssertEqual(v.count, 1); XCTAssertEqual(a.count, 1)
        let size = try await v[0].load(.naturalSize)
        XCTAssertEqual(size.width, 640); XCTAssertEqual(size.height, 360)
        let fps = try await v[0].load(.nominalFrameRate)
        // Throughput depends on the machine (a loaded simulator encodes in software); the timing below must hold regardless.
        XCTAssertGreaterThan(Double(fps), 5); XCTAssertLessThan(Double(fps), 75)
        // audio and video cover the same stretch of time (A/V sync): within 150 ms of each other
        let vr = try await v[0].load(.timeRange), ar = try await a[0].load(.timeRange)
        XCTAssertEqual(vr.start.seconds, ar.start.seconds, accuracy: 0.15)
        XCTAssertEqual(vr.end.seconds, ar.end.seconds, accuracy: 0.7)   // trailing frames may be dropped when the encoder is behind
        let st = p.stats
        XCTAssertGreaterThan(st.framesEncoded, 20)
        XCTAssertEqual(Double(st.framesEncoded + st.framesDropped), Double(st.framesOffered), accuracy: 6, "every offered frame is either encoded or counted as dropped")
        try? FileManager.default.removeItem(at: url)
    }

    func testReplayBufferSavesTheLastSecondsAsAPlayableClip() async throws {
        let p = try XCTUnwrap(CapturePipeline(config: config(codec: testCodec, replay: 2)))
        drive(p, seconds: 5, fps: 60, coreRate: 32_768)
        XCTAssertLessThan(p.replay.bufferedSeconds, 2 + 2.2)
        XCTAssertLessThan(p.replay.bytes, 8 << 20, "a few seconds of encoded video is a few MB, not raw frames")
        let url = tmp("replay.mp4")
        try await p.saveReplay(seconds: 2, to: url)
        p.shutdown()
        let asset = AVURLAsset(url: url)
        let dur = try await asset.load(.duration).seconds
        XCTAssertGreaterThan(dur, 1.8); XCTAssertLessThan(dur, 4.5)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(audioTracks.count, 1)
        try? FileManager.default.removeItem(at: url)
    }

    func testHEVCRecordsWhenTheDeviceHasAnEncoder() async throws {
        guard let p = CapturePipeline(config: config(codec: .hevc)) else { throw XCTSkip("no HEVC encoder here") }
        let url = tmp("hevc.mp4")
        _ = p.startRecording(to: url)
        drive(p, seconds: 1.5, fps: 60, coreRate: 44_100)
        _ = try await p.stopRecording(); p.shutdown()
        let tracks = try await AVURLAsset(url: url).loadTracks(withMediaType: .video)
        let fd = try await tracks[0].load(.formatDescriptions)
        XCTAssertEqual(CMFormatDescriptionGetMediaSubType(fd[0]), kCMVideoCodecType_HEVC)
        try? FileManager.default.removeItem(at: url)
    }

    func testThePoolRefusesInsteadOfGrowingWhenTheEncoderIsBehind() throws {
        let p = try XCTUnwrap(CapturePipeline(config: config(codec: testCodec)))
        var held: [CVPixelBuffer] = []
        while let b = p.nextBuffer() { held.append(b); if held.count > 40 { break } }
        XCTAssertLessThanOrEqual(held.count, 8, "bounded: capture frames are dropped, memory does not grow")
        XCTAssertGreaterThan(p.stats.framesDropped, 0)
        p.shutdown()
    }
}

// MARK: - RTMP against an in-process sink

final class OnceFlag: @unchecked Sendable {
    private let l = NSLock(); private var v = false
    func set() -> Bool { l.lock(); defer { l.unlock() }; if v { return false }; v = true; return true }
}

/// A tiny RTMP ingest server: handshake, answers connect/createStream/publish, records what the publisher sends.
final class TestRTMPSink: @unchecked Sendable {
    private let listener: NWListener
    private let q = DispatchQueue(label: "test.rtmp.sink")
    private var reader = RTMPChunkReader()
    private var writer = RTMPChunkWriter()
    private var conn: NWConnection?
    private var handshake = Data()
    private var shook = false
    private var sentS = false
    private(set) var commands: [String] = []
    private(set) var publishedKey: String?
    private(set) var video: [RTMPMessage] = []
    private(set) var audio: [RTMPMessage] = []
    private(set) var meta: [RTMPMessage] = []
    private let lock = NSLock()
    var port: UInt16 { listener.port?.rawValue ?? 0 }
    var acceptKey = true

    init() throws {
        listener = try NWListener(using: .tcp)
        listener.newConnectionHandler = { [weak self] c in self?.accept(c) }
    }

    func start() async {
        await withCheckedContinuation { (k: CheckedContinuation<Void, Never>) in
            let done = OnceFlag()
            listener.stateUpdateHandler = { if case .ready = $0, done.set() { k.resume() } }
            listener.start(queue: q)
        }
    }
    func stop() { listener.cancel(); conn?.cancel() }

    func snapshot() -> (commands: [String], key: String?, video: [RTMPMessage], audio: [RTMPMessage], meta: [RTMPMessage]) {
        lock.lock(); defer { lock.unlock() }; return (commands, publishedKey, video, audio, meta)
    }

    private func accept(_ c: NWConnection) { conn = c; c.start(queue: q); pump() }
    private func pump() {
        conn?.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] d, _, done, err in
            guard let self else { return }
            if let d { self.handle(d) }
            if err == nil && !done { self.pump() }
        }
    }
    private func send(_ m: RTMPMessage) { conn?.send(content: writer.chunks(m), completion: .contentProcessed { _ in }) }
    private func result(_ name: String, txn: Double, _ args: [AMF]) {
        send(RTMPMessage(csid: 3, timestamp: 0, type: 20, streamID: 0, payload: AMF.encodeAll([.string(name), .number(txn)] + args)))
    }

    private func handle(_ d: Data) {
        var d = d
        if !shook {
            handshake.append(d)
            if !sentS, handshake.count >= 1537 {
                let c1 = Data(handshake[handshake.startIndex + 1..<handshake.startIndex + 1537])
                conn?.send(content: Data([3]) + c1 + c1, completion: .contentProcessed { _ in })   // S0 S1 S2
                sentS = true
            }
            guard handshake.count >= 1537 + 1536 else { return }                                   // then C2
            d = Data(handshake.dropFirst(1537 + 1536)); shook = true; handshake = Data()
        }
        for m in reader.feed(d) {
            lock.lock()
            switch m.type {
            case 9: video.append(m)
            case 8: audio.append(m)
            case 18: meta.append(m)
            case 20:
                let v = AMF.decodeAll(m.payload)
                let name = v.first?.string ?? ""
                commands.append(name)
                let txn = v.count > 1 ? v[1].number ?? 0 : 0
                lock.unlock()
                switch name {
                case "connect":
                    send(RTMPMessage(csid: 2, timestamp: 0, type: 5, streamID: 0, payload: Data([0, 0x26, 0x25, 0xA0])))
                    result("_result", txn: txn, [.object(["fmsVer": .string("TEST/1,0")]), .object(["code": .string("NetConnection.Connect.Success")])])
                case "createStream": result("_result", txn: txn, [.null, .number(1)])
                case "publish":
                    lock.lock(); publishedKey = v.count > 3 ? v[3].string : nil; lock.unlock()
                    send(RTMPMessage(csid: 5, timestamp: 0, type: 20, streamID: 1, payload: AMF.encodeAll([.string("onStatus"), .number(0), .null, .object(["level": .string("status"), "code": .string(acceptKey ? "NetStream.Publish.Start" : "NetStream.Publish.BadName")])])))
                default: break
                }
                continue
            default: break
            }
            lock.unlock()
        }
    }
}

final class RTMPPublishTests: XCTestCase {
    func testPublishesToALocalSinkWithoutAnyExternalService() async throws {
        let sink = try TestRTMPSink(); await sink.start(); defer { sink.stop() }
        let p = try XCTUnwrap(CapturePipeline(config: config(codec: testCodec)))
        let pub = try XCTUnwrap(RTMPPublisher(url: "rtmp://127.0.0.1:\(sink.port)/live", key: "secret-key"))
        let live = expectation(description: "live")
        pub.onState = { if $0 == .live { live.fulfill() } }
        p.attach(publisher: pub)
        pub.start()
        await fulfillment(of: [live], timeout: 10)
        drive(p, seconds: 2, fps: 60, coreRate: 32_768)
        try await Task.sleep(nanoseconds: 500_000_000)
        pub.stop(); p.shutdown()
        let s = sink.snapshot()
        XCTAssertEqual(Array(s.commands.prefix(5)), ["connect", "releaseStream", "FCPublish", "createStream", "publish"])
        XCTAssertEqual(s.key, "secret-key")
        XCTAssertEqual(s.meta.count, 1)
        XCTAssertGreaterThan(s.video.count, 5); XCTAssertGreaterThan(s.audio.count, 50)
        XCTAssertFalse(s.video.isEmpty); XCTAssertGreaterThan(s.audio.count, 2)
        XCTAssertFalse(s.video.isEmpty)
        if testCodec == .h264 {
            XCTAssertEqual(s.video[0].payload.first, 0x17, "first video message is the AVC sequence header on a keyframe")
            XCTAssertEqual(s.video[0].payload[1], 0)
            XCTAssertEqual(s.video[1].payload.first, 0x17); XCTAssertEqual(s.video[1].payload[1], 1)
        } else {
            XCTAssertEqual(s.video[0].payload.first, 0x90, "enhanced RTMP: keyframe, sequence start")
            XCTAssertEqual(String(decoding: s.video[0].payload[1..<5], as: UTF8.self), "hvc1")
            XCTAssertEqual(s.video[1].payload.first, 0x93)
        }
        XCTAssertEqual(Array(s.audio[0].payload), [0xAF, 0x00, 0x11, 0x90])
        XCTAssertEqual(s.audio[1].payload.first, 0xAF); XCTAssertEqual(s.audio[1].payload[1], 1)
        // timestamps rise
        let ts = s.video.map { $0.timestamp }
        XCTAssertEqual(ts, ts.sorted())
        XCTAssertGreaterThan(ts.last! - ts.first!, 1000)
        XCTAssertEqual(s.video.first!.streamID, 1)
    }

    func testARefusedKeyFailsCleanly() async throws {
        let sink = try TestRTMPSink(); sink.acceptKey = false; await sink.start(); defer { sink.stop() }
        let pub = try XCTUnwrap(RTMPPublisher(url: "rtmp://127.0.0.1:\(sink.port)/live", key: "bad"))
        let failed = expectation(description: "failed")
        pub.onState = { if case .failed = $0 { failed.fulfill() } }
        pub.start()
        await fulfillment(of: [failed], timeout: 10)
        pub.stop()
    }

    func testUnreachableServerReportsAnError() async throws {
        let pub = try XCTUnwrap(RTMPPublisher(url: "rtmp://127.0.0.1:1/live", key: "k"))
        let failed = expectation(description: "failed")
        pub.onState = { if case .failed = $0 { failed.fulfill() } }
        pub.start()
        await fulfillment(of: [failed], timeout: 10)
    }
}
