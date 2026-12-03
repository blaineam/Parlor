// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftData
import SwiftUI

/// First launch: the parlor sign comes on, three lines on what Parlor is, and an opt-in for the starter games
/// (an original party game and a free homebrew). Nothing is added unless the toggle is on.
struct OnboardingView: View {
    var onDone: (Bool) -> Void
    @State private var starters = true
    @State private var lit = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        #if os(tvOS)
        HStack(alignment: .center, spacing: 80) {
            hero.frame(maxWidth: .infinity)
            VStack(spacing: 24) { pointsCard; starterCard; cta }.frame(maxWidth: .infinity)
        }
        .padding(60).frame(maxWidth: .infinity, maxHeight: .infinity)
        .parlorScreen()
        #else
        ScrollView {
            VStack(spacing: 22) {
                hero.padding(.top, 36)
                pointsCard
                starterCard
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
            NeonText("Parlor", color: Palette.pink, font: PFont.sign(58 * ten), tracking: 3, glow: 22, flicker: true)
            NeonBadge(text: "OPEN", color: Palette.cyan)
            Text("Pull up a chair. Play with friends.").font(PFont.headline).foregroundStyle(Palette.textMuted).multilineTextAlignment(.center)
        }
        .opacity(lit || reduceMotion ? 1 : 0.2)
    }

    private var pointsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            point("glyph-view-shelf", "Your own arcade", "Your games stand on a wall of cabinets. Add what you own; Parlor never includes or downloads games.", Palette.pink)
            point("glyph-netplay", "Room for friends", "Open a booth, share a link or QR code, and everyone plays together over the internet.", Palette.cyan)
            point("glyph-skin", "Made for every screen", "Touch skins on iPhone and iPad, controllers everywhere, big-screen focus on Apple TV.", Palette.mint)
        }
        .parlorCard(tint: Palette.line, radius: 22, padding: 18)
        .frame(maxWidth: 560)
    }

    private var starterCard: some View {
        Toggle(isOn: $starters) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Add the starter games").font(PFont.body)
                Text("Bumper Bash (original party game for 2 to 4) and Tobu Tobu Girl (free homebrew).").font(PFont.caption).foregroundStyle(Palette.textMuted)
            }
        }
        .toggleStyle(.parlor)
        .parlorCard(tint: Palette.mint.opacity(0.6), radius: 18, padding: 16)
        .frame(maxWidth: 560)
    }

    private var cta: some View {
        VStack(spacing: 10) {
            Button { onDone(starters) } label: { Text("Open the doors").frame(maxWidth: 320) }
                .buttonStyle(.parlor(.primary, tint: Palette.pink))
            Text("Free and open source. No account, no ads, no tracking.").font(PFont.caption).foregroundStyle(Palette.textFaint)
        }
    }

    private func point(_ glyph: String, _ title: String, _ text: String, _ tint: Color) -> some View {
        HStack(alignment: .top, spacing: 14 * ten) {
            Image(glyph).renderingMode(.template).resizable().scaledToFit().frame(width: 28 * ten, height: 28 * ten).foregroundStyle(tint).neonGlow(tint, radius: 6, strength: 0.6).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(PFont.headline).foregroundStyle(Palette.text)
                Text(text).font(PFont.body).foregroundStyle(Palette.textMuted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Root view: onboarding on a fresh install, then the library.
struct RootView: View {
    @Environment(\.modelContext) private var context
    @Query private var games: [Game]
    @AppStorage("onboarded") private var onboarded = false

    var body: some View {
        Group {
            if onboarded || !games.isEmpty { LibraryView() } else { OnboardingView { starters in
                if starters { Importer.seedDemoContent(into: context) }
                onboarded = true
            } }
        }
        .task {
            if !games.isEmpty { onboarded = true }
            if ProcessInfo.processInfo.arguments.contains("--seed-demo") { Importer.seedDemoContent(into: context) }
        }
    }
}
