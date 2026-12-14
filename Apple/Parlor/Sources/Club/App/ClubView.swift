// SPDX-License-Identifier: AGPL-3.0-or-later
// The Neon Club screen: honest, optional, no pressure (docs/NEON-CLUB.md, "Paywall and store copy").
import StoreKit
import SwiftUI

/// Settings row that leads to the club screen. Hidden in release builds until `ClubRelease.isOpen`; always the last row, never a banner.
struct ClubSettingsRow: View {
    @State private var club = ClubStore.shared
    var body: some View {
        if ClubStorefront.visible {
            ParlorSection(String(localized: "Neon Club", table: "Club"), tint: Palette.violet) {
                NavigationLink { ClubView() } label: {
                    ParlorRow(title: String(localized: "Neon Club", table: "Club"),
                              subtitle: club.isMember ? String(localized: "You are a member. Thank you.", table: "Club") : String(localized: "Optional membership", table: "Club"),
                              symbol: "sparkles", tint: Palette.violet)
                }
                NavigationLink { ClubStorageView() } label: {
                    ParlorRow(title: String(localized: "Storage on this device", table: "Club"), subtitle: String(localized: "Free up space, game by game", table: "Club"), symbol: "internaldrive", tint: Palette.sky)
                }
            }
        }
    }
}

enum ClubStorefront {
    static var visible: Bool {
        #if DEBUG
        let debug = true
        #else
        let debug = false
        #endif
        return ClubRelease.storefrontVisible(debug: debug, arguments: ProcessInfo.processInfo.arguments)
    }
}

struct ClubView: View {
    @State private var club = ClubStore.shared
    @Environment(\.openURL) private var openURL

    var body: some View {
        List {
            ParlorSection(String(localized: "Optional membership", table: "Club"), tint: Palette.violet) {
                Text("Neon Club is completely optional. Everything in Parlor that was free stays free, on every device, including Apple TV and your game files syncing through your own iCloud.", tableName: "Club")
                    .font(PFont.callout).foregroundStyle(Palette.text).fixedSize(horizontal: false, vertical: true)
            }
            ParlorSection(String(localized: "Membership", table: "Club"), tint: Palette.mint) {
                if club.isMember { memberRow } else { plans }
                restoreRow
                manageRow
                if let n = club.notice { Text(n).font(PFont.caption).foregroundStyle(Palette.textMuted).fixedSize(horizontal: false, vertical: true) }
                Text("Monthly and yearly memberships renew automatically until cancelled. Cancel any time in your Apple Account settings. Lifetime is paid once and does not renew.", tableName: "Club").font(PFont.caption).foregroundStyle(Palette.textMuted).fixedSize(horizontal: false, vertical: true)
            }
            ParlorSection(String(localized: "What membership adds", table: "Club"), tint: Palette.pink) {
                ParlorRow(title: String(localized: "Cosmetic extras", table: "Club"), subtitle: String(localized: "New skins, wall themes, cabinet and handheld colours, neon accents and app icons.", table: "Club"), symbol: "paintpalette", tint: Palette.pink)
                ParlorRow(title: String(localized: "Cloud library tools", table: "Club"), subtitle: String(localized: "Free up space on a device, see where each game lives and more, all on top of your own iCloud.", table: "Club"), symbol: "icloud", tint: Palette.sky)
                Text("Parlor never hosts, stores, serves, mirrors or indexes games. Your cloud library is your own iCloud account and your own storage.", tableName: "Club").font(PFont.caption).foregroundStyle(Palette.textMuted).fixedSize(horizontal: false, vertical: true)
            }
            ParlorSection(String(localized: "About Neon Club", table: "Club"), tint: Palette.violet) {
                Text("Membership funds new features and the fixes every new device and OS update needs. Parlor is made by one person who looks after more than 24 apps in their spare time. If you find it useful, thank you. If not, enjoy the free app.", tableName: "Club")
                    .font(PFont.callout).foregroundStyle(Palette.text).fixedSize(horizontal: false, vertical: true)
            }
            ParlorSection(String(localized: "Legal", table: "Club"), tint: Palette.violet) { legal }
        }
        .parlorList()
        .parlorRows()
        .navigationTitle(String(localized: "Neon Club", table: "Club"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .manageSubscriptionsSheet(isPresented: $club.showManageSheet)
        #endif
        .parlorScreen(tint: Palette.violet, floor: false)
        .task { if club.products.isEmpty { await club.loadProducts() } }
    }

    // MARK: rows

    @ViewBuilder private var memberRow: some View {
        switch club.entitlement.state {
        case .member(.lifetime, _):
            ParlorRow(title: String(localized: "Lifetime member. Thank you.", table: "Club"), symbol: "checkmark.seal", tint: Palette.mint)
        case .member(_, let expires?):
            ParlorRow(title: String(localized: "You are a member. Thank you.", table: "Club"),
                      subtitle: String(localized: "Current period ends \(expires.formatted(date: .abbreviated, time: .omitted))", table: "Club"), symbol: "checkmark.seal", tint: Palette.mint)
        default:
            ParlorRow(title: String(localized: "You are a member. Thank you.", table: "Club"), symbol: "checkmark.seal", tint: Palette.mint)
        }
    }

    @ViewBuilder private var plans: some View {
        if club.prices.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(club.loadingProducts ? String(localized: "Loading prices", table: "Club") : String(localized: "Prices could not be loaded. Check your connection and try again.", table: "Club"))
                    .font(PFont.callout).foregroundStyle(Palette.textMuted).fixedSize(horizontal: false, vertical: true)
                if !club.loadingProducts { Button(String(localized: "Try again", table: "Club")) { Task { await club.loadProducts() } }.buttonStyle(.parlor(.secondary, compact: true)) }
            }
        } else {
            ForEach(ClubPlan.allCases, id: \.self) { plan in
                if let price = club.prices[plan] { planRow(plan, price) }
            }
        }
    }

    private func planRow(_ plan: ClubPlan, _ price: String) -> some View {
        let name: String, per: String, action: String
        switch plan {
        case .monthly: name = String(localized: "Monthly", table: "Club"); per = String(localized: "\(price) per month", table: "Club"); action = String(localized: "Subscribe", table: "Club")
        case .yearly: name = String(localized: "Yearly", table: "Club"); per = String(localized: "\(price) per year", table: "Club"); action = String(localized: "Subscribe", table: "Club")
        case .lifetime: name = String(localized: "Lifetime", table: "Club"); per = String(localized: "\(price) once, no renewal", table: "Club"); action = String(localized: "Buy once", table: "Club")
        }
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(PFont.body).foregroundStyle(Palette.text)
                Text(per).font(PFont.caption).foregroundStyle(Palette.textMuted)
            }
            Spacer(minLength: 8)
            Button(action) { Task { await club.purchase(plan) } }.buttonStyle(.parlor(.secondary, compact: true)).disabled(club.busy)
        }
        .accessibilityElement(children: .combine)
    }

    private var restoreRow: some View {
        Button { Task { await club.restore() } } label: { ParlorRow(title: String(localized: "Restore Purchases", table: "Club"), symbol: "arrow.clockwise", tint: Palette.cyan) }.disabled(club.busy)
    }

    @ViewBuilder private var manageRow: some View {
        #if os(iOS)
        Button { club.showManageSheet = true } label: { ParlorRow(title: String(localized: "Manage Subscription", table: "Club"), symbol: "creditcard", tint: Palette.cyan) }
        #elseif os(macOS)
        Button { openURL(ClubLinks.manageApple) } label: { ParlorRow(title: String(localized: "Manage Subscription", table: "Club"), symbol: "creditcard", tint: Palette.cyan) }
        #else
        ParlorRow(title: String(localized: "Manage Subscription", table: "Club"), subtitle: String(localized: "On Apple TV: Settings, Users and Accounts, your account, Subscriptions.", table: "Club"), symbol: "creditcard", tint: Palette.cyan)
        #endif
    }

    @ViewBuilder private var legal: some View {
        #if os(tvOS)
        ParlorRow(title: String(localized: "Privacy Policy", table: "Club"), subtitle: "wemiller.com/privacy", symbol: "hand.raised", tint: Palette.violet)
        ParlorRow(title: String(localized: "Terms of Use", table: "Club"), subtitle: "apple.com/legal/internet-services/itunes/dev/stdeula", symbol: "doc.text", tint: Palette.violet)
        #else
        Button { openURL(ClubLinks.privacy) } label: { ParlorRow(title: String(localized: "Privacy Policy", table: "Club"), symbol: "hand.raised", tint: Palette.violet) }
        Button { openURL(ClubLinks.terms) } label: { ParlorRow(title: String(localized: "Terms of Use", table: "Club"), symbol: "doc.text", tint: Palette.violet) }
        #endif
    }
}
