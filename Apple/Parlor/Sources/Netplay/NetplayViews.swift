// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftData
import SwiftUI
import TetherKit

/// "Play with friends": host a room from a game, or join one by code/link. Shown as a full-screen flow
/// that turns into the Player once everyone is ready.
struct NetplayFlow: View {
    enum Entry { case host(Game), join, lobby }
    let entry: Entry
    @Query private var games: [Game]
    @State private var model = NetplayModel(findGame: { _, _, _ in nil })
    @State private var code = ""
    @State private var name = UserDefaults.standard.string(forKey: "netplay.playerName") ?? "Player"
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            switch model.phase {
            case .menu: joinMenu
            case .connecting:
                VStack(spacing: 18) {
                    NeonText("OPEN", color: Palette.red, font: PFont.sign(54), tracking: 6, glow: 16)
                    ProgressView().tint(Palette.cyan)
                    Text("Finding your booth…").font(PFont.body).foregroundStyle(Palette.textMuted)
                }
            case .lobby: LobbyScreen(model: model, onClose: close)
            case .playing:
                if let g = model.game { PlayerView(game: g, netplay: model) } else { Text("Starting…") }
            case .ended(let why):
                EmptyState(glyph: "glyph-empty-friends", title: "The booth closed", message: why, tint: Palette.pink, actionTitle: "Close", action: close)
            }
        }
        // The connecting and ended states are small: fill the screen so the backdrop is not a box inside the black cover.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .parlorScreen(tint: Palette.pink)
        .onAppear {
            model.findGame = findGame()
            model.rename(name)
            model.setLibrary(libraryEntries)
            if case .host(let game) = entry { Task { await model.host(game: game) } }
            if case .lobby = entry { Task { await model.hostLobby() } }
            if let c = NetplayLaunch.pendingCode { NetplayLaunch.pendingCode = nil; code = c }
            #if DEBUG
            if case .join = entry, let i = ProcessInfo.processInfo.arguments.firstIndex(of: "--netplay-code"), i + 1 < ProcessInfo.processInfo.arguments.count {
                let c = ProcessInfo.processInfo.arguments[i + 1]
                Task { await model.join(code: c) }
            }
            #endif
        }
        .onDisappear { model.leave() }
        .onChange(of: librarySignature) { _, _ in model.findGame = findGame(); model.setLibrary(libraryEntries) }
    }

    private func findGame() -> (String, String, String) -> Game? {
        let g = games
        return { core, crc, _ in g.first { $0.coreID == core && NetGame.crcMatches($0.crc32, crc) } }
    }

    /// Changes whenever a game is added, removed, identified or its file arrives, so the offered list stays current.
    private var librarySignature: Int {
        var h = Hasher()
        for g in games { h.combine(g.id); h.combine(g.crc32); h.combine(g.fileName); h.combine(g.coreOverride) }
        return h.finalize()
    }

    /// A plain copy of what the lobby needs from each game; the heavy checks run off the main thread.
    private var libraryEntries: [NetplayModel.LibraryEntry] {
        games.map { g in
            // A synced row can name a file another device wrote: only a game whose file is here is offered. Native games have no file.
            let path = g.fileName.isEmpty ? nil : (g.romFolder.isEmpty ? g.romURL : g.romStorageURL)?.path
            return NetplayModel.LibraryEntry(core: g.coreID, sys: g.systemID, crc: g.crc32, title: g.title, path: path)
        }
    }

    private func close() { model.leave(); dismiss() }

    private var joinMenu: some View {
        ScrollView {
            VStack(spacing: 20 * ten) {
                VStack(spacing: 8) {
                    Text("Join a booth").font(PFont.display)
                    Text("Ask your friend for the room code, or open their invite link.").font(PFont.body).foregroundStyle(Palette.textMuted).multilineTextAlignment(.center)
                }.padding(.top, 30)
                VStack(alignment: .leading, spacing: 14) {
                    Text("ROOM CODE").font(PFont.label(9)).tracking(0.8).foregroundStyle(Palette.textMuted)
                    TextField("ABCD", text: $code).parlorField(Palette.cyan)
                        .font(.system(size: 28 * ten, weight: .heavy, design: .monospaced))
                        #if os(iOS)
                        .textInputAutocapitalization(.characters).autocorrectionDisabled()
                        #endif
                    Text("YOUR NAME").font(PFont.label(9)).tracking(0.8).foregroundStyle(Palette.textMuted)
                    TextField("Your name", text: $name).parlorField(Palette.pink)
                    Toggle("Just watch", isOn: $model.spectate).toggleStyle(.parlor)
                    if let e = model.errorText { Label(e, systemImage: "exclamationmark.triangle.fill").font(PFont.caption).foregroundStyle(Palette.pink) }
                }
                .parlorCard(radius: Metrics.rSheet, padding: 18)
                HStack(spacing: 14) {
                    Button("Cancel", action: close).buttonStyle(.parlor(.secondary))
                    Button("Join") { model.rename(name); Task { await model.join(code: code) } }
                        .buttonStyle(.parlor()).disabled(code.count < 4)
                }
            }
            .padding(24).frame(maxWidth: 520).frame(maxWidth: .infinity)
        }
    }
}

enum NetplayLaunch {
    /// Set by an incoming invite link (`…/parlor/?c=CODE`) so the join screen opens pre-filled.
    nonisolated(unsafe) static var pendingCode: String?
}

/// Maps the live netplay model onto the pure `RoomView`.
private struct LobbyScreen: View {
    @Bindable var model: NetplayModel
    let onClose: () -> Void
    @State private var name = UserDefaults.standard.string(forKey: "netplay.playerName") ?? "Player"

    var body: some View {
        RoomView(state: state, name: $name, couch: $model.couch,
                 onRename: { model.rename(name) }, onReady: { model.setReady($0) }, onStart: { model.start() }, onLeave: onClose,
                 onSuggest: { model.suggest($0) }, onUnsuggest: { model.unsuggest() }, onChoose: { model.choose($0) }, onBack: { model.backToPicking() })
    }

    private func row(_ g: NetGame, by: String? = nil, mine: Bool = false, id: String) -> PickRow {
        PickRow(id: id, game: g, system: SystemRegistry.system(g.sys)?.name ?? g.sys, by: by, mine: mine)
    }

    private var state: RoomState {
        let me = model.myMember
        var seats: [RoomSeat] = []
        for slot in 0..<model.roster.maxPlayers {
            guard let m = model.roster.members.first(where: { $0.slots.contains(slot) }) else { seats.append(RoomSeat(slot: slot)); continue }
            let isFirst = m.slots.first == slot
            let base = model.name(of: m)
            seats.append(RoomSeat(slot: slot, name: isFirst ? base : "\(base) · guest", you: m.token == me?.token, ready: m.ready, away: m.peerID < 0, guest: !isFirst))
        }
        let watchers = model.roster.members.filter(\.spectator).map { model.name(of: $0) + ($0.token == me?.token ? " (you)" : "") }
        let mine = model.myPick
        let picks = model.roster.picks.map { p in row(p.game, by: p.token == me?.token ? "you" : model.name(ofToken: p.token), mine: p.token == me?.token, id: "pick-" + p.token) }
        let common = model.common.map { g in row(g, mine: mine.map { $0.game.matches(g) } ?? false, id: "common-" + g.key) }
        return RoomState(title: model.roster.pre ? "Pick a game" : model.roster.title.isEmpty ? "Room" : model.roster.title, code: model.lobby.code, qr: model.lobby.inviteQR(scale: 6), inviteURL: model.lobby.inviteURL,
                         seats: seats, watchers: watchers, isHost: model.isHost, connected: model.lobby.isConnected, canStart: model.canStart,
                         started: model.roster.started, spectating: me?.spectator ?? false, myReady: model.ready, error: model.errorText,
                         pre: model.roster.pre, canGoBack: model.isHost && model.lobbyMode && !model.roster.pre && !model.roster.started, picks: picks, common: common)
    }
}

/// In-game overlay: connection quality and graceful "someone is away" handling.
struct NetplayHUD: View {
    var model: NetplayModel
    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                if model.rttMS > 0 { NeonBadge(text: "\(model.rttMS) MS", color: model.rttMS > 150 ? Palette.pink : Palette.mint) }
                if !model.lobby.isConnected { NeonBadge(text: "RECONNECTING", color: Palette.pink) }
            }
            if model.waiting { ParlorToast(text: "Waiting for the other players…", symbol: "person.2", tint: Palette.violet) }
            if let n = model.notice {
                ParlorToast(text: n, symbol: "info.circle", tint: Palette.cyan)
                    .task(id: n) { try? await Task.sleep(nanoseconds: 2_500_000_000); if model.notice == n { model.notice = nil } }
            }
            Spacer()
        }.padding(.top, 44).frame(maxWidth: .infinity).allowsHitTesting(false)
    }
}
