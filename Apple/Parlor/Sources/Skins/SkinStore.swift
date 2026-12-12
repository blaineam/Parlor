// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import Observation

/// Skins on disk (Application Support/Parlor/Skins/<id>/skin.json plus assets) and the built-in originals.
@Observable
final class SkinStore: @unchecked Sendable {
    static let shared = SkinStore()
    enum StoreError: LocalizedError {
        case unreadable, unsupported(String)
        var errorDescription: String? {
            switch self {
            case .unreadable: "That file isn't a skin Parlor can read."
            case .unsupported(let s): "This skin is for a system Parlor doesn't support yet (\(s))."
            }
        }
    }

    private(set) var installed: [Skin] = []
    private let root: URL

    init(root: URL? = nil) {
        self.root = root ?? LibraryPaths.dir("Skins")
        try? FileManager.default.createDirectory(at: self.root, withIntermediateDirectories: true)
        reload()
    }

    func reload() {
        let dirs = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        installed = dirs.compactMap { d in
            guard let data = try? Data(contentsOf: d.appendingPathComponent("skin.json")), var s = try? Skin.decode(data) else { return nil }
            if s.origin == .builtIn { s.origin = .installed }   // a file on disk is never "built in"
            return s
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func skins(for system: String) -> [Skin] { BuiltInSkins.skins(for: system) + installed.filter { $0.supports(system: system) } }
    func skin(id: String) -> Skin? { BuiltInSkins.skin(id: id) ?? installed.first { $0.id == id } }

    func folder(for skin: Skin) -> URL { root.appendingPathComponent(Self.safeName(skin.id), isDirectory: true) }
    func assetURL(skin: Skin, name: String) -> URL? {
        guard skin.origin != .builtIn, !name.contains("/"), !name.contains("..") else { return nil }
        return folder(for: skin).appendingPathComponent(name)
    }

    /// Import a skin file the user picked: `.deltaskin` (foreign) or `.parlorskin` (native), both ZIPs.
    @discardableResult
    func importSkin(from url: URL) throws -> Skin {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        if let size = attrs?[.size] as? Int, size > 64_000_000 { throw StoreError.unreadable }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        return try install(zipData: data)
    }

    @discardableResult
    func install(zipData: Data) throws -> Skin {
        let zip = try ZipArchive(data: zipData)
        if zip.entry(named: "skin.json") != nil {
            // Native skin: validated, hash-checked when a manifest is present, never trusted.
            let r = try SkinArchive.unpack(zipData)
            return try save(r.skin, assets: r.assets)
        }
        do {
            let r = try DeltaSkinImporter.importSkin(zipData: zipData)
            return try save(r.skin, assets: r.assets)
        } catch DeltaSkinImporter.ImportError.unsupportedSystem(let s) { throw StoreError.unsupported(s) }
        catch let e as SkinInvalid { throw e }
        catch { throw StoreError.unreadable }
    }

    /// Write a skin and its assets into the store (used by imports and by the skin maker). Replaces a skin with the same id.
    @discardableResult
    func save(_ input: Skin, assets: [String: Data]) throws -> Skin {
        var skin = input
        guard !skin.layouts.isEmpty, !skin.systems.isEmpty else { throw StoreError.unreadable }
        if BuiltInSkins.skin(id: skin.id) != nil { skin.id = "user." + skin.id }   // never shadow an original
        skin.origin = skin.origin == .importedForeign ? .importedForeign : .installed
        let dir = folder(for: skin)
        let staging = dir.deletingLastPathComponent().appendingPathComponent(".staging-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        try skin.encoded().write(to: staging.appendingPathComponent("skin.json"), options: .atomic)
        let used = Set(skin.layouts.compactMap(\.background.asset))
        for (name, d) in assets where used.contains((name as NSString).lastPathComponent) {
            try d.write(to: staging.appendingPathComponent((name as NSString).lastPathComponent), options: .atomic)
        }
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.moveItem(at: staging, to: dir)
        reload()
        return skin
    }

    /// The `.parlorskin` bytes for sharing, with the skin's own pictures.
    func exportData(_ skin: Skin) throws -> Data {
        var assets: [String: Data] = [:]
        for name in Set(skin.layouts.compactMap(\.background.asset)) {
            if let u = assetURL(skin: skin, name: name), let d = try? Data(contentsOf: u) { assets[name] = d }
        }
        return try SkinArchive.pack(skin: skin, assets: assets)
    }

    /// A skin's pictures by file name, for editing.
    func assets(of skin: Skin) -> [String: Data] {
        var out: [String: Data] = [:]
        for name in Set(skin.layouts.compactMap(\.background.asset)) {
            if let u = assetURL(skin: skin, name: name), let d = try? Data(contentsOf: u) { out[name] = d }
        }
        return out
    }

    func delete(_ skin: Skin) {
        guard skin.origin != .builtIn else { return }
        try? FileManager.default.removeItem(at: folder(for: skin))
        reload()
    }

    static func safeName(_ id: String) -> String {
        String(id.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || $0 == "." || $0 == "-" ? Character($0) : "_" })
    }
}

/// Touch settings and skin choice, stored per scope in UserDefaults.
struct TouchPrefs {
    enum Scope: Hashable { case global, system(String), game(String) }
    var defaults = UserDefaults.standard

    private func key(_ s: Scope) -> String {
        switch s { case .global: "touch.global"; case .system(let id): "touch.system.\(id)"; case .game(let id): "touch.game.\(id)" }
    }
    func overrides(_ s: Scope) -> TouchOverrides? {
        defaults.data(forKey: key(s)).flatMap { try? JSONDecoder().decode(TouchOverrides.self, from: $0) }
    }
    func save(_ o: TouchOverrides?, scope s: Scope) {
        if let o, let d = try? JSONEncoder().encode(o) { defaults.set(d, forKey: key(s)) } else { defaults.removeObject(forKey: key(s)) }
    }
    func resolve(system: String?, game: String?) -> (settings: TouchSettings, skinID: String?) {
        var r = TouchOverrides.resolve(global: overrides(.global), system: system.flatMap { overrides(.system($0)) }, game: game.flatMap { overrides(.game($0)) })
        // A club skin only applies while membership is active; otherwise Automatic. The choice itself is kept (docs/NEON-CLUB.md).
        if let id = r.skinID, !ClubGate.canApplyCosmetic(id: id, ClubCache().load()) { r.skinID = nil }
        #if DEBUG
        // `--touch-always`: keep the touch skin up even when the simulator's virtual controller is connected (QA runs).
        if ProcessInfo.processInfo.arguments.contains("--touch-always") { r.settings.hideWithController = false }
        #endif
        return r
    }
}
