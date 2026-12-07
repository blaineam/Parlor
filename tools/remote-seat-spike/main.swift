// SPDX-License-Identifier: AGPL-3.0-or-later
// Remote-seat spike: a headless macOS "host" that runs a libretro core, feeds the real capture pipeline (VideoToolbox H.264 +
// Opus), serves browser guests over WebRTC and signals through a Tether relay lobby. Same Swift/Rust code as the app.
//
//   tools/remote-seat-spike/build.sh
//   .build/remote-seat-spike --relay ws://localhost:8799 --http http://localhost:8799 --core build/cores/macosx/bumperbash_libretro.dylib --auto
import AVFoundation
import CoreVideo
import Foundation

struct Args {
    var relayWS = "ws://localhost:8799", http = "http://localhost:8799"
    var core = "build/cores/macosx/bumperbash_libretro.dylib"
    var code: String?
    var secret = RemoteSeatPolicy.makeSecret()
    var kbps = 2500, fps = 60, height = 720
    var auto = false, loopback = true, seconds = 0.0, maxGuests = 7, hostPlayers = 1, ports = 4
    var title = "Bumper Bash"
    /// Swap the encoder for a smaller one after this many seconds (what a slow guest or a game switch does in the app).
    var rebuildAfter = 0.0
}
var a = Args()
do {
    var it = CommandLine.arguments.dropFirst().makeIterator()
    while let k = it.next() {
        switch k {
        case "--relay": a.relayWS = it.next() ?? a.relayWS
        case "--http": a.http = it.next() ?? a.http
        case "--core": a.core = it.next() ?? a.core
        case "--code": a.code = it.next()
        case "--kbps": a.kbps = Int(it.next() ?? "") ?? a.kbps
        case "--fps": a.fps = Int(it.next() ?? "") ?? a.fps
        case "--height": a.height = Int(it.next() ?? "") ?? a.height
        case "--seconds": a.seconds = Double(it.next() ?? "") ?? 0
        case "--max-guests": a.maxGuests = Int(it.next() ?? "") ?? a.maxGuests
        case "--ports": a.ports = Int(it.next() ?? "") ?? a.ports
        case "--secret": a.secret = it.next() ?? a.secret
        case "--rebuild-after": a.rebuildAfter = Double(it.next() ?? "") ?? 0
        case "--auto": a.auto = true
        case "--no-loopback": a.loopback = false
        default: FileHandle.standardError.write(Data("unknown arg \(k)\n".utf8)); exit(2)
        }
    }
}

func log(_ s: String) { print(s); fflush(stdout) }

// ---- core ----
let sys = NSTemporaryDirectory() + "remote-seat-spike"
try? FileManager.default.createDirectory(atPath: sys, withIntermediateDirectories: true)
guard let core = ph_open(a.core, sys, sys) else { log("cannot open core \(a.core)"); exit(1) }
guard ph_load(core, "", nil, 0) == 0 else { log("cannot load core"); exit(1) }
var av = PHAvInfo(); ph_av_info(core, &av)
let aspect = av.aspect > 0 ? Double(av.aspect) : Double(av.base_w) / Double(av.base_h)
log("core \(av.base_w)x\(av.base_h) fps \(av.fps) rate \(av.sample_rate)")

// ---- capture pipeline (the same one the app uses for RTMP / recording) ----
let fpsOut = min(Double(a.fps), av.fps > 0 ? av.fps : 60)
let contentH = max(2, Int(av.base_h)) * max(1, a.height / max(1, Int(av.base_h)))
let contentW = (Int((Double(contentH) * aspect).rounded()) + 1) & ~1
let geo = CaptureGeometry(canvasWidth: contentW, canvasHeight: contentH, contentWidth: contentW, contentHeight: contentH)
log("canvas \(contentW)x\(contentH) @\(fpsOut) fps, \(a.kbps) kbps")
guard let first = CapturePipeline(config: .init(geometry: geo, codec: .h264, fps: fpsOut, videoKbps: a.kbps, audioKbps: 96, coreSampleRate: av.sample_rate > 0 ? av.sample_rate : 44100, lowLatency: true, baseline: true, replaySeconds: 0)) else { log("encoder unavailable"); exit(1) }
/// The pipeline can be swapped mid-run (--rebuild-after).
final class PipeBox: @unchecked Sendable { var pipe: CapturePipeline; init(_ p: CapturePipeline) { pipe = p } }
let box = PipeBox(first)

// ---- relay + host ----
func fetchCode() -> String {
    if let c = a.code { return c }
    var out = "TEST1"
    let sem = DispatchSemaphore(value: 0)
    URLSession.shared.dataTask(with: URL(string: a.http + "/api/new")!) { d, _, _ in
        if let d, let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let c = j["code"] as? String { out = c }
        sem.signal()
    }.resume()
    sem.wait()
    return out
}
let code = fetchCode()
let host = RemoteSeatHost(config: .init(secret: a.secret, title: a.title, layout: RemoteSeatPolicy.layout(forCore: "bumperbash"), corePorts: a.ports, hostPlayers: a.hostPlayers,
                                        maxGuests: a.maxGuests, autoApprove: a.auto, loopback: a.loopback, debugTelemetry: true))
guard host.start() else { log("WebRTC engine failed to start"); exit(1) }
host.updateConfig { $0.library = ["Bumper Bash", "Pizza Puck", "Slice Showdown"].map { RemoteLibraryEntry(title: $0, system: "Parlor Arcade") } }
host.onPick = { name, i in log("PICK \(name) \(i)") }
host.onCoverRequest = { id, i in host.sendCover(id, index: i, jpeg: nil) }

final class Relay: NSObject, @unchecked Sendable {
    var task: URLSessionWebSocketTask?
    func connect() {
        task = URLSession.shared.webSocketTask(with: URL(string: a.relayWS + "/ws/" + code)!)
        task?.resume(); receive()
    }
    func send(_ to: Int?, _ obj: [String: Any]) {
        var m: [String: Any] = ["t": "msg", "data": obj]
        if let to { m["to"] = to }
        guard let d = try? JSONSerialization.data(withJSONObject: m), let s = String(data: d, encoding: .utf8) else { return }
        task?.send(.string(s)) { _ in }
    }
    func receive() {
        task?.receive { [weak self] r in
            guard let self else { return }
            switch r {
            case .failure(let e): log("relay closed: \(e.localizedDescription)"); exit(3)
            case .success(let m):
                if case .string(let s) = m, let j = try? JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any] {
                    if j["t"] as? String == "msg", let from = j["from"] as? Int, let d = j["data"] as? [String: Any] { host.incoming(from: from, d) }
                    else if j["t"] as? String == "welcome" { log("relay: I am peer \(j["id"] ?? "?")") }
                    else if j["t"] as? String == "leave", let id = j["id"] as? Int { host.relayPeerLeft(id) }
                }
                self.receive()
            }
        }
    }
}
let relay = Relay()
host.sendSignal = { to, obj in relay.send(to, obj) }
host.onKeyframeRequest = { box.pipe.requestKeyframe() }
final class LinkBox: @unchecked Sendable { var link: RemoteLink; init(_ k: Int) { link = RemoteLink(startKbps: k) } }
let linkBox = LinkBox(a.kbps)
let ceilingKbps = a.kbps
host.onLinkHealth = { loss, queue, sent in
    let k = linkBox.link.step(lossPercent: loss, queueMS: queue, sentKbps: sent, ceiling: ceilingKbps)
    log("LINK loss=\(Int(loss)) queue=\(queue)ms sent=\(sent) -> \(k)kbps")
    box.pipe.setBitrateScale(Double(k) / Double(ceilingKbps))
}
host.onChange = { for g in host.allGuests { log("guest \(g.id) \(g.name) \(g.state.rawValue) seat \(g.seat.map(String.init) ?? "watch") rtt \(g.rttMS)ms tx \(g.txKbps)kbps bwe \(g.bweKbps) loss \(String(format: "%.1f", g.lossPercent))%") } }
relay.connect()
box.pipe.setRemoteSink(host)
log("INVITE code=\(code) secret=\(a.secret)")
log("INVITE url=\(a.http)/seat/?c=\(code)#s=\(a.secret)")

// ---- game loop ----
var lastSeq: UInt64 = 0
var frames = 0, submitted = 0, dropped = 0
var audioBuf = [Int16](repeating: 0, count: 4096 * 2)
let start = DispatchTime.now().uptimeNanoseconds
var cpuLast = (Date(), clock())
var tick = 0

func scaleInto(_ src: UnsafePointer<UInt8>, sw: Int, sh: Int, stride: Int, buffer: CVPixelBuffer) {
    CVPixelBufferLockBaseAddress(buffer, [])
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
    guard let base = CVPixelBufferGetBaseAddress(buffer) else { return }
    let dw = CVPixelBufferGetWidth(buffer), dh = CVPixelBufferGetHeight(buffer), ds = CVPixelBufferGetBytesPerRow(buffer)
    for y in 0..<dh {
        let sy = min(sh - 1, y * sh / dh)
        let srow = src + sy * stride, drow = base.advanced(by: y * ds).assumingMemoryBound(to: UInt32.self)
        srow.withMemoryRebound(to: UInt32.self, capacity: sw) { s in
            for x in 0..<dw { drow[x] = s[min(sw - 1, x * sw / dw)] }
        }
    }
}

let loop = DispatchSource.makeTimerSource(flags: .strict, queue: DispatchQueue(label: "game", qos: .userInteractive))
let period = 1.0 / fpsOut
loop.schedule(deadline: .now(), repeating: period, leeway: .microseconds(200))
loop.setEventHandler {
    tick += 1
    if a.rebuildAfter > 0, Double(tick) * period >= a.rebuildAfter {
        a.rebuildAfter = 0
        let w = (contentW / 2 + 1) & ~1, h = (contentH / 2 + 1) & ~1
        let g = CaptureGeometry(canvasWidth: w, canvasHeight: h, contentWidth: w, contentHeight: h)
        if let next = CapturePipeline(config: .init(geometry: g, codec: .h264, fps: fpsOut, videoKbps: a.kbps, audioKbps: 96, coreSampleRate: av.sample_rate > 0 ? av.sample_rate : 44100, lowLatency: true, baseline: true, replaySeconds: 0)) {
            box.pipe.setRemoteSink(nil); box.pipe.shutdown(); box.pipe = next; box.pipe.setRemoteSink(host)
            log("REBUILT canvas \(w)x\(h)")
        }
    }
    // Host (player 0) wiggles so there is always motion; guest seats come from the browsers.
    let wiggle: UInt16 = [UInt16(1 << 7), 0, UInt16(1 << 6), 0, UInt16(1 << 4), 0, UInt16(1 << 5), 0][(tick / 20) % 8]
    ph_set_input(core, 0, wiggle, 0, 0, 0, 0)
    for s in 1..<max(2, a.ports) { ph_set_input(core, UInt32(s), host.mask(forSeat: s), 0, 0, 0, 0) }
    ph_run(core)
    let n = ph_audio_read(core, &audioBuf, 4096)
    if n > 0 { audioBuf.withUnsafeBufferPointer { box.pipe.pushAudio($0.baseAddress!, frames: n) } }
    var f = PHFrame()
    if ph_get_frame(core, 0, &f) == 1, let p = f.bgra {
        frames += 1
        if let b = box.pipe.nextBuffer() {
            scaleInto(p, sw: Int(f.width), sh: Int(f.height), stride: Int(f.stride), buffer: b)
            box.pipe.submit(b, host: CapturePipeline.now); submitted += 1
        } else { dropped += 1 }
    }
}
loop.resume()

// ---- stats ----
let statTimer = DispatchSource.makeTimerSource(queue: .main)
statTimer.schedule(deadline: .now() + 2, repeating: 2)
var lastCPU = ProcessInfo.processInfo.systemUptime
var lastTicks = { () -> Double in var u = rusage(); getrusage(RUSAGE_SELF, &u); return Double(u.ru_utime.tv_sec) + Double(u.ru_utime.tv_usec) / 1e6 + Double(u.ru_stime.tv_sec) + Double(u.ru_stime.tv_usec) / 1e6 }()
statTimer.setEventHandler {
    var u = rusage(); getrusage(RUSAGE_SELF, &u)
    let cpu = Double(u.ru_utime.tv_sec) + Double(u.ru_utime.tv_usec) / 1e6 + Double(u.ru_stime.tv_sec) + Double(u.ru_stime.tv_usec) / 1e6
    let now = ProcessInfo.processInfo.systemUptime
    let pct = (cpu - lastTicks) / (now - lastCPU) * 100
    lastTicks = cpu; lastCPU = now
    let st = box.pipe.stats
    let gs = host.allGuests.filter { $0.state == .live }
    let au = host.accessUnitStats
    if au.keyCount > 0 && au.deltaCount > 0 { log(String(format: "AU key avg %dB max %dB (n=%d) | delta avg %dB max %dB (n=%d)", au.keyBytes / au.keyCount, au.maxKey, au.keyCount, au.deltaBytes / au.deltaCount, au.maxDelta, au.deltaCount)) }
    log(String(format: "STAT t=%.0fs guests=%d host_cpu=%.0f%% enc_fps=%d enc_drop=%d out=%dkbps tx_sum=%dkbps", Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9, gs.count, pct, st.framesEncoded, st.framesDropped, st.bitrateKbps, gs.reduce(0) { $0 + $1.txKbps }))
}
statTimer.resume()

if a.seconds > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + a.seconds) { host.stop(); log("done"); exit(0) } }
// Operator commands on stdin (what the app's roster UI does): approve N | watch N | deny N | kick N | seat N S | note TEXT
Thread.detachNewThread {
    while let line = readLine() {
        let w = line.split(separator: " ").map(String.init)
        guard let c = w.first else { continue }
        let id = w.count > 1 ? UInt32(w[1]) : nil
        switch (c, id) {
        case ("approve", let i?): host.approve(i)
        case ("watch", let i?): host.approve(i, watch: true)
        case ("deny", let i?): host.deny(i)
        case ("kick", let i?): host.kick(i)
        case ("seat", let i?): _ = host.assign(i, seat: w.count > 2 ? Int(w[2]) : nil)
        case ("note", _): host.broadcastNote(w.dropFirst().joined(separator: " "))
        default: log("unknown command: \(line)")
        }
        log("cmd ok: \(line)")
    }
}
signal(SIGINT) { _ in exit(0) }
RunLoop.main.run()
