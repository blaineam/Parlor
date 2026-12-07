// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftData
import SwiftUI

/// First launch: the wordmark and three lines on what Parlor is. The library then offers the opt-in starter pack.
struct OnboardingView: View {
    var onDone: () -> Void
    @State private var lit = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        #if os(tvOS)
        HStack(alignment: .center, spacing: 80) {
            hero.frame(maxWidth: .infinity)
            VStack(spacing: 24) { pointsCard; cta }.frame(maxWidth: .infinity)
        }
        .padding(60).frame(maxWidth: .infinity, maxHeight: .infinity)
        .parlorScreen()
        .onAppear { lit = true }
        #else
        ScrollView {
            VStack(spacing: 22) {
                hero.padding(.top, 36)
                pointsCard
                cta.padding(.top, 4)
            }
            .padding(24).frame(maxWidth: .infinity)
        }
        .parlorScreen()
        .onAppear { withAnimation(.easeOut(duration: 0.6)) { lit = true } }
        #endif
    }

    private var hero: some View {
        VStack(spacing: 10 * ten) {
            NeonText("Parlor", font: PFont.wordmark(96 * ten), glow: 20)
            Text("Pull up a chair. Play with friends.").font(PFont.headline).foregroundStyle(Palette.textMuted).multilineTextAlignment(.center)
        }
        .opacity(lit || reduceMotion ? 1 : 0.2)
    }

    private var pointsCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            point("Your own arcade", "Your games sit on shelves, in a cover grid or on a wall of cabinets, as you like. Add what you own; Parlor never includes or downloads games.")
            point("Room for friends", "Open a booth, share a link or QR code, and play together over the internet.")
            point("Made for every screen", "Touch skins on iPhone and iPad, controllers everywhere, big-screen focus on Apple TV.")
        }
        .frame(maxWidth: 520, alignment: .leading)
    }

    private var cta: some View {
        VStack(spacing: 10) {
            Button { onDone() } label: { Text("Open the doors").frame(maxWidth: 320) }
                .buttonStyle(.parlor())
            Text("Free and open source. No account, no ads, no tracking.").font(PFont.caption).foregroundStyle(Palette.textFaint)
        }
    }

    private func point(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(PFont.headline).foregroundStyle(Palette.text)
            Text(text).font(PFont.body).foregroundStyle(Palette.textMuted).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Root view: onboarding on a fresh install, then the library (which offers the opt-in starter pack once).
struct RootView: View {
    @Environment(\.modelContext) private var context
    @Query private var games: [Game]
    @AppStorage("onboarded") private var onboarded = false
    #if DEBUG
    /// `--install-starter` / `--autoplay*` check runs go straight to the library (without touching the saved preference).
    private static let debugSkipOnboarding = ProcessInfo.processInfo.arguments.contains { $0 == "--install-starter" || $0.hasPrefix("--autoplay") }
    #else
    private static let debugSkipOnboarding = false
    #endif

    var body: some View {
        Group {
            if onboarded || !games.isEmpty || Self.debugSkipOnboarding { LibraryView() } else { OnboardingView { onboarded = true } }
        }
        .task {
            if ProcessInfo.processInfo.arguments.contains("--seed-demo") { DebugSeed.insert(into: context) }
            if !games.isEmpty { onboarded = true }
        }
    }
}
