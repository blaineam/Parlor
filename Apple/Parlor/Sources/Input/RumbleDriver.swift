// SPDX-License-Identifier: AGPL-3.0-or-later
import CoreHaptics
import GameController

/// Turns the core's motor requests into CoreHaptics: on the player's controller when it has haptics, or on the iPhone itself
/// when playing by touch. All work happens on its own queue so the emulation thread never waits for the haptics server.
final class RumbleDriver: @unchecked Sendable {
    static let shared = RumbleDriver()

    /// One CoreHaptics engine playing an endless buzz whose intensity follows the core.
    private final class Motor {
        private let engine: CHHapticEngine
        private var player: CHHapticAdvancedPatternPlayer?
        private(set) var dead = false

        init?(engine: CHHapticEngine?) {
            guard let engine else { return nil }
            self.engine = engine
            engine.playsHapticsOnly = true
            let drop: () -> Void = { [weak self] in RumbleDriver.shared.queue.async { self?.player = nil } }
            engine.resetHandler = drop
            engine.stoppedHandler = { _ in drop() }
        }

        func set(_ intensity: Float) {
            guard intensity > 0 else { stop(); return }
            do {
                if player == nil {
                    try engine.start()
                    let buzz = CHHapticEvent(eventType: .hapticContinuous,
                                             parameters: [CHHapticEventParameter(parameterID: .hapticIntensity, value: 1), CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.4)],
                                             relativeTime: 0, duration: 10)
                    let p = try engine.makeAdvancedPlayer(with: CHHapticPattern(events: [buzz], parameters: []))
                    p.loopEnabled = true
                    try p.start(atTime: CHHapticTimeImmediate)
                    player = p
                }
                try player?.sendParameters([CHHapticDynamicParameter(parameterID: .hapticIntensityControl, value: intensity, relativeTime: 0)], atTime: CHHapticTimeImmediate)
            } catch { player = nil; dead = true }
        }

        func stop() { try? player?.stop(atTime: CHHapticTimeImmediate); player = nil }
        deinit { try? player?.stop(atTime: CHHapticTimeImmediate); engine.stop() }
    }

    private struct Rig {
        var left: Motor?
        var right: Motor?
        var single: Motor?
        var dead: Bool { [left, right, single].contains { $0?.dead == true } }
        func stop() { left?.stop(); right?.stop(); single?.stop() }
        func play(strong: UInt16, weak: UInt16, strength: Double) {
            if let left, let right {
                let m = RumbleMix.twoMotors(strong: strong, weak: weak, strength: strength)
                left.set(m.left); right.set(m.right)
            } else {
                single?.set(RumbleMix.oneMotor(strong: strong, weak: weak, strength: strength))
            }
        }
    }

    fileprivate let queue = DispatchQueue(label: "parlor.rumble", qos: .userInteractive)
    private var rigs: [ObjectIdentifier: Rig] = [:]
    private var phone: Motor?

    static var deviceCanRumble: Bool {
        #if os(iOS)
        CHHapticEngine.capabilitiesForHardware().supportsHaptics
        #else
        false
        #endif
    }

    /// `value` is the host's packed strong/weak pair for the player at `port`.
    func set(port: Int, value: UInt32) {
        queue.async { [self] in
            let settings = ControllerHub.shared.rumbleSettings
            let controller = ControllerHub.shared.controller(onPort: port)
            let (strong, weak) = RumbleMix.unpack(value)
            switch RumbleMix.target(port: port, settings: settings, controllerOnPort: controller != nil,
                                    controllerCanRumble: controller?.haptics != nil, deviceCanRumble: Self.deviceCanRumble) {
            case .controller:
                guard let controller else { return }
                rig(controller)?.play(strong: strong, weak: weak, strength: settings.strength)
            case .device:
                playPhone(RumbleMix.oneMotor(strong: strong, weak: weak, strength: settings.strength))
            case .nothing:
                if let controller { rigs[ObjectIdentifier(controller)]?.stop() } else if port == 0 { phone?.stop() }
            }
        }
    }

    /// A short buzz on one controller, so the player can tell which it is and whether it rumbles.
    func test(controller key: String) {
        guard let c = ControllerHub.shared.controller(key: key) else { return }
        let strength = ControllerHub.shared.rumbleSettings.strength
        queue.async { [self] in rig(c)?.play(strong: 0xC000, weak: 0x8000, strength: strength) }
        queue.asyncAfter(deadline: .now() + 0.4) { [self] in rigs[ObjectIdentifier(c)]?.stop() }
    }

    func stopAll() {
        queue.async { [self] in
            for r in rigs.values { r.stop() }
            phone?.stop()
        }
    }

    /// A controller went away: drop every engine and build the survivors' again when they are next needed.
    func forgetControllers() { queue.async { [self] in rigs = [:] } }

    private func rig(_ c: GCController) -> Rig? {
        let id = ObjectIdentifier(c)
        if let r = rigs[id], !r.dead { return r }
        guard let h = c.haptics else { return nil }
        var r = Rig()
        if h.supportedLocalities.contains(.leftHandle), h.supportedLocalities.contains(.rightHandle) {
            r.left = Motor(engine: h.createEngine(withLocality: .leftHandle))
            r.right = Motor(engine: h.createEngine(withLocality: .rightHandle))
        }
        if r.left == nil || r.right == nil { r.single = Motor(engine: h.createEngine(withLocality: .default)) }
        rigs[id] = r
        return r
    }

    private func playPhone(_ intensity: Float) {
        #if os(iOS)
        if phone?.dead == true { phone = nil }
        if phone == nil { guard intensity > 0 else { return }; phone = Motor(engine: try? CHHapticEngine()) }
        phone?.set(intensity)
        #endif
    }
}
