// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

/// Online play for the Nintendo DS and the PSP: community-run servers other emulators already use. Reached from Settings > Systems and cores >
/// a system, and from the pause menu. Off until the player turns it on and accepts the privacy notice; nothing connects from this screen except
/// "Test connection" (see OnlineProbe) and the game itself once it is running.
@MainActor @Observable
final class OnlinePlayModel {
    let system: OnlineSystem
    @ObservationIgnored let store: OnlineStore
    var profile: OnlineProfile
    var nickname: String
    var accepted: Bool
    var askNotice = false
    var testing = false
    var outcome: OnlineProbe.Outcome?
    /// Set when something changed that a running game only picks up at its next start.
    var changedWhileRunning = false
    let installed: Bool

    init(system: OnlineSystem, store: OnlineStore = .shared) {
        self.system = system; self.store = store
        profile = store.profile(system); nickname = store.nickname; accepted = store.noticeAccepted
        installed = OnlineLauncher.coreInstalled(system)
    }

    var servers: [OnlineServer] { OnlineCatalog.servers(system) }
    var isCustom: Bool { profile.serverID == OnlineServer.customID }
    var selected: OnlineServer? { isCustom ? nil : OnlineCatalog.server(system, id: profile.serverID) }
    var customCheck: (host: String?, problem: OnlineHostInput.Problem?) { OnlineHostInput.check(profile.customHost) }
    /// The address the next test or game would use, if there is a usable one.
    var host: String? { isCustom ? customCheck.host : selected?.host }
    var live: Bool { profile.enabled && accepted && installed }

    func setEnabled(_ on: Bool) {
        if on && !accepted { askNotice = true; return }
        profile.enabled = on; store.setEnabled(system, on); changedWhileRunning = true
    }
    func accept() { store.acceptNotice(); accepted = true; askNotice = false; setEnabled(true) }
    func setServer(_ id: String) { profile.serverID = id; profile.lastResolved = ""; store.setServer(system, id); outcome = nil; changedWhileRunning = true }
    func setCustom(_ text: String) { profile.customHost = text; store.setCustom(system, text); outcome = nil; changedWhileRunning = true }
    func setNickname(_ text: String) {
        let c = OnlineStore.cleanNickname(text)
        nickname = c; store.setNickname(c); changedWhileRunning = true
    }

    func test() async {
        guard let host else { return }
        testing = true; outcome = nil
        let r = await OnlineProbe.test(system: system, host: host)
        outcome = r; testing = false
        if let ip = r.resolved, system == .psp { store.setResolved(system, ip); profile.lastResolved = ip }
    }
}

struct OnlinePlayView: View {
    @State private var model: OnlinePlayModel
    let session: PlayerSession?
    var onRestart: (() -> Void)?

    init(system: OnlineSystem, session: PlayerSession? = nil, onRestart: (() -> Void)? = nil) {
        _model = State(initialValue: OnlinePlayModel(system: system))
        self.session = session; self.onRestart = onRestart
    }

    var body: some View {
        List {
            aboutSection
            if !model.installed { ParlorSection("Not available yet", tint: Palette.pink) { ParlorNotice(OnlineText.unavailable(model.system), symbol: "exclamationmark.circle") } }
            switchSection
            serverSection
            nicknameSection
            testSection
            hintSection
            if session != nil && model.changedWhileRunning && model.live { restartSection }
            ParlorSection("Good to know", tint: Palette.cyan) {
                Text("These servers are run by volunteers and are not affiliated with Parlor, Nintendo or Sony. They can change their rules or go offline at any time. Server lists last checked \(OnlineCatalog.reviewed). Parlor never sends your games, your library or your device name.")
                    .font(PFont.caption).foregroundStyle(Palette.textMuted).fixedSize(horizontal: false, vertical: true).parlorReadable(radius: Metrics.rSmall)
            }
        }
        .parlorList().parlorRows()
        .parlorScreen(tint: Palette.cyan, floor: false)
        .navigationTitle("Online play: \(model.system.shortName)")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .alert(OnlineText.noticeTitle, isPresented: $model.askNotice) {
            Button(OnlineText.consent) { model.accept() }
            Button("Not now", role: .cancel) {}
        } message: { Text(OnlineText.notice) }
    }

    // MARK: sections

    private var aboutSection: some View {
        ParlorSection("What this is", tint: Palette.cyan) {
            Text(OnlineText.whatItIs).font(PFont.callout).foregroundStyle(Palette.textMuted).fixedSize(horizontal: false, vertical: true)
            Text(OnlineGameHints.general(model.system)).font(PFont.callout).foregroundStyle(Palette.textMuted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var switchSection: some View {
        ParlorSection("Online play", tint: Palette.violet) {
            Toggle(isOn: Binding(get: { model.profile.enabled && model.accepted }, set: { model.setEnabled($0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Play \(model.system.shortName) games online").font(PFont.body)
                    Text(model.live ? "On: games on \(model.system.shortName) may connect to the server below." : "Off: no \(model.system.shortName) game connects to anything.")
                        .font(PFont.caption).foregroundStyle(Palette.textMuted).fixedSize(horizontal: false, vertical: true)
                }
            }.toggleStyle(.parlor).disabled(!model.installed)
        } footer: { Text(model.accepted ? "You accepted the privacy notice on this device." : "Turning this on shows a short privacy notice first.") }
    }

    private var serverSection: some View {
        ParlorSection(model.system.serverNoun.capitalizedFirst, tint: Palette.cyan) {
            ForEach(model.servers) { s in
                Button { model.setServer(s.id) } label: { serverRow(s) }.parlorRows()
            }
            Button { model.setServer(OnlineServer.customID) } label: {
                row(title: "Custom address", subtitle: model.system == .nds ? "A DNS server you trust, four numbers like 178.62.43.212." : "A server's name or IPv4 address, like play.example.org.", selected: model.isCustom)
            }.parlorRows()
            if model.isCustom {
                TextField(model.system == .nds ? "DNS server address" : "Server address", text: Binding(get: { model.profile.customHost }, set: { model.setCustom($0) })).parlorFieldText()
                    .font(PFont.body)
                    #if !os(macOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .autocorrectionDisabled()
                    .accessibilityLabel("Custom server address")
                if let p = model.customCheck.problem { ParlorNotice(p.message, symbol: p.blocking ? "exclamationmark.circle" : "info.circle") }
            }
        } footer: { Text(model.system == .psp ? "Everyone in a room must use the same server. Parlor connects on the Ad Hoc port (\(OnlineCatalog.pspPort))." : "The server decides which games work. Its address becomes the console's DNS server.") }
    }

    private func serverRow(_ s: OnlineServer) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            row(title: s.name, subtitle: "\(s.host) · \(s.region)" + (s.note.isEmpty ? "" : " · \(s.note)"), selected: model.profile.serverID == s.id)
            #if !os(tvOS)
            if model.profile.serverID == s.id, let url = URL(string: s.source) {
                Link(destination: url) { Label("About this server", systemImage: "arrow.up.right.square").font(PFont.caption) }.foregroundStyle(Palette.cyan).padding(.leading, 28)
            }
            #endif
        }
    }

    private func row(title: String, subtitle: String, selected: Bool) -> some View {
        HStack(alignment: .top, spacing: 12 * ten) {
            Image(systemName: selected ? "largecircle.fill.circle" : "circle").foregroundStyle(selected ? Palette.cyan : Palette.textFaint).frame(width: 22).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(PFont.body).foregroundStyle(Palette.text)
                Text(subtitle).font(PFont.caption).foregroundStyle(Palette.textMuted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private var nicknameSection: some View {
        ParlorSection("Nickname", tint: Palette.pink) {
            TextField("Nickname", text: Binding(get: { model.nickname }, set: { model.setNickname($0) })).parlorFieldText()
                .font(PFont.body)
                #if !os(macOS)
                .textInputAutocapitalization(.never)
                #endif
                .autocorrectionDisabled()
                .accessibilityLabel("Nickname")
        } footer: {
            Text(model.system == .psp ? "Shown to the other players and to the server. Up to \(OnlineStore.nicknameLimit) letters, numbers, spaces, - and _. Leave empty for the core's default." : "Shown to other players where the game uses the console's name. Many DS games ask for a name in the game itself.")
        }
    }

    private var testSection: some View {
        ParlorSection("Check the server", tint: Palette.mint) {
            Button { Task { await model.test() } } label: {
                ParlorRow(title: model.testing ? "Testing…" : "Test connection", subtitle: model.system == .psp ? "Opens one connection to the server and closes it." : "Asks the DNS server one question.", symbol: "antenna.radiowaves.left.and.right", tint: Palette.mint)
            }.disabled(model.host == nil || model.testing)
            if let o = model.outcome {
                ParlorNotice(o.message, symbol: o.kind == .ok ? "checkmark.circle" : "exclamationmark.triangle", tint: o.kind == .ok ? Palette.mint : Palette.pink)
            }
        } footer: { Text("Only runs when you tap it. It sends no nickname, no game and no device name.") }
    }

    @ViewBuilder private var hintSection: some View {
        if let s = session, let h = OnlineGameHints.hint(system: model.system, title: s.game.title) {
            ParlorSection(h.title, tint: Palette.violet) {
                Text(h.text).font(PFont.callout).foregroundStyle(Palette.textMuted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var restartSection: some View {
        ParlorSection("Restart needed", tint: Palette.pink) {
            ParlorNotice("Online settings are read when a game starts.", symbol: "arrow.clockwise")
            Button { session?.restartKeepingPlace(); onRestart?() } label: { ParlorRow(title: "Restart game", subtitle: "Reopens the core and returns you to where you were", symbol: "arrow.clockwise", tint: Palette.pink) }
        }
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
