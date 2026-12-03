// SPDX-License-Identifier: AGPL-3.0-or-later
import CoreMedia
import Foundation
import Network

/// A small RTMP/RTMPS publisher (about 250 lines instead of a dependency): handshake, connect, createStream, publish, then FLV messages.
/// All state lives on one serial queue. Talks straight to the service the player chose; nothing goes through a Parlor server.
final class RTMPPublisher: @unchecked Sendable {
    enum State: Equatable { case idle, connecting, handshaking, negotiating, live, failed(String), closed }

    struct Endpoint: Equatable {
        var secure: Bool, host: String, port: UInt16, app: String
        /// `rtmp://host[:port]/app` or `rtmps://…`; a stream key pasted at the end of the URL is split off by `split(urlWithKey:)`.
        init?(_ url: String) {
            guard let u = URL(string: url), let scheme = u.scheme?.lowercased(), scheme == "rtmp" || scheme == "rtmps", let h = u.host, !h.isEmpty else { return nil }
            secure = scheme == "rtmps"; host = h
            port = UInt16(u.port ?? (secure ? 443 : 1935))
            app = u.path.split(separator: "/").joined(separator: "/")
        }
        var tcURL: String { "\(secure ? "rtmps" : "rtmp")://\(host):\(port)/\(app)" }
    }

    private let queue = DispatchQueue(label: "parlor.rtmp")
    private var conn: NWConnection?
    private var reader = RTMPChunkReader()
    private var writer = RTMPChunkWriter()
    private var inbox = Data()
    private var stage = 0          // 0 waiting for S0S1S2, 1 chunk stream
    private var streamID: UInt32 = 0
    private var endpoint: Endpoint
    private var key: String
    private var received = 0
    private var ackWindow = 2_500_000
    private var lastAck = 0

    private(set) var state: State = .idle { didSet { if state != oldValue { let s = state; let h = onState; DispatchQueue.main.async { h?(s) } } } }
    var onState: ((State) -> Void)?
    private var queued = 0
    private var waitingKey = false
    private var sentVideoHeader = false
    private var sentAudioHeader = false
    private(set) var droppedVideo = 0
    private(set) var sentBytes = 0
    /// Bytes allowed in flight before non-key video is dropped (about 2 s at the target bitrate).
    var backlogLimit = 1_000_000
    var metadata: Data?
    var hevc = false
    var videoFormat: CMFormatDescription?

    init?(url: String, key: String) {
        guard let e = Endpoint(url) else { return nil }
        endpoint = e; self.key = key
    }

    func start() {
        queue.async { [self] in
            state = .connecting
            let params: NWParameters = endpoint.secure ? .tls : .tcp
            if let tcp = params.defaultProtocolStack.transportProtocol as? NWProtocolTCP.Options { tcp.noDelay = true }
            let c = NWConnection(host: NWEndpoint.Host(endpoint.host), port: NWEndpoint.Port(rawValue: endpoint.port)!, using: params)
            conn = c
            c.stateUpdateHandler = { [weak self] st in
                guard let self else { return }
                self.queue.async {
                    switch st {
                    case .ready: self.sendHandshake()
                    case .failed(let e): self.state = .failed("Connection failed: \(e.localizedDescription)")
                    case .waiting(let e): if self.state == .connecting { self.state = .failed("Can't reach \(self.endpoint.host): \(e.localizedDescription)"); c.cancel() }
                    default: break
                    }
                }
            }
            c.start(queue: queue)
        }
    }

    func stop() {
        queue.async { [self] in
            if state == .live, streamID != 0 {
                send(RTMPMessage(csid: 3, timestamp: 0, type: 20, streamID: streamID, payload: AMF.encodeAll([.string("deleteStream"), .number(6), .null, .number(Double(streamID))])))
            }
            conn?.cancel(); conn = nil
            if case .failed = state {} else { state = .closed }
        }
    }

    // MARK: handshake + commands

    private func sendHandshake() {
        state = .handshaking
        var c0c1 = Data([3])
        c0c1.append(contentsOf: [0, 0, 0, 0, 0, 0, 0, 0])
        c0c1.append(Data((0..<1528).map { _ in UInt8.random(in: 0...255) }))
        conn?.send(content: c0c1, completion: .contentProcessed { _ in })
        receiveLoop()
    }

    private func receiveLoop() {
        conn?.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, done, err in
            guard let self else { return }
            self.queue.async {
                if let data, !data.isEmpty { self.handle(data) }
                if let err { if self.state != .closed { self.state = .failed("Connection lost: \(err.localizedDescription)") }; return }
                if done { if self.state == .live || self.state == .negotiating { self.state = .failed("The service closed the connection") }; return }
                self.receiveLoop()
            }
        }
    }

    private func handle(_ d: Data) {
        received += d.count
        var d = d
        if stage == 0 {
            inbox.append(d)
            guard inbox.count >= 1 + 1536 * 2 else { return }
            let s1 = inbox[1..<1537]
            conn?.send(content: Data(s1), completion: .contentProcessed { _ in })     // C2 echoes S1
            d = Data(inbox[(1 + 1536 * 2)...]); inbox = Data(); stage = 1
            state = .negotiating
            var cs = Data(); cs.append(contentsOf: withUnsafeBytes(of: UInt32(4096).bigEndian, Array.init))
            send(RTMPMessage(csid: 2, timestamp: 0, type: 1, streamID: 0, payload: cs))
            writer.chunkSize = 4096
            let obj: [String: AMF] = ["app": .string(endpoint.app), "type": .string("nonprivate"), "flashVer": .string("FMLE/3.0 (compatible; Parlor)"), "tcUrl": .string(endpoint.tcURL)]
            command("connect", txn: 1, stream: 0, [.object(obj)])
            if d.isEmpty { return }
        }
        for m in reader.feed(d) { dispatch(m) }
        if received - lastAck >= ackWindow / 2 {
            lastAck = received
            send(RTMPMessage(csid: 2, timestamp: 0, type: 3, streamID: 0, payload: Data(withUnsafeBytes(of: UInt32(truncatingIfNeeded: received).bigEndian, Array.init))))
        }
    }

    private func dispatch(_ m: RTMPMessage) {
        switch m.type {
        case 5 where m.payload.count >= 4: ackWindow = Int(m.payload.prefix(4).reduce(0) { $0 << 8 | UInt32($1) })
        case 6: send(RTMPMessage(csid: 2, timestamp: 0, type: 5, streamID: 0, payload: Data(withUnsafeBytes(of: UInt32(2_500_000).bigEndian, Array.init))))
        case 4 where m.payload.count >= 6 && m.payload[1] == 6:        // ping request -> pong
            var p = Data([0, 7]); p.append(m.payload[2..<6])
            send(RTMPMessage(csid: 2, timestamp: 0, type: 4, streamID: 0, payload: p))
        case 20:
            let v = AMF.decodeAll(m.payload)
            guard let name = v.first?.string else { return }
            let txn = v.count > 1 ? v[1].number ?? 0 : 0
            if name == "_result" {
                if txn == 1 {
                    command("releaseStream", txn: 2, stream: 0, [.null, .string(key)])
                    command("FCPublish", txn: 3, stream: 0, [.null, .string(key)])
                    command("createStream", txn: 4, stream: 0, [.null])
                } else if txn == 4, v.count > 3, let id = v[3].number {
                    streamID = UInt32(id)
                    command("publish", txn: 5, stream: streamID, [.null, .string(key), .string("live")])
                }
            } else if name == "_error" {
                state = .failed("The service refused the connection (check the server URL)")
            } else if name == "onStatus", v.count > 3, let code = v[3].fields?["code"]?.string {
                if code == "NetStream.Publish.Start" {
                    state = .live
                    if let md = metadata { send(RTMPMessage(csid: 5, timestamp: 0, type: 18, streamID: streamID, payload: md)) }
                } else if code.contains("Failed") || code.contains("BadName") || code.contains("Rejected") || code.contains("Unauthorized") {
                    state = .failed("The service refused the stream key (\(code))")
                }
            }
        default: break
        }
    }

    private func command(_ name: String, txn: Double, stream: UInt32, _ args: [AMF]) {
        send(RTMPMessage(csid: 3, timestamp: 0, type: 20, streamID: stream, payload: AMF.encodeAll([.string(name), .number(txn)] + args)))
    }

    private func send(_ m: RTMPMessage) {
        let data = writer.chunks(m)
        queued += data.count; sentBytes += data.count
        conn?.send(content: data, completion: .contentProcessed { [weak self] _ in self?.queue.async { self?.queued -= data.count } })
    }

    // MARK: media

    var isLive: Bool { queue.sync { state == .live } }
    var backlog: Int { queue.sync { queued } }

    /// `ms` is capture-relative milliseconds. Drops P-frames (never audio) when the network can't keep up, then waits for a keyframe.
    func sendVideo(_ s: CaptureSample, ms: UInt32) {
        queue.async { [self] in
            guard state == .live, let fd = videoFormat ?? CMSampleBufferGetFormatDescription(s.buffer) else { return }
            if !sentVideoHeader {
                guard s.isKeyframe, let h = FLVMux.videoSequenceHeader(fd, hevc: hevc) else { return }
                send(RTMPMessage(csid: 6, timestamp: ms, type: 9, streamID: streamID, payload: h)); sentVideoHeader = true
            }
            if queued > backlogLimit && !s.isKeyframe { waitingKey = true }
            if waitingKey && !s.isKeyframe { droppedVideo += 1; return }
            if s.isKeyframe && queued > backlogLimit * 3 { droppedVideo += 1; return }
            waitingKey = false
            guard let p = FLVMux.videoFrame(s, hevc: hevc) else { return }
            send(RTMPMessage(csid: 6, timestamp: ms, type: 9, streamID: streamID, payload: p))
        }
    }

    func sendAudio(_ s: CaptureSample, ms: UInt32) {
        queue.async { [self] in
            guard state == .live, queued < backlogLimit * 4 else { return }
            if !sentAudioHeader { send(RTMPMessage(csid: 4, timestamp: ms, type: 8, streamID: streamID, payload: FLVMux.audioSequenceHeader)); sentAudioHeader = true }
            guard let p = FLVMux.audioFrame(s) else { return }
            send(RTMPMessage(csid: 4, timestamp: ms, type: 8, streamID: streamID, payload: p))
        }
    }
}
