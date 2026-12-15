// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The lines App Review (3.1.2) wants next to a subscribe button: the free-trial length, the price billed afterward and
// the auto-renew and cancel wording. The price is always the StoreKit display price passed in; nothing here knows a number.
// Pure Foundation so the logic tests can compile it. Nine locales live in Sources/Sync/App/Localizable.xcstrings.
//
import Foundation

enum PackPeriodUnit: String, CaseIterable {
    case day, week, month, year
}

enum TrialDisclosure {
    /// "7-day free trial"
    static func trialLength(count: Int, unit: PackPeriodUnit) -> String {
        switch unit {
        case .day: String(localized: "pack.trialLength.day", defaultValue: "\(count)-day free trial")
        case .week: String(localized: "pack.trialLength.week", defaultValue: "\(count)-week free trial")
        case .month: String(localized: "pack.trialLength.month", defaultValue: "\(count)-month free trial")
        case .year: String(localized: "pack.trialLength.year", defaultValue: "\(count)-year free trial")
        }
    }

    /// "7-day free trial, then $X per year. Renews automatically until you cancel in your Apple Account settings."
    static func trialLine(trialCount: Int, trialUnit: PackPeriodUnit, price: String, period: PackPeriodUnit) -> String {
        let trial = trialLength(count: trialCount, unit: trialUnit)
        switch period {
        case .day: return String(localized: "pack.trialLine.day", defaultValue: "\(trial), then \(price) per day. Renews automatically until you cancel in your Apple Account settings.")
        case .week: return String(localized: "pack.trialLine.week", defaultValue: "\(trial), then \(price) per week. Renews automatically until you cancel in your Apple Account settings.")
        case .month: return String(localized: "pack.trialLine.month", defaultValue: "\(trial), then \(price) per month. Renews automatically until you cancel in your Apple Account settings.")
        case .year: return String(localized: "pack.trialLine.year", defaultValue: "\(trial), then \(price) per year. Renews automatically until you cancel in your Apple Account settings.")
        }
    }

    /// "$X per month. Renews automatically until you cancel in your Apple Account settings." (a plan with no trial)
    static func renewLine(price: String, period: PackPeriodUnit) -> String {
        switch period {
        case .day: String(localized: "pack.renewLine.day", defaultValue: "\(price) per day. Renews automatically until you cancel in your Apple Account settings.")
        case .week: String(localized: "pack.renewLine.week", defaultValue: "\(price) per week. Renews automatically until you cancel in your Apple Account settings.")
        case .month: String(localized: "pack.renewLine.month", defaultValue: "\(price) per month. Renews automatically until you cancel in your Apple Account settings.")
        case .year: String(localized: "pack.renewLine.year", defaultValue: "\(price) per year. Renews automatically until you cancel in your Apple Account settings.")
        }
    }
}
