// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

extension PlayerSession {
    static let hotkeySlots = 1...3

    /// Runs on the main queue. Rewind is routed here too but the host has no rewind buffer yet.
    func handleHotkey(_ action: HotkeyAction) {
        switch action {
        case .menu: menuRequests += 1
        case .saveState: saveSlot(hotkeySlot)
        case .loadState: loadSlot(hotkeySlot)
        case .nextSlot: stepSlot(+1)
        case .previousSlot: stepSlot(-1)
        case .fastForwardToggle: fastForward.toggle(); message = fastForward ? "Fast-forward on" : "Fast-forward off"
        case .fastForward: break          // hold: read from InputManager.fastForwardHeld on the emulation thread
        case .rewind: message = "Rewind isn't available yet"
        case .toggleRecording: capture.toggleRecording()
        case .saveReplay: capture.saveReplay()
        case .screenshot: capture.screenshot()
        }
    }

    private func stepSlot(_ d: Int) {
        let r = Self.hotkeySlots
        hotkeySlot = hotkeySlot + d > r.upperBound ? r.lowerBound : hotkeySlot + d < r.lowerBound ? r.upperBound : hotkeySlot + d
        message = "Slot \(hotkeySlot)"
    }
}
