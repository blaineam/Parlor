// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

/// "Picking up <game> from <device>": what the receiving device shows while it waits for the other device's last save and downloads
/// the game file and the state. It covers Handoff (iPhone, iPad, Mac), the Continue playing shelf and the "Continue on this device" card
/// (Apple TV included). Cancel stops it and leaves the library as it was.
struct HandoffProgressCard: View {
    @State private var sync = SyncService.shared
    var body: some View {
        if let h = sync.handoff {
            ZStack {
                Color.black.opacity(0.55).ignoresSafeArea()
                VStack(spacing: 14) {
                    ProgressView().controlSize(.large).tint(Palette.cyan)
                    Text("Picking up \(h.title)").font(PFont.headline).foregroundStyle(Palette.text).multilineTextAlignment(.center)
                    Text(line(h)).font(PFont.caption).foregroundStyle(Palette.textMuted).multilineTextAlignment(.center)
                    if case .downloading(let p)? = sync.romStates[h.gameID] {
                        ProgressView(value: p).tint(Palette.cyan).frame(maxWidth: 260)
                    }
                    Button("Cancel") { sync.cancelHandoff() }.buttonStyle(.parlor(.secondary, compact: true))
                }
                .padding(24).frame(maxWidth: 380)
                .background(Palette.booth, in: RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).stroke(Palette.line))
            }
            .transition(.opacity)
            .accessibilityElement(children: .contain)
        }
    }

    private func line(_ h: HandoffProgress) -> String {
        let who = h.device.isEmpty ? String(localized: "your other device") : h.device
        switch h.stage {
        case .checking: return String(localized: "Checking iCloud for your latest save…")
        case .waiting: return String(localized: "Waiting for \(who) to finish saving…")
        case .gameFile: return String(localized: "Downloading the game…")
        case .state: return String(localized: "Loading your save…")
        case .ready: return String(localized: "Starting…")
        case .usedOlder: return String(localized: "The newest save hadn't arrived, so it starts from this device.")
        }
    }
}

/// A card at the top of the library while another device has a newer state of a game: continue it here with one tap.
struct ContinueOfferCard: View {
    @State private var sync = SyncService.shared
    let onContinue: (ContinueOffer) -> Void
    var body: some View {
        if let o = sync.offer, sync.handoff == nil {
            HStack(spacing: 14) {
                Group {
                    if let d = o.thumbnail, let img = PlatformImage(data: d) { Image(platform: img).resizable().interpolation(.none).scaledToFill() }
                    else { Rectangle().fill(Theme.violet.opacity(0.25)).overlay(Image(systemName: "play.fill").foregroundStyle(.white.opacity(0.7))) }
                }
                .frame(width: 72, height: 54).clipShape(RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Continue on this device").font(PFont.label(11)).tracking(1).foregroundStyle(Palette.cyan)
                    Text(o.title).font(PFont.headline).foregroundStyle(Palette.text).lineLimit(1)
                    Text(subtitle(o)).font(PFont.caption).foregroundStyle(Palette.textMuted).lineLimit(1)
                }
                Spacer(minLength: 8)
                Button("Not now") { sync.dismissOffer() }.buttonStyle(.parlor(.quiet, compact: true))
                Button("Continue") { onContinue(o) }.buttonStyle(.parlor(.primary, compact: true))
            }
            .padding(12)
            .background(Palette.booth, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Palette.line))
            .padding(.horizontal, 16)
            .accessibilityElement(children: .contain)
        }
    }
    private func subtitle(_ o: ContinueOffer) -> String {
        let when = o.modifiedAt.formatted(.relative(presentation: .named))
        return o.deviceName.isEmpty ? when : String(localized: "From \(o.deviceName), \(when)")
    }
}

/// Over the player when another device took this game over: this one is paused and no longer saves over it.
struct HandoverOverlay: View {
    let gameID: String
    let onClose: () -> Void
    let onPlayHere: () -> Void
    @State private var sync = SyncService.shared
    var body: some View {
        if let h = sync.handover, h.gameID == gameID {
            ZStack {
                Color.black.opacity(0.7).ignoresSafeArea()
                VStack(spacing: 14) {
                    Image(systemName: "arrow.right.circle").font(.system(size: 34)).foregroundStyle(Palette.cyan)
                    Text("Continued on \(h.deviceName)").font(PFont.headline).foregroundStyle(Palette.text).multilineTextAlignment(.center)
                    Text("You picked this game up on \(h.deviceName), so it is paused here. Your progress here is saved.")
                        .font(PFont.caption).foregroundStyle(Palette.textMuted).multilineTextAlignment(.center)
                    Button("Close this game") { sync.acknowledgeHandover(); onClose() }.buttonStyle(.parlor(.primary))
                    Button("Play here instead") { onPlayHere() }.buttonStyle(.parlor(.secondary))
                    Text("Playing here pauses the other device. Both saves are kept in Backups.")
                        .font(PFont.caption).foregroundStyle(Palette.textFaint).multilineTextAlignment(.center)
                }
                .padding(24).frame(maxWidth: 400)
                .background(Palette.booth, in: RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).stroke(Palette.line))
            }
            .transition(.opacity)
            .accessibilityElement(children: .contain)
        }
    }
}
