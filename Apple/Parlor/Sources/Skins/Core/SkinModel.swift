// SPDX-License-Identifier: AGPL-3.0-or-later
import CoreGraphics
import Foundation

/// Parlor skin format, version 1. See docs/SKINS.md. All frames are in the layout's "mapping" coordinates.
struct Skin: Codable, Equatable, Identifiable, Sendable {
    var format = 1
    var id: String
    var name: String
    var author: String = ""
    /// Parlor system ids this skin supports (e.g. "gb", "gbc").
    var systems: [String]
    var translucent = true
    var layouts: [SkinLayout]
    /// Where the skin came from; bundled skins are not deletable.
    var origin: Origin = .installed
    enum Origin: String, Codable, Sendable { case builtIn, installed, importedForeign }

    func layout(device: SkinDevice, orientation: SkinOrientation) -> SkinLayout? {
        layouts.first { $0.device == device && $0.orientation == orientation }
            ?? layouts.first { $0.orientation == orientation }
            ?? layouts.first
    }
    func supports(system: String) -> Bool { systems.contains(system) }
}

enum SkinDevice: String, Codable, Sendable { case phone, pad }
enum SkinOrientation: String, Codable, Sendable { case portrait, landscape }
/// `safeArea`: the mapping is fitted inside the safe area (notch/home-indicator safe). `fullScreen`: edge to edge.
enum SkinFit: String, Codable, Sendable { case safeArea, fullScreen }

struct SkinRect: Codable, Equatable, Sendable {
    var x: Double, y: Double, w: Double, h: Double
    var cg: CGRect { CGRect(x: x, y: y, width: w, height: h) }
    init(x: Double, y: Double, w: Double, h: Double) { self.x = x; self.y = y; self.w = w; self.h = h }
    init(_ r: CGRect) { x = r.minX; y = r.minY; w = r.width; h = r.height }
}
struct SkinSize: Codable, Equatable, Sendable { var w: Double, h: Double }
struct SkinInsets: Codable, Equatable, Sendable {
    var top = 0.0, left = 0.0, bottom = 0.0, right = 0.0
    static let zero = SkinInsets()
}

enum HAnchor: String, Codable, Sendable { case leading, center, trailing }
enum VAnchor: String, Codable, Sendable { case top, center, bottom }
struct SkinAnchor: Codable, Equatable, Sendable {
    var h: HAnchor = .center
    var v: VAnchor = .center
}

struct SkinScreen: Codable, Equatable, Sendable {
    /// 0 for single-screen systems; 0 = top, 1 = bottom for dual-screen systems.
    var index = 0
    var frame: SkinRect
    /// Optional crop of the core's output, normalised 0...1 (dual-screen cores output both screens in one frame).
    var source: SkinRect?
    var anchor = SkinAnchor(h: .center, v: .top)
}

struct SkinBackground: Codable, Equatable, Sendable {
    /// `#RRGGBB` or `#RRGGBBAA`.
    var color: String = "#101114"
    /// Optional second colour: the background fades from `color` (top) to `color2` (bottom). Older apps ignore it.
    var color2: String?
    /// File inside the skin folder (PDF, PNG or JPEG), drawn over the whole mapping rectangle.
    var asset: String?
}

enum ControlKind: String, Codable, Sendable { case button, dpad, stick }
enum ControlShape: String, Codable, Sendable { case circle, roundRect, capsule, rect }
enum HapticStyle: String, Codable, Sendable { case none, light, medium, heavy, soft, rigid }

struct ControlStyle: Codable, Equatable, Sendable {
    var label: String?
    /// Fill colour, `#RRGGBB[AA]`.
    var fill: String = "#2A2D35"
    var pressedFill: String = "#5B8DEF"
    var stroke: String?
    var text: String = "#E8EAF0"
    /// Skip drawing (the background asset already shows the control).
    var hidden = false
    /// How the control is drawn (`ControlLook` raw value). nil or unknown: the plain flat shape. Older apps ignore it.
    var look: String?
    /// Text printed on the shell under the control, instead of inside it (`label` stays the accessibility name).
    var caption: String?
    /// Colour of the caption; also the collar of a joystick.
    var captionColor: String?
}

/// Drawing variants. Buttons: dome, rubber. D-pad: cross, split, square, joystick. Stick: thumb, nub, octagon, cButtons.
enum ControlLook: String, Sendable { case dome, rubber, cross, split, square, joystick, thumb, nub, octagon, cButtons }

struct SkinControl: Codable, Equatable, Sendable {
    var id: String
    var kind: ControlKind = .button
    /// Buttons: all inputs fire together (a chord such as A+B). D-pad and stick ignore this.
    var inputs: [SkinInput] = []
    var frame: SkinRect
    var shape: ControlShape = .roundRect
    /// Extra touch area around `frame`, in mapping units.
    var hitExtend = SkinInsets.zero
    var style = ControlStyle()
    var haptic: HapticStyle?
    var anchor = SkinAnchor()
    /// Stick only: also press the D-pad when the stick passes half deflection.
    var mapsToDpad = false
    /// Stick only: use the right stick instead of the left.
    var rightStick = false
    /// Rotation in degrees, clockwise, about the centre (drawing and hit testing). Older apps ignore it.
    var angle: Double?
    /// Stick only: eight-way, always fully deflected (N64 C buttons on the right stick).
    var digital: Bool?
}

/// A plain shape of the controller's shell (a face plate, a groove, a speaker slot). Drawn behind the game picture and the
/// controls, never over the picture, and never touchable. Older apps ignore it.
struct SkinDecor: Codable, Equatable, Sendable {
    var shape: ControlShape = .roundRect
    var frame: SkinRect
    var fill: String
    /// Optional second colour: the shape fades from `fill` (top) to `fill2` (bottom).
    var fill2: String?
    var stroke: String?
    var angle: Double?
    var anchor = SkinAnchor(h: .center, v: .bottom)
}

struct SkinLayout: Codable, Equatable, Sendable {
    var device: SkinDevice
    var orientation: SkinOrientation
    var mappingSize: SkinSize
    var fit: SkinFit = .safeArea
    var background = SkinBackground()
    var screens: [SkinScreen]
    var controls: [SkinControl]
    /// Landscape: the picture fills the whole screen and the controls are drawn over it (translucent, at the edges) instead of the
    /// picture keeping to the skin's own screen frame. Skins with background art keep their frame unless the player asks otherwise.
    /// Older apps ignore it.
    var overlayControls: Bool?
    var decor: [SkinDecor]?
    /// Portrait: the lowest the picture may reach (mapping y, bottom anchored), so a strip of shell shows above the pad.
    var pictureLimit: Double?
    /// The screen frames are exact: the picture never grows past them (a half-open foldable keeps the picture above the hinge).
    var pinnedPicture: Bool?
}

extension Skin {
    func encoded() throws -> Data {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try e.encode(self)
    }
    static func decode(_ data: Data) throws -> Skin { try JSONDecoder().decode(Skin.self, from: data) }
}

// MARK: - Geometry

/// Maps layout coordinates to view coordinates for a given container.
struct SkinGeometry: Equatable, Sendable {
    let scale: Double
    /// Rectangle (in view coordinates) the mapping is fitted into.
    let fitRect: CGRect
    let mappingSize: CGSize

    init(layout: SkinLayout, container: CGSize, safeInsets: SkinInsets) {
        let m = CGSize(width: layout.mappingSize.w, height: layout.mappingSize.h)
        var r = CGRect(origin: .zero, size: container)
        if layout.fit == .safeArea {
            r = CGRect(x: safeInsets.left, y: safeInsets.top,
                       width: max(1, container.width - safeInsets.left - safeInsets.right),
                       height: max(1, container.height - safeInsets.top - safeInsets.bottom))
        }
        mappingSize = m
        fitRect = r
        scale = m.width > 0 && m.height > 0 ? min(r.width / m.width, r.height / m.height) : 1
    }

    /// View-space rectangle for a mapping-space frame, honouring the anchor.
    func rect(_ f: SkinRect, anchor: SkinAnchor, extra: Double = 1) -> CGRect {
        let s = scale
        let fitW = mappingSize.width * s, fitH = mappingSize.height * s
        let ox: Double = switch anchor.h {
        case .leading: fitRect.minX
        case .center: fitRect.minX + (fitRect.width - fitW) / 2
        case .trailing: fitRect.maxX - fitW
        }
        let oy: Double = switch anchor.v {
        case .top: fitRect.minY
        case .center: fitRect.minY + (fitRect.height - fitH) / 2
        case .bottom: fitRect.maxY - fitH
        }
        var w = f.w * s, h = f.h * s
        var x = ox + f.x * s, y = oy + f.y * s
        if extra != 1 { // scale about the centre (user size setting)
            let cx = x + w / 2, cy = y + h / 2
            w *= extra; h *= extra; x = cx - w / 2; y = cy - h / 2
        }
        return CGRect(x: x, y: y, width: w, height: h)
    }
    /// Rectangle the whole background mapping occupies (centre anchored).
    var mappingRect: CGRect { rect(SkinRect(x: 0, y: 0, w: mappingSize.width, h: mappingSize.height), anchor: SkinAnchor()) }
}

extension SkinLayout {
    /// A control resolved to view space, ready for drawing and hit testing.
    struct ResolvedControl: Equatable, Sendable {
        var index: Int
        var control: SkinControl
        var frame: CGRect
        var hitFrame: CGRect
    }

    func resolve(in geo: SkinGeometry, controlScale: Double = 1) -> [ResolvedControl] {
        controls.enumerated().map { i, c in
            let f = geo.rect(c.frame, anchor: c.anchor, extra: controlScale)
            let ext = c.hitExtend
            let s = geo.scale
            let hit = CGRect(x: f.minX - ext.left * s, y: f.minY - ext.top * s,
                             width: f.width + (ext.left + ext.right) * s, height: f.height + (ext.top + ext.bottom) * s)
            return ResolvedControl(index: i, control: c, frame: f, hitFrame: hit)
        }
    }

    func screenRects(in geo: SkinGeometry) -> [(screen: SkinScreen, rect: CGRect)] {
        screens.map { ($0, geo.rect($0.frame, anchor: $0.anchor)) }
    }
}

// MARK: - Colours

struct RGBA: Equatable, Sendable {
    var r: Double, g: Double, b: Double, a: Double
    init(r: Double, g: Double, b: Double, a: Double = 1) { self.r = r; self.g = g; self.b = b; self.a = a }
    init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6 || s.count == 8, let v = UInt64(s, radix: 16) else { return nil }
        if s.count == 6 { self.init(r: Double((v >> 16) & 255) / 255, g: Double((v >> 8) & 255) / 255, b: Double(v & 255) / 255) }
        else { self.init(r: Double((v >> 24) & 255) / 255, g: Double((v >> 16) & 255) / 255, b: Double((v >> 8) & 255) / 255, a: Double(v & 255) / 255) }
    }
}
