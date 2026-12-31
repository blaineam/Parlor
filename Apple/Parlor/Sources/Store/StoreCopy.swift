// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Words the plans screen carries on every platform.
//
import Foundation

enum PackCopy {
    /// The approved wording, the same in every app. Nine store locales live in Sources/Sync/App/Localizable.xcstrings.
    static var supportNote: String {
        String(localized: "pack.supportNote", defaultValue: "Paid features are completely optional. This is one of more than 24 apps that one person makes as a hobby project, not as a full-time job. Your support funds new features and the fixes each new device and software update requires. If you find it useful, it is appreciated, and the app keeps working either way.")
    }
    static let privacyURL = URL(string: "https://wemiller.com/privacy/")!
    static let termsURL = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
}

extension PackID {
    var localizedTitle: String {
        switch self {
        case .tubes: String(localized: "Neon Tubes")
        case .daylight: String(localized: "Daylight")
        case .pocket: String(localized: "Pocket Plastics")
        }
    }
}
