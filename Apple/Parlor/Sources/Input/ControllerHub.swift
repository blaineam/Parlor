// SPDX-License-Identifier: AGPL-3.0-or-later
import GameController
import Observation

/// Owns every connected game controller (up to 8), their port assignment, bindings and hotkey engines.
/// The Siri Remote is never a numbered player. On Apple TV it stands in for player 1 only while no game controller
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
        var pads: PadCapabilities
        /// Every input this controller reports.
        var available: Set<PhysicalButton> = PhysicalButton.basic
        var labels: [PhysicalButton: ButtonLabel] = [:]
        /// False for small pads (a D-pad and a few buttons).
        var isExtended = true
        var canRumble = false
        var batteryText: String?
        var batterySymbol: String?

        func label(_ b: PhysicalButton) -> ButtonLabel { labels[b] ?? ButtonLabel(name: b.title) }
    }

    private struct Pad {
        let controller: GCController
        let model: String
        let elements: ControllerElements
    }

    /// Controllers in discovery order, for UI.
    private(set) var controllers: [Info] = []
    /// Port -> controller name (nil when empty), for UI.
    private(set) var portNames: [String?] = Array(repeating: nil, count: maxPorts)
    /// Counts controllers that dropped out of a player seat, and which seat the last one had: a running game pauses on it.
    private(set) var lostSerial = 0
    private(set) var lostPort = 0

    var hotkeyConfig = HotkeyConfig.standard { didSet { lock.lock(); engines = [:]; lock.unlock(); save(hotkeyConfig, Self.hotkeyKey) } }
    var keyboard = KeyboardLayout.standard { didSet { lock.lock(); liveKeyboard = keyboard; lock.unlock(); save(keyboard, Self.keyboardKey) } }
    var tunings = PadTunings() { didSet { lock.lock(); liveTunings = tunings; lock.unlock(); save(tunings, Self.tuningKey) } }
    var rumble = RumbleSettings() { didSet { lock.lock(); liveRumble = rumble; lock.unlock(); save(rumble, Self.rumbleKey) } }
    var padKinds = PadKindChoices() { didSet { save(padKinds, Self.padKindKey) } }

    @ObservationIgnored let bindings = BindingStore(store: DefaultsStore())
    @ObservationIgnored private let lock = NSLock()
    @ObservationIgnored private var assigner = PortAssigner()
    @ObservationIgnored private var byKey: [String: Pad] = [:]
    @ObservationIgnored private var keyByController: [ObjectIdentifier: String] = [:]
    @ObservationIgnored private var engines: [String: HotkeyEngine] = [:]
    @ObservationIgnored private var keyboardDown: Set<Int> = []
    /// Copies the emulation thread reads under the lock.
    @ObservationIgnored private var liveKeyboard = KeyboardLayout.standard
    @ObservationIgnored private var liveTunings = PadTunings()
    @ObservationIgnored private var liveRumble = RumbleSettings()
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    private static let assignKey = "controllers.assigner"
    private static let hotkeyKey = "controllers.hotkeys"
    private static let keyboardKey = "controllers.keyboard"
    private static let tuningKey = "controllers.tuning"
    private static let rumbleKey = "controllers.rumble"
    private static let padKindKey = "controllers.padKind"

    init() {
        if let a: PortAssigner = Self.load(Self.assignKey) {
            // Only remembered preferences survive a launch; slots are rebuilt from what is connected.
            assigner = PortAssigner()
            for (k, v) in a.preferredPairs { assigner.setPreferred(k, v) }
        }
        if var h: HotkeyConfig = Self.load(Self.hotkeyKey) {
            h.addNewDefaultChords()
            hotkeyConfig = h
        }
        if let k: KeyboardLayout = Self.load(Self.keyboardKey) { keyboard = k; liveKeyboard = k }
        if let t: PadTunings = Self.load(Self.tuningKey) { tunings = t; liveTunings = t }
        if let r: RumbleSettings = Self.load(Self.rumbleKey) { rumble = r; liveRumble = r }
        if let p: PadKindChoices = Self.load(Self.padKindKey) { padKinds = p }
        let c = NotificationCenter.default
        let onChange: @Sendable (Notification) -> Void = { [weak self] _ in self?.refresh() }
        observers.append(c.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main, using: onChange))
        observers.append(c.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main, using: onChange))
        GCController.startWirelessControllerDiscovery(completionHandler: nil)
        refresh()
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    private static func load<T: Decodable>(_ key: String) -> T? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
    private func save<T: Encodable>(_ value: T, _ key: String) {
        if let d = try? JSONEncoder().encode(value) { UserDefaults.standard.set(d, forKey: key) }
    }

    // MARK: Connection and assignment

    private static func model(of c: GCController) -> String { c.vendorName ?? c.productCategory }

    func refresh() {
        let found: [(GCController, ControllerElements)] = GCController.controllers().compactMap { c in ControllerElements(c).map { (c, $0) } }
        #if os(tvOS)
        let micro = GCController.controllers().first { ControllerElements.isRemote($0) && $0.microGamepad != nil }?.microGamepad
        micro?.reportsAbsoluteDpadValues = false
        micro?.allowsRotation = true
        #endif
        lock.lock()
        #if os(tvOS)
        remoteMicro = micro
        #endif
        keyByController = ControllerRoster.keys(previous: keyByController, current: found.map { (ObjectIdentifier($0.0), Self.model(of: $0.0)) })
        let keyed: [(String, Pad)] = found.compactMap { c, e in
            keyByController[ObjectIdentifier(c)].map { ($0, Pad(controller: c, model: Self.model(of: c), elements: e)) }
        }
        let gone = Set(byKey.keys).subtracting(keyed.map(\.0))
        var lost: Int?
        for k in gone { if let s = assigner.slot(of: k) { lost = s }; assigner.disconnect(k); engines[k] = nil }
        byKey = Dictionary(uniqueKeysWithValues: keyed)
        for (k, _) in keyed { assigner.connect(k) }
        let snapshot = assigner
        lock.unlock()
        publish(keyed: keyed, assigner: snapshot)
        if let lost {
            RumbleDriver.shared.forgetControllers()
            lostPort = lost
            lostSerial += 1
        }
    }

    #if os(tvOS)
    @ObservationIgnored private var remoteMicro: GCMicroGamepad?
    private var gameControllerCount: Int { lock.lock(); defer { lock.unlock() }; return byKey.count }
    #endif

    private func publish(keyed: [(String, Pad)], assigner a: PortAssigner) {
        for (k, p) in keyed { if let s = a.slot(of: k) { p.controller.playerIndex = GCControllerPlayerIndex(rawValue: s) ?? .indexUnset } }
        controllers = keyed.map { info(key: $0.0, pad: $0.1, port: a.slot(of: $0.0)) }
        portNames = (0..<Self.maxPorts).map { i in a.slots[i].flatMap { k in keyed.first { $0.0 == k }.map { $0.1.controller.vendorName ?? "Controller" } } }
        save(a, Self.assignKey)
    }

    private func info(key: String, pad: Pad, port: Int?) -> Info {
        let e = pad.elements
        let pads: PadCapabilities = e.isExtended
            ? .extended(hasSelect: e.buttons[.select] != nil, hasStickClicks: e.buttons[.l3] != nil && e.buttons[.r3] != nil)
            : .reduced(available: e.available, map: .base(available: e.available), leftStick: e.leftStick != nil, rightStick: false)
        var i = Info(key: key, name: pad.controller.vendorName ?? "Controller", model: pad.model, port: port, pads: pads)
        i.available = e.available
        i.labels = e.labels
        i.isExtended = e.isExtended
        i.canRumble = pad.controller.haptics != nil
        if let b = pad.controller.battery {
            i.batteryText = BatteryText.text(level: b.batteryLevel, charging: b.batteryState == .charging, full: b.batteryState == .full, unknown: b.batteryState == .unknown)
            if i.batteryText != nil { i.batterySymbol = BatteryText.symbol(level: b.batteryLevel, charging: b.batteryState == .charging) }
        }
        return i
    }

    /// Battery levels change without a notification: the Controllers screen asks again while it is open.
    func refreshDetails() {
        lock.lock(); let keyed = byKey.map { ($0.key, $0.value) }; let a = assigner; lock.unlock()
        let fresh = keyed.sorted { $0.0 < $1.0 }.map { info(key: $0.0, pad: $0.1, port: a.slot(of: $0.0)) }
        let order = controllers.map(\.key)
        let sorted = fresh.sorted { (order.firstIndex(of: $0.key) ?? 0) < (order.firstIndex(of: $1.key) ?? 0) }
        if sorted != controllers { controllers = sorted }
    }

    /// Move a controller to a port (swapping with its current occupant).
    func assign(controller key: String, toPort port: Int) {
        lock.lock(); assigner.assign(key, to: port); let a = assigner; let keyed = byKey.map { ($0.key, $0.value) }; lock.unlock()
        RumbleDriver.shared.stopAll()
        publish(keyed: keyed.sorted { $0.0 < $1.0 }, assigner: a)
    }

    /// What the controller on port 0 (the player touch controls stand in for) can send; nil with none connected.
    var primaryPad: PadCapabilities? { controllers.first { $0.port == 0 }?.pads }
    /// The controller whose button names the shared screens use: player 1's.
    var primaryInfo: Info? { controllers.first { $0.port == 0 } ?? controllers.first }

    var hasController: Bool { lock.lock(); defer { lock.unlock() }; return !byKey.isEmpty }

    func controller(onPort port: Int) -> GCController? {
        lock.lock(); defer { lock.unlock() }
        guard assigner.slots.indices.contains(port), let k = assigner.slots[port] else { return nil }
        return byKey[k]?.controller
    }
    func controller(key: String) -> GCController? { lock.lock(); defer { lock.unlock() }; return byKey[key]?.controller }
    var rumbleSettings: RumbleSettings { lock.lock(); defer { lock.unlock() }; return liveRumble }

    /// What is held on one controller right now (the "press the button you want" screen).
    func pressedButtons(key: String) -> Set<PhysicalButton> {
        lock.lock(); let pad = byKey[key]; let t = pad.map { liveTunings.tuning(model: $0.model) }; lock.unlock()
        guard let pad, let t else { return [] }
        return pad.elements.pressed(tuning: t)
    }

    /// True on Apple TV while the Siri Remote is playing for player 1 (no game controller paired). Drives the hints in the pause menu.
    var remoteActsAsController: Bool {
        #if os(tvOS)
        return RemotePad.isActive(remotePresent: true, gameControllers: controllers.count)
        #else
        return false
        #endif
    }

    // MARK: System gestures

    /// The Share / Capture button belongs to the system (screenshots, recording) unless this game gives it something to do.
    func claimSystemButtons(system: String?, game: String?) {
        lock.lock(); let pads = Array(byKey.values); lock.unlock()
        for p in pads {
            guard let share = p.elements.buttons[.share] else { continue }
            let used = bindings.resolve(model: p.model, system: system, game: game).pad(for: .share) != nil
                || hotkeyConfig.action(for: .share) != nil || hotkeyConfig.modifier == .share
            share.preferredSystemGestureState = used ? .disabled : .enabled
        }
    }
    func releaseSystemButtons() {
        lock.lock(); let pads = Array(byKey.values); lock.unlock()
        for p in pads { p.elements.buttons[.share]?.preferredSystemGestureState = .enabled }
    }

    // MARK: Polling (called from the emulation thread)

    struct Poll {
        var mask: UInt16 = 0
        var lx: Int16 = 0, ly: Int16 = 0, rx: Int16 = 0, ry: Int16 = 0
        var fired: [HotkeyAction] = []
        var held: Set<HotkeyAction> = []
    }

    func poll(port: Int, system: String?, game: String?, keyboard: Bool = true) -> Poll {
        lock.lock()
        let key = assigner.slots.indices.contains(port) ? assigner.slots[port] : nil
        let pad = key.flatMap { byKey[$0] }
        var engine = key.flatMap { engines[$0] } ?? HotkeyEngine(config: hotkeyConfig)
        let tuning = pad.map { liveTunings.tuning(model: $0.model) } ?? .standard
        lock.unlock()
        var out = Poll()
        if let key, let pad {
            let e = pad.elements
            let pressed = e.pressed(tuning: tuning)
            let h = engine.evaluate(pressed: pressed)
            out.fired = h.fired; out.held = h.held
            out.mask = bindings.resolve(model: pad.model, system: system, game: game, available: e.available).mask(pressed: pressed.subtracting(h.suppressed))
            func ax(_ v: Float) -> Int16 { Int16(max(-1, min(1, v)) * 32767) }
            if let s = e.leftStick { let v = tuning.stick(x: s.xAxis.value, y: s.yAxis.value); out.lx = ax(v.x); out.ly = ax(-v.y) }
            if let s = e.rightStick { let v = tuning.stick(x: s.xAxis.value, y: s.yAxis.value); out.rx = ax(v.x); out.ry = ax(-v.y) }
            lock.lock(); engines[key] = engine; lock.unlock()
        }
        if keyboard, port < KeyboardLayout.players { mergeKeyboard(port: port, into: &out) }
        #if os(tvOS)
        if port == 0, key == nil, RemotePad.isActive(remotePresent: true, gameControllers: gameControllerCount) { out.mask |= RemoteInput.shared.mask(micro: remoteMicro) }
        #endif
        return out
    }

    // MARK: Keyboard (macOS, iPad): up to four players, plus hotkeys

    private func mergeKeyboard(port: Int, into out: inout Poll) {
        lock.lock(); let layout = liveKeyboard; lock.unlock()
        if port > 0 && layout.seats[port].isEmpty { return }
        guard let k = GCKeyboard.coalesced?.keyboardInput else { return }
        let hotkeys = port == 0 ? layout.hotkeys() : [:]
        var down = Set<Int>()
        for code in Set(layout.seats[port].keys).union(hotkeys.keys) where k.button(forKeyCode: GCKeyCode(rawValue: code))?.isPressed == true { down.insert(code) }
        out.mask |= layout.mask(seat: port, down: down)
        guard port == 0 else { return }
        lock.lock(); let prev = keyboardDown; keyboardDown = down; lock.unlock()
        for code in down {
            guard let a = hotkeys[code] else { continue }
            if a.isHold { out.held.insert(a) }
            if !prev.contains(code) { out.fired.append(a) }
        }
    }
}

extension PortAssigner {
    var preferredPairs: [(String, Int)] { preferred.map { ($0.key, $0.value) } }
}
