// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Maps sync items onto the app's existing on-disk layout (LibraryPaths) so the player needs no changes.
///   sram      Saves/<game>.srm            alt SRAM   Saves/<game>.alt.srm
///   states    States/<game>/slotN.state   auto       States/<game>/auto.state
///   settings  UserDefaults "display.*" (the keys DisplaySettings writes)
final class FileLocalStore: LocalStore, @unchecked Sendable {
    static let shared = FileLocalStore()
    private let lock = NSLock()
    private var meta: [String: SyncEntry] = [:]
    private var stamps: [String: SettingStamp] = [:]
    private struct SettingStamp: Codable { var hash: String; var at: Date }
    private var metaURL: URL { LibraryPaths.dir("Sync").appendingPathComponent("meta.json") }
    private var stampURL: URL { LibraryPaths.dir("Sync").appendingPathComponent("settings-stamps.json") }
    static let settingPrefix = "display."
    private let defaults = UserDefaults.standard

    private init() {
        if let d = try? Data(contentsOf: metaURL), let m = try? JSONDecoder().decode([String: SyncEntry].self, from: d) { meta = m }
        if let d = try? Data(contentsOf: stampURL), let m = try? JSONDecoder().decode([String: SettingStamp].self, from: d) { stamps = m }
    }

    func url(for id: ItemID) -> URL? {
        guard let g = id.gameID, id.kind != .setting else { return nil }
        switch id.kind {
        case .sram: return LibraryPaths.saves.appendingPathComponent(id.isAlt ? "\(g).alt.srm" : "\(g).srm")
        case .autoState: return LibraryPaths.stateDir(UUID(uuidString: g) ?? UUID()).appendingPathComponent("auto.state")
        case .state(let n): return LibraryPaths.stateDir(UUID(uuidString: g) ?? UUID()).appendingPathComponent("slot\(n).state")
        case .setting: return nil
        }
    }

    func entryMeta(_ id: ItemID) -> SyncEntry? { lock.lock(); defer { lock.unlock() }; return meta[id.raw] }
    func note(_ id: ItemID, _ e: SyncEntry) {
        lock.lock(); meta[id.raw] = e
        if let d = try? JSONEncoder().encode(meta) { try? d.write(to: metaURL, options: .atomic) }
        lock.unlock()
    }

    func ids() throws -> [ItemID] {
        let fm = FileManager.default
        var out: [ItemID] = []
        for f in (try? fm.contentsOfDirectory(atPath: LibraryPaths.saves.path)) ?? [] where f.hasSuffix(".srm") {
            let base = String(f.dropLast(4))
            if base.hasSuffix(".alt") { out.append(.sramAlt(String(base.dropLast(4)))) } else { out.append(.sram(base)) }
        }
        for g in (try? fm.contentsOfDirectory(atPath: LibraryPaths.states.path)) ?? [] where UUID(uuidString: g) != nil {
            for f in (try? fm.contentsOfDirectory(atPath: LibraryPaths.states.appendingPathComponent(g).path)) ?? [] {
                if f == "auto.state" { out.append(.auto(g)) }
                else if f.hasPrefix("slot"), f.hasSuffix(".state"), let n = Int(f.dropFirst(4).dropLast(6)) { out.append(.slot(g, n)) }
            }
        }
        for k in defaults.dictionaryRepresentation().keys where k.hasPrefix(Self.settingPrefix) && defaults.data(forKey: k) != nil { out.append(.setting(k)) }
        return out
    }

    func read(_ id: ItemID) throws -> (data: Data, modifiedAt: Date, meta: SyncEntry?)? {
        if id.kind == .setting {
            let key = String(id.raw.dropFirst("settings.".count))
            guard let d = defaults.data(forKey: key) else { return nil }
            lock.lock(); defer { lock.unlock() }
            let h = Hashing.sha256Hex(d)
            if stamps[key]?.hash != h {   // changed since we last looked: stamp "now" (DisplaySettings has no timestamp of its own)
                stamps[key] = SettingStamp(hash: h, at: Date())
                if let s = try? JSONEncoder().encode(stamps) { try? s.write(to: stampURL, options: .atomic) }
            }
            return (d, stamps[key]!.at, nil)
        }
        guard let u = url(for: id), let d = try? Data(contentsOf: u) else { return nil }
        let at = (try? FileManager.default.attributesOfItem(atPath: u.path)[.modificationDate] as? Date) ?? Date()
        return (d, at, entryMeta(id))
    }

    func write(_ id: ItemID, data: Data, entry: SyncEntry) throws {
        if id.kind == .setting {
            let key = String(id.raw.dropFirst("settings.".count))
            defaults.set(data, forKey: key)
            lock.lock(); stamps[key] = SettingStamp(hash: Hashing.sha256Hex(data), at: entry.modifiedAt)
            if let s = try? JSONEncoder().encode(stamps) { try? s.write(to: stampURL, options: .atomic) }
            lock.unlock(); return
        }
        guard let u = url(for: id) else { return }
        try data.write(to: u, options: .atomic)
        try? FileManager.default.setAttributes([.modificationDate: entry.modifiedAt], ofItemAtPath: u.path)
        note(id, entry)
    }

    func remove(_ id: ItemID) throws {
        if let u = url(for: id) { try? FileManager.default.removeItem(at: u) }
        lock.lock(); meta[id.raw] = nil; lock.unlock()
    }

    /// Backups/<game or settings>/<timestamp>-<item>-<reason>.bin, newest 12 per item kept.
    func backup(_ id: ItemID, data: Data, entry: SyncEntry?, reason: String) throws {
        let dir = LibraryPaths.dir("Backups").appendingPathComponent(id.gameID ?? "settings", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "")
        let tag = id.raw.replacingOccurrences(of: "/", with: "_")
        try data.write(to: dir.appendingPathComponent("\(stamp)-\(tag)-\(reason).bin"), options: .atomic)
        let mine = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.contains("-\(tag)-") }.sorted()
        for old in mine.dropLast(12) { try? FileManager.default.removeItem(at: dir.appendingPathComponent(old)) }
    }

    func isActive(_ id: ItemID) -> Bool { id.gameID != nil && id.gameID == SyncHooks.activeGameID }

    /// For the Continue shelf.
    func autoSummaries() -> [ResumeResolver.LocalAuto] {
        ((try? ids()) ?? []).filter { $0.kind == .autoState }.compactMap { id in
            guard let r = try? read(id), let g = id.gameID else { return nil }
            let m = r.meta
            return .init(gameID: g, hash: Hashing.sha256Hex(r.data), modifiedAt: r.modifiedAt, title: m?.gameTitle ?? "", systemID: m?.systemID ?? "", coreTag: m?.coreTag ?? "")
        }
    }
}
