// SPDX-License-Identifier: AGPL-3.0-or-later
#if os(tvOS)
import GameController
import SwiftUI
import UIKit

/// The Siri Remote as a basic controller (see `RemotePad` for the rules). Two sources feed it and either can press:
///  - the touch surface through GameController's micro gamepad (swipes become D-pad directions), and
///  - the clicks through UIKit presses (clickpad edges = D-pad, centre click = A, Play/Pause = Start).
/// Menu is not a pad button: it opens the pause menu (`SiriRemoteSurface.onMenu`).
final class RemoteInput: @unchecked Sendable {
    static let shared = RemoteInput()
    private let lock = NSLock()
    private var edges: Set<RemoteDirection> = []
    private var select = false
    private var playPause = false

    func press(_ type: UIPress.PressType, down: Bool) {
        lock.lock(); defer { lock.unlock() }
        switch type {
        case .select: select = down
        case .playPause: playPause = down
        case .upArrow: if down { edges.insert(.up) } else { edges.remove(.up) }
        case .downArrow: if down { edges.insert(.down) } else { edges.remove(.down) }
        case .leftArrow: if down { edges.insert(.left) } else { edges.remove(.left) }
        case .rightArrow: if down { edges.insert(.right) } else { edges.remove(.right) }
        default: break
        }
    }
    func releaseAll() { lock.lock(); edges = []; select = false; playPause = false; lock.unlock() }

    /// RetroPad bits for what the remote is doing right now (called from the emulation thread).
    func mask(micro: GCMicroGamepad?) -> UInt16 {
        lock.lock()
        var s = RemoteState(edges: edges, select: select, playPause: playPause)
        lock.unlock()
        if let m = micro {
            s.x = m.dpad.xAxis.value; s.y = m.dpad.yAxis.value
            s.select = s.select || m.buttonA.isPressed
            s.playPause = s.playPause || m.buttonX.isPressed
        }
        return RemotePad.mask(s)
    }
}

/// Shown in the pause menu and Controllers settings while the remote is the controller.
struct SiriRemoteHintSection: View {
    @State private var hub = ControllerHub.shared
    var body: some View {
        if hub.remoteActsAsController {
            ParlorSection("Siri Remote", tint: Palette.cyan) {
                ParlorRow(title: "The Siri Remote is your controller", subtitle: "No game controller is paired, so the remote plays for you: swipe or click its edges to move, click the middle for A, Play/Pause for Start, Menu to pause. A game controller takes over as soon as it connects.", symbol: "appletvremote.gen4", tint: Palette.cyan).parlorReadable(radius: Metrics.rSmall)
            }
        }
    }
}

/// An invisible, focusable surface behind the picture while a game is up. It is the only thing the focus engine can land on, so the
/// remote's clicks arrive here as presses, and Menu opens the pause menu instead of leaving the game.
struct SiriRemoteSurface: UIViewControllerRepresentable {
    var onMenu: () -> Void
    func makeUIViewController(context: Context) -> SurfaceController { let c = SurfaceController(); c.onMenu = onMenu; return c }
    func updateUIViewController(_ c: SurfaceController, context: Context) { c.onMenu = onMenu }

    final class SurfaceController: GCEventViewController {
        var onMenu: () -> Void = {}
        private final class FocusView: UIView { override var canBecomeFocused: Bool { true } }

        override func loadView() { view = FocusView() }
        override func viewDidLoad() {
            super.viewDidLoad()
            let menu = UITapGestureRecognizer(target: self, action: #selector(menuPressed))
            menu.allowedPressTypes = [NSNumber(value: UIPress.PressType.menu.rawValue)]
            view.addGestureRecognizer(menu)
        }
        @objc private func menuPressed() { onMenu() }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            ControllerHub.shared.refresh()   // pick up the remote's micro gamepad
            setGameInput(enabled: true)
            setNeedsFocusUpdate(); updateFocusIfNeeded()
        }
        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            setGameInput(enabled: false)
            RemoteInput.shared.releaseAll()
        }
        /// While a game is up the remote's swipes belong to the game (GameController micro gamepad), not to UIKit focus movement.
        /// `GCEventViewController` routes controller events to the game while this controller's view is the focused one.
        private func setGameInput(enabled: Bool) { controllerUserInteractionEnabled = !enabled }

        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) { route(presses, down: true, event: event) }
        override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) { route(presses, down: false, event: event) }
        override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) { route(presses, down: false, event: event) }
        private func route(_ presses: Set<UIPress>, down: Bool, event: UIPressesEvent?) {
            var rest = Set<UIPress>()
            for p in presses {
                switch p.type {
                case .select, .playPause, .upArrow, .downArrow, .leftArrow, .rightArrow: RemoteInput.shared.press(p.type, down: down)
                default: rest.insert(p)
                }
            }
            if !rest.isEmpty { if down { super.pressesBegan(rest, with: event) } else { super.pressesEnded(rest, with: event) } }
        }
    }
}
#endif
