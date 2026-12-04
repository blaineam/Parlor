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
    private var tracker = TouchTracker<UITouch>()
    private var lastSize = CGSize.zero
    private var observers: [NSObjectProtocol] = []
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
    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    /// Let go of every finger and every pressed control. Called whenever UIKit might not deliver `touchesEnded`/`touchesCancelled`:
    /// the app resigns, the view leaves the window, the layout changes, a sheet covers the picture.
    func releaseAll() {
        tracker.reset()
        router.releaseAll()
        let had = output != TouchOutput()
        output = TouchOutput()
        if had { onOutput?(output) }
        setNeedsDisplay()
    }

    var passThrough = false
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard passThrough else { return super.point(inside: point, with: event) }
        return router.controls.contains { $0.hitFrame.contains(point) }
    }

    /// While a menu or sheet is up the overlay neither draws presses nor sends them.
    var suspended = false {
        didSet { if suspended && !oldValue { releaseAll() }; isUserInteractionEnabled = !suspended }
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        observers.forEach(NotificationCenter.default.removeObserver); observers = []
        if newWindow == nil { releaseAll(); return }
        let nc = NotificationCenter.default
        for n in [UIApplication.willResignActiveNotification, UIApplication.didEnterBackgroundNotification, UIApplication.willTerminateNotification] {
            observers.append(nc.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in self?.releaseAll() })
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != lastSize { lastSize = bounds.size; releaseAll() }   // rotation or resize: old positions mean nothing
    }

    func configure(controls: [SkinLayout.ResolvedControl], settings: TouchSettings) {
        router.settings = settings
        alphaValue = settings.opacity; haptics = settings.haptics; hapticStrength = settings.hapticStrength
        if controls != router.controls {
            router.setControls(controls); tracker.reset(); output = TouchOutput(); onOutput?(output)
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
        // A touch that already ended or was cancelled is never counted, even if its end event was missed.
        let pts = tracker.snapshot { t in (t.phase == .ended || t.phase == .cancelled) ? nil : t.location(in: self) }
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
        tracker.begin(touches)
        recompute()
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { recompute() }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { tracker.end(touches); recompute() }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { tracker.end(touches); recompute() }
}

struct SkinOverlay: UIViewRepresentable {
    let controls: [SkinLayout.ResolvedControl]
    let settings: TouchSettings
    let input: InputManager
    var suspended = false
    /// Only the controls themselves take touches; everything else falls through to the views underneath.
    var passThrough = false

    func makeUIView(context: Context) -> SkinTouchView {
        let v = SkinTouchView()
        v.onOutput = { [input] o in input.applyTouch(o) }
        return v
    }
    func updateUIView(_ v: SkinTouchView, context: Context) { v.suspended = suspended; v.passThrough = passThrough; v.configure(controls: controls, settings: settings) }
    static func dismantleUIView(_ v: SkinTouchView, coordinator: ()) { v.onOutput?(TouchOutput()) }
}

/// The player's stage when a skin is active: background art, the game screen at the skin's rectangle, then controls.
struct SkinStage: View {
    let skin: Skin
    let settings: TouchSettings
    let input: InputManager
    var suspended = false
    let attach: (MTKView) -> Void
    /// Set for systems with a touch screen (Nintendo DS): the skin's screens together are the picture's box, and a finger
    /// on it (outside the controls) drives the touch screen through the renderer's own mapping.
    var session: PlayerSession?
    /// Picture settings that shape the stage: safe areas and where the controls sit relative to the picture.
    var display = DisplaySettings()

    @State private var art: UIImage?
    @State private var artKey = ""

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            if let (layout, g, safe) = Self.stageMetrics(skin: skin, size: size, respectSafe: display.respectSafeAreas) {
                let controls = layout.resolve(in: g, controlScale: settings.scale)
                let rects = layout.screenRects(in: g).map(\.rect)
                let skinScreen = session != nil ? rects.dropFirst().reduce(rects.first ?? CGRect(origin: .zero, size: size)) { $0.union($1) } : (rects.first ?? CGRect(origin: .zero, size: size))
                // The picture takes all the room the controls leave (or the whole screen under translucent controls).
                let screen = SkinPictureRegion.rect(layout: layout, geometry: g, container: size, safe: safe, controls: controls, skinScreen: skinScreen, placement: display.controls)
                ZStack(alignment: .topLeading) {
                    SkinBackdrop(background: layout.background)
                    if let art {
                        Image(uiImage: art).resizable().frame(width: g.mappingRect.width, height: g.mappingRect.height).position(x: g.mappingRect.midX, y: g.mappingRect.midY)
                    }
                    MetalGameView { view in attach(view) }
                        .frame(width: screen.width, height: screen.height)
                        .position(x: screen.midX, y: screen.midY)
                        .accessibilityLabel("Game screen")
                    if let session {
                        PointerSurface(session: session).frame(width: screen.width, height: screen.height).position(x: screen.midX, y: screen.midY)
                        DSCursor(session: session).frame(width: screen.width, height: screen.height).position(x: screen.midX, y: screen.midY)
                    }
                    SkinOverlay(controls: controls, settings: settings, input: input, suspended: suspended, passThrough: session != nil)
                }
                .frame(width: size.width, height: size.height)
                .onAppear { session?.setViewSize(screen.size) }
                .onChange(of: screen.size) { _, n in session?.setViewSize(n) }
                .task(id: "\(skin.id)-\(layout.orientation)-\(Int(g.mappingRect.width))") { await loadArt(layout: layout, size: g.mappingRect.size) }
            }
        }
        .ignoresSafeArea()
    }

    /// The layout for this container and the geometry that fits it. Shared with the controller-mode overlay so both place controls identically.
    static func metrics(skin: Skin, size: CGSize, respectSafe: Bool = true) -> (SkinLayout, SkinGeometry)? {
        stageMetrics(skin: skin, size: size, respectSafe: respectSafe).map { ($0.0, $0.1) }
    }

    /// Like `metrics`, plus the safe-area insets in force (zero when the player lets the picture reach the screen edges).
    static func stageMetrics(skin: Skin, size: CGSize, respectSafe: Bool) -> (SkinLayout, SkinGeometry, SkinInsets)? {
        let orientation: SkinOrientation = size.width > size.height ? .landscape : .portrait
        // Foldables (iPhone Duo unfolded) are iPhones with an iPad-sized canvas: pick the layout by the room we have, not the idiom.
        let device: SkinDevice = (UIDevice.current.userInterfaceIdiom == .pad || min(size.width, size.height) >= 600) ? .pad : .phone
        guard let layout = skin.layout(device: device, orientation: orientation) else { return nil }
        let safe = respectSafe ? windowSafeInsets(size) : .zero
        return (layout, SkinGeometry(layout: layout, container: size, safeInsets: safe), safe)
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

/// Controller mode: the game uses the whole screen and only the controls the connected controller lacks (a missing Select, say)
/// float over it, where the skin put them. Touches outside those controls fall through to the picture and the top bar.
struct ControllerLeftovers: View {
    let skin: Skin
    let pad: PadCapabilities
    let settings: TouchSettings
    let input: InputManager
    var suspended = false
    var respectSafe = true

    var body: some View {
        GeometryReader { geo in
            if let (layout, g) = SkinStage.metrics(skin: skin, size: geo.size, respectSafe: respectSafe) {
                let rest = pad.remaining(layout.resolve(in: g, controlScale: settings.scale))
                if !rest.isEmpty { SkinOverlay(controls: rest, settings: settings, input: input, suspended: suspended, passThrough: true) }
            }
        }
        .ignoresSafeArea()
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
