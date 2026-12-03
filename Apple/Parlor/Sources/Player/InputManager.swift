// SPDX-License-Identifier: AGPL-3.0-or-later
import GameController
import Observation

/// Maps up to 8 physical controllers (plus keyboard and on-screen touch) to libretro ports.
@Observable
final class InputManager: @unchecked Sendable {
    struct PadAnalog { var lx: Int16 = 0, ly: Int16 = 0, rx: Int16 = 0, ry: Int16 = 0 }
    static let maxPorts = 8

    /// Names of connected controllers in port order, for the UI.
    private(set) var controllerNames: [String] = []
    private let lock = NSLock()
    private var touchMask: UInt16 = 0
    private var observers: [NSObjectProtocol] = []

    init() {
        let c = NotificationCenter.default
        let onChange: @Sendable (Notification) -> Void = { [weak self] _ in self?.refresh() }
        observers.append(c.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main, using: onChange))
        observers.append(c.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main, using: onChange))
        GCController.startWirelessControllerDiscovery(completionHandler: nil)
        refresh()
    }

    private func refresh() {
        let pads = GCController.controllers().prefix(Self.maxPorts)
        for (i, p) in pads.enumerated() { p.playerIndex = GCControllerPlayerIndex(rawValue: i) ?? .indexUnset }
        controllerNames = pads.map { $0.vendorName ?? "Controller" }
    }

    func setTouch(button: Int, pressed: Bool) {
        lock.lock()
        if pressed { touchMask |= 1 << UInt16(button) } else { touchMask &= ~(1 << UInt16(button)) }
        lock.unlock()
    }

    /// Current state for a libretro port. Touch and keyboard feed port 0.
    func state(port: Int) -> (mask: UInt16, analog: PadAnalog) {
        var m: UInt16 = 0
        var an = PadAnalog()
        func bit(_ on: Bool, _ id: Int) { if on { m |= 1 << UInt16(id) } }
        let pads = GCController.controllers()
        if port < pads.count, let g = pads[port].extendedGamepad {
            bit(g.buttonB.isPressed, Pad.a)       // Nintendo-style: east button = A
            bit(g.buttonA.isPressed, Pad.b)
            bit(g.buttonY.isPressed, Pad.x)
            bit(g.buttonX.isPressed, Pad.y)
            bit(g.leftShoulder.isPressed, Pad.l)
            bit(g.rightShoulder.isPressed, Pad.r)
            bit(g.leftTrigger.isPressed, Pad.l2)
            bit(g.rightTrigger.isPressed, Pad.r2)
            bit(g.buttonMenu.isPressed, Pad.start)
            bit(g.buttonOptions?.isPressed ?? false, Pad.select)
            bit(g.dpad.up.isPressed, Pad.up); bit(g.dpad.down.isPressed, Pad.down)
            bit(g.dpad.left.isPressed, Pad.left); bit(g.dpad.right.isPressed, Pad.right)
            bit(g.leftThumbstickButton?.isPressed ?? false, Pad.l3)
            bit(g.rightThumbstickButton?.isPressed ?? false, Pad.r3)
            func ax(_ v: Float) -> Int16 { Int16(max(-1, min(1, v)) * 32767) }
            an = PadAnalog(lx: ax(g.leftThumbstick.xAxis.value), ly: ax(-g.leftThumbstick.yAxis.value), rx: ax(g.rightThumbstick.xAxis.value), ry: ax(-g.rightThumbstick.yAxis.value))
            // Digital fallback from the left stick so games without analog still respond.
            bit(g.leftThumbstick.up.value > 0.6, Pad.up); bit(g.leftThumbstick.down.value > 0.6, Pad.down)
            bit(g.leftThumbstick.left.value > 0.6, Pad.left); bit(g.leftThumbstick.right.value > 0.6, Pad.right)
        }
        if port == 0 {
            lock.lock(); m |= touchMask; lock.unlock()
            if let k = GCKeyboard.coalesced?.keyboardInput {
                func key(_ c: GCKeyCode) -> Bool { k.button(forKeyCode: c)?.isPressed ?? false }
                bit(key(.upArrow), Pad.up); bit(key(.downArrow), Pad.down); bit(key(.leftArrow), Pad.left); bit(key(.rightArrow), Pad.right)
                bit(key(.keyX), Pad.a); bit(key(.keyZ), Pad.b); bit(key(.keyS), Pad.x); bit(key(.keyA), Pad.y)
                bit(key(.keyQ), Pad.l); bit(key(.keyW), Pad.r)
                bit(key(.returnOrEnter), Pad.start); bit(key(.rightShift) || key(.leftShift), Pad.select)
            }
        }
        return (m, an)
    }
}
