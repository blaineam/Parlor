// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Plan arithmetic for the store screen. Prices come from StoreKit (`Product.price`); this only compares two of them.
// Pure Foundation so the logic tests can compile it.
//
import Foundation

enum PlanMath {
    /// Whole-percent saving of paying `yearly` once instead of `monthly` twelve times; nil unless it really is cheaper (at least 1%).
    static func yearlySavingPercent(monthly: Decimal, yearly: Decimal) -> Int? {
        guard monthly > 0, yearly > 0 else { return nil }
        let full = monthly * 12
        guard yearly < full else { return nil }
        let pct = NSDecimalNumber(decimal: (full - yearly) / full * 100).doubleValue.rounded(.down)
        return pct >= 1 ? Int(pct) : nil
    }

    /// Yearly price spread over twelve months, for "about $x a month" lines.
    static func perMonth(yearly: Decimal) -> Decimal { yearly / 12 }
}
