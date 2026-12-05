// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Controller hotkey layer: hold the modifier (default Select) and press a chord button, or tap Home alone for the menu.
struct HotkeyConfig: Codable, Equatable, Sendable {
    var modifier: PhysicalButton? = .select
    var chords: [String: HotkeyAction] = [   // PhysicalButton.rawValue -> action
        PhysicalButton.r1.rawValue: .fastForward,
        PhysicalButton.l1.rawValue: .rewind,
        PhysicalButton.r2.rawValue: .saveState,
        PhysicalButton.l2.rawValue: .loadState,
        PhysicalButton.dpadRight.rawValue: .nextSlot,
        PhysicalButton.dpadLeft.rawValue: .previousSlot,
        PhysicalButton.start.rawValue: .menu,
        PhysicalButton.north.rawValue: .fastForwardToggle,
        PhysicalButton.dpadDown.rawValue: .jumpBack,
    ]
    /// Pressing this alone (no modifier) also fires `.menu`.
    var menuButton: PhysicalButton? = .home

    static let standard = HotkeyConfig()
    /// A saved layout predates actions added later: give each one its default chord when that button is still free.
    mutating func addNewDefaultChords() {
        for (button, action) in HotkeyConfig.standard.chords where !chords.values.contains(action) && chords[button] == nil { chords[button] = action }
    }
    func action(for b: PhysicalButton) -> HotkeyAction? { chords[b.rawValue] }
}

struct HotkeyOutput: Equatable, Sendable {
    /// Actions that fired on this poll (edge triggered).
    var fired: [HotkeyAction] = []
    /// Hold actions currently active.
    var held: Set<HotkeyAction> = []
    /// Buttons that must not reach the game this frame.
    var suppressed: Set<PhysicalButton> = []
}

/// One engine per controller; call `evaluate` once per poll with the buttons currently down.
struct HotkeyEngine {
    var config: HotkeyConfig
    private var active: Set<HotkeyAction> = []
    private var homeDown = false
    /// Chord buttons already consumed during this modifier hold, so releasing the modifier does not leak a press.
    private var consumed: Set<PhysicalButton> = []

    init(config: HotkeyConfig = .standard) { self.config = config }

    mutating func evaluate(pressed: Set<PhysicalButton>) -> HotkeyOutput {
        var out = HotkeyOutput()
        var nowActive: Set<HotkeyAction> = []
        let modDown = config.modifier.map(pressed.contains) ?? false
        if modDown {
            for b in pressed where b != config.modifier {
                if let a = config.action(for: b) {
                    nowActive.insert(a)
                    out.suppressed.insert(b)
                    consumed.insert(b)
                }
            }
        }
        // Buttons whose chord started under the modifier stay hidden from the game until released.
        consumed = consumed.intersection(pressed)
        out.suppressed.formUnion(consumed)
        if modDown && !nowActive.isEmpty { out.suppressed.insert(config.modifier!) }

        for a in nowActive where !active.contains(a) && !a.isHold { out.fired.append(a) }
        for a in nowActive where a.isHold { out.held.insert(a) }
        // Hold actions also "fire" once on the leading edge so the UI can toast.
        for a in nowActive where a.isHold && !active.contains(a) { out.fired.append(a) }
        active = nowActive

        let h = config.menuButton.map(pressed.contains) ?? false
        if h && !homeDown { out.fired.append(.menu) }
        homeDown = h
        if h { out.suppressed.insert(config.menuButton!) }
        out.fired.sort { $0.rawValue < $1.rawValue }
        return out
    }
}

/// Fixed number of ports; remembers which controller sat where.
struct PortAssigner: Codable, Equatable, Sendable {
    static let ports = 8
    /// Slot index -> controller key currently assigned.
    private(set) var slots: [String?] = Array(repeating: nil, count: PortAssigner.ports)
    /// Controller key -> preferred slot, used when it reconnects.
    private(set) var preferred: [String: Int] = [:]

    func slot(of key: String) -> Int? { slots.firstIndex(of: key) }

    /// Place a newly connected controller: its remembered slot if free, else the lowest free slot.
    mutating func connect(_ key: String) {
        if slot(of: key) != nil { return }
        if let p = preferred[key], slots[p] == nil { slots[p] = key; return }
        if let i = slots.firstIndex(where: { $0 == nil }) { slots[i] = key; preferred[key] = i }
    }

    mutating func disconnect(_ key: String) {
        if let i = slot(of: key) { slots[i] = nil }
    }

    /// Put a controller in a specific slot, swapping with whoever is there.
    mutating func assign(_ key: String, to slot: Int) {
        guard slots.indices.contains(slot), let from = self.slot(of: key) else { return }
        let other = slots[slot]
        slots[slot] = key; slots[from] = other
        preferred[key] = slot
        if let other { preferred[other] = from }
    }

    mutating func setPreferred(_ key: String, _ slot: Int) { if slots.indices.contains(slot) { preferred[key] = slot } }

    mutating func clear(slot: Int) { if slots.indices.contains(slot), let k = slots[slot] { slots[slot] = nil; preferred[k] = nil } }
}
