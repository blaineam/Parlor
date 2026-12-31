// SPDX-License-Identifier: AGPL-3.0-or-later
//
// What the plans screen shows on iPhone, iPad and Mac: colors, pictures and words. Buying stays in ClubStore and PackStore. The touch controls,
// their skins and the skin maker are only on iPhone and iPad, so the Mac says so where they come up.
//
#if !os(tvOS)
import SwiftUI
import MillerSuite

extension SuiteShowcaseStyle {
    static let neonParlor = SuiteShowcaseStyle(always: .dark, SuiteTheme(background: ["#0E0726", "#1B0E45"], surface: "#24145A", surfaceStroke: "#433571", accent: ["#C2256E", "#6A3BE0"],
                                  textPrimary: "#ffffff", textSecondary: "#CFC2F2", titleDesign: .rounded))
}

extension SuiteShowcaseContent {
    /// - Parameters:
    ///   - thanks: takes the place of the "free for everyone" line, for a member.
    ///   - freePick: the one free color pack, only until it is used.
    @MainActor static func neonParlor(thanks: String? = nil, freePick: FreePick? = nil) -> SuiteShowcaseContent {
        func picture(_ name: String, from: CGFloat = 520) -> AnyViewBox { AnyViewBox(PaywallPicture(narrow: "Paywall-\(name)", wide: "Paywall-\(name)-wide", from: from)) }
        func pack(_ p: PackID) -> Pack { Pack(productID: p.productID, title: p.localizedTitle, art: AnyViewBox(SuiteFill(Image("Paywall-pack-\(p.rawValue)")))) }
        #if os(macOS)
        let sub = String(localized: "Rewind further, keep more saves and record what you play.")
        let controls = String(localized: "On your iPhone and iPad: a skin maker, imported skins, and every color pack.")
        let colors = String(localized: "Four looks in each pack for the touch controls on iPhone and iPad. All three come with the club.")
        #else
        let sub = String(localized: "Make the controls yours, rewind further and record what you play.")
        let controls = String(localized: "A skin maker, imported skins, and every color pack included.")
        let colors = String(localized: "Four looks in each pack. All three come with the club.")
        #endif
        return SuiteShowcaseContent(
            appName: "Neon Parlor",
            headline: String(localized: "Join the\nNeon Club"),
            subheadline: sub,
            hero: picture("hero"),
            sections: [
                .card(.init(title: String(localized: "Make your own controls"),
                            detail: controls,
                            artHeight: 206, art: picture("make-your-own-controls"))),
                .pair(.init(title: String(localized: "Twelve save slots"), detail: String(localized: "Free keeps three per game."), artHeight: 168, art: picture("twelve-save-slots", from: 300)),
                      .init(title: String(localized: "Go back a whole minute"), detail: String(localized: "Long rewind, for that one jump."), artHeight: 168, art: picture("go-back-a-whole-minute", from: 300))),
                .pair(.init(title: String(localized: "Record and stream"), detail: String(localized: "Screenshots, GIFs and video too."), artHeight: 168, art: picture("record-and-stream", from: 300)),
                      .init(title: String(localized: "The old screen look"), detail: String(localized: "Tube and handheld styles, plus your own size, filter and crop."), artHeight: 168, art: picture("the-old-screen-look", from: 300))),
                .card(.init(title: String(localized: "Bend the rules"),
                            detail: String(localized: "Add, manage and use cheat codes."),
                            artHeight: 184, art: picture("bend-the-rules"))),
                .shelf(title: String(localized: "Just the colors"), detail: colors, packs: [
                    pack(.tubes),
                    pack(.daylight),
                    pack(.pocket)
                ], width: 208, aspect: 1.38),
            ],
            featured: ClubProductID.all,
            preselected: ClubProductID.yearly,
            bundlesTitle: String(localized: "Or unlock every game I make"),
            bundles: [
                .init(tier: .playerWon, title: String(localized: "Player Won"), detail: String(localized: "Neon Parlor and every game."),
                      art: AnyViewBox(PaywallBundles.wall(.playerWon, own: PackCatalog.bundleID, colors: [Color(red: 1.000, green: 0.357, blue: 0.553), Color(red: 0.478, green: 0.169, blue: 0.878)]))),
                .init(tier: .ultimate, title: String(localized: "Ultimate"), detail: String(localized: "Every app and every game."),
                      art: AnyViewBox(PaywallBundles.wall(.ultimate, own: PackCatalog.bundleID, colors: [Color(red: 0.247, green: 0.420, blue: 1.000), Color(red: 0.627, green: 0.169, blue: 0.878)]))),
            ],
            freeNote: thanks ?? String(localized: "Free for everyone: playing, every system, online play and your saves."),
            freePick: freePick,
            supportNote: PackCopy.supportNote,
            termsURL: PackCopy.termsURL,
            privacyURL: PackCopy.privacyURL)
    }
}
#endif
