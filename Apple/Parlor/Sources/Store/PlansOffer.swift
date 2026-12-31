// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Offers the Neon Club to people who play a lot, by the shared engagement rule (MillerSuite's SuiteOfferPolicy): game sessions of five minutes
// or more on three different days, five in all; three offers ever, weeks apart. Only in the library just after a game was closed, never over a
// game and never to somebody who has bought a pack, the club or the Suite. A build with nothing on sale (the Mac download) never offers anything.
//
import MillerSuite
import SwiftUI

@MainActor
enum PlansOffer {
    static let center = makeCenter()

    private static func makeCenter() -> SuiteOfferCenter {
        let c = SuiteOfferCenter(policy: SuiteOfferPolicy(appID: PackCatalog.bundleID, rules: .utility), productIDs: ClubProductID.all) {
            await PackStore.shared.refresh()
            await ClubStore.shared.refresh()
            return await SuiteOwnership.check(alreadyPaid: PackStore.shared.entitlements.isPaid || ClubStore.shared.isMember)
        }
        // Check runs and screenshots open screens by launch argument.
        c.isEnabled = !ProcessInfo.processInfo.arguments.contains { $0.hasPrefix("--") }
        return c
    }

    private static var began: Date?

    static func playerOpened(at now: Date = .now) { began = now; center.startedSomething() }

    static func playerClosed(at now: Date = .now) {
        if let began, PlaySession.counts(from: began, to: now) { center.finishedSomething() }
        began = nil
        center.calmMoment()
    }
}

/// On the library: notes when a game opens and closes, and shows the club when it is offered.
struct PlansOfferHost: ViewModifier {
    let playing: UUID?
    func body(content: Content) -> some View {
        content
            .onChange(of: playing) { _, id in if id == nil { PlansOffer.playerClosed() } else { PlansOffer.playerOpened() } }
            #if os(tvOS)
            .fullScreenCover(isPresented: PlansOffer.center.presentation) { PlansSheet() }   // `suiteOffer` would show it as a sheet: a narrow box on a TV
            #else
            .suiteOffer(PlansOffer.center) { PlansSheet() }
            #endif
    }
}
