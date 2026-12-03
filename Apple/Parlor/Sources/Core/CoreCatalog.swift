// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Data for the Cores screen (visual design belongs to the redesign). One row per core that is bundled
/// or planned, with the systems it can run and which of them use it by default.
struct CoreCatalogEntry: Identifiable, Hashable, Sendable {
    let core: CoreEntry
    var id: String { core.id }
    /// Every system the core can run, in registry order, with display names.
    let systems: [SystemInfo]
    /// Subset of `systems` for which this is the default core.
    let defaultFor: [SystemInfo]
    let isInstalled: Bool
    var name: String { core.name }
    var license: String { core.license }
    /// "GB, GBC, GBA"
    var systemsSummary: String { systems.map(\.shortName).joined(separator: ", ") }
    var defaultSummary: String { defaultFor.isEmpty ? "Not a default" : defaultFor.map(\.shortName).joined(separator: ", ") }
}

enum CoreCatalog {
    /// All cores shown to the user: bundled ones first, then planned/unbundled. Internal cores (no systems) are left out.
    static func entries(installed: (String) -> Bool) -> [CoreCatalogEntry] {
        let rows: [CoreCatalogEntry] = SystemRegistry.cores.compactMap { c in
            let sys = SystemRegistry.systems.filter { c.systems.contains($0.id) }
            guard !sys.isEmpty else { return nil }
            return CoreCatalogEntry(core: c, systems: sys, defaultFor: sys.filter { $0.defaultCore == c.id }, isInstalled: installed(c.id))
        }
        return rows.filter { $0.core.bundled } + rows.filter { !$0.core.bundled }
    }

    /// The reverse view: for a system, its default core and alternates.
    static func cores(for systemID: String) -> [CoreEntry] {
        guard let s = SystemRegistry.system(systemID) else { return [] }
        return ([s.defaultCore] + s.alternates).compactMap(SystemRegistry.core)
    }
}
