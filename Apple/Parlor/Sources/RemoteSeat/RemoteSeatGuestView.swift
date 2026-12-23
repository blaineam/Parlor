// SPDX-License-Identifier: AGPL-3.0-or-later
#if !os(tvOS)
import SwiftUI
import WebKit
#if canImport(UIKit)
import UIKit
#endif

/// A friend's invite, joined inside Parlor.
struct RemoteInvite: Identifiable, Equatable {
    let url: URL
    var id: String { url.absoluteString }
}

/// The guest's side inside the app: the same seat page a browser gets, without browser bars or full-screen notices, with
/// the screen kept awake and real haptics on the controls.
struct RemoteSeatGuestView: View {
    let invite: RemoteInvite
    /// A seat in a netplay room's streamed game: the room already let this player in, so the page joins by itself.
    var inRoom = false
    /// What the close button does (nil = just close).
    var onLeave: (() -> Void)?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color(red: 0.043, green: 0.031, blue: 0.125).ignoresSafeArea()
            SeatWebView(url: invite.url, joins: inRoom)
            Button { if let onLeave { onLeave() } else { dismiss() } } label: { Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).padding(9).background(.black.opacity(0.55), in: Circle()).foregroundStyle(.white) }
                .buttonStyle(.plain).padding(.leading, 10).padding(.top, 4).accessibilityLabel("Leave the game")
        }
        #if os(iOS)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        #else
        .frame(minWidth: 820, minHeight: 640)
        #endif
    }
}

private final class SeatCoordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    let host: String?
    #if os(iOS)
    private let generator = UIImpactFeedbackGenerator(style: .rigid)
    #endif
    init(host: String?) { self.host = host }

    /// The view only ever shows the seat page on the relay.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        action.request.url?.host == host ? .allow : .cancel
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        #if os(iOS)
        if RemoteSeatPolicy.hapticsAllowed(global: Feedback.hapticsOn, touch: TouchPrefs().resolve(system: nil, game: nil).settings.haptics) { generator.impactOccurred(intensity: 0.8) }
        #endif
    }

    /// Presses the page's own Join button once the page has wired it up (also after its Try again, which reloads).
    private static let joinScript = "(function t(n) { const b = document.getElementById('go'); if (b && b.onclick) b.click(); else if (n < 50) setTimeout(() => t(n + 1), 100); })(0)"

    @MainActor func makeView(url: URL, joins: Bool) -> WKWebView {
        let c = WKWebViewConfiguration()
        c.mediaTypesRequiringUserActionForPlayback = []
        #if os(iOS)
        c.allowsInlineMediaPlayback = true
        #endif
        // Tells the page it is inside Parlor (no "open in the app" offer) and hands it the player's name.
        let name = UserDefaults.standard.string(forKey: "netplay.playerName") ?? ""
        let quoted = (try? JSONSerialization.data(withJSONObject: [name])).flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
        // The page's Haptics button follows the app's own settings (Settings > Haptics, and the touch controls' Haptics).
        let haptics = RemoteSeatPolicy.hapticsAllowed(global: Feedback.hapticsOn, touch: TouchPrefs().resolve(system: nil, game: nil).settings.haptics)
        c.userContentController.addUserScript(WKUserScript(source: "window.__inParlor = true; window.__parlorHaptics = \(haptics); try { const n = \(quoted)[0]; if (n) localStorage.setItem('seat.name', n); } catch (e) {}", injectionTime: .atDocumentStart, forMainFrameOnly: true))
        if joins { c.userContentController.addUserScript(WKUserScript(source: Self.joinScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true)) }
        c.userContentController.add(self, name: "parlorHaptic")
        let v = WKWebView(frame: .zero, configuration: c)
        v.navigationDelegate = self
        #if os(iOS)
        v.isOpaque = false
        v.backgroundColor = .clear
        v.scrollView.isScrollEnabled = false
        #endif
        v.load(URLRequest(url: url))
        return v
    }

    @MainActor static func tearDown(_ v: WKWebView) {
        v.configuration.userContentController.removeScriptMessageHandler(forName: "parlorHaptic")
        v.load(URLRequest(url: URL(string: "about:blank")!))
    }
}

#if os(iOS)
private struct SeatWebView: UIViewRepresentable {
    let url: URL
    let joins: Bool
    func makeCoordinator() -> SeatCoordinator { SeatCoordinator(host: url.host) }
    func makeUIView(context: Context) -> WKWebView { context.coordinator.makeView(url: url, joins: joins) }
    func updateUIView(_ view: WKWebView, context: Context) {}
    static func dismantleUIView(_ view: WKWebView, coordinator: SeatCoordinator) { SeatCoordinator.tearDown(view) }
}
#else
private struct SeatWebView: NSViewRepresentable {
    let url: URL
    let joins: Bool
    func makeCoordinator() -> SeatCoordinator { SeatCoordinator(host: url.host) }
    func makeNSView(context: Context) -> WKWebView { context.coordinator.makeView(url: url, joins: joins) }
    func updateNSView(_ view: WKWebView, context: Context) {}
    static func dismantleNSView(_ view: WKWebView, coordinator: SeatCoordinator) { SeatCoordinator.tearDown(view) }
}
#endif

/// Presents a joined invite over the library.
struct RemoteSeatGuestPresenter: ViewModifier {
    @Binding var invite: RemoteInvite?
    func body(content: Content) -> some View {
        #if os(macOS)
        content.sheet(item: $invite) { RemoteSeatGuestView(invite: $0) }
        #else
        content.fullScreenCover(item: $invite) { RemoteSeatGuestView(invite: $0) }
        #endif
    }
}
#endif
