// SPDX-License-Identifier: AGPL-3.0-or-later
import GameController
import Observation

/// Maps up to 8 physical controllers (plus keyboard and on-screen touch) to libretro ports.
/// Controller discovery, port assignment, remapping and hotkeys live in `ControllerHub` (Sources/Input).
@Observable
final class InputManager: @unchecked Sendable {
    struct PadAnalog { var lx: Int16 = 0, ly: Int16 = 0, rx: Int16 = 0, ry: Int16 = 0 }
    static let maxPorts = ControllerHub.maxPorts

    /// Names of connected controllers in port order, for the UI.
    var controllerNames: [String] { ControllerHub.shared.portNames.compactMap { $0 } }

    /// Which system and game bindings resolve for. Set by the session.
    @ObservationIgnored var systemID: String?
    @ObservationIgnored var gameID: String?
    /// Called on the main queue when a hotkey fires (save, load, menu, ...).
    @ObservationIgnored var onHotkey: ((HotkeyAction) -> Void)?

    private let lock = NSLock()
    private var touchMask: UInt16 = 0
    private var touchAnalog = PadAnalog()
    private var touchActions: Set<HotkeyAction> = []
    private var held: [Int: Set<HotkeyAction>] = [:]

    /// True while a fast-forward hotkey is held (touch toggle lives in PlayerSession.fastForward).
    var fastForwardHeld: Bool { lock.lock(); defer { lock.unlock() }; return held.values.contains { $0.contains(.fastForward) } }
    var rewindHeld: Bool { lock.lock(); defer { lock.unlock() }; return held.values.contains { $0.contains(.rewind) } }

    func setTouch(button: Int, pressed: Bool) {
        lock.lock()
        if pressed { touchMask |= 1 << UInt16(button) } else { touchMask &= ~(1 << UInt16(button)) }
        lock.unlock()
    }

    /// Replace the whole touch state (used by the skin overlay) and fire newly pressed touch actions.
    func applyTouch(_ out: TouchOutput) {
        lock.lock()
        touchMask = out.mask
        touchAnalog = PadAnalog(lx: out.lx, ly: out.ly, rx: out.rx, ry: out.ry)
        let new = out.actions.subtracting(touchActions)
        touchActions = out.actions
        lock.unlock()
        for a in new { dispatch(a) }
    }

    private func dispatch(_ a: HotkeyAction) {
        DispatchQueue.main.async { [weak self] in self?.onHotkey?(a) }
    }

    /// Current state for a libretro port. Touch feeds port 0 alongside any controller or keyboard there.
    func state(port: Int) -> (mask: UInt16, analog: PadAnalog) {
        let p = ControllerHub.shared.poll(port: port, system: systemID, game: gameID)
        var m = p.mask
        var an = PadAnalog(lx: p.lx, ly: p.ly, rx: p.rx, ry: p.ry)
        lock.lock()
        held[port] = p.held
        if port == 0 {
            m |= touchMask
            if touchAnalog.lx != 0 || touchAnalog.ly != 0 { an.lx = touchAnalog.lx; an.ly = touchAnalog.ly }
            if touchAnalog.rx != 0 || touchAnalog.ry != 0 { an.rx = touchAnalog.rx; an.ry = touchAnalog.ry }
        }
        lock.unlock()
        for a in p.fired { dispatch(a) }
        return (m, an)
    }
}
