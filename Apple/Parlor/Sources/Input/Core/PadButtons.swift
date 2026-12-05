// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// libretro RetroPad button ids. Values match `RETRO_DEVICE_ID_JOYPAD_*` and the `Pad` constants in CoreRunner.
enum PadID: Int, Codable, CaseIterable, Sendable {
    case b = 0, y, select, start, up, down, left, right, a, x, l, r, l2, r2, l3, r3

    var bit: UInt16 { 1 << UInt16(rawValue) }
    /// Position-neutral, factual labels (RetroPad naming).
    var title: String {
        switch self {
        case .b: "B"; case .y: "Y"; case .a: "A"; case .x: "X"
        case .select: "Select"; case .start: "Start"
        case .up: "Up"; case .down: "Down"; case .left: "Left"; case .right: "Right"
        case .l: "L"; case .r: "R"; case .l2: "L2"; case .r2: "R2"; case .l3: "L3"; case .r3: "R3"
        }
    }
}

/// Things a touch control or hotkey can trigger besides a pad button.
enum HotkeyAction: String, Codable, CaseIterable, Sendable {
    case menu, saveState, loadState, nextSlot, previousSlot, fastForward, fastForwardToggle, rewind, jumpBack
    case toggleRecording, saveReplay, screenshot

    var title: String {
        switch self {
        case .menu: "Open menu"
        case .saveState: "Save state"
        case .loadState: "Load state"
        case .nextSlot: "Next slot"
        case .previousSlot: "Previous slot"
        case .fastForward: "Fast-forward (hold)"
        case .fastForwardToggle: "Fast-forward (toggle)"
        case .rewind: "Rewind (hold)"
        case .jumpBack: "Back 10 / 30 / 60 s (Settings)"
        case .toggleRecording: "Start / stop recording"
        case .saveReplay: "Save instant replay"
        case .screenshot: "Clean screenshot"
        }
    }
    /// Hold actions are active while the chord is down; the rest fire once on press.
    var isHold: Bool { self == .fastForward || self == .rewind }
}

/// A named input in a skin: a RetroPad button or a hotkey action.
enum SkinInput: Hashable, Sendable, Codable {
    case pad(PadID)
    case action(HotkeyAction)

    static let names: [String: SkinInput] = {
        var d: [String: SkinInput] = [:]
        for p in PadID.allCases { d[p.title.lowercased()] = .pad(p) }
        for a in HotkeyAction.allCases { d[a.rawValue.lowercased()] = .action(a) }
        d["quicksave"] = .action(.saveState); d["quickload"] = .action(.loadState)
        d["togglefastforward"] = .action(.fastForwardToggle)
        return d
    }()

    init?(name: String) {
        guard let v = Self.names[name.lowercased()] else { return nil }
        self = v
    }
    var name: String {
        switch self { case .pad(let p): p.title.lowercased(); case .action(let a): a.rawValue }
    }
    init(from decoder: Decoder) throws {
        let s = try decoder.singleValueContainer().decode(String.self)
        guard let v = SkinInput(name: s) else { throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unknown input \(s)")) }
        self = v
    }
    func encode(to encoder: Encoder) throws { var c = encoder.singleValueContainer(); try c.encode(name) }
}
