// SPDX-License-Identifier: AGPL-3.0-or-later
import GameController

/// The system's own name and SF Symbol for a button on a particular controller. Both follow the pad's family and any remapping the
/// player made in system settings, so Parlor never has to guess what is printed on a button.
struct ButtonLabel: Equatable, Sendable {
    var name: String
    var symbol: String?

    /// Maker logos are not used as icons.
    static func usable(symbol: String?) -> String? { symbol.flatMap { $0.contains("logo") ? nil : $0 } }
}

/// The inputs of one controller, looked up once when it connects.
struct ControllerElements {
    var buttons: [PhysicalButton: GCControllerButtonInput] = [:]
    var leftStick: GCControllerDirectionPad?
    var rightStick: GCControllerDirectionPad?
    var isExtended = false

    var available: Set<PhysicalButton> {
        var s = Set(buttons.keys)
        if leftStick != nil { s.formUnion([.stickUp, .stickDown, .stickLeft, .stickRight]) }
        return s
    }

    static func isRemote(_ c: GCController) -> Bool {
        [GCProductCategorySiriRemote1stGen, GCProductCategorySiriRemote2ndGen, GCProductCategoryControlCenterRemote,
         GCProductCategoryUniversalElectronicsRemote, GCProductCategoryCoalescedRemote].contains(c.productCategory)
    }

    /// nil for something Parlor cannot play with (a remote, or fewer than a D-pad and two face buttons).
    init?(_ c: GCController) {
        let profile = c.physicalInputProfile
        func extra(_ b: PhysicalButton, _ names: [String]) {
            for n in names {
                // Some pads give the same element two names (Share is the Options button on some): the first meaning keeps it.
                if let e = profile.buttons[n], !buttons.values.contains(where: { $0 === e }) { buttons[b] = e; return }
            }
        }
        if let g = c.extendedGamepad {
            isExtended = true
            buttons = [.south: g.buttonA, .east: g.buttonB, .west: g.buttonX, .north: g.buttonY,
                       .l1: g.leftShoulder, .r1: g.rightShoulder, .l2: g.leftTrigger, .r2: g.rightTrigger,
                       .dpadUp: g.dpad.up, .dpadDown: g.dpad.down, .dpadLeft: g.dpad.left, .dpadRight: g.dpad.right,
                       .start: g.buttonMenu]
            buttons[.l3] = g.leftThumbstickButton
            buttons[.r3] = g.rightThumbstickButton
            buttons[.select] = g.buttonOptions
            buttons[.home] = g.buttonHome
            leftStick = g.leftThumbstick
            rightStick = g.rightThumbstick
        } else {
            let dpad = profile.dpads[GCInputDirectionPad] ?? c.microGamepad?.dpad
            let faces: [(PhysicalButton, String)] = [(.south, GCInputButtonA), (.east, GCInputButtonB), (.west, GCInputButtonX), (.north, GCInputButtonY)]
            for (b, n) in faces { buttons[b] = profile.buttons[n] }
            guard ControllerRoster.playsReduced(hasDpad: dpad != nil, faceButtons: buttons.count, isRemote: Self.isRemote(c)), let dpad else { return nil }
            buttons[.dpadUp] = dpad.up; buttons[.dpadDown] = dpad.down; buttons[.dpadLeft] = dpad.left; buttons[.dpadRight] = dpad.right
            buttons[.l1] = profile.buttons[GCInputLeftShoulder]
            buttons[.r1] = profile.buttons[GCInputRightShoulder]
            buttons[.start] = profile.buttons[GCInputButtonMenu] ?? c.microGamepad?.buttonMenu
            buttons[.select] = profile.buttons[GCInputButtonOptions]
            buttons[.home] = profile.buttons[GCInputButtonHome]
            leftStick = profile.dpads[GCInputLeftThumbstick]
        }
        var back: [[String]] = [[GCInputXboxPaddleOne], [GCInputXboxPaddleTwo], [GCInputXboxPaddleThree], [GCInputXboxPaddleFour]]
        if #available(iOS 17.4, macOS 14.4, tvOS 17.4, *) {
            back[0].append(GCButtonElementName.backLeftButton(position: 0).rawValue)
            back[1].append(GCButtonElementName.backRightButton(position: 0).rawValue)
            back[2].append(GCButtonElementName.backLeftButton(position: 1).rawValue)
            back[3].append(GCButtonElementName.backRightButton(position: 1).rawValue)
        }
        for (b, names) in zip([PhysicalButton.paddle1, .paddle2, .paddle3, .paddle4], back) { extra(b, names) }
        extra(.share, [GCInputButtonShare])
        extra(.touchpad, [GCInputDualShockTouchpadButton])
    }

    func pressed(tuning: PadTuning) -> Set<PhysicalButton> {
        var s = Set<PhysicalButton>()
        for (b, e) in buttons {
            let on = b == .l2 || b == .r2 ? tuning.trigger(value: e.value, systemPressed: e.isPressed) : e.isPressed
            if on { s.insert(b) }
        }
        if let l = leftStick {
            if l.up.value > 0.6 { s.insert(.stickUp) }
            if l.down.value > 0.6 { s.insert(.stickDown) }
            if l.left.value > 0.6 { s.insert(.stickLeft) }
            if l.right.value > 0.6 { s.insert(.stickRight) }
        }
        return s
    }

    var labels: [PhysicalButton: ButtonLabel] {
        var out: [PhysicalButton: ButtonLabel] = [:]
        for (b, e) in buttons {
            // Directions read better with Parlor's short names than the system's long ones.
            if [.dpadUp, .dpadDown, .dpadLeft, .dpadRight].contains(b) { continue }
            out[b] = ButtonLabel(name: e.localizedName ?? b.title, symbol: ButtonLabel.usable(symbol: e.sfSymbolsName))
        }
        return out
    }
}
