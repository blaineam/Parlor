// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Core settings, the pure part (Foundation only, so the logic tests compile it): what a core declares (parsed from the host's
// catalog JSON), which options Parlor hides and why, where the user's choices are stored, and how a value is resolved.
//
// Resolution order, lowest to highest:  core default  <  Parlor default (CoreDefaults)  <  core-wide user value  <  per-game value.
// Only the user's explicit choices are stored, never a resolved snapshot, so a later change to Parlor's defaults reaches
// everybody who has not chosen for themselves and never overwrites anybody who has.
import Foundation

// MARK: - What a core declares

struct CoreOption: Identifiable, Equatable, Sendable {
    struct Choice: Equatable, Hashable, Sendable { let value: String; let label: String }
    /// Whether the core was seen picking the option up while a game ran.
    enum Apply: String, Sendable { case unknown, live, restart }

    let key: String
    /// The core's own label, with a trailing "(Restart)" removed (Parlor shows its own note).
    let title: String
    let info: String
    /// Category key ("" = none).
    let category: String
    let defaultValue: String
    let choices: [Choice]
    var visible: Bool
    var apply: Apply
    /// The core's text says a restart is needed.
    let restartHinted: Bool

    var id: String { key }

    /// Needs the game restarted to take effect: seen not re-reading it, else what its own text says.
    var needsRestart: Bool {
        switch apply {
        case .live: return false
        case .restart: return true
        case .unknown: return restartHinted
        }
    }

    /// Two choices that read as off/on get a switch. Returns (off, on).
    var toggleValues: (off: String, on: String)? {
        guard choices.count == 2 else { return nil }
        let pairs: [(String, String)] = [("disabled", "enabled"), ("off", "on"), ("false", "true"), ("no", "yes"), ("0", "1")]
        let a = choices[0].value.lowercased(), b = choices[1].value.lowercased()
        for (off, on) in pairs {
            if a == off && b == on { return (choices[0].value, choices[1].value) }
            if a == on && b == off { return (choices[1].value, choices[0].value) }
        }
        return nil
    }

    func label(for value: String) -> String { choices.first { $0.value == value }?.label ?? value }

    static func stripRestart(_ s: String) -> (String, Bool) {
        var t = s.trimmingCharacters(in: .whitespaces)
        var hit = false
        while let r = t.range(of: #"\s*[\(\[]\s*restart[^\)\]]*[\)\]]\s*$"#, options: [.regularExpression, .caseInsensitive]) {
            t.removeSubrange(r); hit = true
        }
        return (t, hit)
    }
}

struct CoreOptionCategory: Identifiable, Equatable, Sendable {
    let key: String
    let title: String
    let info: String
    var id: String { key }
}

struct CoreOptionCatalog: Equatable, Sendable {
    var format: String
    /// The core re-evaluates which options are visible when one changes (it registered an update-display callback).
    var dynamic: Bool
    var categories: [CoreOptionCategory]
    var options: [CoreOption]

    /// Parses the host's `ph_options_json` text. Tolerant: unknown fields are ignored, malformed options are skipped.
    static func parse(_ data: Data) -> CoreOptionCatalog? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let cats: [CoreOptionCategory] = (root["categories"] as? [[String: Any]] ?? []).compactMap { c in
            guard let k = c["key"] as? String, !k.isEmpty else { return nil }
            let t = (c["desc"] as? String) ?? k
            return CoreOptionCategory(key: k, title: t.isEmpty ? k : t, info: (c["info"] as? String) ?? "")
        }
        let opts: [CoreOption] = (root["options"] as? [[String: Any]] ?? []).compactMap { o in
            guard let key = o["key"] as? String, !key.isEmpty, let def = o["default"] as? String else { return nil }
            let vals: [CoreOption.Choice] = (o["values"] as? [[String: Any]] ?? []).compactMap {
                guard let v = $0["value"] as? String else { return nil }
                let l = ($0["label"] as? String) ?? v
                return .init(value: v, label: l.isEmpty ? v : l)
            }
            guard !vals.isEmpty else { return nil }
            let (title, hit) = CoreOption.stripRestart((o["desc"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? key)
            let info = (o["info"] as? String) ?? ""
            let infoHint = info.range(of: #"restart"#, options: .caseInsensitive) != nil
            return CoreOption(key: key, title: title, info: info, category: (o["category"] as? String) ?? "", defaultValue: def, choices: vals,
                              visible: (o["visible"] as? Bool) ?? true, apply: .init(rawValue: (o["apply"] as? String) ?? "") ?? .unknown, restartHinted: hit || infoHint)
        }
        return CoreOptionCatalog(format: (root["format"] as? String) ?? "none", dynamic: (root["dynamic"] as? Bool) ?? false, categories: cats, options: opts)
    }

    func option(_ key: String) -> CoreOption? { options.first { $0.key == key } }

    /// What Parlor shows for `core`: not hidden by the core, not on the deny list. Search narrows by label, note and key.
    func shown(core: String, query: String = "") -> [CoreOption] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return options.filter { o in
            guard o.visible, CoreOptionPolicy.denial(core: core, option: o) == nil else { return false }
            return q.isEmpty || o.title.lowercased().contains(q) || o.info.lowercased().contains(q) || o.key.lowercased().contains(q)
        }
    }

    struct Group: Identifiable, Equatable { let id: String; let title: String; let info: String; let options: [CoreOption] }

    /// Options grouped by the core's categories (its own order); uncategorized ones first under "General" when there are categories.
    func groups(_ options: [CoreOption]) -> [Group] {
        var out: [Group] = []
        let loose = options.filter { o in o.category.isEmpty || !categories.contains { $0.key == o.category } }
        if !loose.isEmpty { out.append(Group(id: "", title: categories.isEmpty ? "" : "General", info: "", options: loose)) }
        for c in categories {
            let inCat = options.filter { $0.category == c.key }
            if !inCat.isEmpty { out.append(Group(id: c.key, title: c.title, info: c.info, options: inCat)) }
        }
        return out
    }

    func merging(learned: [String: CoreOption.Apply]) -> CoreOptionCatalog {
        var c = self
        for i in c.options.indices where c.options[i].apply == .unknown { if let a = learned[c.options[i].key] { c.options[i].apply = a } }
        return c
    }
}

// MARK: - What Parlor hides

/// Options that would break an assumption Parlor makes. Mirrored, with the reasons, in docs/CORE-QA.md ("Core settings: allow and deny");
/// a test fails when a rule here is missing from that table.
enum CoreOptionPolicy {
    enum Reason: String, Sendable {
        /// Picks the renderer or GL context: Parlor's host owns the GL bridge and forces the one that works.
        case renderPath = "Chooses the renderer or graphics API. Parlor's host provides the OpenGL context and forces the working one."
        /// Selects a code-generating CPU core, which iOS, tvOS and App Store Macs cannot run.
        case jit = "Selects a code-generating (JIT or dynamic recompiler) CPU core, which these platforms do not allow."
        /// Depends on BIOS or firmware files Parlor's own BIOS handling manages.
        case bios = "Depends on console BIOS or firmware files that Parlor's BIOS handling manages."
        /// Parlor sets it itself from its own settings every time a game starts.
        case parlorOwned = "Parlor sets this itself, from its own Picture or input settings, every time a game starts."
        /// Would make the emulated game talk to servers outside Parlor's own netplay.
        case network = "Opens network connections to outside servers from inside the emulator. Parlor's remote play is the supported way."
        /// Needed for Online play, but only through Parlor's Online play screen (off by default, behind a one-time privacy notice).
        case onlineOwned = "Part of Online play. It is set only from the Online play screen, which is off until you turn it on and read the privacy notice."
    }
    struct Rule: Equatable, Sendable {
        let core: String
        var keys: [String] = []
        var categories: [String] = []
        let reason: Reason
    }

    static let rules: [Rule] = [
        Rule(core: "mupen64plus_next", keys: ["mupen64plus-rdp-plugin"], categories: ["angrylion"], reason: .renderPath),
        Rule(core: "mupen64plus_next", keys: ["mupen64plus-ThreadedRenderer"], reason: .renderPath),
        Rule(core: "mupen64plus_next", keys: ["mupen64plus-cpucore"], reason: .jit),
        Rule(core: "mupen64plus_next", keys: ["mupen64plus-rsp-plugin"], reason: .parlorOwned),
        Rule(core: "ppsspp", keys: ["ppsspp_backend", "ppsspp_software_rendering", "ppsspp_vr_mode"], reason: .renderPath),
        Rule(core: "ppsspp", keys: ["ppsspp_cpu_core", "ppsspp_fast_memory"], reason: .jit),
        // Online play (Sources/Core/OnlinePlay.swift) owns these; the rest of the network category stays denied.
        Rule(core: "ppsspp", keys: ["ppsspp_enable_wlan", "ppsspp_change_pro_ad_hoc_server_address"] + OnlineOptions.pspDigitKeys, reason: .onlineOwned),
        Rule(core: "ppsspp", categories: ["network"], reason: .network),
        Rule(core: "ppsspp", keys: ["ppsspp_enable_builtin_pro_ad_hoc_server", "ppsspp_enable_upnp", "ppsspp_upnp_use_original_port", "ppsspp_port_offset"], reason: .network),
        // melonDS DS: the Wi-Fi switch and the Nintendo WFC DNS belong to Online play. Direct mode is not compiled in (it needs libpcap);
        // the MAC mode can lock saves. Console mode, boot mode, BIOS/firmware paths and the DSi files are Parlor's BIOS handling;
        // the screen layout options, touch mode and microphone mode are set by Parlor every launch.
        Rule(core: "melonds_ds", keys: OnlineOptions.ndsKeys, reason: .onlineOwned),
        Rule(core: "melonds_ds", keys: ["melonds_mac_address_mode"], categories: ["network"], reason: .network),
        Rule(core: "melonds_ds", keys: ["melonds_console_mode", "melonds_boot_mode", "melonds_sysfile_mode", "melonds_firmware_nds_path", "melonds_firmware_dsi_path", "melonds_dsi_nand_path", "melonds_dsi_sdcard", "melonds_dsi_sdcard_readonly", "melonds_dsi_sdcard_sync_sdcard_to_host"], reason: .bios),
        Rule(core: "melonds_ds", keys: ["melonds_touch_mode", "melonds_show_cursor", "melonds_screen_gap", "melonds_number_of_screen_layouts", "melonds_screen_layout1", "melonds_screen_layout2", "melonds_screen_layout3", "melonds_screen_layout4", "melonds_screen_layout5", "melonds_screen_layout6", "melonds_screen_layout7", "melonds_screen_layout8", "melonds_mic_input", "melonds_mic_input_active"], reason: .parlorOwned),
        Rule(core: "melonds_ds", keys: ["melonds_render_mode"], reason: .renderPath),
        Rule(core: "melonds", keys: ["melonds_console_mode", "melonds_dsi_sdcard", "melonds_use_fw_settings"], reason: .bios),
        Rule(core: "melonds", keys: ["melonds_screen_layout", "melonds_touch_mode"], reason: .parlorOwned),
        Rule(core: "pcsx_rearmed", keys: ["pcsx_rearmed_bios"], reason: .bios),
        // Atari800: R: is the serial-port patch that can open sockets; the legacy config file is read from disk the core finds by itself.
        Rule(core: "atari800", keys: ["atari800_rdevice"], reason: .network),
        Rule(core: "atari800", keys: ["atari800_cfg"], reason: .parlorOwned),
    ]

    /// Key fragments that mean the same thing in any core (a new core's renderer or dynarec switch is hidden before anyone has looked at it).
    static let generic: [(fragment: String, reason: Reason)] = [
        ("opengl", .renderPath), ("vulkan", .renderPath), ("d3d", .renderPath), ("hw_render", .renderPath),
        ("dynarec", .jit), ("recompiler", .jit), ("_jit", .jit), ("-jit", .jit), ("_drc", .jit), ("-drc", .jit),
    ]

    static func denial(core: String, option: CoreOption) -> Reason? { denial(core: core, key: option.key, category: option.category) }

    static func denial(core: String, key: String, category: String = "") -> Reason? {
        for r in rules where r.core == core {
            if r.keys.contains(key) || (!category.isEmpty && r.categories.contains(category)) { return r.reason }
        }
        let k = key.lowercased()
        for g in generic where k.contains(g.fragment) { return g.reason }
        return nil
    }
}

// MARK: - Where the user's choices live

/// The user's explicit choices. Core-wide values live under `display.coreopts.<core>` and per-game values under
/// `display.coreopts.game.<game id>`: the `display.` prefix is what the settings sync already carries between devices and the mirror folder,
/// so these ride along with no extra plumbing (whole blob per core or game, newest edit wins, like the picture settings).
struct CoreOptionStore {
    private struct Blob: Codable { var v = 1; var core: String?; var values: [String: String] }
    let defaults: UserDefaults
    static let shared = CoreOptionStore(defaults: .standard)
    static let prefix = "display.coreopts."

    static func coreKey(_ core: String) -> String { prefix + core }
    static func gameKey(_ game: String) -> String { prefix + "game." + game }

    private func read(_ key: String) -> Blob? {
        guard let d = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(Blob.self, from: d)
    }
    private func write(_ key: String, _ b: Blob) {
        if b.values.isEmpty { defaults.removeObject(forKey: key) } else if let d = try? JSONEncoder().encode(b) { defaults.set(d, forKey: key) }
    }

    func userValues(core: String) -> [String: String] { read(Self.coreKey(core))?.values ?? [:] }
    /// Per-game values count only for the core they were made for (a fallback core has different keys).
    func gameValues(game: String, core: String) -> [String: String] {
        guard let b = read(Self.gameKey(game)), b.core == nil || b.core == core else { return [:] }
        return b.values
    }
    func hasGameValues(game: String, core: String) -> Bool { !gameValues(game: game, core: core).isEmpty }

    func setUser(core: String, key: String, value: String) {
        var b = read(Self.coreKey(core)) ?? Blob(core: core, values: [:])
        b.values[key] = value
        write(Self.coreKey(core), b)
    }
    func clearUser(core: String, key: String) {
        guard var b = read(Self.coreKey(core)) else { return }
        b.values[key] = nil
        write(Self.coreKey(core), b)
    }
    func clearAllUser(core: String) { defaults.removeObject(forKey: Self.coreKey(core)) }

    func setGame(game: String, core: String, key: String, value: String) {
        var b = read(Self.gameKey(game)) ?? Blob(core: core, values: [:])
        if b.core != core { b = Blob(core: core, values: [:]) }
        b.values[key] = value
        write(Self.gameKey(game), b)
    }
    func clearGame(game: String, core: String, key: String) {
        guard var b = read(Self.gameKey(game)), b.core == core else { return }
        b.values[key] = nil
        write(Self.gameKey(game), b)
    }
    func clearAllGame(game: String) { defaults.removeObject(forKey: Self.gameKey(game)) }

    // MARK: resolution

    /// The values to hand the core before it loads: Parlor's defaults, then the user's, then the game's. Keys the core never declared
    /// are passed through (a core ignores what it does not know). Denied keys are dropped from user and game layers: a value saved
    /// before a rule existed must not reach the core.
    func resolved(core: String, tier: CoreDefaults.Tier, game: String? = nil) -> [String: String] {
        var out = CoreDefaults.options(core: core, tier: tier)
        for (k, v) in userValues(core: core) where CoreOptionPolicy.denial(core: core, key: k) == nil { out[k] = v }
        if let g = game {
            for (k, v) in gameValues(game: g, core: core) where CoreOptionPolicy.denial(core: core, key: k) == nil { out[k] = v }
        }
        return out
    }

    enum Source: Equatable, Sendable { case coreDefault, parlorDefault, changed, changedForGame }

    func source(of key: String, core: String, tier: CoreDefaults.Tier, game: String? = nil) -> Source {
        if let g = game, gameValues(game: g, core: core)[key] != nil { return .changedForGame }
        if userValues(core: core)[key] != nil { return .changed }
        return CoreDefaults.options(core: core, tier: tier)[key] != nil ? .parlorDefault : .coreDefault
    }

    /// The value in force for `option` and where it came from.
    func effective(_ option: CoreOption, core: String, tier: CoreDefaults.Tier, game: String? = nil) -> (value: String, source: Source) {
        (resolved(core: core, tier: tier, game: game)[option.key] ?? option.defaultValue, source(of: option.key, core: core, tier: tier, game: game))
    }
}

// MARK: - Catalog cache (so the settings screen can list a core's options while a game occupies the one core slot)

enum CoreOptionCache {
    static func url(_ core: String, in dir: URL) -> URL { dir.appendingPathComponent("\(core).json") }
    static func applyURL(_ core: String, in dir: URL) -> URL { dir.appendingPathComponent("\(core).apply.json") }

    static func save(_ json: Data, core: String, in dir: URL) { try? json.write(to: url(core, in: dir), options: .atomic) }
    static func load(core: String, in dir: URL) -> CoreOptionCatalog? {
        (try? Data(contentsOf: url(core, in: dir))).flatMap(CoreOptionCatalog.parse)?.merging(learned: learned(core: core, in: dir))
    }
    static func learned(core: String, in dir: URL) -> [String: CoreOption.Apply] {
        guard let d = try? Data(contentsOf: applyURL(core, in: dir)), let m = try? JSONDecoder().decode([String: String].self, from: d) else { return [:] }
        return m.compactMapValues { CoreOption.Apply(rawValue: $0) }
    }
    /// Remembers which options a running core was seen to apply (or not), so the next visit knows before any game runs.
    static func learn(_ catalog: CoreOptionCatalog, core: String, in dir: URL) {
        var m = learned(core: core, in: dir)
        for o in catalog.options where o.apply != .unknown { m[o.key] = o.apply }
        if let d = try? JSONEncoder().encode(m.mapValues(\.rawValue)) { try? d.write(to: applyURL(core, in: dir), options: .atomic) }
    }
}
