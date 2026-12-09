// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

/// A game system we can identify and play. Names are shown to users factually; they belong to their owners.
/// Thin view over `SystemRegistry` (the single source of truth); add systems there, not here.
struct GameSystem: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let short: String
    let extensions: [String]
    /// File name (without .dat) under libretro-database/metadat/no-intro, also the libretro-thumbnails folder.
    let libretroName: String
    let defaultCoreID: String
    let aspect: Float
    let accentHex: String
    var color: Color { Color(hex: accentHex) }
    var info: SystemInfo? { SystemRegistry.system(id) }

    init(_ s: SystemInfo) {
        id = s.id; name = s.name; short = s.shortName; extensions = s.extensions; libretroName = s.hashDatabase
        defaultCoreID = s.defaultCore; aspect = s.aspect; accentHex = s.accent
    }

    /// Every system the registry lists, including Planned ones (they simply have no playable core yet).
    static let all: [GameSystem] = SystemRegistry.systems.map(GameSystem.init)

    /// Our own bundled demo game keeps a private id so existing libraries still open. It is not a system:
    /// it is never listed, has no extensions, and goes away when the games shelf replaces it.
    private static let legacyBumperBash = GameSystem(SystemInfo(
        id: "parlor", name: "Parlor Arcade", shortName: "Arcade", accent: "#C06BE8", extensions: [], hashDatabase: "",
        defaultCore: "bumperbash", alternates: [], aspect: 4.0 / 3.0, bios: BIOSPolicy(kind: .none, files: [], note: ""),
        performance: Performance(baseline: .great, newer: .great, mac: .great, appleTV: .great), jit: .none, jitNote: "",
        status: .shipping, statusNote: "", summary: ""))

    static func byID(_ id: String) -> GameSystem? { all.first { $0.id == id } ?? (id == "parlor" ? legacyBumperBash : nil) }
    static func byExtension(_ ext: String) -> GameSystem? {
        SystemRegistry.system(forExtension: ext).map(GameSystem.init)
    }
    static var importableExtensions: [String] { all.flatMap(\.extensions) }
}

extension Color {
    /// `#RRGGBB` token to Color.
    init(hex: String) {
        let h = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        let v = UInt32(h, radix: 16) ?? 0
        self.init(red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255)
    }
}

/// A core the app can embed. A core is "available" when its framework exists in the bundle.
/// Data comes from `SystemRegistry.cores`; use `CoreCatalog` for the Cores screen.
struct CoreInfo: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let license: String
    let systems: [String]
    /// False for cores whose savestates do not restore into a fresh process (picture stays black):
    /// they keep manual slots only.
    var autoResume: Bool = true
    var frameworkName: String { "\(id)_libretro" }

    init(_ c: CoreEntry) { id = c.id; name = c.name; license = c.license; systems = c.systems; autoResume = c.autoResume }

    /// Cores playable in this build (listed in the registry, with a launchable system).
    static let all: [CoreInfo] = SystemRegistry.cores.map(CoreInfo.init)

    static func byID(_ id: String) -> CoreInfo? { all.first { $0.id == id } }

    /// The wanted core if it is built for this platform, otherwise the first available core for the system.
    static func resolve(preferred id: String, system: String) -> CoreInfo? {
        if let c = byID(id), c.isAvailable { return c }
        let wanted = id.isEmpty ? [] : [id]
        for cid in wanted + (SystemRegistry.system(system).map { [$0.defaultCore] + $0.alternates } ?? [])
        where byID(cid)?.isAvailable == true { return byID(cid) }
        return all.first { $0.systems.contains(system) && $0.isAvailable }
    }

    /// Path of the embedded core binary, if it was built for this platform.
    var path: String? {
        guard let fw = Bundle.main.privateFrameworksPath else { return nil }
        let p = "\(fw)/\(frameworkName).framework/\(frameworkName)"
        return FileManager.default.fileExists(atPath: p) ? p : nil
    }
    /// Ruffle and any other core that runs in a web view instead of loading as a libretro framework.
    var isWebRuntime: Bool { SystemRegistry.webRuntimeCores.contains(id) }
    var isAvailable: Bool {
        #if os(tvOS)
        return path != nil
        #else
        return isWebRuntime ? FlashRuntime.isInstalled : path != nil
        #endif
    }
}

extension CoreCatalog {
    /// Cores screen rows with install state read from the app bundle.
    static func entries() -> [CoreCatalogEntry] { entries(installed: { CoreInfo.byID($0)?.isAvailable ?? false }) }
}
