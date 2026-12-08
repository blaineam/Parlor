// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Swift face of the Rust libretro frontend (parlor-host). One core per process.
final class CoreRunner: @unchecked Sendable {
    struct AV { var width: Int, height: Int, aspect: Float, fps: Double, sampleRate: Double }
    struct Frame { var width: Int; var height: Int; var seq: UInt64 }
    enum Failure: Error, CustomStringConvertible {
        case open(String), load(String)
        var description: String { switch self { case .open(let m): "Could not open core: \(m)"; case .load(let m): "Could not load game: \(m)" } }
    }

    private var core: OpaquePointer?
    /// Raw host handle for the RetroAchievements, cheat and netplay layers (same lifetime as this object).
    var handle: OpaquePointer? { core }
    private(set) var av = AV(width: 0, height: 0, aspect: 1, fps: 60, sampleRate: 44100)
    private(set) var coreName = ""
    private(set) var extensions: [String] = []
    private(set) var needsFullPath = false

    private static func lastError() -> String {
        var buf = [CChar](repeating: 0, count: 512)
        _ = ph_last_error(&buf, buf.count)
        return String(cString: buf)
    }

    init(corePath: String, systemDir: String, saveDir: String) throws {
        guard let c = ph_open(corePath, systemDir, saveDir) else { throw Failure.open(Self.lastError()) }
        core = c
        var name = [CChar](repeating: 0, count: 128), exts = [CChar](repeating: 0, count: 256)
        ph_core_info(c, &name, name.count, &exts, exts.count)
        coreName = String(cString: name)
        needsFullPath = ph_core_need_fullpath(c) == 1
        extensions = String(cString: exts).split(separator: "|").map(String.init)
    }

    deinit { if let c = core { ph_close(c) } }

    /// Load content; pass nil `data` for no-game cores.
    func load(path: String, data: Data?) throws {
        guard let c = core else { return }
        let rc: Int32 = data?.withUnsafeBytes { ph_load(c, path, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) } ?? ph_load(c, path, nil, 0)
        if rc != 0 { throw Failure.load(Self.lastError()) }
        var a = PHAvInfo()
        ph_av_info(c, &a)
        let aspect = a.aspect > 0 ? a.aspect : Float(a.base_w) / Float(max(1, a.base_h))
        av = AV(width: Int(a.base_w), height: Int(a.base_h), aspect: aspect, fps: a.fps > 0 ? a.fps : 60, sampleRate: a.sample_rate > 0 ? a.sample_rate : 44100)
    }

    func run() { if let c = core { ph_run(c) } }
    func reset() { if let c = core { ph_reset(c) } }

    /// Discs the core knows about (0 for cartridge systems). Swapping goes through the libretro disk-control interface.
    var discCount: Int { core.map { Int(ph_disc_count($0)) } ?? 0 }
    var discIndex: Int { core.map { Int(ph_disc_index($0)) } ?? 0 }
    func setDisc(_ index: Int) -> Bool { core.map { ph_disc_set($0, UInt32(index)) == 1 } ?? false }

    func setInput(port: Int, mask: UInt16, lx: Int16 = 0, ly: Int16 = 0, rx: Int16 = 0, ry: Int16 = 0) {
        if let c = core { ph_set_input(c, UInt32(port), mask, lx, ly, rx, ry) }
    }

    /// What the core wants the motors on `port` to do: strong << 16 | weak (0 = still).
    func rumble(port: Int) -> UInt32 { core.map { ph_rumble($0, UInt32(port)) } ?? 0 }

    /// The controller types the core declares for a port.
    func controllerTypes(port: Int = 0) -> [(name: String, id: UInt32)] {
        guard let c = core, let p = ph_controller_types(c, UInt32(port)) else { return [] }
        defer { ph_string_free(p) }
        let json = try? JSONSerialization.jsonObject(with: Data(String(cString: p).utf8)) as? [[String: Any]]
        return (json ?? []).compactMap { d in
            guard let n = d["name"] as? String, let i = d["id"] as? NSNumber else { return nil }
            return (n, i.uint32Value)
        }
    }
    func setPortDevice(port: Int, device: UInt32) { if let c = core { _ = ph_set_port_device(c, UInt32(port), device) } }

    /// Absolute pointer / touch for touch-screen cores: `x`, `y` are 0...1 across the whole video frame.
    func setPointer(x: Double, y: Double, pressed: Bool) {
        guard let c = core else { return }
        func q(_ v: Double) -> Int16 { Int16((min(1, max(0, v)) * 2 - 1) * 32767) }
        ph_set_pointer(c, q(x), q(y), pressed ? 1 : 0)
    }

    /// Calls `body` with the newest BGRA frame if newer than `lastSeq`. Pixels are only valid inside `body`.
    func withFrame(after lastSeq: UInt64, _ body: (UnsafeRawPointer, Frame) -> Void) -> Bool {
        guard let c = core else { return false }
        var f = PHFrame()
        guard ph_get_frame(c, lastSeq, &f) == 1, let p = f.bgra else { return false }
        body(UnsafeRawPointer(p), Frame(width: Int(f.width), height: Int(f.height), seq: f.seq))
        return true
    }

    func readAudio(into buffer: UnsafeMutablePointer<Int16>, frames: Int) -> Int {
        guard let c = core else { return 0 }
        return ph_audio_read(c, buffer, frames)
    }

    func serialize() -> Data? {
        guard let c = core else { return nil }
        let n = ph_serialize_size(c)
        guard n > 0 else { return nil }
        var d = Data(count: n)
        let w = d.withUnsafeMutableBytes { ph_serialize(c, $0.bindMemory(to: UInt8.self).baseAddress, n) }
        return w == n ? d : nil
    }

    @discardableResult
    func unserialize(_ d: Data) -> Bool {
        guard let c = core else { return false }
        return d.withUnsafeBytes { ph_unserialize(c, $0.bindMemory(to: UInt8.self).baseAddress, d.count) } == 1
    }

    // MARK: rewind (crates/parlor-host/src/rewind.rs; decisions live in RewindPolicy)
    /// Turns the host's history on with `plan`, or off with nil. Call after `load`.
    func configureRewind(_ plan: RewindPolicy.Plan?) {
        guard let c = core else { return }
        guard let p = plan else { ph_rewind_configure(c, 0, 0, 0, 0, 0, 0); return }
        ph_rewind_configure(c, p.fineInterval, p.coarseInterval, p.budgetBytes, p.finePercent, p.fineMaxFrames, p.coarseMaxFrames)
    }
    func setRewindBlocked(_ blocked: Bool) { if let c = core { ph_rewind_set_blocked(c, blocked ? 1 : 0) } }
    func clearRewind() { if let c = core { ph_rewind_clear(c) } }
    /// Seconds each tier reaches now (jump back, hold to rewind) and the bytes held.
    func rewindStats() -> (jumpSeconds: Double, holdSeconds: Double, bytes: Int) {
        guard let c = core else { return (0, 0, 0) }
        var co = 0.0, fi = 0.0
        let n = ph_rewind_stats(c, &co, &fi)
        return (co, fi, Int(n))
    }
    var rewindAvailable: Bool { core.map { ph_rewind_available($0) == 1 } ?? false }
    /// One tick of hold-to-rewind, instead of `run()`. False at the oldest point.
    func rewindStep(_ steps: UInt32) -> Bool { core.map { ph_rewind_step($0, steps) == 1 } ?? false }
    /// Button released: play resumes from where the rewind reached.
    @discardableResult func rewindEnd() -> Bool { core.map { ph_rewind_end($0) == 1 } ?? false }
    /// Frames actually jumped back (0 = nothing older).
    func rewindJump(frames: UInt64) -> UInt64 { core.map { ph_rewind_jump($0, frames) } ?? 0 }
    var serializeSize: Int { core.map { Int(ph_serialize_size($0)) } ?? 0 }

    func sram() -> Data? {
        guard let c = core else { return nil }
        let n = ph_sram_size(c)
        guard n > 0 else { return nil }
        var d = Data(count: n)
        let w = d.withUnsafeMutableBytes { ph_sram_read(c, $0.bindMemory(to: UInt8.self).baseAddress, n) }
        return w == n ? d : nil
    }

    func setSRAM(_ d: Data) {
        guard let c = core else { return }
        d.withUnsafeBytes { ph_sram_write(c, $0.bindMemory(to: UInt8.self).baseAddress, d.count) }
    }

    func setOption(_ key: String, _ value: String) { if let c = core { ph_set_option(c, key, value) } }
    /// Remote play's deterministic core configuration (see crates/parlor-host/src/netplay_cores.rs). Call before `load`.
    func enterNetplayMode() { if let c = core { ph_enter_netplay_mode(c) } }

    // MARK: core options (what the core declares; Swift owns every saved value)
    /// The core's declared options as the host's JSON, with the current values.
    func optionsJSON() -> Data? {
        guard let c = core, let p = ph_options_json(c) else { return nil }
        defer { ph_string_free(p) }
        return String(cString: p).data(using: .utf8)
    }
    /// True once after the catalog, an option's visibility or a learned apply state changed.
    func optionsChanged() -> Bool { core.map { ph_options_changed($0) == 1 } ?? false }
    /// Drops the value set for `key` so the core's own default applies.
    func resetOption(_ key: String) { if let c = core { _ = ph_option_reset(c, key) } }
    func optionValue(_ key: String) -> String? {
        guard let c = core, let p = ph_option_get(c, key) else { return nil }
        defer { ph_string_free(p) }
        return String(cString: p)
    }
    var shutdownRequested: Bool { core.map { ph_shutdown_requested($0) == 1 } ?? false }
}

/// libretro joypad bit positions.
enum Pad {
    static let b = 0, y = 1, select = 2, start = 3, up = 4, down = 5, left = 6, right = 7, a = 8, x = 9, l = 10, r = 11, l2 = 12, r2 = 13, l3 = 14, r3 = 15
}
