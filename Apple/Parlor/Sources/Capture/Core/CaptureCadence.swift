// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// When the capture tap hands the encoder a picture. Pure, so the rule has unit tests (RemoteSeatTests).
///
/// The tap runs once per on-screen draw. A new core frame is encoded at the core's rate; when the core gives none (a still title screen,
/// a core that duplicates frames and tells the host nothing new has arrived, a paused game) the last picture is encoded again every
/// `keepAlive` seconds so the stream never goes quiet. Browser guests need that to be short: a decoder that has lost a packet waits for a
/// keyframe, a guest page measures its frame rate from the pictures that arrive, and a button pressed after a long still spell must not
/// meet a picture that stopped half a second ago. A pending keyframe request is served at once, from the last picture, instead of
/// waiting for the next frame or keep-alive.
enum CaptureCadence {
    /// Recording and live streaming: a paused game still streams at two pictures a second.
    static let recordKeepAlive = 0.5
    /// Browser guests: never longer than this between pictures.
    static let remoteKeepAlive = 0.1
    /// A pending keyframe waits no longer than this since the last picture (two encodes never closer than this).
    static let keyframeSpacing = 0.02

    static func shouldEmit(newFrame: Bool, since: Double, fps: Double, keepAlive: Double, keyframePending: Bool) -> Bool {
        if keyframePending && since >= keyframeSpacing { return true }
        if newFrame && since >= 0.85 / fps { return true }
        return since > keepAlive
    }
}
