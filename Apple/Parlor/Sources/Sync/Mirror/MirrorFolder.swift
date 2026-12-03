// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Swift face of the Rust `parlor-mirror` crate (C ABI `pm_*` in parlor_host.h). Every call runs on one serial
/// queue, off the main thread, so a slow or half-downloaded folder can never block play or the UI.
enum MirrorFolderError: Error, Equatable, Sendable {
    case notDownloaded(String)
    case conflict
    case wrongPassphrase
    case passphraseRequired
    case failed(String)
}

struct MirrorRecord: Codable, Sendable, Equatable {
    var rid: String
    var item: String
    var op: String
    var lamport: UInt64
    var hash: String
    var size: Int
    var modifiedMs: Int64
    var deviceId: String
    var deviceName: String
    var platform: String
    var origin: String
    var coreTag: String
    var gameTitle: String
    var systemId: String
    var playSeconds: Double
    var thumbB64: String?
    var blob: String?
    var writtenMs: Int64
    var isTombstone: Bool { op == "delete" }
}

struct MirrorRefresh: Codable, Sendable, Equatable {
    var segmentsRead: Int
    var newRecords: Int
    var truncated: [String]
    var notMaterialized: [String]
    var noKey: [String]
    var conflictedCopies: [String]
    var manifests: Int
}

struct MirrorVerify: Codable, Sendable, Equatable {
    struct Device: Codable, Sendable, Equatable { var name: String; var platform: String; var records: Int; var lastWrittenMs: Int64 }
    var healthy: Bool
    var segmentsOk: Int
    var items: Int
    var tombstones: Int
    var conflictedCopies: [String]
    var notMaterialized: [String]
    var devices: [String: Device]
}

/// What the user lets onto third-party storage (mirrors `Policy` in Rust).
struct MirrorPolicy: Codable, Sendable, Equatable {
    var includeLibrary = true
    var includeSram = true
    var includeSettings = true
    var includeSkins = true
    var includeAutoState = true
    var maxStateSlots = 3
    var includeRoms = false
    var maxItemBytes = 64 << 20
    var excludedGames: [String] = []
}

final class MirrorFolder: @unchecked Sendable {
    private var handle: OpaquePointer?
    private let queue = DispatchQueue(label: "parlor.mirror", qos: .utility)
    private static let dec: JSONDecoder = { let d = JSONDecoder(); d.keyDecodingStrategy = .convertFromSnakeCase; return d }()

    private init(_ h: OpaquePointer) { handle = h }
    deinit { if let h = handle { pm_close(h) } }

    static func lastError() -> String {
        guard let p = pm_last_error() else { return "unknown error" }
        defer { pm_free_string(p) }
        return String(cString: p)
    }
    static func map(_ msg: String) -> MirrorFolderError {
        if msg.contains("wrong passphrase") { return .wrongPassphrase }
        if msg.contains("passphrase is required") { return .passphraseRequired }
        if msg.contains("head changed") { return .conflict }
        if msg.hasPrefix("not downloaded yet") { return .notDownloaded(msg) }
        return .failed(msg)
    }

    /// Opens (and, if empty, initialises) the mirror in `root`. The caller keeps the security scope open.
    static func open(root: URL, deviceID: String, deviceName: String, platform: String, passphrase: String?, policy: MirrorPolicy, create: Bool = true) async throws -> MirrorFolder {
        struct Cfg: Encodable { var deviceId: String; var deviceName: String; var platform: String; var passphrase: String?; var policy: MirrorPolicy; var create: Bool }
        let enc = JSONEncoder(); enc.keyEncodingStrategy = .convertToSnakeCase
        let cfg = String(decoding: try enc.encode(Cfg(deviceId: deviceID, deviceName: deviceName, platform: platform, passphrase: passphrase, policy: policy, create: create)), as: UTF8.self)
        let path = root.path
        return try await withCheckedThrowingContinuation { cont in
            DispatchQueue(label: "parlor.mirror.open", qos: .utility).async {
                if let h = pm_open(path, cfg) { cont.resume(returning: MirrorFolder(h)) }
                else { cont.resume(throwing: map(lastError())) }
            }
        }
    }

    private func run<T: Sendable>(_ body: @escaping @Sendable (OpaquePointer) throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { cont in
            queue.async { [self] in
                guard let h = handle else { cont.resume(throwing: MirrorFolderError.failed("closed")); return }
                do { cont.resume(returning: try body(h)) } catch { cont.resume(throwing: error) }
            }
        }
    }
    private static func take(_ p: UnsafeMutablePointer<CChar>?) throws -> Data {
        guard let p else { throw map(lastError()) }
        defer { pm_free_string(p) }
        return Data(String(cString: p).utf8)
    }
    private static func bytes(_ code: Int32, _ p: UnsafeMutablePointer<UInt8>?, _ n: Int) throws -> Data {
        if code != 0 || p == nil { throw map(lastError()) }
        defer { pm_free_bytes(p, n) }
        return Data(bytes: p!, count: n)
    }

    func refresh() async throws -> MirrorRefresh { try await run { try Self.dec.decode(MirrorRefresh.self, from: Self.take(pm_refresh($0))) } }
    func heads() async throws -> [MirrorRecord] { try await run { try Self.dec.decode([MirrorRecord].self, from: Self.take(pm_heads($0))) } }
    func verify() async throws -> MirrorVerify { try await run { try Self.dec.decode(MirrorVerify.self, from: Self.take(pm_verify($0))) } }
    func compact() async throws { _ = try await run { h in let n = pm_compact(h); if n < 0 { throw Self.map(Self.lastError()) } } }
    func gc(graceDays: Int = 7) async throws { _ = try await run { h in let n = pm_gc(h, Int64(graceDays) * 86_400_000); if n < 0 { throw Self.map(Self.lastError()) } } }

    enum PutResult: Sendable { case written(MirrorRecord), unchanged(MirrorRecord), skipped(String) }

    func put(item: String, data: Data, modifiedMs: Int64, coreTag: String, gameTitle: String, systemID: String, playSeconds: Double, thumb: Data?, expectHead: String??) async throws -> PutResult {
        var meta: [String: Any] = ["item": item, "modified_ms": modifiedMs, "core_tag": coreTag, "game_title": gameTitle, "system_id": systemID, "play_seconds": playSeconds]
        if let t = thumb { meta["thumb_b64"] = t.base64EncodedString() }
        if let e = expectHead { meta["expect_head"] = e ?? NSNull() }
        let json = String(decoding: try JSONSerialization.data(withJSONObject: meta), as: UTF8.self)
        return try await run { h in
            let out = try data.withUnsafeBytes { raw in try Self.take(pm_put(h, json, raw.bindMemory(to: UInt8.self).baseAddress, data.count)) }
            struct R: Decodable { var outcome: String; var record: MirrorRecord?; var reason: String? }
            let r = try Self.dec.decode(R.self, from: out)
            switch (r.outcome, r.record) {
            case ("written", let rec?): return .written(rec)
            case ("unchanged", let rec?): return .unchanged(rec)
            default: return .skipped(r.reason ?? "skipped")
            }
        }
    }
    func delete(item: String) async throws { _ = try await run { h in _ = try Self.take(pm_delete(h, item)) } }
    func read(item: String) async throws -> Data {
        try await run { h in
            var p: UnsafeMutablePointer<UInt8>?; var n = 0
            let code = pm_read(h, item, &p, &n)
            if code == 2 { throw MirrorFolderError.notDownloaded(Self.lastError()) }
            return try Self.bytes(code, p, n)
        }
    }
    func hasPart(_ name: String) async throws -> Bool { try await run { pm_part_has($0, name) == 1 } }
    func putPart(_ name: String, data: Data) async throws {
        _ = try await run { h in
            let code = data.withUnsafeBytes { pm_part_put(h, name, $0.bindMemory(to: UInt8.self).baseAddress, data.count) }
            if code != 0 { throw Self.map(Self.lastError()) }
        }
    }
    func getPart(_ name: String) async throws -> Data {
        try await run { h in var p: UnsafeMutablePointer<UInt8>?; var n = 0; return try Self.bytes(pm_part_get(h, name, &p, &n), p, n) }
    }
}
