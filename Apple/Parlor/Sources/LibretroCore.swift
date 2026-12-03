// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Minimal libretro frontend (Phase 0 spike). libretro cores are C with global state and
/// call back through plain C function pointers, so the active frontend is a process-wide
/// singleton and callbacks are capture-free closures that forward to it.
final class LibretroCore: @unchecked Sendable {
    struct VideoFrame {
        var width: Int
        var height: Int
        var bgra: [UInt8]
    }

    static nonisolated(unsafe) var current: LibretroCore?

    private var handle: UnsafeMutableRawPointer?
    private(set) var sampleRate: Double = 32768
    private(set) var fps: Double = 60
    private(set) var aspect: Float = 1
    private var pixelFormat: retro_pixel_format = RETRO_PIXEL_FORMAT_0RGB1555
    private let systemDir: String
    private let saveDir: String
    private var cStrings: [UnsafeMutablePointer<CChar>] = []

    /// Called on the emulation thread for each completed frame.
    var onVideo: ((VideoFrame) -> Void)?
    var onAudio: ((UnsafeBufferPointer<Int16>) -> Void)?
    /// Joypad bitmask provider (bit n == RETRO_DEVICE_ID_JOYPAD_n) per port.
    var inputProvider: ((Int) -> UInt16)?

    // Resolved entry points.
    private var fnRun: (@convention(c) () -> Void)?
    private var fnSerializeSize: (@convention(c) () -> Int)?
    private var fnSerialize: (@convention(c) (UnsafeMutableRawPointer?, Int) -> Bool)?
    private var fnUnserialize: (@convention(c) (UnsafeRawPointer?, Int) -> Bool)?
    private var fnUnload: (@convention(c) () -> Void)?
    private var fnDeinit: (@convention(c) () -> Void)?
    private var fnGetMemoryData: (@convention(c) (UInt32) -> UnsafeMutableRawPointer?)?
    private var fnGetMemorySize: (@convention(c) (UInt32) -> Int)?

    struct LoadError: Error, CustomStringConvertible { let description: String }

    init(systemDir: String, saveDir: String) {
        self.systemDir = systemDir
        self.saveDir = saveDir
    }

    deinit {
        for p in cStrings { free(p) }
    }

    private func cString(_ s: String) -> UnsafePointer<CChar> {
        let p = strdup(s)!
        cStrings.append(p)
        return UnsafePointer(p)
    }

    private func sym<T>(_ name: String, as _: T.Type) throws -> T {
        guard let h = handle, let p = dlsym(h, name) else { throw LoadError(description: "missing symbol \(name)") }
        return unsafeBitCast(p, to: T.self)
    }

    func load(corePath: String, rom: Data, romPath: String) throws {
        guard let h = dlopen(corePath, RTLD_NOW | RTLD_LOCAL) else {
            throw LoadError(description: "dlopen failed: \(String(cString: dlerror()))")
        }
        handle = h
        LibretroCore.current = self

        let apiVersion = try sym("retro_api_version", as: (@convention(c) () -> UInt32).self)
        guard apiVersion() == UInt32(RETRO_API_VERSION) else { throw LoadError(description: "libretro API mismatch") }

        let setEnv = try sym("retro_set_environment", as: (@convention(c) (retro_environment_t?) -> Void).self)
        let setVideo = try sym("retro_set_video_refresh", as: (@convention(c) (retro_video_refresh_t?) -> Void).self)
        let setAudio = try sym("retro_set_audio_sample", as: (@convention(c) (retro_audio_sample_t?) -> Void).self)
        let setAudioBatch = try sym("retro_set_audio_sample_batch", as: (@convention(c) (retro_audio_sample_batch_t?) -> Void).self)
        let setInputPoll = try sym("retro_set_input_poll", as: (@convention(c) (retro_input_poll_t?) -> Void).self)
        let setInputState = try sym("retro_set_input_state", as: (@convention(c) (retro_input_state_t?) -> Void).self)
        let initFn = try sym("retro_init", as: (@convention(c) () -> Void).self)
        let loadGame = try sym("retro_load_game", as: (@convention(c) (UnsafePointer<retro_game_info>?) -> Bool).self)
        let getAV = try sym("retro_get_system_av_info", as: (@convention(c) (UnsafeMutablePointer<retro_system_av_info>?) -> Void).self)
        fnRun = try sym("retro_run", as: (@convention(c) () -> Void).self)
        fnSerializeSize = try sym("retro_serialize_size", as: (@convention(c) () -> Int).self)
        fnSerialize = try sym("retro_serialize", as: (@convention(c) (UnsafeMutableRawPointer?, Int) -> Bool).self)
        fnUnserialize = try sym("retro_unserialize", as: (@convention(c) (UnsafeRawPointer?, Int) -> Bool).self)
        fnUnload = try sym("retro_unload_game", as: (@convention(c) () -> Void).self)
        fnDeinit = try sym("retro_deinit", as: (@convention(c) () -> Void).self)
        fnGetMemoryData = try sym("retro_get_memory_data", as: (@convention(c) (UInt32) -> UnsafeMutableRawPointer?).self)
        fnGetMemorySize = try sym("retro_get_memory_size", as: (@convention(c) (UInt32) -> Int).self)

        setEnv(LibretroCore.environmentCallback)
        initFn()
        setVideo(LibretroCore.videoCallback)
        setAudio(LibretroCore.audioCallback)
        setAudioBatch(LibretroCore.audioBatchCallback)
        setInputPoll(LibretroCore.pollCallback)
        setInputState(LibretroCore.inputCallback)

        let ok: Bool = rom.withUnsafeBytes { buf in
            var info = retro_game_info(path: cString(romPath), data: buf.baseAddress, size: buf.count, meta: nil)
            return loadGame(&info)
        }
        guard ok else { throw LoadError(description: "retro_load_game failed") }

        var av = retro_system_av_info()
        getAV(&av)
        fps = av.timing.fps
        sampleRate = av.timing.sample_rate
        aspect = av.geometry.aspect_ratio > 0 ? av.geometry.aspect_ratio : Float(av.geometry.base_width) / Float(max(1, av.geometry.base_height))
    }

    func runFrame() { fnRun?() }

    func serializeSize() -> Int { fnSerializeSize?() ?? 0 }

    func serialize() -> Data? {
        let n = serializeSize()
        guard n > 0, let f = fnSerialize else { return nil }
        var d = Data(count: n)
        let ok = d.withUnsafeMutableBytes { f($0.baseAddress, n) }
        return ok ? d : nil
    }

    func unserialize(_ d: Data) -> Bool {
        guard let f = fnUnserialize else { return false }
        return d.withUnsafeBytes { f($0.baseAddress, d.count) }
    }

    /// Battery RAM (RETRO_MEMORY_SAVE_RAM == 0).
    func saveRAM() -> Data? {
        guard let p = fnGetMemoryData?(0), let n = fnGetMemorySize?(0), n > 0 else { return nil }
        return Data(bytes: p, count: n)
    }

    func loadSaveRAM(_ d: Data) {
        guard let p = fnGetMemoryData?(0), let n = fnGetMemorySize?(0), n > 0 else { return }
        _ = d.withUnsafeBytes { memcpy(p, $0.baseAddress!, min(n, d.count)) }
    }

    func shutdown() {
        fnUnload?()
        fnDeinit?()
        if let h = handle { dlclose(h) }
        handle = nil
        LibretroCore.current = nil
    }

    // MARK: Callbacks (capture-free C closures)

    static let environmentCallback: retro_environment_t = { cmd, data in
        guard let core = LibretroCore.current else { return false }
        let id = cmd & 0xFFFF // strip RETRO_ENVIRONMENT_EXPERIMENTAL / PRIVATE flags
        switch id {
        case UInt32(RETRO_ENVIRONMENT_SET_PIXEL_FORMAT):
            guard let fmt = data?.assumingMemoryBound(to: retro_pixel_format.self) else { return false }
            core.pixelFormat = fmt.pointee
            return true
        case UInt32(RETRO_ENVIRONMENT_GET_SYSTEM_DIRECTORY), UInt32(RETRO_ENVIRONMENT_GET_CORE_ASSETS_DIRECTORY):
            data?.assumingMemoryBound(to: UnsafePointer<CChar>?.self).pointee = core.cString(core.systemDir)
            return true
        case UInt32(RETRO_ENVIRONMENT_GET_SAVE_DIRECTORY):
            data?.assumingMemoryBound(to: UnsafePointer<CChar>?.self).pointee = core.cString(core.saveDir)
            return true
        case UInt32(RETRO_ENVIRONMENT_GET_CAN_DUPE):
            data?.assumingMemoryBound(to: Bool.self).pointee = true
            return true
        case UInt32(RETRO_ENVIRONMENT_GET_VARIABLE_UPDATE):
            data?.assumingMemoryBound(to: Bool.self).pointee = false
            return true
        case UInt32(RETRO_ENVIRONMENT_GET_LANGUAGE):
            data?.assumingMemoryBound(to: UInt32.self).pointee = UInt32(RETRO_LANGUAGE_ENGLISH.rawValue)
            return true
        case UInt32(RETRO_ENVIRONMENT_GET_CORE_OPTIONS_VERSION):
            data?.assumingMemoryBound(to: UInt32.self).pointee = 0
            return true
        case UInt32(RETRO_ENVIRONMENT_SET_INPUT_DESCRIPTORS),
             UInt32(RETRO_ENVIRONMENT_SET_CONTROLLER_INFO),
             UInt32(RETRO_ENVIRONMENT_SET_GEOMETRY),
             UInt32(RETRO_ENVIRONMENT_SET_SYSTEM_AV_INFO),
             UInt32(RETRO_ENVIRONMENT_SET_SUPPORT_NO_GAME),
             UInt32(RETRO_ENVIRONMENT_SET_PERFORMANCE_LEVEL):
            return true
        default:
            return false // unsupported (variables/options, log, rumble, HW render, ...)
        }
    }

    static let videoCallback: retro_video_refresh_t = { data, width, height, pitch in
        guard let core = LibretroCore.current, let data, width > 0, height > 0 else { return }
        let w = Int(width), h = Int(height)
        var out = [UInt8](repeating: 255, count: w * h * 4)
        switch core.pixelFormat {
        case RETRO_PIXEL_FORMAT_RGB565:
            for y in 0..<h {
                let row = data.advanced(by: y * pitch).assumingMemoryBound(to: UInt16.self)
                for x in 0..<w {
                    let p = row[x]
                    let r = UInt8((p >> 11) & 0x1F), g = UInt8((p >> 5) & 0x3F), b = UInt8(p & 0x1F)
                    let o = (y * w + x) * 4
                    out[o] = (b << 3) | (b >> 2)
                    out[o + 1] = (g << 2) | (g >> 4)
                    out[o + 2] = (r << 3) | (r >> 2)
                }
            }
        case RETRO_PIXEL_FORMAT_XRGB8888:
            for y in 0..<h {
                let row = data.advanced(by: y * pitch).assumingMemoryBound(to: UInt32.self)
                for x in 0..<w {
                    let p = row[x]
                    let o = (y * w + x) * 4
                    out[o] = UInt8(p & 0xFF); out[o + 1] = UInt8((p >> 8) & 0xFF); out[o + 2] = UInt8((p >> 16) & 0xFF)
                }
            }
        default: // 0RGB1555
            for y in 0..<h {
                let row = data.advanced(by: y * pitch).assumingMemoryBound(to: UInt16.self)
                for x in 0..<w {
                    let p = row[x]
                    let r = UInt8((p >> 10) & 0x1F), g = UInt8((p >> 5) & 0x1F), b = UInt8(p & 0x1F)
                    let o = (y * w + x) * 4
                    out[o] = (b << 3) | (b >> 2); out[o + 1] = (g << 3) | (g >> 2); out[o + 2] = (r << 3) | (r >> 2)
                }
            }
        }
        core.onVideo?(VideoFrame(width: w, height: h, bgra: out))
    }

    static let audioCallback: retro_audio_sample_t = { l, r in
        guard let core = LibretroCore.current else { return }
        var pair = [l, r]
        pair.withUnsafeBufferPointer { core.onAudio?($0) }
    }

    static let audioBatchCallback: retro_audio_sample_batch_t = { data, frames in
        guard let core = LibretroCore.current, let data else { return frames }
        core.onAudio?(UnsafeBufferPointer(start: data, count: frames * 2))
        return frames
    }

    static let pollCallback: retro_input_poll_t = { }

    static let inputCallback: retro_input_state_t = { port, device, _, id in
        guard let core = LibretroCore.current, device == UInt32(RETRO_DEVICE_JOYPAD), id < 16 else { return 0 }
        let mask = core.inputProvider?(Int(port)) ?? 0
        return Int16((mask >> UInt16(id)) & 1)
    }
}
