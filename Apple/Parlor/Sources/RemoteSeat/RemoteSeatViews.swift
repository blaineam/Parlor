// SPDX-License-Identifier: AGPL-3.0-or-later
#if !os(tvOS)
import SwiftUI

/// "Invite a friend to watch or play in a browser" (experimental). Opens from the library's "Play with friends…" menu.
/// Share the link or QR, let people in, give them a seat, then start the game; guests can still join or leave while you play.
struct RemoteSeatFlow: View {
    let game: Game
    @State private var model = RemoteSeatModel()
    @State private var playing = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            if playing {
                PlayerView(game: game, remoteSeat: model)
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
        .parlorScreen(tint: Palette.cyan)
        .task { await model.start(game: game, corePorts: RemoteSeatPorts.count(for: game)) }
        .onDisappear { model.stop() }
    }

    private func close() { model.stop(); dismiss() }

    private var invite: some View {
        ScrollView {
            VStack(spacing: 18 * ten) {
                HStack {
                    NeonBadge(text: "EXPERIMENTAL", color: Palette.violet)
                    Spacer()
                    Button("Close", action: close).buttonStyle(.parlor(.secondary, compact: true))
                }
                VStack(spacing: 6) {
                    Text("Invite a friend").font(PFont.display)
                    Text("They open the link in any browser, on any phone or computer. Nothing to install, no account.")
                        .font(PFont.body).foregroundStyle(Palette.textMuted).multilineTextAlignment(.center)
                }
                ticket
                RemoteSeatRoster(model: model)
                quality
                Button { playing = true } label: { Text(model.guests.isEmpty ? "Start the game" : "Start the game (\(model.liveCount) in)").frame(maxWidth: .infinity) }
                    .buttonStyle(.parlor())
                Text("Video goes straight from this device to your friend's browser. The relay only helps them find you and keeps nothing.")
                    .font(PFont.caption).foregroundStyle(Palette.textFaint).multilineTextAlignment(.center)
            }
            .padding(24).frame(maxWidth: 560).frame(maxWidth: .infinity)
        }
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
                    ShareLink(item: url, message: Text("Come play \(game.title) with me in your browser")) { Label("Share link", systemImage: "square.and.arrow.up") }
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
            HStack(spacing: 8) { ForEach(RemoteQuality.allCases) { q in NeonChip(title: q.title, color: Palette.cyan, selected: model.quality == q) { model.quality = q } } }
            Text(model.quality.detail).font(PFont.caption).foregroundStyle(Palette.textMuted)
            if let n = model.plan.note { Label(n, systemImage: "gauge.with.dots.needle.33percent").font(PFont.caption).foregroundStyle(Palette.cyan) }
            Toggle("Let people in without asking", isOn: $model.autoApprove).toggleStyle(.parlor)
        }.parlorCard(padding: 16)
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

/// In-game: a small badge while guests are at the table, a banner when someone asks to join, and a panel to manage the table.
struct RemoteSeatHUD: View {
    @Bindable var model: RemoteSeatModel
    @State private var showPanel = false

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Spacer()
                Button { showPanel = true } label: { NeonBadge(text: model.guests.isEmpty ? "INVITE" : "\(model.liveCount) IN BROWSER", color: model.plan.note == nil ? Palette.mint : Palette.pink) }
                    .buttonStyle(.plain).accessibilityLabel("Guests in the browser: \(model.liveCount)")
            }
            if let g = model.pending.first {
                HStack {
                    Label("\(g.name) wants to join", systemImage: "hand.raised.fill").font(PFont.callout)
                    Spacer()
                    Button("Let in") { model.approve(g) }.buttonStyle(.parlor(compact: true))
                    Button("No") { model.deny(g) }.buttonStyle(.parlor(.secondary, compact: true))
                }.padding(10).background(Palette.ink.opacity(0.92), in: RoundedRectangle(cornerRadius: Metrics.rSmall, style: .continuous))
            }
            if let n = model.plan.note { ParlorToast(text: n, symbol: "gauge.with.dots.needle.33percent", tint: Palette.pink) }
            Spacer()
        }
        .padding(.top, 44).padding(.horizontal, 16).frame(maxWidth: .infinity)
        .sheet(isPresented: $showPanel) {
            ScrollView { VStack(spacing: 14) { RemoteSeatRoster(model: model); if let u = model.inviteURL { ShareLink(item: u) { Label("Share link", systemImage: "square.and.arrow.up") }.buttonStyle(.parlor(.secondary, compact: true)) } }.padding(20) }
                .parlorSheetStyle()
        }
    }
}
#endif
