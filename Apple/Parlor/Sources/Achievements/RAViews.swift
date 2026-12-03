// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

// Palette note: no yellow/gold anywhere. Unlocks use mint, leaderboards cyan, warnings violet.
private extension RAToast.Kind {
    var tint: Color {
        switch self {
        case .achievement, .completed: Theme.mint
        case .leaderboard: Theme.cyan
        case .info: Theme.violet
        case .warning: Theme.pink
        }
    }
    var symbol: String {
        switch self {
        case .achievement: "trophy.fill"
        case .completed: "party.popper.fill"
        case .leaderboard: "list.number"
        case .info: "info.circle.fill"
        case .warning: "wifi.slash"
        }
    }
}

struct RABadge: View {
    let url: URL?
    var size: CGFloat = 44
    var locked = false
    var body: some View {
        AsyncImage(url: url) { phase in
            switch phase {
            case .success(let img): img.resizable().scaledToFill()
            default: ZStack { Theme.panel; Image(systemName: "trophy").foregroundStyle(.white.opacity(0.4)) }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous).strokeBorder(.white.opacity(0.18), lineWidth: 1))
        .saturation(locked ? 0 : 1)
        .opacity(locked ? 0.6 : 1)
        .accessibilityHidden(true)
    }
}

struct RAToastView: View {
    let toast: RAToast
    var body: some View {
        HStack(spacing: 12) {
            if toast.badgeURL != nil { RABadge(url: toast.badgeURL) } else { Image(systemName: toast.kind.symbol).font(.title2).foregroundStyle(toast.kind.tint).frame(width: 44, height: 44) }
            VStack(alignment: .leading, spacing: 2) {
                Text(toast.title).font(.system(.subheadline, design: .rounded, weight: .heavy)).lineLimit(1)
                Text(toast.subtitle).font(.caption).foregroundStyle(.white.opacity(0.75)).lineLimit(2)
            }
            Spacer(minLength: 4)
            if toast.points > 0 {
                Text("+\(toast.points)").font(.system(.footnote, design: .rounded, weight: .heavy)).monospacedDigit()
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(toast.kind.tint.opacity(0.22), in: Capsule())
                    .foregroundStyle(toast.kind.tint)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: 420)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(toast.kind.tint.opacity(0.55), lineWidth: 1.2))
        .shadow(color: toast.kind.tint.opacity(0.25), radius: 14, y: 4)
        .foregroundStyle(.white)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(toast.title). \(toast.subtitle)")
        .accessibilityAddTraits(.isStaticText)
    }
}

/// Overlay for the player: unlock toasts, challenge badges, leaderboard trackers, progress pop-ups.
struct RAToastHost: View {
    @State private var ra = RAService.shared
    var body: some View {
        VStack(spacing: 8) {
            ForEach(ra.toasts) { t in
                RAToastView(toast: t)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .onTapGesture { ra.dismiss(t) }
            }
            if let p = ra.progressToast { RAToastView(toast: p).transition(.opacity) }
            Spacer(minLength: 0)
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(ra.trackers.keys.sorted(), id: \.self) { id in
                        Text(ra.trackers[id] ?? "").font(.system(.footnote, design: .monospaced, weight: .bold)).padding(.horizontal, 8).padding(.vertical, 3)
                            .background(.black.opacity(0.55), in: Capsule()).foregroundStyle(Theme.cyan)
                    }
                }
                Spacer()
                HStack(spacing: 4) {
                    ForEach(ra.challengeBadges.keys.sorted(), id: \.self) { id in RABadge(url: ra.challengeBadges[id] ?? nil, size: 28) }
                }
            }
            .padding(.horizontal, 12)
        }
        .padding(.top, 54).padding(.bottom, 8)
        .animation(.spring(duration: 0.35), value: ra.toasts)
        .allowsHitTesting(!ra.toasts.isEmpty)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .accessibilityElement(children: .contain)
    }
}

// MARK: achievements list

struct AchievementsView: View {
    let game: Game
    @State private var ra = RAService.shared
    @State private var live: [RAAchievement] = []
    @State private var saved: RAGameSnapshot?
    @State private var boards: [RALeaderboard] = []
    @State private var presence = ""
    @State private var tab = 0

    private var isLive: Bool { ra.gameState == .ready && ra.currentGameID == game.id }
    private var items: [RAAchievement] { isLive ? live : (saved?.achievements ?? []) }
    private var summary: RAGameSummary? { isLive ? ra.summary : saved?.summary }

    var body: some View {
        List {
            Section {
                header
                if isLive, !presence.isEmpty { Label(presence, systemImage: "gamecontroller").font(.footnote).foregroundStyle(.secondary) }
                if ra.hardcoreWanted { Label(ra.hardcoreActive ? "Hardcore: save-state loading, cheats, rewind and slow motion are off" : "Hardcore is on for the next launch", systemImage: "lock.fill").font(.footnote).foregroundStyle(Theme.violet) }
                if !isLive { statusNote }
            }
            if !boards.isEmpty || isLive {
                #if os(tvOS)
                Picker("Show", selection: $tab) { Text("Achievements").tag(0); Text("Leaderboards").tag(1) }.pickerStyle(.segmented)
                #else
                Picker("Show", selection: $tab) { Text("Achievements").tag(0); Text("Leaderboards").tag(1) }.pickerStyle(.segmented).listRowSeparator(.hidden)
                #endif
            }
            if tab == 0 {
                Section {
                    ForEach(items) { a in AchievementRow(a: a) }
                    if items.isEmpty { Text(emptyText).foregroundStyle(.secondary) }
                }
            } else {
                Section("Leaderboards") {
                    ForEach(boards) { b in NavigationLink { LeaderboardView(board: b) } label: { VStack(alignment: .leading) { Text(b.title); Text(b.detail).font(.caption).foregroundStyle(.secondary) } } }
                }
            }
            Section { Text("Achievement data and artwork © RetroAchievements.org and the game's set authors.").font(.caption2).foregroundStyle(.secondary) }
        }
        .navigationTitle("Achievements")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { reload() }
        .task(id: ra.summary?.unlockedCount) { reload() }
    }

    private func reload() {
        saved = ra.snapshot(for: game.id)
        if isLive { live = ra.achievements(); boards = ra.leaderboards(); presence = ra.richPresence() }
    }

    private var emptyText: String {
        switch ra.gameState {
        case .unavailable(let m) where isLive || ra.currentGameID == game.id: m
        default: ra.hasSavedAccount ? "Play this game once with RetroAchievements on to see its achievements." : "Sign in to RetroAchievements in Settings."
        }
    }

    @ViewBuilder private var statusNote: some View {
        if saved != nil { Label("Showing the list from your last session", systemImage: "clock.arrow.circlepath").font(.footnote).foregroundStyle(.secondary) }
    }

    private var header: some View {
        HStack(spacing: 14) {
            RABadge(url: summary?.badgeURL, size: 56)
            VStack(alignment: .leading, spacing: 4) {
                Text(summary?.title ?? game.title).font(.headline)
                if let s = summary {
                    Text("\(s.unlockedCount) of \(s.achievementCount) · \(s.pointsUnlocked)/\(s.pointsTotal) points").font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                    ProgressView(value: Double(s.unlockedCount), total: Double(max(1, s.achievementCount))).tint(Theme.mint)
                }
            }
        }
    }
}

private struct AchievementRow: View {
    let a: RAAchievement
    var body: some View {
        HStack(spacing: 12) {
            RABadge(url: a.badgeURL, size: 46, locked: !a.unlocked)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(a.title).font(.subheadline.weight(.semibold))
                    if a.kind == .missable { Tag("Missable") }
                    if a.kind == .progression || a.kind == .win { Tag("Story") }
                }
                Text(a.detail).font(.caption).foregroundStyle(.secondary)
                if !a.progress.isEmpty && !a.unlocked { ProgressView(value: a.percent, total: 100).tint(Theme.cyan); Text(a.progress).font(.caption2).foregroundStyle(.secondary) }
                if let t = a.unlockTime, a.unlocked { Text("Unlocked \(t.formatted(date: .abbreviated, time: .shortened))\(a.unlockedHardcore ? " · Hardcore" : "")").font(.caption2).foregroundStyle(Theme.mint) }
            }
            Spacer()
            Text("\(a.points)").font(.system(.footnote, design: .rounded, weight: .heavy)).monospacedDigit()
                .padding(.horizontal, 8).padding(.vertical, 3).background((a.unlocked ? Theme.mint : Color.white).opacity(0.14), in: Capsule())
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(a.title), \(a.points) points, \(a.unlocked ? "unlocked" : "locked"). \(a.detail)")
    }
}

private struct Tag: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View { Text(text).font(.system(size: 9, weight: .heavy)).padding(.horizontal, 5).padding(.vertical, 1).background(Theme.violet.opacity(0.3), in: Capsule()) }
}

private struct LeaderboardView: View {
    let board: RALeaderboard
    @State private var ra = RAService.shared
    var body: some View {
        List {
            Section { Text(board.detail).font(.footnote).foregroundStyle(.secondary) }
            Section("Top 10") {
                ForEach(ra.leaderboardEntries) { e in HStack { Text("#\(e.rank)").monospacedDigit().frame(width: 44, alignment: .leading); Text(e.user); Spacer(); Text(e.score).monospacedDigit() } }
                if ra.leaderboardEntries.isEmpty { Text("Loading… (needs a connection)").foregroundStyle(.secondary) }
            }
        }
        .navigationTitle(board.title)
        .task { ra.fetchLeaderboard(board.id) }
    }
}

// MARK: account (Settings)

struct RASettingsSection: View {
    @State private var ra = RAService.shared
    @State private var showLogin = false

    var body: some View {
        Section {
            switch ra.login {
            case .signedIn(let name):
                LabeledContent("Signed in", value: StreamerMode.shared.redact(name))
                if ra.displayScore > 0 { LabeledContent("Points", value: "\(ra.displayScore)") }
            case .signingIn: HStack { ProgressView(); Text("Signing in…").foregroundStyle(.secondary) }
            case .failed(let m): Text(m).font(.footnote).foregroundStyle(Theme.pink)
            case .signedOut: if ra.hasSavedAccount { Text("Saved account found. It signs in when you start a game.").font(.footnote).foregroundStyle(.secondary) }
            }
            if ra.hasSavedAccount {
                Button("Sign out", role: .destructive) { ra.signOut() }
            } else {
                Button { showLogin = true } label: { Label("Sign in to RetroAchievements", systemImage: "trophy") }
            }
            Toggle("Track achievements", isOn: $ra.enabled)
            Toggle("Hardcore mode", isOn: $ra.hardcoreWanted)
            Toggle("Show notifications", isOn: $ra.showNotifications)
            if ra.pendingSubmissions > 0 { Label("\(ra.pendingSubmissions) unlock\(ra.pendingSubmissions == 1 ? "" : "s") waiting to be sent", systemImage: "arrow.up.circle").font(.footnote).foregroundStyle(Theme.cyan) }
        } header: { Text("RetroAchievements") } footer: {
            Text("Hardcore turns off loading save states, cheats, rewind and slow motion while a game with achievements is running; in return your unlocks count for hardcore. Your password is sent to RetroAchievements once and never stored; only a token is kept in the Keychain. Works offline for games you have played before.")
        }
        .sheet(isPresented: $showLogin) { RALoginView() }
    }
}

struct RALoginView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var ra = RAService.shared
    @State private var user = ""
    @State private var password = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Username", text: $user)
                        #if os(iOS)
                        .textInputAutocapitalization(.never).textContentType(.username)
                        #endif
                        .autocorrectionDisabled()
                    SecureField("Password", text: $password)
                        #if os(iOS)
                        .textContentType(.password)
                        #endif
                } footer: { Text("Create a free account at retroachievements.org. Parlor sends your password to RetroAchievements once to get a token, then forgets it.") }
                if case .failed(let m) = ra.login { Text(m).foregroundStyle(Theme.pink) }
            }
            .navigationTitle("RetroAchievements")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sign in") { let p = password; password = ""; ra.signIn(user: user.trimmingCharacters(in: .whitespaces), password: p) }
                        .disabled(user.isEmpty || password.isEmpty || ra.login == .signingIn)
                }
            }
            .onChange(of: ra.login) { _, s in if case .signedIn = s { dismiss() } }
        }
        #if os(macOS)
        .frame(minWidth: 380, minHeight: 260)
        #endif
    }
}
