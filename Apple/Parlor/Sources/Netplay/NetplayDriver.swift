// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Swift face of one Rust netplay session (`pn_*`). Thread-safe: the emulation thread ticks it while the
/// main actor feeds relay messages in and reads status.
final class NetplayDriver: @unchecked Sendable {
    struct Status {
        var frame = 0, confirmed = 0, stallTicks = 0, rollbacks = 0
        var synced = false, failed = false
        var rttMS = 0.0, advantage = 0.0
        var events: [[String: Any]] = []
    }

    private var session: OpaquePointer?
    private let lock = NSLock()
    private let origin = DispatchTime.now().uptimeNanoseconds
    /// Relay delivery, set by the model. Called on the emulation thread.
    var send: (@Sendable (_ to: Int?, _ text: String) -> Void)?
    /// Slots driven from this device, in controller order.
    let localSlots: [Int]

    init?(slots: Int, localSlots: [Int], hostSlot: Int, spectator: Bool, delay: Int, maxPrediction: Int, join: Bool) {
        let cfg: [String: Any] = ["slots": slots, "local": localSlots, "host": hostSlot, "spectator": spectator,
                                  "delay": delay, "maxpred": maxPrediction, "hash_interval": 30, "join": join]
        guard let data = try? JSONSerialization.data(withJSONObject: cfg), let text = String(data: data, encoding: .utf8),
              let s = pn_new(text) else { return nil }
        session = s
        self.localSlots = localSlots
    }

    deinit { if let s = session { pn_free(s) } }

    private var nowMS: UInt64 { (DispatchTime.now().uptimeNanoseconds - origin) / 1_000_000 }

    func handle(from: Int, text: String) {
        lock.lock(); defer { lock.unlock() }
        guard let s = session else { return }
        var t = text
        t.withUTF8 { pn_handle(s, Int64(from), UnsafeRawPointer($0.baseAddress!).assumingMemoryBound(to: CChar.self), $0.count, nowMS) }
    }

    /// One network frame on the emulation thread. 1 advanced, 0 stalled, 2 waiting for state, -1 failed.
    func tick(core: OpaquePointer, masks: [UInt16]) -> Int32 {
        lock.lock()
        guard let s = session else { lock.unlock(); return -1 }
        let r = masks.withUnsafeBufferPointer { pn_tick(s, core, $0.baseAddress, $0.count, nowMS) }
        var out: [(Int?, String)] = []
        var buf = [CChar](repeating: 0, count: 20_000)
        while true {
            var to: Int64 = -1
            let n = pn_next_out(s, nowMS, &to, &buf, buf.count)
            if n == 0 || n > buf.count { break }
            out.append((to >= 0 ? Int(to) : nil, String(cString: buf)))
        }
        lock.unlock()
        for (to, text) in out { send?(to, text) }
        return r
    }

    var timeScale: Double { lock.lock(); defer { lock.unlock() }; return session.map { pn_time_scale($0) } ?? 1 }

    func status() -> Status {
        lock.lock(); defer { lock.unlock() }
        guard let s = session else { return Status() }
        var buf = [CChar](repeating: 0, count: 8192)
        _ = pn_status(s, &buf, buf.count)
        guard let o = try? JSONSerialization.jsonObject(with: Data(String(cString: buf).utf8)) as? [String: Any] else { return Status() }
        var st = Status()
        st.frame = o["frame"] as? Int ?? 0
        st.confirmed = o["confirmed"] as? Int ?? 0
        st.stallTicks = o["stall_ticks"] as? Int ?? 0
        st.rollbacks = o["rollbacks"] as? Int ?? 0
        st.synced = o["synced"] as? Bool ?? false
        st.failed = o["failed"] as? Bool ?? false
        st.rttMS = o["rtt_ms"] as? Double ?? 0
        st.advantage = o["advantage"] as? Double ?? 0
        st.events = o["events"] as? [[String: Any]] ?? []
        return st
    }
}

enum NetplayAvailability {
    /// Whether a game's core is on the Rust allow-list (cores that pass the determinism checks get "Play with friends").
    static func isAvailable(_ g: Game) -> Bool { g.systemID != "flash" && pn_check_content(g.coreID, g.systemID, 0, nil, 0) == 0 }

    /// The plain-language reason remote play is off for this game's core (nil when it is available). Shown instead of
    /// silently hiding the option, so a blocked system says why.
    static func unavailableReason(_ g: Game) -> String? {
        if g.systemID == "flash" { return "Flash games run in the system web view, which has no shared frames to roll back or stream." }
        var buf = [CChar](repeating: 0, count: 512)
        return pn_check_content(g.coreID, g.systemID, 0, &buf, buf.count) == 0 ? nil : String(cString: buf)
    }
}
