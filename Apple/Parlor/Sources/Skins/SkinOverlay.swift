// SPDX-License-Identifier: AGPL-3.0-or-later
#if os(iOS)
import MetalKit
import SwiftUI
import UIKit

/// Full-screen multi-touch surface that draws a skin's controls and feeds `InputManager`.
final class SkinTouchView: UIView {
    var onOutput: ((TouchOutput) -> Void)?
    private let router = TouchRouter()
    private var output = TouchOutput()
    private var active: [UITouch: Int] = [:]
    private var nextID = 1
    private var alphaValue = 0.85
    private var haptics = true
    private var hapticStrength = 0.7
    private var generators: [HapticStyle: UIImpactFeedbackGenerator] = [:]

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
        isOpaque = false
    }
    required init?(coder: NSCoder) { fatalError() }

    func configure(controls: [SkinLayout.ResolvedControl], settings: TouchSettings) {
        router.settings = settings
        alphaValue = settings.opacity; haptics = settings.haptics; hapticStrength = settings.hapticStrength
        if controls != router.controls {
            router.setControls(controls); active.removeAll(); output = TouchOutput(); onOutput?(output)
            accessibilityElements = controls.map { c in
                let e = UIAccessibilityElement(accessibilityContainer: self)
                e.accessibilityLabel = c.control.style.label ?? c.control.kind.rawValue
                e.accessibilityTraits = .button
                e.accessibilityFrameInContainerSpace = c.frame
                return e
            }
        }
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        SkinRenderer.draw(controls: router.controls, output: output, alpha: alphaValue, in: ctx)
    }

    private func recompute() {
        var pts: [Int: CGPoint] = [:]
        for (t, id) in active { pts[id] = t.location(in: self) }
        let old = output.pressedControls
        output = router.update(touches: pts)
        if haptics { for i in output.pressedControls.subtracting(old) { tap(router.controls[i].control.haptic ?? .light) } }
        onOutput?(output)
        setNeedsDisplay()
    }

    private func tap(_ s: HapticStyle) {
        let style: UIImpactFeedbackGenerator.FeedbackStyle
        switch s {
        case .none: return
        case .light: style = .light
        case .medium: style = .medium
        case .heavy: style = .heavy
        case .soft: style = .soft
        case .rigid: style = .rigid
        }
        let g = generators[s] ?? UIImpactFeedbackGenerator(style: style)
        generators[s] = g
        g.impactOccurred(intensity: CGFloat(max(0.1, min(1, hapticStrength))))
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches { active[t] = nextID; nextID += 1 }
        recompute()
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { recompute() }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { for t in touches { active[t] = nil }; recompute() }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { for t in touches { active[t] = nil }; recompute() }
}

struct SkinOverlay: UIViewRepresentable {
    let controls: [SkinLayout.ResolvedControl]
    let settings: TouchSettings
    let input: InputManager

    func makeUIView(context: Context) -> SkinTouchView {
        let v = SkinTouchView()
        v.onOutput = { [input] o in input.applyTouch(o) }
        return v
    }
    func updateUIView(_ v: SkinTouchView, context: Context) { v.configure(controls: controls, settings: settings) }
    static func dismantleUIView(_ v: SkinTouchView, coordinator: ()) { v.onOutput?(TouchOutput()) }
}

/// The player's stage when a skin is active: background art, the game screen at the skin's rectangle, then controls.
struct SkinStage: View {
    let skin: Skin
    let settings: TouchSettings
    let input: InputManager
    let attach: (MTKView) -> Void

    @State private var art: UIImage?
    @State private var artKey = ""

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let orientation: SkinOrientation = size.width > size.height ? .landscape : .portrait
            // Foldables (iPhone Duo unfolded) are iPhones with an iPad-sized canvas: pick the layout by the room we have, not the idiom.
            let device: SkinDevice = (UIDevice.current.userInterfaceIdiom == .pad || min(size.width, size.height) >= 600) ? .pad : .phone
            let insets = Self.windowSafeInsets(size)
            if let layout = skin.layout(device: device, orientation: orientation) {
                let g = SkinGeometry(layout: layout, container: size, safeInsets: insets)
                let controls = layout.resolve(in: g, controlScale: settings.scale)
                let screen = layout.screenRects(in: g).first?.rect ?? CGRect(origin: .zero, size: size)
                ZStack(alignment: .topLeading) {
                    SkinBackdrop(background: layout.background)
                    if let art {
                        Image(uiImage: art).resizable().frame(width: g.mappingRect.width, height: g.mappingRect.height).position(x: g.mappingRect.midX, y: g.mappingRect.midY)
                    }
                    MetalGameView { view in attach(view) }
                        .frame(width: screen.width, height: screen.height)
                        .position(x: screen.midX, y: screen.midY)
                        .accessibilityLabel("Game screen")
                    SkinOverlay(controls: controls, settings: settings, input: input)
                }
                .frame(width: size.width, height: size.height)
                .task(id: "\(skin.id)-\(layout.orientation)-\(Int(g.mappingRect.width))") { await loadArt(layout: layout, size: g.mappingRect.size) }
            }
        }
        .ignoresSafeArea()
    }

    /// The window's safe area. Read from UIKit because the stage ignores the SwiftUI safe area to paint edge to edge.
    private static func windowSafeInsets(_ size: CGSize) -> SkinInsets {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let i = scene?.keyWindow?.safeAreaInsets ?? .zero
        // Rotating briefly leaves stale insets; ignore ones that cannot fit the container.
        guard i.left + i.right < size.width, i.top + i.bottom < size.height else { return .zero }
        return SkinInsets(top: i.top, left: i.left, bottom: i.bottom, right: i.right)
    }

    private func loadArt(layout: SkinLayout, size: CGSize) async {
        guard let name = layout.background.asset, let url = SkinStore.shared.assetURL(skin: skin, name: name) else { art = nil; return }
        art = await Task.detached { SkinAssets.image(at: url, size: size) }.value
    }
}

/// Solid colour, or a top-to-bottom fade when the skin sets a second colour.
struct SkinBackdrop: View {
    let background: SkinBackground
    var body: some View {
        if let c2 = background.color2 {
            LinearGradient(colors: [RGBA.color(background.color), RGBA.color(c2)], startPoint: .top, endPoint: .bottom)
        } else { RGBA.color(background.color) }
    }
}

extension RGBA {
    static func color(_ hex: String) -> Color { Color(RGBA.ui(hex, fallback: .black)) }
}
#endif
