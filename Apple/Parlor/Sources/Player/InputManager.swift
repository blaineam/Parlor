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

    /// False where the keyboard reaches the game some other way (Flash: the web view receives the keys itself).
    @ObservationIgnored var includesKeyboard = true

    private let lock = NSLock()
    private var touchMask: UInt16 = 0
    private var touchAnalog = PadAnalog()
    private var touchActions: Set<HotkeyAction> = []
    private var held: [Int: Set<HotkeyAction>] = [:]

    /// True while a fast-forward hotkey is held (touch toggle lives in PlayerSession.fastForward).
    var fastForwardHeld: Bool { isHeld(.fastForward) }
    /// True while a rewind hotkey is held: a controller chord, the keyboard key or a touch-skin button.
    var rewindHeld: Bool { isHeld(.rewind) }
    private func isHeld(_ a: HotkeyAction) -> Bool { lock.lock(); defer { lock.unlock() }; return touchActions.contains(a) || held.values.contains { $0.contains(a) } }

    // MARK: pointer (touch-screen systems: a finger on iPhone/iPad, the mouse on Mac)

    private struct Pointer { var x = 0.0, y = 0.0, down = true, delivered = false }
    private var pointer: Pointer?

    /// A finger or mouse button is down at (`x`, `y`), 0...1 across the core's whole video frame.
    func pointerDown(x: Double, y: Double) {
        lock.lock()
        let wasDown = pointer?.down == true
        pointer = Pointer(x: x, y: y, down: true, delivered: wasDown ? (pointer?.delivered ?? false) : false)
        lock.unlock()
    }
    func pointerUp() { lock.lock(); pointer?.down = false; lock.unlock() }

    /// What to tell the core this frame, nil when no finger/mouse is involved. A tap shorter than one frame still
    /// reports one pressed frame, then one released frame.
    func pointerSnapshot() -> (x: Double, y: Double, pressed: Bool)? {
        lock.lock(); defer { lock.unlock() }
        guard var p = pointer else { return nil }
        if p.down { p.delivered = true; pointer = p; return (p.x, p.y, true) }
        if !p.delivered { p.delivered = true; pointer = p; return (p.x, p.y, true) }
        pointer = nil
        return (p.x, p.y, false)
    }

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
        let p = ControllerHub.shared.poll(port: port, system: systemID, game: gameID, keyboard: includesKeyboard)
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
