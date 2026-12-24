// SPDX-License-Identifier: AGPL-3.0-or-later
import CoreImage.CIFilterBuiltins
import SwiftUI

struct RoomSeat: Identifiable, Equatable {
    var slot: Int
    var name = ""
    var you = false
    var ready = false
    var away = false
    var guest = false
    var id: Int { slot }
    var isEmpty: Bool { name.isEmpty }
}

/// One game in the "Pick a game" lists.
struct PickRow: Identifiable {
    var id: String
    var game: NetGame
    var system: String
    /// Who suggested it (suggestion rows only).
    var by: String?
    /// This player's own suggestion.
    var mine = false
    /// Whose library the game is from ("Sam's library"); nil for a game in common.
    var from: String?
    /// One player at a time: the rest of the room watches.
    var solo = false
}

/// Everything the room screen shows, as plain values (so it renders without a network, and in previews and screenshots).
struct RoomState {
    var title: String
    var code: String?
    var qr: CGImage?
    var inviteURL: URL?
    var seats: [RoomSeat]
    var watchers: [String] = []
    var isHost: Bool
    var connected = true
    var canStart = false
    var started = false
    var spectating = false
    var myReady = false
    var error: String?
    /// No game chosen yet: show "Pick a game".
    var pre = false
    /// The host may undo the choice (a room opened without a game, match not started).
    var canGoBack = false
    var picks: [PickRow] = []
    var common: [PickRow] = []
    /// Whether the room may pick from anyone's library, the rows on screen, and how many there are (found by the search, and in all).
    var shelf = ShelfState.closed
    var shelfRows: [PickRow] = []
    var shelfFound = 0
    var shelfTotal = 0
    /// Where the chosen game comes from and runs, when it is one player's.
    var source: String?
    /// This device has one controller in the chosen game, whatever its couch count.
    var oneSeat = false
}

/// The room: a neon OPEN sign over a diner booth. Four seats, a ticket with the table code and QR, and the ready/start buttons.
/// Wide layouts (iPad, Mac) put the sign and ticket beside the booth. Apple TV has its own full-width layout that never scrolls as a page.
struct RoomView: View {
    let state: RoomState
    @Binding var name: String
    @Binding var couch: Int
    var shelfQuery: Binding<String> = .constant("")
    var onRename: () -> Void = {}
    var onReady: (Bool) -> Void = { _ in }
    var onStart: () -> Void = {}
    var onLeave: () -> Void = {}
    var onSuggest: (NetGame) -> Void = { _ in }
    var onUnsuggest: () -> Void = {}
    var onChoose: (NetGame) -> Void = { _ in }
    var onBack: () -> Void = {}
    var onShowMore: () -> Void = {}

    #if os(tvOS)
    private enum Spot: Hashable { case main, row(String) }
    @FocusState private var focus: Spot?

    /// Apple TV: the room is one fixed page. A page there scrolls only to follow focus, and the sign, the ticket and the booth cannot take
    /// focus, so a scrolling page could not be moved back up to them. Only the list of games scrolls, inside its own card.
    var body: some View {
        VStack(spacing: 24) {
            topBar.focusSection()
            HStack(alignment: .top, spacing: 28) {
                if state.pre {
                    VStack(spacing: 28) { sign; ticket }.frame(width: 440)
                    pickSection.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).focusSection()
                    VStack(spacing: 28) { booth; yourSeat; actions }.frame(width: 440).frame(maxHeight: .infinity, alignment: .top).focusSection()
                } else {
                    VStack(spacing: 28) { sign; ticket; yourSeat }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).focusSection()
                    VStack(spacing: 28) { booth; actions }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).focusSection()
                }
            }
        }
        .frame(maxWidth: 1760, maxHeight: .infinity, alignment: .top).frame(maxWidth: .infinity)
        .defaultFocus($focus, .main)
    }
    #else
    var body: some View {
        GeometryReader { geo in
            ScrollView {
                let wide = geo.size.width > 760
                VStack(spacing: 20 * ten) {
                    topBar
                    if wide {
                        HStack(alignment: .top, spacing: 28 * ten) {
                            VStack(spacing: 20 * ten) { sign; ticket; pickSection }.frame(maxWidth: .infinity)
                            VStack(spacing: 20 * ten) { booth; yourSeat; actions }.frame(maxWidth: .infinity)
                        }
                    } else {
                        sign; ticket; pickSection; booth; yourSeat; actions
                    }
                }
                .padding(.horizontal, 20 * ten).padding(.vertical, 16 * ten)
                .frame(maxWidth: wide ? 1100 : 560).frame(maxWidth: .infinity)
            }
        }
    }
    #endif

    // MARK: pieces

    private var topBar: some View {
        HStack {
            Image("glyph-netplay").renderingMode(.template).resizable().scaledToFit().frame(width: 22 * ten, height: 22 * ten).foregroundStyle(Palette.cyan).accessibilityHidden(true)
            Text(state.isHost ? "You're hosting" : "Waiting for the host").font(PFont.caption).foregroundStyle(Palette.textMuted)
            Spacer()
            Button("Leave", action: onLeave).buttonStyle(.parlor(.secondary, compact: true)).accessibilityIdentifier("RoomLeave")
        }
    }

    private var signWord: (String, Color) {
        if !state.connected { return ("BRB", Palette.violet) }
        if state.started { return ("LIVE", Palette.mint) }
        return ("OPEN", Palette.red)
    }

    private var sign: some View {
        let (word, color) = signWord
        return VStack(spacing: 12 * ten) {
            NeonText(word, color: color, font: PFont.sign(72 * ten), tracking: 8, glow: 20)
            VStack(spacing: 2) {
                if state.pre {
                    Text(state.title).font(PFont.title).foregroundStyle(Palette.text).lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.7)
                } else {
                    Text("Now playing").font(PFont.caption).foregroundStyle(Palette.textMuted)
                    Text(state.title).font(PFont.title).foregroundStyle(Palette.text).lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.7)
                    if let s = state.source { Text(s).font(PFont.caption).foregroundStyle(Palette.cyan).multilineTextAlignment(.center) }
                }
            }
        }
        .padding(.vertical, 26 * ten).padding(.horizontal, 18 * ten).frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: Metrics.rSheet, style: .continuous).fill(Palette.ink))
        .overlay(NeonTube(shape: RoundedRectangle(cornerRadius: Metrics.rSheet, style: .continuous), color: Palette.cyan, width: 2.5, glow: 10))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(word == "OPEN" ? "Room open" : word == "LIVE" ? "Match in progress" : "Reconnecting"). \(state.pre ? "Pick a game." : "Now playing \(state.title). \(state.source ?? "")")")
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var ticket: some View {
        if let code = state.code {
            #if os(tvOS)
            let row = state.pre ? AnyLayout(VStackLayout(spacing: 16)) : AnyLayout(HStackLayout(spacing: 32))   // the narrow column stacks it
            row {
                if let qr = state.qr {
                    Image(decorative: qr, scale: 1).interpolation(.none).resizable().scaledToFit()
                        .padding(12).frame(width: 220, height: 220)
                        .background(Palette.cream, in: RoundedRectangle(cornerRadius: Metrics.rSmall, style: .continuous))
                        .accessibilityLabel("Invite QR code")
                }
                VStack(spacing: 4) {
                    Text("Room code").font(PFont.caption).foregroundStyle(Palette.textMuted)
                    Text(code).font(.system(size: 60, weight: .bold, design: .monospaced)).tracking(6).foregroundStyle(Palette.cream)
                        .lineLimit(1).minimumScaleFactor(0.5).accessibilityLabel("Room code \(code.map(String.init).joined(separator: " "))")
                }
            }
            .frame(maxWidth: .infinity).parlorCard(padding: 14)
            #else
            HStack(spacing: 16 * ten) {
                if let qr = state.qr {
                    Image(decorative: qr, scale: 1).interpolation(.none).resizable().scaledToFit()
                        .padding(8).frame(width: 112 * ten, height: 112 * ten)
                        .background(Palette.cream, in: RoundedRectangle(cornerRadius: Metrics.rSmall, style: .continuous))
                        .accessibilityLabel("Invite QR code")
                }
                VStack(alignment: .leading, spacing: 6 * ten) {
                    Text("Room code").font(PFont.caption).foregroundStyle(Palette.textMuted)
                    Text(code).font(.system(size: 36 * ten, weight: .bold, design: .monospaced)).tracking(4).foregroundStyle(Palette.cream)
                        .lineLimit(1).minimumScaleFactor(0.5).accessibilityLabel("Room code \(code.map(String.init).joined(separator: " "))")
                    #if !os(tvOS)
                    if let url = state.inviteURL {
                        ShareLink(item: url, message: Text(state.pre ? "Join my room on Parlor" : "Join my game of \(state.title) on Parlor")) { Label("Share invite", systemImage: "square.and.arrow.up") }
                            .buttonStyle(.parlor(.secondary, compact: true))
                    }
                    #endif
                }
                Spacer(minLength: 0)
            }
            .parlorCard(padding: 16)
            #endif
        }
    }

    #if os(tvOS)
    /// The games: heading and hint stay put, the rows scroll under them. The first row's button takes focus when the room opens.
    private var pickSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Games in common").font(PFont.headline).fixedSize()
                Spacer()
                Text("\(state.common.count) in common").font(PFont.caption).foregroundStyle(Palette.textMuted).fixedSize()
            }
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
            if !state.isHost { Text("Suggest a game. The host chooses.").font(PFont.caption).foregroundStyle(Palette.textMuted) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if !state.picks.isEmpty {
                        Text("Suggestions").font(PFont.caption).foregroundStyle(Palette.textMuted)
                        ForEach(state.picks) { pickRow($0, suggestion: true) }
                    }
                    Text("Games everyone has").font(PFont.caption).foregroundStyle(Palette.textMuted)
                    if state.common.isEmpty {
                        Text(state.shelf == .open ? "Nothing in common yet." : "No game in common yet. Everyone needs the same game in their library.").font(PFont.caption).foregroundStyle(Palette.textFaint)
                    }
                    ForEach(state.common) { pickRow($0, suggestion: false) }
                    shelfSection
                }
                .padding(.horizontal, 14).padding(.vertical, 12)   // room for the focus ring and glow inside the clip
            }
            .padding(.horizontal, -14)
        }
        .parlorCard(padding: 16)
    }
    #else
    @ViewBuilder private var pickSection: some View {
        if state.pre {
            VStack(alignment: .leading, spacing: 12 * ten) {
                HStack {
                    Text("Games in common").font(PFont.headline)
                    Spacer()
                    Text("\(state.common.count) in common").font(PFont.caption).foregroundStyle(Palette.textMuted)
                }
                .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
                if !state.picks.isEmpty {
                    Text("Suggestions").font(PFont.caption).foregroundStyle(Palette.textMuted)
                    ForEach(state.picks) { pickRow($0, suggestion: true) }
                }
                Text("Games everyone has").font(PFont.caption).foregroundStyle(Palette.textMuted)
                if state.common.isEmpty {
                    Text(state.shelf == .open ? "Nothing in common yet." : "No game in common yet. Everyone needs the same game in their library.").font(PFont.caption).foregroundStyle(Palette.textFaint)
                } else {
                    LazyVStack(spacing: 8 * ten) { ForEach(state.common) { pickRow($0, suggestion: false) } }
                }
                shelfSection
                if !state.isHost {
                    Text("Suggest a game. The host chooses.").font(PFont.caption).foregroundStyle(Palette.textMuted)
                }
            }
            .parlorCard(padding: 16)
        }
    }
    #endif

    /// Nothing in common: pick from anyone's library, or the reason this table cannot.
    @ViewBuilder private var shelfSection: some View {
        if state.shelf != .closed {
            Divider().overlay(Palette.line)
            Text("From anyone's library").font(PFont.headline).accessibilityAddTraits(.isHeader)
            Text(shelfNote).font(PFont.caption).foregroundStyle(Palette.textMuted).fixedSize(horizontal: false, vertical: true)
            if state.shelfTotal > 10 {
                TextField("Search \(state.shelfTotal) games", text: shelfQuery).parlorField(Palette.cyan)
                    #if os(iOS)
                    .submitLabel(.search).autocorrectionDisabled()
                    #endif
            }
            if state.shelf == .open, state.shelfRows.isEmpty {
                Text(state.shelfTotal == 0 ? "Getting everyone's games…" : "Nothing matches.").font(PFont.caption).foregroundStyle(Palette.textFaint)
            }
            LazyVStack(spacing: 8 * ten) { ForEach(state.shelfRows) { pickRow($0, suggestion: false) } }
            if state.shelfFound > state.shelfRows.count {
                Button("Show more (\(state.shelfFound - state.shelfRows.count) left)", action: onShowMore).buttonStyle(.parlor(.secondary, compact: true))
            }
        }
    }

    private var shelfNote: String {
        switch state.shelf {
        case .old: "To pick from anyone's library, everyone here needs the newest Parlor."
        case .tv: "Apple TV can't join a game from someone else's library yet."
        case .off: "Nobody at this table can stream a game. A player on iPhone, iPad, Mac, Windows or Linux can."
        default: "Nothing else in common, so pick from anyone's library. Their device runs the game and streams it to everyone else. No game files are copied."
        }
    }

    private func detail(_ r: PickRow, suggestion: Bool) -> String {
        [r.system, r.solo ? "1 player, the rest watch" : nil, suggestion ? "suggested by \(r.by ?? "someone")" : nil].compactMap { $0 }.joined(separator: " · ")
    }

    private func pickRow(_ r: PickRow, suggestion: Bool) -> some View {
        HStack(spacing: 10 * ten) {
            VStack(alignment: .leading, spacing: 2) {
                Text(r.game.title.isEmpty ? r.game.core : r.game.title).font(PFont.callout).foregroundStyle(Palette.text).lineLimit(2)
                if let from = r.from { Text(from).font(PFont.caption).foregroundStyle(Palette.cyan).lineLimit(1) }
                Text(detail(r, suggestion: suggestion)).font(PFont.caption).foregroundStyle(Palette.textMuted).lineLimit(r.from == nil ? 1 : 2)
            }
            Spacer(minLength: 0)
            HStack(spacing: 10 * ten) {
                if r.mine {
                    Button("Withdraw", action: onUnsuggest).buttonStyle(.parlor(.secondary, compact: true))
                } else if !suggestion {
                    Button("Suggest") { onSuggest(r.game) }.buttonStyle(.parlor(.secondary, compact: true))
                }
                if state.isHost {
                    Button("Play this") { onChoose(r.game) }.buttonStyle(.parlor(.primary, compact: true))
                        #if os(tvOS)
                        .focused($focus, equals: isFirst(r) ? .main : .row(r.id))
                        #endif
                }
            }
            #if os(tvOS)
            .fixedSize()   // the title wraps; a button never loses its words
            #endif
        }
        .padding(.vertical, 10 * ten).padding(.horizontal, 12 * ten)
        .background(RoundedRectangle(cornerRadius: Metrics.rCard, style: .continuous).fill(Palette.ink.opacity(0.8)))
        .overlay(RoundedRectangle(cornerRadius: Metrics.rCard, style: .continuous).strokeBorder(r.mine ? Palette.cyan : Palette.line.opacity(0.6), lineWidth: r.mine ? 2 : 1))
    }

    #if os(tvOS)
    private func isFirst(_ r: PickRow) -> Bool { r.id == (state.picks.first ?? state.common.first ?? state.shelfRows.first)?.id }
    #endif

    private var booth: some View {
        VStack(spacing: 12 * ten) {
            HStack {
                Text("The booth").font(PFont.headline)
                Spacer()
                Text("\(state.seats.filter { !$0.isEmpty }.count) of \(state.seats.count) seats").font(PFont.caption).foregroundStyle(Palette.textMuted)
            }
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
            #if os(tvOS)
            VStack(spacing: 12) { ForEach(state.seats) { SeatRow(seat: $0) } }
            #else
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10 * ten), GridItem(.flexible(), spacing: 10 * ten)], spacing: 10 * ten) {
                ForEach(state.seats) { SeatCard(seat: $0) }
            }
            #endif
            if !state.watchers.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Watching").font(PFont.caption).foregroundStyle(Palette.textMuted)
                    Text(state.watchers.joined(separator: ", ")).font(PFont.caption).foregroundStyle(Palette.text)
                    Spacer()
                }
            }
        }
        .parlorCard(padding: 16)
    }

    private var yourSeat: some View {
        VStack(alignment: .leading, spacing: 12 * ten) {
            Text("Your seat").font(PFont.headline)
            TextField("Your name", text: $name).parlorField(Palette.cyan).onSubmit(onRename)
                #if os(iOS)
                .submitLabel(.done)
                #endif
            #if !os(tvOS)
            if !state.spectating && !state.oneSeat {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Players on this device").font(PFont.caption).foregroundStyle(Palette.textMuted)
                    HStack(spacing: 8) { ForEach(1...4, id: \.self) { n in NeonChip(title: "\(n)", color: Palette.cyan, selected: couch == n) { couch = n } } }
                }
            }
            #endif
        }
        .parlorCard(padding: 16)
    }

    @ViewBuilder private var actions: some View {
        VStack(spacing: 12 * ten) {
            if let e = state.error { Label(e, systemImage: "exclamationmark.triangle.fill").font(PFont.caption).foregroundStyle(Palette.pink) }
            if !state.spectating && !state.pre {
                Button { onReady(!state.myReady) } label: { Text(state.myReady ? "Not ready" : "I'm ready").frame(maxWidth: .infinity) }
                    .buttonStyle(.parlor(state.myReady ? .secondary : .primary))
                    .disabled(state.error != nil && !state.isHost)
                    #if os(tvOS)
                    .focused($focus, equals: .main)
                    #endif
            }
            if state.isHost {
                Button(action: onStart) { Text(state.canStart ? "Start the game" : state.pre ? "Pick a game to start" : "Waiting for everyone to be ready").frame(maxWidth: .infinity) }
                    .buttonStyle(.parlor()).disabled(!state.canStart)
                if state.canGoBack {
                    Button(action: onBack) { Text("Back to picking").frame(maxWidth: .infinity) }.buttonStyle(.parlor(.secondary))
                }
            } else {
                Text(state.started ? "Joining the match…" : state.pre ? "The host picks the game." : "The host starts the game when everyone is ready.").font(PFont.caption).foregroundStyle(Palette.textMuted).multilineTextAlignment(.center)
            }
        }
    }
}

#if os(tvOS)
/// One seat as a row: avatar, name, state.
private struct SeatRow: View {
    let seat: RoomSeat
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.rCard, style: .continuous)
        HStack(spacing: 16) {
            if seat.isEmpty {
                Circle().strokeBorder(Palette.line, style: StrokeStyle(lineWidth: 2, dash: [5, 5])).frame(width: 48, height: 48)
                Text("Open seat").font(PFont.callout).foregroundStyle(Palette.textMuted)
                Spacer(minLength: 0)
                Text("P\(seat.slot + 1)").font(PFont.caption).foregroundStyle(Palette.textFaint)
            } else {
                Avatar(name: seat.name, slot: seat.slot, size: 48)
                Text(seat.name + (seat.you ? " (you)" : "")).font(PFont.callout).foregroundStyle(Palette.text).lineLimit(1).minimumScaleFactor(0.7).layoutPriority(1)
                Spacer(minLength: 0)
                if seat.away { Image(systemName: "moon.fill").foregroundStyle(Palette.textMuted) }
                else if seat.ready { Text("Ready").font(PFont.caption.weight(.bold)).foregroundStyle(Palette.mint).fixedSize() }
                else { Text("Waiting").font(PFont.caption).foregroundStyle(Palette.textMuted).fixedSize() }
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .background(shape.fill(Palette.ink.opacity(seat.isEmpty ? 0.4 : 0.8)))
        .overlay(shape.strokeBorder(seat.you ? Palette.cyan : Palette.line.opacity(0.6), lineWidth: seat.you ? 2 : 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(seat.isEmpty ? "Seat \(seat.slot + 1), open" : "Seat \(seat.slot + 1), \(seat.name)\(seat.you ? ", you" : ""), \(seat.away ? "away" : seat.ready ? "ready" : "not ready")")
    }
}
#else
private struct SeatCard: View {
    let seat: RoomSeat
    var body: some View {
        VStack(spacing: 8 * ten) {
            if seat.isEmpty {
                Circle().strokeBorder(Palette.line, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3])).frame(width: 52 * ten, height: 52 * ten)
                Text("Open seat").font(PFont.callout).foregroundStyle(Palette.textMuted)
                Text("P\(seat.slot + 1)").font(PFont.caption).foregroundStyle(Palette.textFaint)
            } else {
                Avatar(name: seat.name, slot: seat.slot, size: 52 * ten)
                Text(seat.name + (seat.you ? " (you)" : "")).font(PFont.callout).foregroundStyle(Palette.text).lineLimit(1).minimumScaleFactor(0.7)
                if seat.away { NeonBadge(text: "AWAY", lit: false) }
                else if seat.ready { NeonBadge(text: "READY", color: Palette.mint) }
                else { NeonBadge(text: "WAITING", lit: false) }
            }
        }
        .frame(maxWidth: .infinity).padding(.vertical, 14 * ten).padding(.horizontal, 8)
        .background(RoundedRectangle(cornerRadius: Metrics.rCard, style: .continuous).fill(Palette.ink.opacity(seat.isEmpty ? 0.4 : 0.8)))
        .overlay(RoundedRectangle(cornerRadius: Metrics.rCard, style: .continuous).strokeBorder(seat.you ? Palette.cyan : Palette.line.opacity(0.6), lineWidth: seat.you ? 2 : 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(seat.isEmpty ? "Seat \(seat.slot + 1), open" : "Seat \(seat.slot + 1), \(seat.name)\(seat.you ? ", you" : ""), \(seat.away ? "away" : seat.ready ? "ready" : "not ready")")
    }
}
#endif

extension RoomState {
    /// Fixed data for screenshots and previews.
    static func demo(opened: Bool = true) -> RoomState {
        RoomState(title: "Bumper Bash", code: "K7QM", qr: Self.qr("https://example.invalid/parlor/?c=K7QM"), inviteURL: URL(string: "https://example.invalid/parlor/?c=K7QM"),
                  seats: [RoomSeat(slot: 0, name: "Alex", you: true, ready: true), RoomSeat(slot: 1, name: "Player 2", ready: true), RoomSeat(slot: 2, name: "Player 3", ready: false), RoomSeat(slot: 3)],
                  watchers: ["Viewer"], isHost: true, canStart: false, myReady: true)
    }
    /// The room before a game is chosen, seen by the host.
    static func demoPicking() -> RoomState {
        func row(_ title: String, _ sys: String, _ name: String) -> PickRow { PickRow(id: title, game: NetGame(core: sys, crc: title, title: title, sys: sys), system: name) }
        var s = demo()
        s.title = "Pick a game"; s.pre = true; s.myReady = false; s.watchers = []
        s.seats = [RoomSeat(slot: 0, name: "Alex", you: true), RoomSeat(slot: 1, name: "Sam"), RoomSeat(slot: 2), RoomSeat(slot: 3)]
        s.common = [row("Bumper Bash", "parlor", "Parlor Arcade"), row("Harbor Lights and the Long Way Home", "genesis", "Mega Drive / Genesis"), row("Pizza Puck", "parlor", "Parlor Arcade"),
                    row("Slice Showdown", "parlor", "Parlor Arcade"), row("Topping Panic", "parlor", "Parlor Arcade")]
        return s
    }
    static func qr(_ s: String) -> CGImage? {
        let f = CIFilter.qrCodeGenerator(); f.message = Data(s.utf8); f.correctionLevel = "M"
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 6, y: 6)) else { return nil }
        return CIContext().createCGImage(out, from: out.extent)
    }
}
