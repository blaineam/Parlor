// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

// Palette note: no yellow/gold anywhere. Unlocks use mint, leaderboards cyan, warnings violet.
private extension RAToast.Kind {
    var tint: Color {
        switch self {
        case .achievement, .completed: Palette.mint
        case .leaderboard: Palette.cyan
        case .info: Palette.violet
        case .warning: Palette.pink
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
            default: ZStack { Palette.booth; Image("glyph-achievements").renderingMode(.template).resizable().scaledToFit().padding(size * 0.2).foregroundStyle(Palette.textFaint) }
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
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Palette.ink.opacity(0.94)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(toast.kind.tint.opacity(0.55), lineWidth: 1.2))
        .shadow(color: toast.kind.tint.opacity(0.25), radius: 14, y: 4)
        .foregroundStyle(.white)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(toast.title). \(toast.subtitle)")
        .accessibilityAddTraits(.isStaticText)
    }
}

/// One slim line for the top bar: in a game the unlock must never hide the picture (split screen puts a whole player up there).
struct RAUnlockPill: View {
    let toast: RAToast
    var body: some View {
        HStack(spacing: 6) {
            if toast.badgeURL != nil { RABadge(url: toast.badgeURL, size: 22) } else { Image(systemName: toast.kind.symbol).font(.footnote).foregroundStyle(toast.kind.tint) }
            Text(toast.title).font(.system(.caption, design: .rounded, weight: .heavy)).lineLimit(1)
            if toast.points > 0 { Text("+\(toast.points)").font(.system(.caption2, design: .rounded, weight: .heavy)).monospacedDigit().foregroundStyle(toast.kind.tint) }
        }
        .padding(.horizontal, 10).frame(height: 30)
        .background(Capsule().fill(Palette.ink.opacity(0.9)))
        .overlay(Capsule().strokeBorder(toast.kind.tint.opacity(0.55), lineWidth: 1))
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
            // One at a time, between the Menu and Fast buttons.
            Group {
                if let t = ra.toasts.last {
                    RAUnlockPill(toast: t).transition(.move(edge: .top).combined(with: .opacity)).onTapGesture { ra.dismiss(t) }
                } else if let p = ra.progressToast {
                    RAUnlockPill(toast: p).transition(.opacity)
                }
            }
            .frame(maxWidth: 190)
            Spacer(minLength: 0)
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(ra.trackers.keys.sorted(), id: \.self) { id in
                        Text(ra.trackers[id] ?? "").font(.system(.footnote, design: .monospaced, weight: .bold)).padding(.horizontal, 8).padding(.vertical, 3)
                            .background(.black.opacity(0.55), in: Capsule()).foregroundStyle(Palette.cyan)
                    }
                }
                Spacer()
                HStack(spacing: 4) {
                    ForEach(ra.challengeBadges.keys.sorted(), id: \.self) { id in RABadge(url: ra.challengeBadges[id] ?? nil, size: 28) }
                }
            }
            .padding(.horizontal, 12)
        }
        .padding(.top, 8).padding(.bottom, 8)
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
            ParlorSection("Trophy case", tint: Palette.mint) {
                header
                if isLive, !presence.isEmpty { Label(presence, systemImage: "gamecontroller").font(PFont.caption).foregroundStyle(Palette.textMuted) }
                if ra.hardcoreWanted { Label(ra.hardcoreActive ? "Hardcore: save-state loading, cheats, rewind and slow motion are off" : "Hardcore is on for the next launch", systemImage: "lock.fill").font(PFont.caption).foregroundStyle(Palette.violetText) }
                if !isLive { statusNote }
            }
            if !boards.isEmpty || isLive {
                #if os(tvOS)
                Picker("Show", selection: $tab) { Text("Achievements").tag(0); Text("Leaderboards").tag(1) }.pickerStyle(.segmented)
                #else
                Picker("Show", selection: $tab) { Text("Achievements").tag(0); Text("Leaderboards").tag(1) }.pickerStyle(.segmented).hideRowSeparator().listRowBackground(Color.clear)
                #endif
            }
            if tab == 0 {
                ParlorSection("Achievements", tint: Palette.pink) {
                    ForEach(items) { a in AchievementRow(a: a).parlorReadable(radius: Metrics.rSmall) }
                    if items.isEmpty { EmptyState(glyph: "glyph-empty-achievements", title: "No achievements yet", message: emptyText, tint: Palette.mint) }
                }
            } else {
                ParlorSection("Leaderboards", tint: Palette.cyan) {
                    ForEach(boards) { b in NavigationLink { LeaderboardView(board: b) } label: { ParlorRow(title: b.title, subtitle: b.detail, symbol: "list.number", tint: Palette.cyan) } }
                }
            }
            ParlorSection("Credits", tint: Palette.violet) { Text("Achievement data and artwork © RetroAchievements.org and the game's set authors.").font(PFont.caption).foregroundStyle(Palette.textMuted).parlorReadable(radius: Metrics.rSmall) }
        }
        .parlorList().toggleStyle(.parlor)
        .parlorScreen(tint: Palette.mint, floor: false)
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
        if saved != nil { Label("Showing the list from your last session", systemImage: "clock.arrow.circlepath").font(PFont.caption).foregroundStyle(Palette.textMuted) }
    }

    private var header: some View {
        HStack(spacing: 14) {
            RABadge(url: summary?.badgeURL, size: 56)
            VStack(alignment: .leading, spacing: 4) {
                Text(summary?.title ?? game.title).font(PFont.headline).foregroundStyle(Palette.text)
                if let s = summary {
                    Text("\(s.unlockedCount) of \(s.achievementCount) · \(s.pointsUnlocked)/\(s.pointsTotal) points").font(PFont.callout).foregroundStyle(Palette.textMuted).monospacedDigit()
                    ProgressView(value: Double(s.unlockedCount), total: Double(max(1, s.achievementCount))).tint(Palette.mint)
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
                    Text(a.title).font(PFont.callout).foregroundStyle(Palette.text)
                    if a.kind == .missable { Tag("Missable") }
                    if a.kind == .progression || a.kind == .win { Tag("Story") }
                }
                Text(a.detail).font(PFont.caption).foregroundStyle(Palette.textMuted)
                if !a.progress.isEmpty && !a.unlocked { ProgressView(value: a.percent, total: 100).tint(Palette.cyan); Text(a.progress).font(.caption2).foregroundStyle(.secondary) }
                if let t = a.unlockTime, a.unlocked { Text("Unlocked \(t.formatted(date: .abbreviated, time: .shortened))\(a.unlockedHardcore ? " · Hardcore" : "")").font(.caption2).foregroundStyle(Palette.mint) }
            }
            Spacer()
            Text("\(a.points)").font(.system(.footnote, design: .rounded, weight: .heavy)).monospacedDigit()
                .padding(.horizontal, 8).padding(.vertical, 3).background((a.unlocked ? Palette.mint : Color.white).opacity(0.14), in: Capsule())
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(a.title), \(a.points) points, \(a.unlocked ? "unlocked" : "locked"). \(a.detail)")
    }
}

private struct Tag: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View { Text(text.uppercased()).font(PFont.label(6)).foregroundStyle(Palette.violetText).padding(.horizontal, 6).padding(.vertical, 3).background(Palette.violet.opacity(0.25), in: Capsule()) }
}

private struct LeaderboardView: View {
    let board: RALeaderboard
    @State private var ra = RAService.shared
    var body: some View {
        List {
            ParlorSection("Rules", tint: Palette.violet) { Text(board.detail).font(PFont.caption).foregroundStyle(Palette.textMuted) }
            ParlorSection("Top 10", tint: Palette.cyan) {
                ForEach(ra.leaderboardEntries) { e in HStack { Text("#\(e.rank)").font(PFont.label(9)).foregroundStyle(Palette.cyan).frame(width: 52, alignment: .leading); Text(e.user).font(PFont.body); Spacer(); Text(e.score).font(PFont.mono) }.parlorReadable(radius: Metrics.rSmall) }
                if ra.leaderboardEntries.isEmpty { Text("Loading… (needs a connection)").font(PFont.body).foregroundStyle(Palette.textMuted) }
            }
        }
        .parlorList().parlorScreen(tint: Palette.cyan, floor: false)
        .navigationTitle(board.title)
        .task { ra.fetchLeaderboard(board.id) }
    }
}

// MARK: account (Settings)

struct RASettingsSection: View {
    @State private var ra = RAService.shared

    var body: some View {
        ParlorSection(title: "RetroAchievements", tint: Palette.mint) {
            switch ra.login {
            case .signedIn(let name):
                ParlorRow(title: "Signed in", symbol: "person.crop.circle.badge.checkmark", tint: Palette.mint, value: StreamerMode.shared.redact(name))
                if ra.displayScore > 0 { ParlorRow(title: "Points", value: "\(ra.displayScore)") }
            case .signingIn: HStack { ProgressView(); Text("Signing in…").font(PFont.body).foregroundStyle(Palette.textMuted) }
            case .failed(let m): ParlorNotice(m, summary: "Couldn't sign in to RetroAchievements.")
            case .signedOut: if ra.hasSavedAccount { Text("Saved account found. It signs in when you start a game.").font(PFont.caption).foregroundStyle(Palette.textMuted) }
            }
            if ra.hasSavedAccount {
                Button(role: .destructive) { ra.signOut() } label: { ParlorRow(title: "Sign out", symbol: "rectangle.portrait.and.arrow.right", tint: Palette.red) }
            } else {
                // Pushed, never a sheet: Settings is itself a sheet, and a sheet opened from it dismissed both (and the tvOS keyboard dismissed it too).
                NavigationLink { RALoginView(embedded: true) } label: { ParlorRow(title: "Sign in to RetroAchievements", glyph: "glyph-achievements", tint: Palette.mint) }
            }
            Toggle("Track achievements", isOn: $ra.enabled)
            Toggle("Hardcore mode", isOn: $ra.hardcoreWanted)
            Toggle("Show notifications", isOn: $ra.showNotifications)
            if ra.pendingSubmissions > 0 { Label("\(ra.pendingSubmissions) unlock\(ra.pendingSubmissions == 1 ? "" : "s") waiting to be sent", systemImage: "arrow.up.circle").font(PFont.caption).foregroundStyle(Palette.cyan) }
        } footer: {
            Text("Hardcore turns off loading save states, cheats, rewind and slow motion while a game with achievements is running; in return your unlocks count for hardcore. Your password is sent to RetroAchievements once and never stored; only a token is kept in the Keychain. Works offline for games you have played before.")
        }
    }
}

struct RALoginView: View {
    /// Pushed inside an existing navigation stack (Apple TV) instead of presented as its own sheet.
    var embedded = false
    @Environment(\.dismiss) private var dismiss
    @State private var ra = RAService.shared
    @State private var user = ""
    @State private var password = ""

    var body: some View {
        if embedded { form.parlorScreen(tint: Palette.mint, floor: false) } else { NavigationStack { form }.parlorScreen(tint: Palette.mint, floor: false).parlorSheetStyle()
            #if os(macOS)
            .frame(minWidth: 380, minHeight: 300)
            #endif
        }
    }

    private var form: some View {
        Group {
            List {
                ParlorSection(title: "Account", tint: Palette.mint) {
                    TextField("Username", text: $user).parlorFieldText().font(PFont.body)
                        #if os(iOS)
                        .textInputAutocapitalization(.never).textContentType(.username)
                        #endif
                        .autocorrectionDisabled()
                    SecureField("Password", text: $password).parlorFieldText().font(PFont.body)
                        #if os(iOS)
                        .textContentType(.password)
                        #endif
                } footer: { Text("Create a free account at retroachievements.org. Parlor sends your password to RetroAchievements once to get a token, then forgets it.") }
                if case .failed(let m) = ra.login { ParlorSection("Problem") { ParlorNotice(m, summary: "Couldn't sign in. Check the name and password and try again.") } }
            }
            .parlorList().parlorRows()
            .navigationTitle("RetroAchievements")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                if !embedded { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sign in") { let p = password; password = ""; ra.signIn(user: user.trimmingCharacters(in: .whitespaces), password: p) }
                        .disabled(user.isEmpty || password.isEmpty || ra.login == .signingIn)
                }
            }
            .onChange(of: ra.login) { _, s in if case .signedIn = s { dismiss() } }
        }
    }
}
