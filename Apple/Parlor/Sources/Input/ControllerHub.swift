// SPDX-License-Identifier: AGPL-3.0-or-later
import GameController
import Observation

/// Owns every connected game controller (up to 8), their port assignment, bindings and hotkey engines.
/// The Siri Remote (micro gamepad) is never a numbered player. On Apple TV it stands in for player 1 only while no game controller
/// is paired (see `RemotePad`); the moment a real controller connects it takes over. Menus use the remote through SwiftUI focus.
@Observable
final class ControllerHub: @unchecked Sendable {
    static let shared = ControllerHub()
    static let maxPorts = PortAssigner.ports

    struct Info: Identifiable, Equatable {
        let key: String
        let name: String
        let model: String
        var port: Int?
        var id: String { key }
        var hasHome: Bool
        var pads = PadCapabilities.extended(hasSelect: true, hasStickClicks: true)
    }

    /// Controllers in discovery order, for UI.
    private(set) var controllers: [Info] = []
    /// Port -> controller name (nil when empty), for UI.
    private(set) var portNames: [String?] = Array(repeating: nil, count: maxPorts)
    var hotkeyConfig = HotkeyConfig.standard { didSet { lock.lock(); engines = [:]; lock.unlock(); saveHotkeys() } }

    @ObservationIgnored let bindings = BindingStore(store: DefaultsStore())
    @ObservationIgnored private let lock = NSLock()
    @ObservationIgnored private var assigner = PortAssigner()
    @ObservationIgnored private var byKey: [String: GCController] = [:]
    @ObservationIgnored private var engines: [String: HotkeyEngine] = [:]
    @ObservationIgnored private var keyboardDown: Set<String> = []
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    private static let assignKey = "controllers.assigner"
    private static let hotkeyKey = "controllers.hotkeys"

    init() {
        if let d = UserDefaults.standard.data(forKey: Self.assignKey), let a = try? JSONDecoder().decode(PortAssigner.self, from: d) {
            // Only remembered preferences survive a launch; slots are rebuilt from what is connected.
            assigner = PortAssigner()
            for (k, v) in a.preferredPairs { assigner.setPreferred(k, v) }
        }
        if let d = UserDefaults.standard.data(forKey: Self.hotkeyKey), var h = try? JSONDecoder().decode(HotkeyConfig.self, from: d) {
            h.addNewDefaultChords()
            hotkeyConfig = h
        }
        let c = NotificationCenter.default
        let onChange: @Sendable (Notification) -> Void = { [weak self] _ in self?.refresh() }
        observers.append(c.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main, using: onChange))
        observers.append(c.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main, using: onChange))
        GCController.startWirelessControllerDiscovery(completionHandler: nil)
        refresh()
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    // MARK: Connection and assignment

    private static func model(of c: GCController) -> String { c.vendorName ?? c.productCategory }

    func refresh() {
        let pads = GCController.controllers().filter { $0.extendedGamepad != nil }   // drops Siri Remote and other micro pads
        var seen: [String: Int] = [:]
        var keyed: [(String, GCController)] = []
        for p in pads {
            let m = Self.model(of: p)
            let n = seen[m, default: 0]; seen[m] = n + 1
            keyed.append(("\(m)#\(n)", p))
        }
        #if os(tvOS)
        let micro = GCController.controllers().first { $0.extendedGamepad == nil }?.microGamepad
        micro?.reportsAbsoluteDpadValues = false
        micro?.allowsRotation = true
        #endif
        lock.lock()
        #if os(tvOS)
        remoteMicro = micro
        #endif
        let gone = Set(byKey.keys).subtracting(keyed.map(\.0))
        for k in gone { assigner.disconnect(k); engines[k] = nil }
        byKey = Dictionary(uniqueKeysWithValues: keyed)
        for (k, _) in keyed { assigner.connect(k) }
        let snapshot = assigner
        lock.unlock()
        publish(keyed: keyed, assigner: snapshot)
    }

    #if os(tvOS)
    @ObservationIgnored private var remoteMicro: GCMicroGamepad?
    private var gameControllerCount: Int { lock.lock(); defer { lock.unlock() }; return byKey.count }
    #endif

    private func publish(keyed: [(String, GCController)], assigner a: PortAssigner) {
        for (k, p) in keyed { if let s = a.slot(of: k) { p.playerIndex = GCControllerPlayerIndex(rawValue: s) ?? .indexUnset } }
        controllers = keyed.map { k, p in
            Info(key: k, name: p.vendorName ?? "Controller", model: Self.model(of: p), port: a.slot(of: k), hasHome: p.extendedGamepad?.buttonHome != nil,
                 pads: .extended(hasSelect: p.extendedGamepad?.buttonOptions != nil,
                                 hasStickClicks: p.extendedGamepad?.leftThumbstickButton != nil && p.extendedGamepad?.rightThumbstickButton != nil))
        }
        portNames = (0..<Self.maxPorts).map { i in a.slots[i].flatMap { k in keyed.first { $0.0 == k }?.1.vendorName ?? "Controller" } }
        if let d = try? JSONEncoder().encode(a) { UserDefaults.standard.set(d, forKey: Self.assignKey) }
    }

    /// Move a controller to a port (swapping with its current occupant).
    func assign(controller key: String, toPort port: Int) {
        lock.lock(); assigner.assign(key, to: port); let a = assigner; let keyed = byKey.map { ($0.key, $0.value) }; lock.unlock()
        publish(keyed: keyed.sorted { $0.0 < $1.0 }, assigner: a)
    }

    /// What the controller on port 0 (the player touch controls stand in for) can send; nil with none connected.
    var primaryPad: PadCapabilities? { controllers.first { $0.port == 0 }?.pads }

    var hasController: Bool { lock.lock(); defer { lock.unlock() }; return !byKey.isEmpty }

    /// True on Apple TV while the Siri Remote is playing for player 1 (no game controller paired). Drives the hints in the pause menu.
    var remoteActsAsController: Bool {
        #if os(tvOS)
        return RemotePad.isActive(remotePresent: true, gameControllers: controllers.count)
        #else
        return false
        #endif
    }

    private func saveHotkeys() { if let d = try? JSONEncoder().encode(hotkeyConfig) { UserDefaults.standard.set(d, forKey: Self.hotkeyKey) } }

    // MARK: Polling (called from the emulation thread)

    struct Poll {
        var mask: UInt16 = 0
        var lx: Int16 = 0, ly: Int16 = 0, rx: Int16 = 0, ry: Int16 = 0
        var fired: [HotkeyAction] = []
        var held: Set<HotkeyAction> = []
    }

    func poll(port: Int, system: String?, game: String?) -> Poll {
        lock.lock()
        let key = assigner.slots.indices.contains(port) ? assigner.slots[port] : nil
        let pad = key.flatMap { byKey[$0] }
        var engine = key.flatMap { engines[$0] } ?? HotkeyEngine(config: hotkeyConfig)
        lock.unlock()
        var out = Poll()
        if let key, let pad, let g = pad.extendedGamepad {
            let model = Self.model(of: pad)
            let pressed = Self.pressed(g)
            let h = engine.evaluate(pressed: pressed)
            out.fired = h.fired; out.held = h.held
            out.mask = bindings.resolve(model: model, system: system, game: game).mask(pressed: pressed.subtracting(h.suppressed))
            func ax(_ v: Float) -> Int16 { Int16(max(-1, min(1, v)) * 32767) }
            out.lx = ax(g.leftThumbstick.xAxis.value); out.ly = ax(-g.leftThumbstick.yAxis.value)
            out.rx = ax(g.rightThumbstick.xAxis.value); out.ry = ax(-g.rightThumbstick.yAxis.value)
            lock.lock(); engines[key] = engine; lock.unlock()
        }
        if port == 0 { mergeKeyboard(into: &out) }
        #if os(tvOS)
        if port == 0, key == nil, RemotePad.isActive(remotePresent: true, gameControllers: gameControllerCount) { out.mask |= RemoteInput.shared.mask(micro: remoteMicro) }
        #endif
        return out
    }

    private static func pressed(_ g: GCExtendedGamepad) -> Set<PhysicalButton> {
        var s = Set<PhysicalButton>()
        func add(_ on: Bool?, _ b: PhysicalButton) { if on == true { s.insert(b) } }
        add(g.buttonA.isPressed, .south); add(g.buttonB.isPressed, .east); add(g.buttonX.isPressed, .west); add(g.buttonY.isPressed, .north)
        add(g.leftShoulder.isPressed, .l1); add(g.rightShoulder.isPressed, .r1)
        add(g.leftTrigger.isPressed, .l2); add(g.rightTrigger.isPressed, .r2)
        add(g.leftThumbstickButton?.isPressed, .l3); add(g.rightThumbstickButton?.isPressed, .r3)
        add(g.dpad.up.isPressed, .dpadUp); add(g.dpad.down.isPressed, .dpadDown); add(g.dpad.left.isPressed, .dpadLeft); add(g.dpad.right.isPressed, .dpadRight)
        add(g.buttonMenu.isPressed, .start); add(g.buttonOptions?.isPressed, .select); add(g.buttonHome?.isPressed, .home)
        add(g.leftThumbstick.up.value > 0.6, .stickUp); add(g.leftThumbstick.down.value > 0.6, .stickDown)
        add(g.leftThumbstick.left.value > 0.6, .stickLeft); add(g.leftThumbstick.right.value > 0.6, .stickRight)
        return s
    }

    // MARK: Keyboard (macOS, iPad): player 1 plus hotkeys

    private static let keyCodes: [String: GCKeyCode] = [
        "up": .upArrow, "down": .downArrow, "left": .leftArrow, "right": .rightArrow,
        "x": .keyX, "z": .keyZ, "s": .keyS, "a": .keyA, "q": .keyQ, "w": .keyW, "e": .keyE, "r": .keyR, "f": .keyF, "b": .keyB,
        "return": .returnOrEnter, "rightShift": .rightShift, "leftShift": .leftShift,
        "f4": .F4, "f5": .F5, "f6": .F6, "f7": .F7, "tab": .tab, "backspace": .deleteOrBackspace, "escape": .escape,
    ]

    private func mergeKeyboard(into out: inout Poll) {
        guard let k = GCKeyboard.coalesced?.keyboardInput else { return }
        var down = Set<String>()
        for (name, code) in Self.keyCodes where k.button(forKeyCode: code)?.isPressed == true { down.insert(name) }
        for n in down { if let p = KeyboardDefaults.pad[n] { out.mask |= p.bit } }
        lock.lock(); let prev = keyboardDown; keyboardDown = down; lock.unlock()
        for n in down {
            guard let a = KeyboardDefaults.hotkeys[n] else { continue }
            if a.isHold { out.held.insert(a) }
            if !prev.contains(n) { out.fired.append(a) }
        }
    }
}

extension PortAssigner {
    var preferredPairs: [(String, Int)] { preferred.map { ($0.key, $0.value) } }
}
