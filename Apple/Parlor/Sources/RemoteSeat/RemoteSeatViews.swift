// SPDX-License-Identifier: AGPL-3.0-or-later
#if !os(tvOS)
import SwiftData
import SwiftUI

/// "Invite a friend to watch or play in a browser". Opens from the library's "Play with friends…" menu.
/// Share the link or QR, let people in, give them a seat, then start the game; guests can still join or leave while you play.
struct RemoteSeatFlow: View {
    let game: Game
    /// The game on the table now: it changes when the host accepts a guest's suggestion.
    @State private var picked: Game?
    @State private var switching = false
    @Query(sort: \Game.title) private var games: [Game]
    private var current: Game { picked ?? game }
    @State private var model = RemoteSeatModel()
    @State private var playing = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            if playing {
                if switching { LoadingCover(game: current) } else { PlayerView(game: current, remoteSeat: model).id(current.id) }
            } else {
                switch model.phase {
                case .idle, .starting:
                    VStack(spacing: 18) {
                        NeonText("OPEN", color: Palette.red, font: PFont.sign(54), tracking: 6, glow: 16)
                        ProgressView().tint(Palette.cyan)
                        Text("Setting up your invite…").font(PFont.body).foregroundStyle(Palette.textMuted)
                    }
                case .ready: invite
                case .failed(let why):
                    EmptyState(glyph: "glyph-empty-friends", title: "Couldn't open the invite", message: why, tint: Palette.pink, actionTitle: "Close", action: close)
                }
            }
        }
        // The setting-up and failed states are a small stack: without this the backdrop only paints that stack's own frame
        // (a dark box inside the black full-screen cover) instead of the whole screen.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .parlorScreen(tint: Palette.cyan)
        .task {
            model.onPlayRequest = { switchTo($0) }
            model.setLibrary(games)
            await model.start(game: game, corePorts: RemoteSeatPorts.count(for: game))
            #if DEBUG
            // Simulator check hook (`--remote-seat-auto`): let guests in unasked, record the invite for the test driver, start the game.
            if ProcessInfo.processInfo.arguments.contains("--remote-seat-auto"), let u = model.inviteURL {
                model.autoApprove = true
                if let f = ProcessInfo.processInfo.environment["PARLOR_REMOTE_INVITE_FILE"] { try? u.absoluteString.write(toFile: f, atomically: true, encoding: .utf8) }
                try? await Task.sleep(for: .milliseconds(800)); playing = !ProcessInfo.processInfo.arguments.contains("--remote-seat-stay")
            }
            #endif
        }
        .onChange(of: games.count) { _, _ in model.setLibrary(games) }
        .onDisappear { model.stop() }
    }

    private func close() { model.stop(); dismiss() }

    private func switchTo(_ g: Game) {
        guard g.id != current.id else { return }
        model.change(game: g)
        guard playing else { picked = g; return }
        model.host?.setHold("Switching to \(g.title)…")
        switching = true
        picked = g
        // Let the old game save and shut down before the next core starts.
        Task { try? await Task.sleep(for: .milliseconds(700)); switching = false }
    }

    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var hSize
    private var wide: Bool { hSize == .regular }
    #else
    private var wide: Bool { false }
    #endif

    private var invite: some View {
        ScrollView {
            VStack(spacing: 18 * ten) {
                HStack {
                    Spacer()
                    Button("Close", action: close).buttonStyle(.parlor(.secondary, compact: true))
                }
                VStack(spacing: 6) {
                    Text("Invite a friend").font(PFont.display)
                    Text("They open the link in any browser, on any phone or computer. Nothing to install, no account.")
                        .font(PFont.body).foregroundStyle(Palette.textMuted).multilineTextAlignment(.center)
                }
                if wide {
                    // iPad and landscape: the link and settings on one side, the table on the other, so nothing scrolls off.
                    HStack(alignment: .top, spacing: 18) {
                        VStack(spacing: 18 * ten) { ticket; quality; networkCard }.frame(maxWidth: .infinity)
                        VStack(spacing: 18 * ten) { RemoteSeatRoster(model: model); nextGame; startButton }.frame(maxWidth: .infinity)
                    }
                } else {
                    ticket
                    networkCard
                    RemoteSeatRoster(model: model)
                    nextGame
                    quality
                    startButton
                }
                Text("Video goes straight from this device to your friend's browser. The relay only helps them find you and keeps nothing.")
                    .font(PFont.caption).foregroundStyle(Palette.textFaint).multilineTextAlignment(.center)
                #if os(iOS)
                Text("Keep Parlor open while you play: if you switch apps your guests see \"Host paused\" until you come back. The screen stays awake for you.")
                    .font(PFont.caption).foregroundStyle(Palette.textFaint).multilineTextAlignment(.center)
                #endif
            }
            .padding(24).frame(maxWidth: wide ? 980 : 560).frame(maxWidth: .infinity)
        }
    }

    /// What is about to be played, what guests are asking for, and whether they may browse.
    private var nextGame: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Picking a game").font(PFont.headline)
            Text("Up next: \(current.title)").font(PFont.callout).foregroundStyle(Palette.text)
            ForEach(model.suggestions) { RemoteSuggestionRow(model: model, suggestion: $0) }
            Toggle("Friends can browse my games", isOn: $model.shareLibrary).toggleStyle(.parlor)
            Text("They see titles, systems and covers, and can ask for one. You decide what starts.").font(PFont.caption).foregroundStyle(Palette.textMuted)
        }.parlorCard(padding: 16)
    }

    private var startButton: some View {
        Button { playing = true } label: { Text(model.guests.isEmpty ? "Start the game" : "Start the game (\(model.liveCount) in)").frame(maxWidth: .infinity) }
            .buttonStyle(.parlor())
    }

    /// Mobile data awareness: a heads-up with the real cost, and the Wi-Fi only switch (on by default on phones and tablets).
    @ViewBuilder private var networkCard: some View {
        #if os(iOS)
        VStack(alignment: .leading, spacing: 10) {
            Toggle("Wi-Fi only", isOn: $model.wifiOnly).toggleStyle(.parlor)
            Text(model.wifiOnly ? "Guests can only join while this device is on Wi-Fi. Streaming uses your upload data." : "Guests can join on mobile data too. Each one streams video out of your plan.")
                .font(PFont.caption).foregroundStyle(Palette.textMuted)
            if let w = model.networkAdvice.warning { Label(w, systemImage: model.network == .offline ? "wifi.slash" : "antenna.radiowaves.left.and.right").font(PFont.caption).foregroundStyle(Palette.pink) }
        }.parlorCard(padding: 16)
        #else
        EmptyView()
        #endif
    }

    private var ticket: some View {
        HStack(spacing: 16 * ten) {
            if let qr = model.qr {
                Image(decorative: qr, scale: 1).interpolation(.none).resizable().scaledToFit().padding(8).frame(width: 120 * ten, height: 120 * ten)
                    .background(Palette.cream, in: RoundedRectangle(cornerRadius: Metrics.rSmall, style: .continuous)).accessibilityLabel("Invite QR code")
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Invite link").font(PFont.caption).foregroundStyle(Palette.textMuted)
                if let url = model.inviteURL {
                    Text(url.absoluteString).font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.text).lineLimit(3).textSelection(.enabled)
                    ShareLink(item: url, message: Text("Come play \(current.title) with me in your browser")) { Label("Share link", systemImage: "square.and.arrow.up") }
                        .buttonStyle(.parlor(.secondary, compact: true))
                }
                Button("New link") { model.newInvite() }.buttonStyle(.parlor(.secondary, compact: true))
            }
            Spacer(minLength: 0)
        }.parlorCard(padding: 16)
    }

    private var quality: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Streaming quality").font(PFont.headline)
            // The choices wrap: in one row they are wider than a phone and push the whole screen past both edges.
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(RemoteQuality.allCases) { q in NeonChip(title: q.title, color: Palette.cyan, selected: model.quality == q) { model.quality = q } }
            }
            Text(model.quality.detail).font(PFont.caption).foregroundStyle(Palette.textMuted)
            if let n = model.plan.note { Label(n, systemImage: "gauge.with.dots.needle.33percent").font(PFont.caption).foregroundStyle(Palette.cyan) }
            Toggle("Let people in without asking", isOn: $model.autoApprove).toggleStyle(.parlor)
        }.parlorCard(padding: 16)
    }
}

/// One "a friend wants to play this" line with Play and dismiss.
struct RemoteSuggestionRow: View {
    let model: RemoteSeatModel
    let suggestion: RemoteSuggestion
    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(suggestion.game.title).font(PFont.callout).foregroundStyle(Palette.text).lineLimit(1)
                Text("\(suggestion.guest) wants to play").font(PFont.caption).foregroundStyle(Palette.cyan).lineLimit(1)
            }
            Spacer(minLength: 4)
            Button("Play") { model.play(suggestion) }.buttonStyle(.parlor(compact: true))
            Button { model.dismiss(suggestion) } label: { Image(systemName: "xmark") }.buttonStyle(.parlor(.secondary, compact: true)).accessibilityLabel("Not now")
        }
    }
}

/// Presents the browser-seat flow full-screen (sheet on macOS).
struct RemoteSeatPresenter: ViewModifier {
    @Binding var game: Game?
    func body(content: Content) -> some View {
        #if os(macOS)
        content.sheet(item: $game) { RemoteSeatFlow(game: $0).frame(minWidth: 720, minHeight: 640) }
        #else
        content.fullScreenCover(item: $game) { RemoteSeatFlow(game: $0) }
        #endif
    }
}

/// How many player seats the game's core exposes. One-player systems give the guest no seat: they watch (or take turns by swapping with you).
enum RemoteSeatPorts {
    static func count(for g: Game) -> Int { RemoteSeatPolicy.ports(forSystem: g.systemID) }
}

/// Guest list: approve / deny requests, give seats, kick. Used in the invite screen and the in-game panel.
struct RemoteSeatRoster: View {
    @Bindable var model: RemoteSeatModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12 * ten) {
            HStack {
                Text("Your table").font(PFont.headline)
                Spacer()
                Text("\(model.liveCount) connected").font(PFont.caption).foregroundStyle(Palette.textMuted)
            }
            ForEach(model.pending) { g in
                VStack(alignment: .leading, spacing: 8) {
                    Label("\(g.name) wants to join", systemImage: "hand.raised.fill").font(PFont.callout).foregroundStyle(Palette.cyan)
                    HStack(spacing: 8) {
                        Button("Let in to play") { model.approve(g) }.buttonStyle(.parlor(compact: true))
                        Button("Just watch") { model.approve(g, watch: true) }.buttonStyle(.parlor(.secondary, compact: true))
                        Button("No") { model.deny(g) }.buttonStyle(.parlor(.secondary, compact: true))
                    }
                }.padding(10).background(Palette.ink.opacity(0.7), in: RoundedRectangle(cornerRadius: Metrics.rSmall, style: .continuous))
            }
            if model.seated.isEmpty && model.pending.isEmpty {
                Text("Nobody yet. Share the link, then approve them here.").font(PFont.caption).foregroundStyle(Palette.textMuted)
            }
            ForEach(model.seated) { g in row(g) }
            if let n = model.notice { Text(n).font(PFont.caption).foregroundStyle(Palette.pink) }
        }.parlorCard(padding: 16)
    }

    private func row(_ g: RemoteGuest) -> some View {
        HStack(spacing: 10) {
            Avatar(name: g.name, slot: g.seat ?? 3, size: 36 * ten)
            VStack(alignment: .leading, spacing: 2) {
                Text(g.name).font(PFont.callout).foregroundStyle(Palette.text).lineLimit(1)
                Text(status(g)).font(PFont.caption).foregroundStyle(g.state == .live && g.lossPercent < 3 ? Palette.mint : Palette.textMuted)
            }
            Spacer()
            Menu {
                ForEach(model.freeSeats(for: g), id: \.self) { s in Button("Player \(s + 1)") { model.assign(g, seat: s) } }
                Button("Just watch") { model.assign(g, seat: nil) }
                Divider()
                Button("Remove from the game", role: .destructive) { model.kick(g) }
            } label: { Text(g.seat.map { "P\($0 + 1)" } ?? "WATCH").font(PFont.label(11)).padding(.horizontal, 10).padding(.vertical, 6).background(Palette.cyan.opacity(0.2), in: Capsule()) }
        }
    }

    private func status(_ g: RemoteGuest) -> String {
        switch g.state {
        case .connecting: return "Connecting…"
        case .live: return g.rttMS >= 0 ? "Connected · \(g.rttMS) ms · \(String(format: "%.1f", Double(g.txKbps) / 1000)) Mbps" : "Connected"
        default: return "Waiting"
        }
    }
}

/// In-game: a small chip while guests are at the table, a banner when someone asks to join, and a panel to manage the table.
/// The chip is the only thing that stays on screen: it is tiny, fades to a faint dot a few seconds after anything happens, and can be
/// dragged to whichever corner covers the least of the picture (the corner is remembered). It never reserves layout space.
struct RemoteSeatHUD: View {
    @Bindable var model: RemoteSeatModel
    /// Upright touch skins keep Menu and Fast in the top corners: the chip rests just inside them instead of on top.
    var clearsTopButtons = false
    @State private var showPanel = false
    @State private var dimmed = false
    @State private var dragging: CGPoint?
    @State private var toast: String?
    @AppStorage("remoteSeat.badgeCorner") private var corner = 1   // 0 top-left, 1 top-right, 2 bottom-left, 3 bottom-right

    private var tint: Color { model.pauseReason != nil ? Palette.cyan : (model.plan.note == nil && model.networkAdvice.warning == nil ? Palette.mint : Palette.pink) }
    private var activity: Int { model.guests.count * 10 + model.pending.count + model.suggestions.count * 1000 + (model.pauseReason == nil ? 0 : 100) }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let g = model.pending.first {
                    VStack {
                        HStack(spacing: 8) {
                            Label("\(g.name) wants to join", systemImage: "hand.raised.fill").font(PFont.callout).lineLimit(1)
                            Spacer(minLength: 4)
                            Button("Let in") { model.approve(g) }.buttonStyle(.parlor(compact: true))
                            Button("No") { model.deny(g) }.buttonStyle(.parlor(.secondary, compact: true))
                        }.padding(10).background(Palette.ink.opacity(0.92), in: RoundedRectangle(cornerRadius: Metrics.rSmall, style: .continuous))
                        Spacer()
                    }.padding(.horizontal, 12).padding(.top, 6).transition(.opacity)
                }
                // In a room the others are waiting to get in: say why they cannot.
                if model.forRoom, !model.networkAdvice.acceptGuests, let w = model.networkAdvice.warning {
                    ParlorToast(text: w, symbol: "antenna.radiowaves.left.and.right", tint: Palette.pink).frame(maxHeight: .infinity, alignment: .top).padding(.top, 56).transition(.opacity)
                }
                // A suggestion never covers the picture: it is a dot on the chip and a row in the table panel.
                if let t = toast { ParlorToast(text: t, symbol: "gauge.with.dots.needle.33percent", tint: Palette.pink).frame(maxHeight: .infinity, alignment: .top).padding(.top, 56).transition(.opacity) }
                chip
                    .position(chipPosition(in: geo.size))
                    .gesture(DragGesture(minimumDistance: 6, coordinateSpace: .named("remote-hud"))
                        .onChanged { dragging = $0.location; dimmed = false }
                        .onEnded { v in
                            let right = v.location.x > geo.size.width / 2, bottom = v.location.y > geo.size.height / 2
                            withAnimation(.easeOut(duration: 0.2)) { corner = (bottom ? 2 : 0) + (right ? 1 : 0); dragging = nil }
                        })
            }
            .coordinateSpace(name: "remote-hud")
        }
        .allowsHitTesting(true)
        .animation(.easeOut(duration: 0.2), value: model.pending.count)
        .task(id: activity) { dimmed = false; try? await Task.sleep(nanoseconds: 3_500_000_000); if !Task.isCancelled && model.pending.isEmpty { dimmed = true } }
        .onChange(of: model.plan.note) { _, n in
            // A weak link comes and goes all session: the chip's colour says so, never a banner over the game.
            guard let n, n != RemoteSeatPolicy.slowLinkNote, model.shownNotes.insert(n).inserted else { return }
            toast = n
            Task { try? await Task.sleep(nanoseconds: 3_000_000_000); if toast == n { toast = nil } }
        }
        .onChange(of: model.title) { _, _ in showPanel = false }
        .sheet(isPresented: $showPanel) {
            ScrollView {
                VStack(spacing: 14) {
                    if let r = model.pauseReason { Label(RemoteSeatPolicy.pauseText(r), systemImage: "pause.circle").font(PFont.caption).foregroundStyle(Palette.cyan) }
                    if let w = model.networkAdvice.warning { Label(w, systemImage: "antenna.radiowaves.left.and.right").font(PFont.caption).foregroundStyle(Palette.pink) }
                    ForEach(model.suggestions) { s in
                        RemoteSuggestionRow(model: model, suggestion: s).parlorCard(padding: 14)
                    }
                    RemoteSeatRoster(model: model)
                    if let n = model.plan.note { Label(n, systemImage: "gauge.with.dots.needle.33percent").font(PFont.caption).foregroundStyle(Palette.cyan) }
                    #if os(iOS)
                    Toggle("Wi-Fi only", isOn: $model.wifiOnly).toggleStyle(.parlor).parlorCard(padding: 14)
                    #endif
                    if let u = model.inviteURL { ShareLink(item: u) { Label("Share link", systemImage: "square.and.arrow.up") }.buttonStyle(.parlor(.secondary, compact: true)) }
                }.padding(20).frame(maxWidth: 620)
            }
            .parlorSheetStyle()
            #if os(iOS)
            .presentationDetents([.medium, .large])
            #endif
        }
    }

    private var chip: some View {
        Button { showPanel = true; dimmed = false } label: {
            HStack(spacing: 5) {
                Circle().fill(tint).frame(width: 7, height: 7).shadow(color: tint, radius: 3)
                Image(systemName: model.pauseReason == nil ? "safari" : "pause.fill").font(.system(size: 10, weight: .bold))
                Text("\(model.liveCount)").font(PFont.label(11)).monospacedDigit()
                if !model.suggestions.isEmpty { Image(systemName: "heart.fill").font(.system(size: 10, weight: .bold)).foregroundStyle(Palette.pink) }
            }
            .foregroundStyle(Palette.text)
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(Palette.ink.opacity(0.72), in: Capsule())
            .overlay(Capsule().stroke(tint.opacity(0.5), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .opacity(dimmed ? 0.3 : 1).animation(.easeOut(duration: 0.4), value: dimmed)
        .accessibilityLabel("Guests in the browser: \(model.liveCount)").accessibilityHint("Opens the table")
    }

    private func chipPosition(in size: CGSize) -> CGPoint {
        if let d = dragging { return d }
        return RemoteSeatPolicy.chipCentre(corner: corner, in: size, clearsTopButtons: clearsTopButtons)
    }
}
#endif
