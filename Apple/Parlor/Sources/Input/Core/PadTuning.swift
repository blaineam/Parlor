// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Stick and trigger feel, per controller model. Pure maths, tested in Tests/Logic/ControllerSupportTests.swift.
struct PadTuning: Codable, Equatable, Sendable {
    /// Radial dead zone of both sticks, as a fraction of full travel.
    var stickDeadZone: Double = 0.1
    /// How far a trigger travels before it counts as L2/R2. 0 = leave it to the system.
    var triggerPoint: Double = 0

    static let standard = PadTuning()
    static let deadZoneRange: ClosedRange<Double> = 0...0.4
    static let triggerRange: ClosedRange<Double> = 0...0.9

    /// Radial dead zone with the remaining travel stretched back to full, so small movements start from zero.
    func stick(x: Float, y: Float) -> (x: Float, y: Float) {
        let dz = Float(min(Self.deadZoneRange.upperBound, max(0, stickDeadZone)))
        let m = (x * x + y * y).squareRoot()
        guard m > dz, m > 0 else { return (0, 0) }
        let k = min(1, (m - dz) / (1 - dz)) / m
        // Never push an axis past where the hardware already had it at full deflection.
        return (max(-1, min(1, x * k)), max(-1, min(1, y * k)))
    }

    /// Whether a trigger counts as pressed.
    func trigger(value: Float, systemPressed: Bool) -> Bool {
        triggerPoint <= 0 ? systemPressed : value >= Float(min(Self.triggerRange.upperBound, triggerPoint))
    }
}

/// Saved tunings for every model, as one value so the emulation thread can keep a copy in memory.
struct PadTunings: Codable, Equatable, Sendable {
    var models: [String: PadTuning] = [:]
    func tuning(model: String) -> PadTuning { models[model] ?? .standard }
    mutating func set(_ t: PadTuning, model: String) { models[model] = t == .standard ? nil : t }
}
