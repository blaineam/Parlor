// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Physical controller inputs, named by position so Switch, Xbox, PlayStation and MFi pads all line up.
enum PhysicalButton: String, Codable, CaseIterable, Sendable {
    case south, east, west, north          // A/B/X/Y on Xbox, Cross/Circle/Square/Triangle on PlayStation
    case l1, r1, l2, r2, l3, r3
    case dpadUp, dpadDown, dpadLeft, dpadRight
    case start                             // Menu / Options / +
    case select                            // View / Create / Share / -
    case home                              // Guide / PS / Home
    case stickUp, stickDown, stickLeft, stickRight   // left stick as digital
    // Extras only some controllers report; unbound until the player gives them something to do.
    case paddle1, paddle2, paddle3, paddle4          // back buttons / paddles
    case share                                       // Share / Capture
    case touchpad                                    // touchpad click

    var title: String {
        switch self {
        case .south: "South (bottom)"; case .east: "East (right)"; case .west: "West (left)"; case .north: "North (top)"
        case .l1: "L1 / LB"; case .r1: "R1 / RB"; case .l2: "L2 / LT"; case .r2: "R2 / RT"; case .l3: "Left stick click"; case .r3: "Right stick click"
        case .dpadUp: "D-pad up"; case .dpadDown: "D-pad down"; case .dpadLeft: "D-pad left"; case .dpadRight: "D-pad right"
        case .start: "Start / Menu"; case .select: "Select / View"; case .home: "Home / Guide"
        case .stickUp: "Stick up"; case .stickDown: "Stick down"; case .stickLeft: "Stick left"; case .stickRight: "Stick right"
        case .paddle1: "Back button 1"; case .paddle2: "Back button 2"; case .paddle3: "Back button 3"; case .paddle4: "Back button 4"
        case .share: "Share / Capture"; case .touchpad: "Touchpad click"
        }
    }
    /// Buttons the user can remap (digital stick directions follow the D-pad by default).
    static var remappable: [PhysicalButton] { allCases.filter { $0 != .home } }
    var isStickDirection: Bool { [.stickUp, .stickDown, .stickLeft, .stickRight].contains(self) }
    var isExtra: Bool { [.paddle1, .paddle2, .paddle3, .paddle4, .share, .touchpad].contains(self) }
    /// What an extended gamepad always has. Everything else is reported per controller.
    static let basic: Set<PhysicalButton> = [.south, .east, .west, .north, .l1, .r1, .l2, .r2, .dpadUp, .dpadDown, .dpadLeft, .dpadRight,
                                            .start, .stickUp, .stickDown, .stickLeft, .stickRight]
}

/// Sparse physical -> RetroPad map. A physical button that is absent does nothing in the game.
struct ButtonMap: Codable, Equatable, Sendable {
    var map: [PhysicalButton: PadID]

    /// Positional RetroPad layout: south = B, east = A, west = Y, north = X (same as the Super NES arrangement).
    static let standard = ButtonMap(map: [
        .south: .b, .east: .a, .west: .y, .north: .x,
        .l1: .l, .r1: .r, .l2: .l2, .r2: .r2, .l3: .l3, .r3: .r3,
        .dpadUp: .up, .dpadDown: .down, .dpadLeft: .left, .dpadRight: .right,
        .start: .start, .select: .select,
        .stickUp: .up, .stickDown: .down, .stickLeft: .left, .stickRight: .right,
    ])

    /// The starting map for a controller. A small pad with no right-hand (east) button gets A on its second button, so two-button
    /// games can be played on it.
    static func base(available: Set<PhysicalButton>?) -> ButtonMap {
        var m = standard
        if let available, !available.contains(.east), available.contains(.west) { m.map[.west] = .a }
        return m
    }

    func pad(for b: PhysicalButton) -> PadID? { map[b] }

    func mask(pressed: Set<PhysicalButton>) -> UInt16 {
        var m: UInt16 = 0
        for b in pressed { if let p = map[b] { m |= p.bit } }
        return m
    }

    /// Codable as string keys so the JSON stays readable.
    init(map: [PhysicalButton: PadID]) { self.map = map }
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode([String: Int].self)
        var m: [PhysicalButton: PadID] = [:]
        for (k, v) in raw { if let b = PhysicalButton(rawValue: k), let p = PadID(rawValue: v) { m[b] = p } }
        map = m
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(Dictionary(uniqueKeysWithValues: map.map { ($0.key.rawValue, $0.value.rawValue) }))
    }
}

/// A sparse override: `nil` value = explicitly unbound, missing key = inherit.
struct BindingOverride: Codable, Equatable, Sendable {
    var entries: [String: Int?] = [:]   // PhysicalButton.rawValue -> PadID.rawValue or nil (unbound)

    mutating func set(_ b: PhysicalButton, to p: PadID?) { entries[b.rawValue] = .some(p?.rawValue) }
    mutating func clear(_ b: PhysicalButton) { entries[b.rawValue] = nil }
    var isEmpty: Bool { entries.isEmpty }

    func apply(to base: ButtonMap) -> ButtonMap {
        var m = base.map
        for (k, v) in entries {
            guard let b = PhysicalButton(rawValue: k) else { continue }
            if let v, let p = PadID(rawValue: v) { m[b] = p } else { m[b] = nil }
        }
        return ButtonMap(map: m)
    }
}

/// Where an override applies.
enum BindingScope: Hashable, Sendable {
    case controllerModel(String)        // every pad of this model, every game
    case system(model: String, system: String)
    case game(model: String, game: String)

    var storageKey: String {
        switch self {
        case .controllerModel(let m): "bind.model.\(m)"
        case .system(let m, let s): "bind.system.\(s).\(m)"
        case .game(let m, let g): "bind.game.\(g).\(m)"
        }
    }
}

protocol KeyValueStore: AnyObject {
    func data(forKey key: String) -> Data?
    func set(_ data: Data?, forKey key: String)
}
final class MemoryStore: KeyValueStore {
    var values: [String: Data] = [:]
    func data(forKey key: String) -> Data? { values[key] }
    func set(_ data: Data?, forKey key: String) { values[key] = data }
}
final class DefaultsStore: KeyValueStore {
    let defaults: UserDefaults
    init(_ d: UserDefaults = .standard) { defaults = d }
    func data(forKey key: String) -> Data? { defaults.data(forKey: key) }
    func set(_ data: Data?, forKey key: String) { if let data { defaults.set(data, forKey: key) } else { defaults.removeObject(forKey: key) } }
}

/// Layered bindings: standard < controller model < system < game.
final class BindingStore {
    private let store: KeyValueStore
    init(store: KeyValueStore) { self.store = store }

    func override(_ scope: BindingScope) -> BindingOverride {
        guard let d = store.data(forKey: scope.storageKey), let o = try? JSONDecoder().decode(BindingOverride.self, from: d) else { return BindingOverride() }
        return o
    }
    func save(_ o: BindingOverride, scope: BindingScope) {
        store.set(o.isEmpty ? nil : try? JSONEncoder().encode(o), forKey: scope.storageKey)
    }

    func resolve(model: String, system: String?, game: String?, available: Set<PhysicalButton>? = nil) -> ButtonMap {
        var m = ButtonMap.base(available: available)
        m = override(.controllerModel(model)).apply(to: m)
        if let system { m = override(.system(model: model, system: system)).apply(to: m) }
        if let game { m = override(.game(model: model, game: game)).apply(to: m) }
        return m
    }
}

/// Keyboard layout (macOS and iPad). Keys are named strings, translated to GCKeyCode in the glue layer.
enum KeyboardDefaults {
    static let pad: [String: PadID] = [
        "up": .up, "down": .down, "left": .left, "right": .right,
        "x": .a, "z": .b, "s": .x, "a": .y, "q": .l, "w": .r, "e": .l2, "r": .r2,
        "return": .start, "rightShift": .select, "leftShift": .select,
    ]
    static let hotkeys: [String: HotkeyAction] = [
        "f5": .saveState, "f7": .loadState, "f6": .nextSlot, "f4": .previousSlot,
        "tab": .fastForward, "backspace": .rewind, "b": .jumpBack, "escape": .menu, "f": .fastForwardToggle,
    ]
}
