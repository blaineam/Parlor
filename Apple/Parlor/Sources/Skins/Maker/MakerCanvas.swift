// SPDX-License-Identifier: AGPL-3.0-or-later
#if os(iOS)
import SwiftUI
import UIKit

/// Direct-manipulation canvas. Draws with the same `SkinRenderer` and geometry the player uses, so what you
/// see is what plays. In play mode it routes touches through the real `TouchRouter` instead of editing.
final class MakerCanvasView: UIView {
    struct State: Equatable {
        var layout: SkinLayout
        var selection: String?
        var grid: Double
        var snapping: Bool
        var safeArea: Bool
        var play: Bool
        var image: UIImage?
        var aspect: Double
        static func == (a: State, b: State) -> Bool {
            a.layout == b.layout && a.selection == b.selection && a.grid == b.grid && a.snapping == b.snapping && a.safeArea == b.safeArea
                && a.play == b.play && a.image === b.image && a.aspect == b.aspect
        }
    }
    var state: State? { didSet { if state != oldValue { router.setControls(playControls()); setNeedsDisplay(); rebuildAccessibility() } } }
    var onSelect: ((String?) -> Void)?
    var onFrame: ((String, SkinRect) -> Void)?
    var onEnd: (() -> Void)?
    var onNudge: ((String, Double, Double) -> Void)?
    var onPressed: (([String]) -> Void)?

    private let router = TouchRouter()
    private var output = TouchOutput()
    private var guides: [SkinEditing.Guide] = []
    private var dragID: String?, startFrame = SkinRect(x: 0, y: 0, w: 0, h: 0), startPoint = CGPoint.zero, resizing = false, moved = false
    private var playTouches: [UITouch: Int] = [:], nextTouch = 1
    private var generators: [HapticStyle: UIImpactFeedbackGenerator] = [:]

    override init(frame: CGRect) {
        super.init(frame: frame); backgroundColor = .clear; isOpaque = false; isMultipleTouchEnabled = true; contentMode = .redraw
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: Geometry

    private var fit: (rect: CGRect, scale: CGFloat) {
        guard let l = state?.layout else { return (bounds, 1) }
        let m = CGSize(width: l.mappingSize.w, height: l.mappingSize.h)
        let avail = bounds.insetBy(dx: 12, dy: 12)
        let s = max(0.01, min(avail.width / m.width, avail.height / m.height))
        let size = CGSize(width: m.width * s, height: m.height * s)
        return (CGRect(x: avail.midX - size.width / 2, y: avail.midY - size.height / 2, width: size.width, height: size.height), s)
    }
    private func toMapping(_ p: CGPoint) -> CGPoint { let f = fit; return CGPoint(x: (p.x - f.rect.minX) / f.scale, y: (p.y - f.rect.minY) / f.scale) }
    private func toView(_ r: SkinRect) -> CGRect { let f = fit; return CGRect(x: f.rect.minX + r.x * f.scale, y: f.rect.minY + r.y * f.scale, width: r.w * f.scale, height: r.h * f.scale) }
    private func geometry() -> SkinGeometry? { state.map { SkinGeometry(layout: $0.layout, container: fit.rect.size, safeInsets: .zero) } }
    private func playControls() -> [SkinLayout.ResolvedControl] {
        guard let s = state, let g = geometry() else { return [] }
        return s.layout.resolve(in: g).map { var c = $0; c.frame = c.frame.offsetBy(dx: fit.rect.minX, dy: fit.rect.minY); c.hitFrame = c.hitFrame.offsetBy(dx: fit.rect.minX, dy: fit.rect.minY); return c }
    }
    /// Notch and home-bar areas of a typical device, in mapping units, so controls are kept clear of them.
    private func deviceInsets(_ l: SkinLayout) -> SkinInsets {
        let phone = l.device == .phone
        if l.orientation == .portrait { return SkinInsets(top: phone ? 59 : 24, left: 0, bottom: phone ? 34 : 20, right: 0) }
        return SkinInsets(top: 0, left: phone ? 59 : 0, bottom: phone ? 21 : 20, right: phone ? 59 : 0)
    }

    // MARK: Drawing

    override func draw(_ rect: CGRect) {
        guard let s = state, let ctx = UIGraphicsGetCurrentContext() else { return }
        let l = s.layout, f = fit
        ctx.saveGState(); ctx.clip(to: f.rect)
        let top = RGBA.ui(l.background.color, fallback: .black)
        if let c2 = l.background.color2.flatMap({ RGBA(hex: $0)?.ui }),
           let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [top.cgColor, c2.cgColor] as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(g, start: CGPoint(x: f.rect.midX, y: f.rect.minY), end: CGPoint(x: f.rect.midX, y: f.rect.maxY), options: [])
        } else { top.setFill(); ctx.fill(f.rect) }
        s.image?.draw(in: f.rect)
        if let decor = l.decor, let g = geometry() {
            ctx.saveGState(); ctx.translateBy(x: f.rect.minX, y: f.rect.minY)
            SkinRenderer.draw(decor: decor, geometry: g, in: ctx)
            ctx.restoreGState()
        }
        for (i, sc) in l.screens.enumerated() {
            let r = toView(sc.frame)
            UIColor(white: 0.02, alpha: 0.9).setFill(); UIBezierPath(roundedRect: r, cornerRadius: 6).fill()
            UIColor(white: 1, alpha: 0.18).setStroke(); UIBezierPath(roundedRect: r, cornerRadius: 6).stroke()
            let t = l.screens.count > 1 ? (i == 0 ? "Top screen" : "Bottom screen") : "Game"
            let a: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: UIColor(white: 1, alpha: 0.35)]
            let sz = (t as NSString).size(withAttributes: a)
            (t as NSString).draw(at: CGPoint(x: r.midX - sz.width / 2, y: r.midY - sz.height / 2), withAttributes: a)
        }
        if s.safeArea && !s.play { drawSafeArea(l, in: ctx) }
        if s.grid > 0 && s.snapping && !s.play { drawGrid(l, s.grid, in: ctx) }
        ctx.restoreGState()
        // Controls: translate so geometry (origin 0,0) lands on the fitted rect.
        ctx.saveGState(); ctx.translateBy(x: f.rect.minX, y: f.rect.minY)
        if let g = geometry() { SkinRenderer.draw(controls: l.resolve(in: g), output: output, alpha: s.play ? 0.95 : 0.95, in: ctx) }
        ctx.restoreGState()
        UIColor(white: 1, alpha: 0.25).setStroke(); UIBezierPath(rect: f.rect).stroke()
        if !s.play { drawSelection(s, in: ctx); drawGuides(in: ctx) }
    }

    private func drawSafeArea(_ l: SkinLayout, in ctx: CGContext) {
        let i = deviceInsets(l)
        UIColor(white: 1, alpha: 0.07).setFill()
        let r = fit.rect, sc = fit.scale
        ctx.fill(CGRect(x: r.minX, y: r.minY, width: r.width, height: i.top * sc))
        ctx.fill(CGRect(x: r.minX, y: r.maxY - i.bottom * sc, width: r.width, height: i.bottom * sc))
        ctx.fill(CGRect(x: r.minX, y: r.minY, width: i.left * sc, height: r.height))
        ctx.fill(CGRect(x: r.maxX - i.right * sc, y: r.minY, width: i.right * sc, height: r.height))
    }
    private func drawGrid(_ l: SkinLayout, _ step: Double, in ctx: CGContext) {
        UIColor(white: 1, alpha: 0.10).setFill()
        let sc = fit.scale
        guard step * sc >= 6 else { return }
        var x = 0.0
        while x <= l.mappingSize.w { var y = 0.0; while y <= l.mappingSize.h { ctx.fill(CGRect(x: fit.rect.minX + x * sc - 0.5, y: fit.rect.minY + y * sc - 0.5, width: 1, height: 1)); y += step }; x += step }
    }
    private func frame(of id: String, in l: SkinLayout) -> SkinRect? {
        if id.hasPrefix(SkinDraft.screenPrefix), let n = Int(id.dropFirst(SkinDraft.screenPrefix.count)), n < l.screens.count { return l.screens[n].frame }
        return l.controls.first { $0.id == id }?.frame
    }
    private func drawSelection(_ s: State, in ctx: CGContext) {
        guard let id = s.selection, let fr = frame(of: id, in: s.layout) else { return }
        let r = toView(fr)
        MakerStyle.uiAccent.setStroke()
        let p = UIBezierPath(roundedRect: r.insetBy(dx: -2, dy: -2), cornerRadius: 6); p.lineWidth = 2; p.stroke()
        if let c = s.layout.controls.first(where: { $0.id == id }) {
            let e = c.hitExtend, sc = fit.scale
            let h = UIBezierPath(rect: CGRect(x: r.minX - e.left * sc, y: r.minY - e.top * sc, width: r.width + (e.left + e.right) * sc, height: r.height + (e.top + e.bottom) * sc))
            h.setLineDash([4, 3], count: 2, phase: 0); h.lineWidth = 1; UIColor.white.withAlphaComponent(0.5).setStroke(); h.stroke()
        }
        MakerStyle.uiAccent.setFill()
        UIBezierPath(ovalIn: handleRect(r)).fill()
    }
    private func handleRect(_ r: CGRect) -> CGRect { CGRect(x: r.maxX - 9, y: r.maxY - 9, width: 18, height: 18) }
    private func drawGuides(in ctx: CGContext) {
        MakerStyle.uiGuide.setStroke()
        for g in guides {
            let p = UIBezierPath(); p.lineWidth = 1
            if g.axis == .vertical { let x = fit.rect.minX + g.position * fit.scale; p.move(to: CGPoint(x: x, y: fit.rect.minY)); p.addLine(to: CGPoint(x: x, y: fit.rect.maxY)) }
            else { let y = fit.rect.minY + g.position * fit.scale; p.move(to: CGPoint(x: fit.rect.minX, y: y)); p.addLine(to: CGPoint(x: fit.rect.maxX, y: y)) }
            p.stroke()
        }
    }

    // MARK: Touches

    private func target(at p: CGPoint) -> String? {
        guard let l = state?.layout else { return nil }
        let slop: CGFloat = 6
        if let id = state?.selection, let fr = frame(of: id, in: l), handleRect(toView(fr)).insetBy(dx: -14, dy: -14).contains(p) { return id }
        for c in l.controls.reversed() where toView(c.frame).insetBy(dx: -slop, dy: -slop).contains(p) { return c.id }
        for (i, s) in l.screens.enumerated().reversed() where toView(s.frame).contains(p) { return SkinDraft.screenPrefix + "\(i)" }
        return nil
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let s = state else { return }
        if s.play { for t in touches { playTouches[t] = nextTouch; nextTouch += 1 }; recomputePlay(); return }
        guard let t = touches.first else { return }
        let p = t.location(in: self)
        guard let id = target(at: p), let fr = frame(of: id, in: s.layout) else { onSelect?(nil); dragID = nil; return }
        resizing = id == s.selection && handleRect(toView(fr)).insetBy(dx: -14, dy: -14).contains(p)
        dragID = id; startFrame = fr; startPoint = toMapping(p); moved = false
        if id != s.selection { onSelect?(id) }
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let s = state else { return }
        if s.play { recomputePlay(); return }
        guard let id = dragID, let t = touches.first else { return }
        let m = toMapping(t.location(in: self)), l = s.layout
        let dx = m.x - startPoint.x, dy = m.y - startPoint.y
        if !moved && hypot(dx, dy) * fit.scale < 3 { return }
        moved = true
        if resizing {
            let isScreen = id.hasPrefix(SkinDraft.screenPrefix)
            let square = !isScreen && (l.controls.first { $0.id == id }.map { $0.shape == .circle || $0.kind != .button } ?? false)
            let f = SkinEditing.resize(startFrame, corner: CGPoint(x: startFrame.x + startFrame.w + dx, y: startFrame.y + startFrame.h + dy), square: square, mapping: l.mappingSize, grid: s.snapping ? s.grid : 0)
            guides = []; onFrame?(id, f)
        } else {
            let others = l.controls.filter { $0.id != id }.map(\.frame) + l.screens.enumerated().filter { SkinDraft.screenPrefix + "\($0.offset)" != id }.map(\.element.frame)
            let (f, g) = SkinEditing.move(startFrame, to: CGPoint(x: startFrame.x + dx, y: startFrame.y + dy), others: others, mapping: l.mappingSize,
                                          grid: s.snapping ? s.grid : 0, threshold: s.snapping ? 6 / fit.scale : 0)
            guides = g; onFrame?(id, f)
        }
        setNeedsDisplay()
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if state?.play == true { for t in touches { playTouches[t] = nil }; recomputePlay(); return }
        if moved { onEnd?() }
        dragID = nil; guides = []; setNeedsDisplay()
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { touchesEnded(touches, with: event) }

    private func recomputePlay() {
        var pts: [Int: CGPoint] = [:]
        for (t, id) in playTouches { pts[id] = t.location(in: self) }
        let old = output.pressedControls
        output = router.update(touches: pts)
        let controls = router.controls
        for i in output.pressedControls.subtracting(old) where i < controls.count { tap(controls[i].control.haptic ?? .light) }
        onPressed?(output.pressedControls.compactMap { $0 < controls.count ? (controls[$0].control.style.label ?? controls[$0].control.id) : nil }.sorted())
        setNeedsDisplay()
    }
    private func tap(_ h: HapticStyle) {
        let st: UIImpactFeedbackGenerator.FeedbackStyle
        switch h { case .none: return; case .light: st = .light; case .medium: st = .medium; case .heavy: st = .heavy; case .soft: st = .soft; case .rigid: st = .rigid }
        let g = generators[h] ?? UIImpactFeedbackGenerator(style: st); generators[h] = g
        g.impactOccurred(intensity: 0.7)
    }

    // MARK: Accessibility

    private func rebuildAccessibility() {
        guard let s = state, !s.play else { accessibilityElements = nil; return }
        var els: [UIAccessibilityElement] = []
        func add(_ id: String, _ name: String, _ f: SkinRect) {
            let e = UIAccessibilityElement(accessibilityContainer: self)
            e.accessibilityLabel = name
            e.accessibilityValue = "Position \(Int(f.x)), \(Int(f.y)). Size \(Int(f.w)) by \(Int(f.h))"
            e.accessibilityTraits = id == s.selection ? [.button, .selected] : .button
            e.accessibilityFrameInContainerSpace = toView(f)
            e.accessibilityCustomActions = [("Move up", 0.0, -10.0), ("Move down", 0, 10), ("Move left", -10, 0), ("Move right", 10, 0)].map { name, dx, dy in
                UIAccessibilityCustomAction(name: name) { [weak self] _ in self?.onNudge?(id, dx, dy); return true }
            }
            e.accessibilityActivationPoint = CGPoint(x: toView(f).midX, y: toView(f).midY)
            els.append(e)
        }
        for (i, sc) in s.layout.screens.enumerated() { add(SkinDraft.screenPrefix + "\(i)", s.layout.screens.count > 1 ? (i == 0 ? "Top game screen" : "Bottom game screen") : "Game screen", sc.frame) }
        for c in s.layout.controls { add(c.id, "\(c.style.label ?? c.kind.rawValue) \(c.kind.rawValue)", c.frame) }
        accessibilityElements = els
    }
    override var isAccessibilityElement: Bool { get { false } set {} }
    override func layoutSubviews() { super.layoutSubviews(); setNeedsDisplay(); router.setControls(playControls()) }
}

struct MakerCanvas: UIViewRepresentable {
    var draft: SkinDraft
    var play: Bool
    var onPressed: ([String]) -> Void
    final class Cache { var data: Data?; var image: UIImage? }
    func makeCoordinator() -> Cache { Cache() }
    func makeUIView(context: Context) -> MakerCanvasView {
        let v = MakerCanvasView()
        v.onSelect = { [draft] in draft.selection = $0 }
        v.onFrame = { [draft] id, f in draft.setFrame(id, f, coalesce: "drag") }
        v.onEnd = { [draft] in draft.endChange() }
        v.onNudge = { [draft] id, dx, dy in draft.nudge(id, dx: dx, dy: dy); draft.endChange() }
        return v
    }
    func updateUIView(_ v: MakerCanvasView, context: Context) {
        v.onPressed = onPressed
        let l = draft.layout
        let data = draft.backgroundImageData()
        if data != context.coordinator.data { context.coordinator.data = data; context.coordinator.image = data.flatMap { UIImage(data: $0) } }
        let img = context.coordinator.image
        v.state = .init(layout: l, selection: draft.selection, grid: draft.grid, snapping: draft.snapping, safeArea: draft.showSafeArea, play: play, image: img,
                        aspect: 4.0 / 3.0)
    }
}
#endif
