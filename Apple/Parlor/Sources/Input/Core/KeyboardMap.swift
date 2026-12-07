// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Keys by their USB HID usage number, which is what `GCKeyCode` carries. Codes name a position on the board (US labels).
enum KeyNames {
    static let escape = 41

    static let table: [Int: String] = {
        var t: [Int: String] = [:]
        for (i, c) in "ABCDEFGHIJKLMNOPQRSTUVWXYZ".enumerated() { t[4 + i] = String(c) }
        for (i, c) in "1234567890".enumerated() { t[30 + i] = String(c) }
        for (code, name) in [(40, "Return"), (41, "Esc"), (42, "Backspace"), (43, "Tab"), (44, "Space"), (45, "-"), (46, "="), (47, "["), (48, "]"),
                             (49, "\\"), (51, ";"), (52, "'"), (53, "`"), (54, ","), (55, "."), (56, "/"), (57, "Caps Lock"),
                             (73, "Insert"), (74, "Home"), (75, "Page Up"), (76, "Delete"), (77, "End"), (78, "Page Down"),
                             (79, "Right arrow"), (80, "Left arrow"), (81, "Down arrow"), (82, "Up arrow"),
                             (84, "Keypad /"), (85, "Keypad *"), (86, "Keypad -"), (87, "Keypad +"), (88, "Keypad Enter"), (99, "Keypad ."),
                             (224, "Left Control"), (225, "Left Shift"), (226, "Left Option"), (228, "Right Control"), (229, "Right Shift"), (230, "Right Option")] {
            t[code] = name
        }
        for i in 1...9 { t[88 + i] = "Keypad \(i)" }
        t[98] = "Keypad 0"
        for i in 1...12 { t[57 + i] = "F\(i)" }
        return t
    }()

    static func name(_ code: Int) -> String { table[code] ?? "Key \(code)" }

    /// The string names `KeyboardDefaults` uses, as codes.
    static let defaultCodes: [String: Int] = [
        "up": 82, "down": 81, "left": 80, "right": 79,
        "x": 27, "z": 29, "s": 22, "a": 4, "q": 20, "w": 26, "e": 8, "r": 21, "f": 9, "b": 5,
        "return": 40, "rightShift": 229, "leftShift": 225,
        "f4": 61, "f5": 62, "f6": 63, "f7": 64, "tab": 43, "backspace": 42, "escape": 41,
    ]
}

/// Which keys play which button, for up to four players on one keyboard. Hotkeys (F4-F7, Tab, Backspace, B, F, Esc) stay where
/// they are; a key a player uses as a button stops being a hotkey, except Esc, which always opens the menu.
struct KeyboardLayout: Codable, Equatable, Sendable {
    static let players = 4
    /// One entry per player: key code -> RetroPad id.
    var seats: [[Int: Int]]

    init(seats: [[Int: Int]]) {
        self.seats = Array((seats + Array(repeating: [:], count: Self.players)).prefix(Self.players))
    }

    static let standard: KeyboardLayout = {
        var first: [Int: Int] = [:]
        for (name, pad) in KeyboardDefaults.pad { if let c = KeyNames.defaultCodes[name] { first[c] = pad.rawValue } }
        return KeyboardLayout(seats: [first])
    }()

    /// A ready-made layout for a second player on the right of the board: IJKL to move, the keys around them for the buttons.
    static let secondPlayerPreset: [Int: Int] = {
        let keys: [(Int, PadID)] = [(12, .up), (14, .down), (13, .left), (15, .right),
                                    (56, .a), (55, .b), (52, .x), (51, .y), (18, .l), (19, .r),
                                    (47, .start), (48, .select)]
        return Dictionary(uniqueKeysWithValues: keys.map { ($0.0, $0.1.rawValue) })
    }()

    func mask(seat: Int, down: Set<Int>) -> UInt16 {
        guard seats.indices.contains(seat) else { return 0 }
        var m: UInt16 = 0
        for (code, raw) in seats[seat] where down.contains(code) { if let p = PadID(rawValue: raw) { m |= p.bit } }
        return m
    }

    /// Every key somebody plays with.
    var usedKeys: Set<Int> { seats.reduce(into: Set<Int>()) { $0.formUnion($1.keys) } }

    func keys(seat: Int, pad: PadID) -> [Int] {
        guard seats.indices.contains(seat) else { return [] }
        return seats[seat].filter { $0.value == pad.rawValue }.keys.sorted()
    }

    /// Hotkey keys that still work as hotkeys under this layout.
    func hotkeys() -> [Int: HotkeyAction] {
        let used = usedKeys
        var out: [Int: HotkeyAction] = [:]
        for (name, action) in KeyboardDefaults.hotkeys {
            guard let code = KeyNames.defaultCodes[name], code == KeyNames.escape || !used.contains(code) else { continue }
            out[code] = action
        }
        return out
    }

    /// Give `pad` (for this player) the key just pressed. One key does one thing for one player: it leaves wherever it was.
    /// Replaces the keys this button had. Esc cannot be taken. Returns false when refused.
    @discardableResult
    mutating func assign(key: Int, to pad: PadID, seat: Int) -> Bool {
        guard seats.indices.contains(seat), key != KeyNames.escape else { return false }
        for i in seats.indices { seats[i][key] = nil }
        seats[seat] = seats[seat].filter { $0.value != pad.rawValue }
        seats[seat][key] = pad.rawValue
        return true
    }

    mutating func clear(seat: Int) { if seats.indices.contains(seat) { seats[seat] = [:] } }
    /// Fill a seat with a preset, taking its keys away from anyone else.
    mutating func use(_ preset: [Int: Int], seat: Int) {
        guard seats.indices.contains(seat) else { return }
        for i in seats.indices { for k in preset.keys { seats[i][k] = nil } }
        seats[seat] = preset
    }
}
