// SPDX-License-Identifier: AGPL-3.0-or-later
import AudioToolbox
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Haptics (on by default, iOS only) and UI sounds (OFF by default). Both are user toggles in Settings.
/// Sounds are the system's own tiny tick sounds, so there is nothing to ship.
enum Feedback {
    enum Kind { case tap, select, success, warning }

    static var hapticsOn: Bool { UserDefaults.standard.object(forKey: "ui.haptics") as? Bool ?? true }
    static var soundsOn: Bool { UserDefaults.standard.bool(forKey: "ui.sounds") }

    @MainActor static func play(_ k: Kind) {
        #if os(iOS)
        if hapticsOn {
            switch k {
            case .tap: UIImpactFeedbackGenerator(style: .light).impactOccurred()
            case .select: UISelectionFeedbackGenerator().selectionChanged()
            case .success: UINotificationFeedbackGenerator().notificationOccurred(.success)
            case .warning: UINotificationFeedbackGenerator().notificationOccurred(.warning)
            }
        }
        if soundsOn { AudioServicesPlaySystemSound(k == .success ? 1057 : 1104) }
        #endif
    }
}
