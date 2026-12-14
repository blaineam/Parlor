// SPDX-License-Identifier: AGPL-3.0-or-later
import StoreKitTest
import XCTest

/// Runs first (the name sorts first). StoreKit's local test state lives on the simulator and survives between runs, so a purchase
/// made by an earlier test (a `club.yearly` once leaked into the shared QA simulator and opened every club feature) would leak into
/// every later run. This resets only this app's simulated transactions, through StoreKitTest's own reset, and loads the project's
/// StoreKit file so the packs the screens show are the ones in `Support/Parlor.storekit`.
final class AAStoreKitReset: XCTestCase {
    func testStoreKitTestStateStartsEmpty() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Support/Parlor.storekit")
        let session = try SKTestSession(contentsOf: file)
        session.disableDialogs = true
        session.resetToDefaultState()
        session.clearTransactions()
    }
}
