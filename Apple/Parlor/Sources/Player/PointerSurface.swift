// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

/// Transparent layer over the game picture that turns a finger (iPhone, iPad) or the mouse (Mac) into the touch screen
/// of systems that have one (the bottom Nintendo DS screen). It only reports positions; `PlayerSession.pointerMoved`
/// maps them through what the renderer really draws, so letterboxing and scaling modes land on the right pixel.
#if os(iOS)
import UIKit

final class PointerTouchView: UIView {
    var onMove: ((CGPoint, CGSize) -> Void)?
    var onUp: (() -> Void)?
    private var tracked: UITouch?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear; isOpaque = false; isMultipleTouchEnabled = false
    }
    required init?(coder: NSCoder) { fatalError() }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard tracked == nil, let t = touches.first else { return }
        tracked = t; onMove?(t.location(in: self), bounds.size)
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = tracked, touches.contains(t) else { return }
        onMove?(t.location(in: self), bounds.size)
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = tracked, touches.contains(t) else { return }
        tracked = nil; onUp?()
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { touchesEnded(touches, with: event) }
}

struct PointerSurface: UIViewRepresentable {
    let session: PlayerSession
    func makeUIView(context: Context) -> PointerTouchView {
        let v = PointerTouchView()
        v.onMove = { [session] p, size in session.pointerMoved(p, in: size) }
        v.onUp = { [session] in session.pointerReleased() }
        v.accessibilityLabel = "Touch screen"
        return v
    }
    func updateUIView(_ v: PointerTouchView, context: Context) {}
}
#elseif os(macOS)
import AppKit

final class PointerMouseView: NSView {
    var onMove: ((CGPoint, CGSize) -> Void)?
    var onUp: (() -> Void)?
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onMove?(convert(event.locationInWindow, from: nil), bounds.size) }
    override func mouseDragged(with event: NSEvent) { onMove?(convert(event.locationInWindow, from: nil), bounds.size) }
    override func mouseUp(with event: NSEvent) { onUp?() }
}

struct PointerSurface: NSViewRepresentable {
    let session: PlayerSession
    func makeNSView(context: Context) -> PointerMouseView {
        let v = PointerMouseView()
        v.onMove = { [session] p, size in session.pointerMoved(p, in: size) }
        v.onUp = { [session] in session.pointerReleased() }
        return v
    }
    func updateNSView(_ v: PointerMouseView, context: Context) {}
}
#else
/// tvOS has no touch or mouse: the cursor (`DSCursor`) is driven by a controller.
struct PointerSurface: View { let session: PlayerSession; var body: some View { Color.clear.allowsHitTesting(false) } }
#endif

/// Round on-screen cursor for controller-driven touch (shown when a stick moves it, always on Apple TV).
struct DSCursor: View {
    let session: PlayerSession
    var body: some View {
        GeometryReader { geo in
            if session.hasTouchScreen, session.cursorVisible, let p = session.cursorViewPoint(in: geo.size) {
                Circle().strokeBorder(Color.white, lineWidth: 2).background(Circle().fill(Color.white.opacity(0.25)))
                    .frame(width: 26, height: 26).shadow(color: .black.opacity(0.6), radius: 2)
                    .position(p)
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// The game picture plus, for touch-screen systems, the finger/mouse layer and the cursor.
struct GameSurface: View {
    let session: PlayerSession
    var body: some View {
        MetalGameView { view in session.attach(view: view) }
            .accessibilityLabel("Game screen")
            .overlay { if session.hasTouchScreen { PointerSurface(session: session) } }
            .overlay { DSCursor(session: session) }
            .background(GeometryReader { g in Color.clear.onAppear { session.setViewSize(g.size) }.onChange(of: g.size) { _, n in session.setViewSize(n) } })
    }
}
