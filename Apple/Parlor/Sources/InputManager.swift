// SPDX-License-Identifier: AGPL-3.0-or-later
import GameController

/// Collects GameController pads (hardware, up to 8) and on-screen touch input into one libretro
/// joypad bitmask per port.
final class InputManager: @unchecked Sendable {
    private let lock = NSLock()
    private var touchMask: UInt16 = 0
    private var observers: [NSObjectProtocol] = []

    init() {
        GCController.shouldMonitorBackgroundEvents = true
        let c = NotificationCenter.default
        observers.append(c.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { n in
            if let pad = n.object as? GCController { print("PARLOR controller connected: \(pad.vendorName ?? "?")") }
        })
    }

    func setTouch(button: Int, pressed: Bool) {
        lock.lock()
        if pressed { touchMask |= (1 << UInt16(button)) } else { touchMask &= ~(1 << UInt16(button)) }
        lock.unlock()
    }

    /// libretro port -> bitmask. Port 0 also ORs in touch input.
    func mask(port: Int) -> UInt16 {
        var m: UInt16 = 0
        let pads = GCController.controllers()
        if port < pads.count, let g = pads[port].extendedGamepad {
            func b(_ pressed: Bool, _ id: Int32) { if pressed { m |= 1 << UInt16(id) } }
            b(g.buttonB.isPressed, RETRO_DEVICE_ID_JOYPAD_A)   // Nintendo layout: right button = A
            b(g.buttonA.isPressed, RETRO_DEVICE_ID_JOYPAD_B)
            b(g.buttonY.isPressed, RETRO_DEVICE_ID_JOYPAD_X)
            b(g.buttonX.isPressed, RETRO_DEVICE_ID_JOYPAD_Y)
            b(g.leftShoulder.isPressed, RETRO_DEVICE_ID_JOYPAD_L)
            b(g.rightShoulder.isPressed, RETRO_DEVICE_ID_JOYPAD_R)
            b(g.buttonMenu.isPressed, RETRO_DEVICE_ID_JOYPAD_START)
            b(g.buttonOptions?.isPressed ?? false, RETRO_DEVICE_ID_JOYPAD_SELECT)
            b(g.dpad.up.isPressed, RETRO_DEVICE_ID_JOYPAD_UP)
            b(g.dpad.down.isPressed, RETRO_DEVICE_ID_JOYPAD_DOWN)
            b(g.dpad.left.isPressed, RETRO_DEVICE_ID_JOYPAD_LEFT)
            b(g.dpad.right.isPressed, RETRO_DEVICE_ID_JOYPAD_RIGHT)
        }
        if port == 0 { lock.lock(); m |= touchMask; lock.unlock() }
        return m
    }
}
