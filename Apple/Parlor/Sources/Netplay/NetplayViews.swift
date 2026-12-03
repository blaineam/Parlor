// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftData
import SwiftUI
import TetherKit

/// "Play with friends": host a room from a game, or join one by code/link. Shown as a full-screen flow
/// that turns into the Player once everyone is ready.
struct NetplayFlow: View {
    enum Entry { case host(Game), join }
    let entry: Entry
    @Query private var games: [Game]
    @State private var model = NetplayModel(findGame: { _, _, _ in nil })
    @State private var code = ""
    @State private var name = UserDefaults.standard.string(forKey: "netplay.playerName") ?? "Player"
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            switch model.phase {
            case .menu: menu
            case .connecting: VStack(spacing: 14) { ProgressView(); Text("Connecting…").foregroundStyle(.secondary) }
            case .lobby: LobbyScreen(model: model, onClose: close)
            case .playing:
                if let g = model.game { PlayerView(game: g, netplay: model) } else { Text("Starting…") }
            case .ended(let why):
                VStack(spacing: 14) {
                    Image(systemName: "wifi.slash").font(.largeTitle).foregroundStyle(Theme.pink)
                    Text(why).multilineTextAlignment(.center)
                    Button("Close", action: close).buttonStyle(.borderedProminent).tint(Theme.cyan).foregroundStyle(.black)
                }.padding(28)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            let g = games
            model.findGame = { core, crc, _ in g.first { $0.coreID == core && (crc.isEmpty || $0.crc32.lowercased() == crc.lowercased()) } }
            model.rename(name)
            if case .host(let game) = entry { Task { await model.host(game: game) } }
            if let c = NetplayLaunch.pendingCode { NetplayLaunch.pendingCode = nil; code = c }
        }
        .onDisappear { model.leave() }
    }

    private func close() { model.leave(); dismiss() }

    private var menu: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Join a friend's game").font(.system(.title2, design: .rounded, weight: .heavy))
            Text("Ask your friend for the room code, or open their invite link.").foregroundStyle(.secondary)
            TextField("Room code", text: $code).modifier(FieldStyle())
                #if os(iOS)
                .textInputAutocapitalization(.characters).autocorrectionDisabled()
                #endif
            TextField("Your name", text: $name).modifier(FieldStyle())
            Toggle("Just watch", isOn: $model.spectate)
            if let e = model.errorText { Text(e).foregroundStyle(Theme.pink).font(.footnote) }
            HStack {
                Button("Cancel", action: close).buttonStyle(.bordered)
                Button("Join") { model.rename(name); Task { await model.join(code: code) } }
                    .buttonStyle(.borderedProminent).tint(Theme.mint).foregroundStyle(.black).disabled(code.count < 4)
            }
        }.padding(28).frame(maxWidth: 520)
    }
}

enum NetplayLaunch {
    /// Set by an incoming invite link (`…/parlor/?c=CODE`) so the join screen opens pre-filled.
    nonisolated(unsafe) static var pendingCode: String?
}

private struct LobbyScreen: View {
    @Bindable var model: NetplayModel
    let onClose: () -> Void
    @State private var name = UserDefaults.standard.string(forKey: "netplay.playerName") ?? "Player"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    VStack(alignment: .leading) {
                        Text(model.roster.title.isEmpty ? "Room" : model.roster.title).font(.system(.title2, design: .rounded, weight: .heavy))
                        Text(model.isHost ? "You're hosting" : "Waiting for the host").font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Leave", role: .destructive, action: onClose).buttonStyle(.bordered)
                }
                if !model.lobby.isConnected {
                    Label("Reconnecting…", systemImage: "wifi.exclamationmark").foregroundStyle(Theme.pink).font(.footnote.bold())
                }
                invite
                VStack(alignment: .leading, spacing: 8) {
                    Text("PLAYERS").font(.caption.bold()).foregroundStyle(.secondary)
                    ForEach(model.roster.members) { m in row(m) }
                }
                VStack(alignment: .leading, spacing: 10) {
                    TextField("Your name", text: $name).modifier(FieldStyle()).onSubmit { model.rename(name) }
                    #if !os(tvOS)
                    if !(model.myMember?.spectator ?? false) {
                        HStack { Text("Players on this device"); Spacer(); Picker("Players on this device", selection: $model.couch) { ForEach(1...4, id: \.self) { Text("\($0)").tag($0) } }.labelsHidden() }
                    }
                    #endif
                }
                if let e = model.errorText { Text(e).foregroundStyle(Theme.pink).font(.footnote) }
                actions
            }.padding(24).frame(maxWidth: 560)
        }
    }

    @ViewBuilder private var invite: some View {
        if let code = model.lobby.code {
            HStack(spacing: 16) {
                if let img = model.lobby.inviteQR(scale: 6) {
                    Image(decorative: img, scale: 1).interpolation(.none).resizable().frame(width: 104, height: 104).clipShape(RoundedRectangle(cornerRadius: 8)).accessibilityLabel("Invite QR code")
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("ROOM CODE").font(.caption.bold()).foregroundStyle(.secondary)
                    Text(code).font(.system(size: 34, weight: .heavy, design: .monospaced)).foregroundStyle(Theme.cyan)
                    #if !os(tvOS)
                    if let url = model.lobby.inviteURL { ShareLink(item: url, message: Text("Join my game of \(model.roster.title) on Parlor")) { Label("Share invite", systemImage: "square.and.arrow.up") }.buttonStyle(.bordered) }
                    #endif
                }
            }
        }
    }

    private func row(_ m: Member) -> some View {
        HStack(spacing: 10) {
            Text(m.spectator ? "👁" : m.slots.map { "P\($0 + 1)" }.joined(separator: "+")).font(.system(.footnote, design: .monospaced, weight: .bold))
                .padding(.horizontal, 8).padding(.vertical, 4).background(m.spectator ? Theme.violet.opacity(0.5) : Theme.cyan.opacity(0.85), in: Capsule()).foregroundStyle(m.spectator ? Color.white : Color.black)
            Text(model.name(of: m) + (m.token == model.myMember?.token ? " (you)" : "")).lineLimit(1)
            Spacer()
            if m.peerID < 0 { Text("Away").font(.caption).foregroundStyle(.secondary) }
            else if m.spectator { Text("Watching").font(.caption).foregroundStyle(.secondary) }
            else { Image(systemName: m.ready ? "checkmark.circle.fill" : "circle").foregroundStyle(m.ready ? Theme.mint : .secondary).accessibilityLabel(m.ready ? "Ready" : "Not ready") }
        }
        .padding(10).background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder private var actions: some View {
        if !(model.myMember?.spectator ?? false) {
            Button { model.setReady(!model.ready) } label: { Text(model.ready ? "Not ready" : "I'm ready").frame(maxWidth: .infinity) }
                .buttonStyle(.bordered).tint(model.ready ? Theme.pink : Theme.mint).disabled(model.errorText != nil && !model.isHost)
        }
        if model.isHost {
            Button { model.start() } label: { Text(model.canStart ? "Start" : "Waiting for everyone to be ready").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent).tint(Theme.mint).foregroundStyle(.black).disabled(!model.canStart)
        } else {
            Text(model.roster.started ? "Joining the match…" : "The host starts the game when everyone is ready.").font(.footnote).foregroundStyle(.secondary)
        }
    }
}

/// In-game overlay: connection quality and graceful "someone is away" handling.
struct NetplayHUD: View {
    var model: NetplayModel
    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                if model.rttMS > 0 { chip("\(model.rttMS) ms", model.rttMS > 150 ? Theme.pink : Theme.mint) }
                if !model.lobby.isConnected { chip("Reconnecting…", Theme.pink) }
            }
            if model.waiting {
                Text("Waiting for the other players…").font(.footnote.bold()).padding(.horizontal, 14).padding(.vertical, 8).background(.ultraThinMaterial, in: Capsule())
            }
            if let n = model.notice {
                Text(n).font(.footnote.bold()).padding(.horizontal, 14).padding(.vertical, 8).background(.ultraThinMaterial, in: Capsule())
                    .task(id: n) { try? await Task.sleep(nanoseconds: 2_500_000_000); if model.notice == n { model.notice = nil } }
            }
            Spacer()
        }.padding(.top, 44).frame(maxWidth: .infinity).allowsHitTesting(false)
    }
    private func chip(_ t: String, _ c: Color) -> some View {
        Text(t).font(.system(.caption, design: .monospaced, weight: .bold)).padding(.horizontal, 10).padding(.vertical, 4).background(c.opacity(0.9), in: Capsule()).foregroundStyle(.black)
    }
}

/// `.roundedBorder` does not exist on tvOS; the default field style looks right there.
private struct FieldStyle: ViewModifier {
    func body(content: Content) -> some View {
        #if os(tvOS)
        content
        #else
        content.textFieldStyle(.roundedBorder)
        #endif
    }
}
