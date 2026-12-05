// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

extension PlayerSession {
    static let hotkeySlots = 1...3

    /// Runs on the main queue. Rewind itself (a hold) is stepped on the emulation thread; this only explains when it cannot run.
    func handleHotkey(_ action: HotkeyAction) {
        switch action {
        case .menu: menuRequests += 1
        case .saveState: saveSlot(hotkeySlot)
        case .loadState: loadSlot(hotkeySlot)
        case .nextSlot: stepSlot(+1)
        case .previousSlot: stepSlot(-1)
        case .fastForwardToggle: fastForward.toggle(); message = fastForward ? "Fast-forward on" : "Fast-forward off"
        case .fastForward: break          // hold: read from InputManager.fastForwardHeld on the emulation thread
        case .rewind:
            if let why = rewindBlock { message = why.message }
            else if rewindPlan == nil { message = "Rewind isn't on for this game" }
            else if rewindPlan?.holdAvailable == false { message = "Hold-to-rewind isn't available here; use \(RewindPolicy.jumpTitle(seconds: RewindPolicy.jumpSeconds))" }
        case .jumpBack: jumpBack()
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
