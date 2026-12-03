// SPDX-License-Identifier: AGPL-3.0-or-later
import MetalKit
import SwiftUI

/// "Game only" second screens. The game texture is drawn again (same shader) into a separate Metal view that
/// shows nothing else: no controls, no menus, no toasts. The device screen keeps its controls.
///  - iPhone/iPad: AirPlay or a USB-C / HDMI display becomes its own scene (see `ExternalSceneDelegate`).
///  - macOS: a "clean window" (optionally borderless and always on top) that OBS can window-capture.
final class ExternalOutput: @unchecked Sendable {
    static let shared = ExternalOutput()
    private var tap: CaptureRenderTap?
    private var views: [MTKView] = []
    private var integer = true

    /// Called by the player when its renderer is up; any already-connected external screen starts showing the game.
    func bind(_ t: CaptureRenderTap?, integer: Bool = true) {
        for v in views { tap?.removeMirror(v) }
        tap = t; self.integer = integer
        for v in views { t?.addMirror(v, integer: integer) }
    }

    func add(_ v: MTKView) { views.append(v); tap?.addMirror(v, integer: integer) }
    func remove(_ v: MTKView) { views.removeAll { $0 === v }; tap?.removeMirror(v) }

    /// A manual-draw view: the capture tap renders into it once per game frame.
    static func makeMirrorView(device: MTLDevice?) -> MTKView {
        let v = MTKView()
        v.device = device ?? MTLCreateSystemDefaultDevice()
        v.colorPixelFormat = .bgra8Unorm
        v.framebufferOnly = true
        v.isPaused = true; v.enableSetNeedsDisplay = false
        v.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        return v
    }
}

#if os(iOS)
import UIKit

/// The system creates this scene when a screen is connected (AirPlay, USB-C, HDMI).
final class ExternalSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var view: MTKView?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let ws = scene as? UIWindowScene else { return }
        let v = ExternalOutput.makeMirrorView(device: nil)
        let vc = UIViewController(); vc.view = v; vc.view.backgroundColor = .black
        let w = UIWindow(windowScene: ws); w.rootViewController = vc; w.isHidden = false
        window = w; view = v
        ExternalOutput.shared.add(v)
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        if let v = view { ExternalOutput.shared.remove(v) }
        window = nil; view = nil
    }
}

final class ParlorAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let c = UISceneConfiguration(name: connectingSceneSession.configuration.name, sessionRole: connectingSceneSession.role)
        if connectingSceneSession.role == .windowExternalDisplayNonInteractive { c.delegateClass = ExternalSceneDelegate.self }
        return c
    }
}
#endif

#if os(macOS)
import AppKit

/// Borderless (or normal) always-on-top game window for OBS window capture.
final class CleanWindow: NSObject, NSWindowDelegate {
    static let shared = CleanWindow()
    private var window: NSWindow?
    private var view: MTKView?
    var isOpen: Bool { window != nil }

    func open(device: MTLDevice?, title: String, aspect: Double, borderless: Bool, alwaysOnTop: Bool) {
        close()
        let v = ExternalOutput.makeMirrorView(device: device)
        let size = NSSize(width: 960, height: 960 / max(0.5, aspect))
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: borderless ? [.borderless, .resizable] : [.titled, .closable, .resizable, .miniaturizable],
                         backing: .buffered, defer: false)
        w.contentView = v; w.title = "\(title) (game only)"; w.contentAspectRatio = size
        w.level = alwaysOnTop ? .floating : .normal
        w.isMovableByWindowBackground = true; w.isReleasedWhenClosed = false; w.backgroundColor = .black
        w.delegate = self; w.center(); w.makeKeyAndOrderFront(nil)
        window = w; view = v
        ExternalOutput.shared.add(v)
    }

    func close() {
        if let v = view { ExternalOutput.shared.remove(v) }
        window?.delegate = nil; window?.close(); window = nil; view = nil
    }

    func windowWillClose(_ notification: Notification) {
        if let v = view { ExternalOutput.shared.remove(v) }
        window = nil; view = nil
    }
}
#endif
