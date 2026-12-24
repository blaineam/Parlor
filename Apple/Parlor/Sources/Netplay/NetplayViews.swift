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
                if model.streaming { RoomStreamView(model: model, onClose: close) }
                else if let g = model.game { PlayerView(game: g, netplay: model) } else { Text("Starting…") }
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
        return { core, crc, title in
            let same = g.filter { $0.coreID == core && NetGame.crcMatches($0.crc32, crc) }
            // Without a crc (discs, for one) the title tells two games of a system apart.
            return same.first { !crc.isEmpty && !$0.crc32.isEmpty } ?? same.first { String($0.title.prefix(NetGame.maxTitle)) == title } ?? same.first
        }
    }

    /// Changes whenever a game is added, removed, identified or its file arrives, so the offered list stays current.
    private var librarySignature: Int {
        var h = Hasher()
        for g in games { h.combine(g.id); h.combine(g.crc32); h.combine(g.fileName); h.combine(g.coreOverride) }
        return h.finalize()
    }

    /// A plain copy of what the lobby needs from each game; the heavy checks run off the main thread.
    private var libraryEntries: [NetplayModel.LibraryEntry] {
        var ready: [String: Bool] = [:]   // whether the core is in this build; the same few cores over and over
        return games.map { g in
            let core = g.coreID
            let ok = ready[core] ?? (CoreInfo.byID(core).map { $0.isAvailable && !$0.isWebRuntime } ?? false)
            ready[core] = ok
            // A synced row can name a file another device wrote: only a game whose file is here is offered. Native games have no file.
            let path = g.fileName.isEmpty ? nil : (g.romFolder.isEmpty ? g.romURL : g.romStorageURL)?.path
            return NetplayModel.LibraryEntry(core: core, sys: g.systemID, crc: g.crc32, title: g.title, path: path, free: !g.starterID.isEmpty, streams: ok)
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
                    Text("ROOM CODE").font(PFont.label(ten > 1 ? 18 : 9)).tracking(0.8).foregroundStyle(Palette.textMuted)
                    TextField("ABCD", text: $code).parlorField(Palette.cyan)
                        .font(.system(size: 28 * ten, weight: .heavy, design: .monospaced))
                        #if os(iOS)
                        .textInputAutocapitalization(.characters).autocorrectionDisabled()
                        #endif
                    Text("YOUR NAME").font(PFont.label(ten > 1 ? 18 : 9)).tracking(0.8).foregroundStyle(Palette.textMuted)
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
            .padding(24).frame(maxWidth: 520 * ten).frame(maxWidth: .infinity)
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
    @State private var query = ""
    @State private var shown = LobbyScreen.page
    /// Rows of the open shelves shown at first, and added by each Show more: the seats and the ready button sit below them.
    private static let page = 10

    var body: some View {
        RoomView(state: state, name: $name, couch: $model.couch, shelfQuery: $query,
                 onRename: { model.rename(name) }, onReady: { model.setReady($0) }, onStart: { model.start() }, onLeave: onClose,
                 onSuggest: { model.suggest($0) }, onUnsuggest: { model.unsuggest() }, onChoose: { model.choose($0) }, onBack: { model.backToPicking() }, onShowMore: { shown += 30 })
            .onChange(of: query) { _, _ in shown = Self.page }
            .overlay(alignment: .top) {
                if let n = model.notice {
                    ParlorToast(text: n, symbol: "info.circle", tint: Palette.cyan).padding(.top, 60).allowsHitTesting(false)
                        .task(id: n) { try? await Task.sleep(nanoseconds: 4_000_000_000); if model.notice == n { model.notice = nil } }
                }
            }
    }

    private func row(_ g: NetGame, by: String? = nil, mine: Bool = false, id: String) -> PickRow {
        PickRow(id: id, game: g, system: SystemRegistry.system(g.sys)?.name ?? (NativeRuntime.isNative(g.sys) ? GameCollection.arcadeTitle : g.sys), by: by, mine: mine, from: g.owner.isEmpty ? nil : library(g.owner),
                solo: !g.owner.isEmpty && RemoteSeatPolicy.ports(forSystem: g.sys) == 1)
    }

    /// "Sam's library", or "Your library".
    private func library(_ owner: String) -> String { model.isMe(owner) ? "Your library" : "\(model.name(ofToken: owner))'s library" }

    private var source: String? {
        guard model.streaming else { return nil }
        return model.ownsStream ? "From your library. It runs on this device." : "From \(model.ownerName)'s library. It runs on their device."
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
        let common = model.common.map { g in row(g, mine: mine.map { $0.game.owner.isEmpty && $0.game.matches(g) } ?? false, id: "common-" + g.key) }
        let found = LobbyLogic.search(model.shelfGames, query)
        let shelf = found.prefix(shown).enumerated().map { i, g in row(g, mine: mine.map { $0.game.owner == g.owner && $0.game.isEntry(g) } ?? false, id: "shelf-\(i)-" + g.owner + g.key) }
        return RoomState(title: model.roster.pre ? "Pick a game" : model.roster.title.isEmpty ? "Room" : model.roster.title, code: model.lobby.code, qr: model.lobby.inviteQR(scale: 6), inviteURL: model.lobby.inviteURL,
                         seats: seats, watchers: watchers, isHost: model.isHost, connected: model.lobby.isConnected, canStart: model.canStart,
                         started: model.roster.started, spectating: me?.spectator ?? false, myReady: model.ready, error: model.errorText,
                         pre: model.roster.pre, canGoBack: model.isHost && model.lobbyMode && !model.roster.pre && !model.roster.started, picks: picks, common: common,
                         shelf: model.roster.shelf, shelfRows: shelf, shelfFound: found.count, shelfTotal: model.shelfGames.count, source: source, oneSeat: model.streaming && !model.ownsStream)
    }
}

/// A game that runs on one player's device while the rest of the room plays it from there: the player and the table's seats on the owner's
/// device, the seat page everywhere else.
private struct RoomStreamView: View {
    let model: NetplayModel
    let onClose: () -> Void
    @State private var asking = false

    var body: some View {
        ZStack {
            #if os(tvOS)
            wait("\(model.ownerName)'s game is streaming. Apple TV can't show it yet.")
            #else
            if model.ownsStream {
                if let host = model.streamHost, host.phase == .ready, let g = model.game {
                    PlayerView(game: g, remoteSeat: host).environment(\.playerClose, { model.streamOver() })
                } else { wait("Setting up your game for the room…") }
            } else if let url = model.seatURL {
                RemoteSeatGuestView(invite: RemoteInvite(url: url), inRoom: true, onLeave: { asking = true })
            } else { wait("Setting up \(model.ownerName)'s game…") }
            #endif
        }
        .confirmationDialog("Leave the game?", isPresented: $asking, titleVisibility: .visible) {
            if model.isHost { Button("Pick another game") { model.endStream() } }
            Button("Leave the room", role: .destructive, action: onClose)
            Button("Keep playing", role: .cancel) {}
        }
    }

    private func wait(_ text: String) -> some View {
        VStack(spacing: 18) {
            ProgressView().tint(Palette.cyan)
            Text(text).font(PFont.body).foregroundStyle(Palette.textMuted).multilineTextAlignment(.center)
            Button("Leave") { asking = true }.buttonStyle(.parlor(.secondary, compact: true))
        }.padding(24)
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
