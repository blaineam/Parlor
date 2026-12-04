// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// The Siri Remote as a minimal game controller (Apple TV), used only while no real game controller is paired.
/// Pure mapping, no GameController or UIKit, so the rules are unit-tested (Tests/Logic/RemotePadTests.swift).
///
///   touch surface swipe / clickpad edge click -> D-pad
///   clickpad centre click (Select)            -> RetroPad A
///   Play/Pause                                -> Start
///   Menu                                      -> the pause menu in a game (handled by the player, not the pad)
struct RemoteState: Equatable, Sendable {
    /// Touch surface position relative to where the finger landed, -1...1, y up. (0, 0) with no finger.
    var x: Float = 0
    var y: Float = 0
    /// Directions currently held by clicking the clickpad edge.
    var edges: Set<RemoteDirection> = []
    var select = false
    var playPause = false
}

enum RemoteDirection: Hashable, Sendable { case up, down, left, right }

enum RemotePad {
    /// How far the finger has to travel from where it landed before it counts as a direction.
    static let threshold: Float = 0.45
    /// The weaker axis also counts (a diagonal) when the stronger one is less than this many times bigger.
    static let diagonalRatio: Float = 1.8

    /// Directions the touch surface is asking for.
    static func directions(x: Float, y: Float) -> Set<RemoteDirection> {
        let ax = abs(x), ay = abs(y)
        var out = Set<RemoteDirection>()
        // The stronger axis counts once it passes the threshold; the weaker one only when it is nearly as strong (a diagonal).
        let big = max(ax, ay), small = min(ax, ay)
        guard big >= threshold else { return out }
        func add(horizontal: Bool) { if horizontal { out.insert(x > 0 ? .right : .left) } else { out.insert(y > 0 ? .up : .down) } }
        add(horizontal: ax >= ay)
        if small >= threshold && big < small * diagonalRatio { add(horizontal: ax < ay) }
        return out
    }

    /// RetroPad bits (`PadID.bit`) for a remote state. Opposite directions never press together.
    static func mask(_ s: RemoteState) -> UInt16 {
        var d = directions(x: s.x, y: s.y).union(s.edges)
        if d.contains(.up) && d.contains(.down) { d.remove(.up); d.remove(.down) }
        if d.contains(.left) && d.contains(.right) { d.remove(.left); d.remove(.right) }
        var m: UInt16 = 0
        for dir in d {
            switch dir {
            case .up: m |= PadID.up.bit
            case .down: m |= PadID.down.bit
            case .left: m |= PadID.left.bit
            case .right: m |= PadID.right.bit
            }
        }
        if s.select { m |= PadID.a.bit }
        if s.playPause { m |= PadID.start.bit }
        return m
    }

    /// The remote plays only when it is the only thing there is: any real game controller takes over at once.
    static func isActive(remotePresent: Bool, gameControllers: Int, enabled: Bool = true) -> Bool {
        enabled && remotePresent && gameControllers == 0
    }
}
