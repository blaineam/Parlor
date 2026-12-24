// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Words every paid screen shares (packs and Neon Club), on every platform.
//
import Foundation

enum PackCopy {
    /// Nine store locales live in Resources/Localizable.xcstrings (same wording as the other apps' paywalls).
    static var supportNote: String {
        String(localized: "pack.supportNote", defaultValue: "Paid features are completely optional. Parlor is one of more than 24 apps that one person makes as a hobby project, not as a full-time job. Your support funds new features and the fixes each new device and software update requires. If you find Parlor useful, it is appreciated, and the free app stays free either way.")
    }
    static let privacyURL = URL(string: "https://wemiller.com/privacy/")!
    static let termsURL = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
}
