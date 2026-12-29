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

/// Reads the room the player has: the whole canvas, its safe area, and the fold of a half-open iPhone Duo. The content
/// paints edge to edge and is laid out again, without being rebuilt, whenever any of them changes (rotating, folding,
/// unfolding), so the game keeps running through it.
struct StageRoom<Content: View>: View {
    @ViewBuilder let content: (_ canvas: CGSize, _ safe: SkinInsets, _ hinge: CGRect?) -> Content
    @State private var partlyOpen = false

    var body: some View {
        GeometryReader { outer in
            let i = outer.safeAreaInsets
            GeometryReader { geo in
                content(geo.size, SkinInsets(top: i.top, left: i.leading, bottom: i.bottom, right: i.trailing), hinge(geo))
            }
            .ignoresSafeArea()
        }
        .modifier(HingeWatcher(partlyOpen: $partlyOpen))
    }

    /// The fold, only while the device is partly open. Flat or closed, there is nothing to keep clear of.
    private func hinge(_ geo: GeometryProxy) -> CGRect? {
        #if compiler(>=6.4)   // needs the iOS 27.1 SDK (Xcode 27); GitHub's runners build with Xcode 26 and skip the fold keep-clear
        guard partlyOpen, #available(iOS 27.1, *) else { return nil }
        return geo.reservedRegions(kind: .division, options: .includeInactive).first?.frame
        #else
        return nil
        #endif
    }
}

private struct HingeWatcher: ViewModifier {
    @Binding var partlyOpen: Bool
    func body(content: Content) -> some View {
        #if compiler(>=6.4)
        if #available(iOS 27.1, *) {
            content.onHingeChange { _, new in partlyOpen = new.hinge?.status == .partiallyOpen }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

/// A picture without a skin (a controller is in use, or "No skin") stays above the fold while the device is half open.
struct KeepsAboveFold: ViewModifier {
    @State private var below: CGFloat = 0
    func body(content: Content) -> some View {
        content
            .padding(.bottom, below)
            .background {
                StageRoom { canvas, safe, hinge in
                    let wanted = SkinArranger.horizontalHinge(hinge, canvas: canvas).map { max(0, canvas.height - $0.minY - safe.bottom) } ?? 0
                    Color.clear.onAppear { below = wanted }.onChange(of: wanted) { _, n in below = n }
                }
            }
    }
}

/// The player's stage when a skin is active: shell and background art, the game screen at the skin's rectangle, then controls.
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
    /// A picture that is not the Metal game view (Flash games draw in a web view). Touches that miss every control then
    /// reach it, as they reach the touch screen on a DS.
    var customPicture: AnyView?
    /// The shape of that picture, when it keeps one. Its view cannot be see-through, so on a shell it is made that shape instead.
    var customAspect: CGFloat?

    @Environment(\.displayScale) private var displayScale
    @State private var art: UIImage?

    var body: some View {
        StageRoom { size, safeArea, hinge in
            let safe = display.respectSafeAreas ? safeArea : .zero
            if let (layout, g) = Self.stageLayout(skin: skin, size: size, safe: safe, hinge: hinge, dualScreen: session != nil) {
                let controls = layout.resolve(in: g, controlScale: settings.scale)
                let rects = layout.screenRects(in: g).map(\.rect)
                let skinScreen = session != nil ? rects.dropFirst().reduce(rects.first ?? CGRect(origin: .zero, size: size)) { $0.union($1) } : (rects.first ?? CGRect(origin: .zero, size: size))
                // The picture takes all the room the controls leave (or the whole screen under translucent controls).
                let screen = SkinPictureRegion.rect(layout: layout, geometry: g, container: size, safe: safe, controls: controls, skinScreen: skinScreen, placement: display.controls)
                let onShell = SkinPictureRegion.showsShell(layout: layout, region: screen, container: size, safe: safe)
                let regions = session == nil ? nil : Self.regions(layout: layout, rects: rects, in: screen)
                ZStack(alignment: .topLeading) {
                    SkinBackdrop(background: layout.background)
                    if let decor = layout.decor, !decor.isEmpty { SkinShell(decor: decor, geometry: g) }
                    if let art {
                        Image(uiImage: art).resizable().frame(width: g.mappingRect.width, height: g.mappingRect.height).position(x: g.mappingRect.midX, y: g.mappingRect.midY)
                    }
                    // Two screens apart: the picture view is see-through between them, so each screen gets its own surround.
                    if regions != nil {
                        ForEach(Array(rects.enumerated()), id: \.offset) { _, r in
                            Color(red: 0.03, green: 0.02, blue: 0.08).frame(width: r.width, height: r.height).position(x: r.midX, y: r.midY)
                        }
                    }
                    if let customPicture {
                        let box = onShell ? PictureGeometry.fitted(aspect: customAspect, in: screen.size) : screen.size
                        customPicture.frame(width: box.width, height: box.height).position(x: screen.midX, y: screen.midY)
                    } else {
                        MetalGameView(onShell: onShell) { view in attach(view) }
                            .frame(width: screen.width, height: screen.height)
                            .position(x: screen.midX, y: screen.midY)
                            .accessibilityLabel("Game screen")
                    }
                    if let session {
                        PointerSurface(session: session).frame(width: screen.width, height: screen.height).position(x: screen.midX, y: screen.midY)
                        DSCursor(session: session).frame(width: screen.width, height: screen.height).position(x: screen.midX, y: screen.midY)
                    }
                    SkinOverlay(controls: controls, settings: settings, input: input, suspended: suspended, passThrough: session != nil || customPicture != nil)
                }
                .frame(width: size.width, height: size.height)
                .onAppear { session?.setScreenRegions(regions); session?.setViewSize(screen.size) }
                .onChange(of: regions) { _, n in session?.setScreenRegions(n) }
                .onChange(of: screen.size) { _, n in session?.setViewSize(n) }
                .task(id: "\(skin.id)-\(layout.orientation)-\(Int(g.mappingRect.width))") { await loadArt(layout: layout, size: g.mappingRect.size) }
            }
        }
    }

    /// The layout for this room and the geometry that fits it. Shared with the controller-mode overlay so both place controls
    /// identically. Layouts are chosen by the room there is, not by the kind of device.
    static func stageLayout(skin: Skin, size: CGSize, safe: SkinInsets, hinge: CGRect?, dualScreen: Bool) -> (SkinLayout, SkinGeometry)? {
        if let l = SkinArranger.arrange(skin: skin, canvas: size, safe: safe, hinge: hinge, dualScreen: dualScreen) {
            return (l, SkinGeometry(layout: l, container: size, safeInsets: safe))
        }
        let orientation: SkinOrientation = size.width > size.height ? .landscape : .portrait
        let device: SkinDevice = min(size.width, size.height) >= 600 ? .pad : .phone
        guard let layout = skin.layout(device: device, orientation: orientation) else { return nil }
        return (layout, SkinGeometry(layout: layout, container: size, safeInsets: safe))
    }

    /// For layouts that place the two screens apart: each screen's box inside the picture view.
    static func regions(layout: SkinLayout, rects: [CGRect], in view: CGRect) -> [ScreenRegion]? {
        guard layout.screens.count == 2, rects.count == 2, view.width > 0, view.height > 0 else { return nil }
        let out = zip(layout.screens, rects).compactMap { screen, r -> ScreenRegion? in
            guard let s = screen.source else { return nil }
            return ScreenRegion(source: s.cg, dest: CGRect(x: (r.minX - view.minX) / view.width, y: (r.minY - view.minY) / view.height, width: r.width / view.width, height: r.height / view.height))
        }
        return out.count == 2 ? out : nil
    }

    private func loadArt(layout: SkinLayout, size: CGSize) async {
        guard let name = layout.background.asset, let url = SkinStore.shared.assetURL(skin: skin, name: name) else { art = nil; return }
        let scale = displayScale
        art = await Task.detached { SkinAssets.image(at: url, size: size, scale: scale) }.value
    }
}

/// The controller's shell, behind the picture.
struct SkinShell: View {
    let decor: [SkinDecor]
    let geometry: SkinGeometry
    var body: some View {
        Canvas { context, _ in
            context.withCGContext { cg in
                UIGraphicsPushContext(cg)
                SkinRenderer.draw(decor: decor, geometry: geometry, in: cg)
                UIGraphicsPopContext()
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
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
        StageRoom { size, safe, hinge in
            if let (layout, g) = SkinStage.stageLayout(skin: skin, size: size, safe: respectSafe ? safe : .zero, hinge: hinge, dualScreen: false) {
                // Names printed on a shell would be lost on the picture, so they go back inside the buttons.
                let rest = pad.remaining(layout.resolve(in: g, controlScale: settings.scale)).map { c -> SkinLayout.ResolvedControl in
                    var c = c; c.control.style.caption = nil; return c
                }
                if !rest.isEmpty { SkinOverlay(controls: rest, settings: settings, input: input, suspended: suspended, passThrough: true) }
            }
        }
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
