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
}

/// The room: a neon OPEN sign over a diner booth. Four seats, a ticket with the table code and QR, and the ready/start buttons.
/// Wide layouts (iPad, Mac, Apple TV) put the sign and ticket beside the booth.
struct RoomView: View {
    let state: RoomState
    @Binding var name: String
    @Binding var couch: Int
    var onRename: () -> Void = {}
    var onReady: (Bool) -> Void = { _ in }
    var onStart: () -> Void = {}
    var onLeave: () -> Void = {}

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                let wide = geo.size.width > 760
                VStack(spacing: 20 * ten) {
                    topBar
                    if wide {
                        HStack(alignment: .top, spacing: 28 * ten) {
                            VStack(spacing: 20 * ten) { sign; ticket }.frame(maxWidth: .infinity)
                            VStack(spacing: 20 * ten) { booth; yourSeat; actions }.frame(maxWidth: .infinity)
                        }
                    } else {
                        sign; ticket; booth; yourSeat; actions
                    }
                }
                .padding(.horizontal, 20 * ten).padding(.vertical, 16 * ten)
                .frame(maxWidth: wide ? 1100 : 560).frame(maxWidth: .infinity)
            }
        }
    }

    // MARK: pieces

    private var topBar: some View {
        HStack {
            Image("glyph-netplay").renderingMode(.template).resizable().scaledToFit().frame(width: 22 * ten, height: 22 * ten).foregroundStyle(Palette.cyan).accessibilityHidden(true)
            Text(state.isHost ? "You're hosting" : "Waiting for the host").font(PFont.caption).foregroundStyle(Palette.textMuted)
            Spacer()
            Button("Leave", action: onLeave).buttonStyle(.parlor(.secondary, tint: Palette.pink, compact: true))
        }
    }

    private var signWord: (String, Color) {
        if !state.connected { return ("BRB", Palette.violet) }
        if state.started { return ("LIVE", Palette.mint) }
        return ("OPEN", Palette.red)
    }

    private var sign: some View {
        let (word, color) = signWord
        return VStack(spacing: 0) {
            // two chains the sign hangs from
            HStack { Chain(); Spacer(); Chain() }.padding(.horizontal, 44 * ten).frame(height: 22 * ten)
            VStack(spacing: 10 * ten) {
                NeonText(word, color: color, font: PFont.sign(76 * ten), tracking: 8, glow: 22, flicker: state.connected)
                Rectangle().fill(color.opacity(0.5)).frame(height: 1.5).padding(.horizontal, 24)
                VStack(spacing: 4) {
                    Text("NOW PLAYING").font(PFont.arcade(8)).foregroundStyle(Palette.cyan)
                    Text(state.title).font(PFont.title).foregroundStyle(Palette.text).lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.7)
                }
            }
            .padding(.vertical, 22 * ten).padding(.horizontal, 18 * ten).frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Palette.ink.opacity(0.9)))
            .overlay(NeonTube(shape: RoundedRectangle(cornerRadius: 24, style: .continuous), color: Palette.cyan, width: 3, glow: 12))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(word == "OPEN" ? "Room open" : word == "LIVE" ? "Match in progress" : "Reconnecting"). Now playing \(state.title).")
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var ticket: some View {
        if let code = state.code {
            HStack(spacing: 16 * ten) {
                if let qr = state.qr {
                    Image(decorative: qr, scale: 1).interpolation(.none).resizable().scaledToFit()
                        .padding(8).frame(width: 116 * ten, height: 116 * ten)
                        .background(Palette.cream, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .accessibilityLabel("Invite QR code")
                }
                VStack(alignment: .leading, spacing: 6 * ten) {
                    HStack(spacing: 6) { PizzaSlice().frame(width: 18 * ten); Text("TABLE CODE").font(PFont.arcade(8)).foregroundStyle(Palette.pink) }
                    Text(code).font(.system(size: 36 * ten, weight: .heavy, design: .monospaced)).tracking(4).foregroundStyle(Palette.cream).neonGlow(Palette.cyan, radius: 8, strength: 0.7)
                        .lineLimit(1).minimumScaleFactor(0.5).accessibilityLabel("Room code \(code.map(String.init).joined(separator: " "))")
                    #if !os(tvOS)
                    if let url = state.inviteURL {
                        ShareLink(item: url, message: Text("Pull up a chair: join my game of \(state.title) on Parlor")) { Label("Share invite", systemImage: "square.and.arrow.up") }
                            .buttonStyle(.parlor(.secondary, tint: Palette.cyan, compact: true))
                    }
                    #endif
                }
                Spacer(minLength: 0)
            }
            .padding(16 * ten)
            .background(TicketShape().fill(Palette.boothLeather))
            .overlay(TicketShape().stroke(Palette.line, style: StrokeStyle(lineWidth: 1.5)))
            .overlay { TicketShape().stroke(Palette.pink.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [4, 5])).padding(5) }
        }
    }

    private var booth: some View {
        VStack(spacing: 14 * ten) {
            HStack {
                Text("THE BOOTH").font(PFont.arcade(10)).tracking(1).foregroundStyle(Palette.pink).neonGlow(Palette.pink, radius: 6, strength: 0.6)
                Spacer()
                Text("\(state.seats.filter { !$0.isEmpty }.count) of \(state.seats.count) seats").font(PFont.mono).foregroundStyle(Palette.textMuted)
            }
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12 * ten), GridItem(.flexible(), spacing: 12 * ten)], spacing: 12 * ten) {
                ForEach(state.seats) { SeatCard(seat: $0) }
            }
            if !state.watchers.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("AT THE COUNTER").font(PFont.arcade(7)).foregroundStyle(Palette.textMuted)
                    Text(state.watchers.joined(separator: ", ")).font(PFont.caption).foregroundStyle(Palette.text)
                    Spacer()
                }
            }
        }
        .padding(16 * ten)
        .background(RoundedRectangle(cornerRadius: 26, style: .continuous).fill(LinearGradient(colors: [Color(hex: 0x3A1244), Color(hex: 0x1F0F48)], startPoint: .top, endPoint: .bottom)))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Palette.pink.opacity(0.5), lineWidth: 1.5))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Palette.pink.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [5, 4])).padding(5)) // stitching
    }

    private var yourSeat: some View {
        VStack(alignment: .leading, spacing: 12 * ten) {
            Text("YOUR SEAT").font(PFont.arcade(9)).foregroundStyle(Palette.cyan)
            TextField("Your name", text: $name).parlorField(Palette.cyan).onSubmit(onRename)
                #if os(iOS)
                .submitLabel(.done)
                #endif
            #if !os(tvOS)
            if !state.spectating {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Players on this device").font(PFont.caption).foregroundStyle(Palette.textMuted)
                    HStack(spacing: 8) { ForEach(1...4, id: \.self) { n in NeonChip(title: "\(n)", color: Palette.cyan, selected: couch == n) { couch = n } } }
                }
            }
            #endif
        }
        .parlorCard(tint: Palette.cyan.opacity(0.5), radius: 22, padding: 16)
    }

    @ViewBuilder private var actions: some View {
        VStack(spacing: 12 * ten) {
            if let e = state.error { Label(e, systemImage: "exclamationmark.triangle.fill").font(PFont.caption).foregroundStyle(Palette.pink) }
            if !state.spectating {
                Button { onReady(!state.myReady) } label: { Text(state.myReady ? "Not ready" : "I'm ready").frame(maxWidth: .infinity) }
                    .buttonStyle(.parlor(state.myReady ? .secondary : .primary, tint: state.myReady ? Palette.pink : Palette.mint))
                    .disabled(state.error != nil && !state.isHost)
            }
            if state.isHost {
                Button(action: onStart) { Text(state.canStart ? "Start the game" : "Waiting for everyone to be ready").frame(maxWidth: .infinity) }
                    .buttonStyle(.parlor(.primary, tint: Palette.pink)).disabled(!state.canStart)
            } else {
                Text(state.started ? "Joining the match…" : "The host starts the game when everyone is ready.").font(PFont.caption).foregroundStyle(Palette.textMuted).multilineTextAlignment(.center)
            }
        }
    }
}

private struct SeatCard: View {
    let seat: RoomSeat
    var body: some View {
        let c = Avatar.colors[seat.slot % 4]
        VStack(spacing: 8 * ten) {
            if seat.isEmpty {
                PizzaSlice(color: Palette.textFaint).frame(width: 34 * ten).opacity(0.35).frame(height: 52 * ten)
                Text("Open seat").font(PFont.caption).foregroundStyle(Palette.textMuted)
                Text("P\(seat.slot + 1)").font(PFont.arcade(8)).foregroundStyle(Palette.textFaint)
            } else {
                Avatar(name: seat.name, slot: seat.slot, size: 52 * ten)
                Text(seat.name + (seat.you ? " (you)" : "")).font(PFont.callout).foregroundStyle(Palette.text).lineLimit(1).minimumScaleFactor(0.7)
                if seat.away { NeonBadge(text: "AWAY", color: Palette.violet, lit: false) }
                else if seat.ready { NeonBadge(text: "READY", color: Palette.mint) }
                else { NeonBadge(text: "WAITING", color: Palette.pink, lit: false) }
            }
        }
        .frame(maxWidth: .infinity).padding(.vertical, 14 * ten).padding(.horizontal, 8)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(seat.isEmpty ? Palette.ink.opacity(0.35) : Palette.ink.opacity(0.7)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .strokeBorder(seat.isEmpty ? Palette.line : (seat.you ? Palette.cyan : c.opacity(0.7)), style: StrokeStyle(lineWidth: seat.you ? 2.5 : 1.5, dash: seat.isEmpty ? [5, 4] : []))
            .modifier(NeonGlow(color: Palette.cyan, radius: 8, strength: seat.you ? 0.7 : 0)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(seat.isEmpty ? "Seat \(seat.slot + 1), open" : "Seat \(seat.slot + 1), \(seat.name)\(seat.you ? ", you" : ""), \(seat.away ? "away" : seat.ready ? "ready" : "not ready")")
    }
}

private struct Chain: View {
    var body: some View {
        VStack(spacing: 2) { ForEach(0..<4, id: \.self) { _ in Capsule().strokeBorder(Palette.textFaint, lineWidth: 1.5).frame(width: 6, height: 7) } }.accessibilityHidden(true)
    }
}

/// Ticket stub outline.
private struct TicketShape: Shape {
    func path(in r: CGRect) -> Path {
        Path(roundedRect: r, cornerRadius: 18)
    }
}

extension RoomState {
    /// Fixed data for screenshots and previews.
    static func demo(opened: Bool = true) -> RoomState {
        RoomState(title: "Bumper Bash", code: "K7QM", qr: Self.qr("https://example.invalid/parlor/?c=K7QM"), inviteURL: URL(string: "https://example.invalid/parlor/?c=K7QM"),
                  seats: [RoomSeat(slot: 0, name: "Blaine", you: true, ready: true), RoomSeat(slot: 1, name: "Maya", ready: true), RoomSeat(slot: 2, name: "Sam", ready: false), RoomSeat(slot: 3)],
                  watchers: ["Grandpa"], isHost: true, canStart: false, myReady: true)
    }
    static func qr(_ s: String) -> CGImage? {
        let f = CIFilter.qrCodeGenerator(); f.message = Data(s.utf8); f.correctionLevel = "M"
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 6, y: 6)) else { return nil }
        return CIContext().createCGImage(out, from: out.extent)
    }
}
