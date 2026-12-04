// SPDX-License-Identifier: AGPL-3.0-or-later
import CoreGraphics
import Foundation

/// How the game picture is scaled into the room it has. Raw values are what older builds saved, so they never change.
enum PictureScaling: String, Codable, CaseIterable, Identifiable, Sendable {
    case integer = "Integer", aspectFit = "Fit", fillWidth = "Fill width", fillScreen = "Fill screen"
    /// "Fill" in older builds drew the picture non-uniformly into the whole view; it is now called Stretch.
    case stretch = "Fill"
    var id: String { rawValue }
    static var allCases: [PictureScaling] { [.aspectFit, .fillWidth, .fillScreen, .integer, .stretch] }
    var label: String { self == .stretch ? "Stretch" : rawValue }
    /// One line under the picker explaining what the mode costs.
    var note: String {
        switch self {
        case .aspectFit: return "The whole picture, as large as fits."
        case .fillWidth: return "Edge to edge sideways, pinned to the top. Nothing is cut off."
        case .fillScreen: return "Covers the whole area. The edges of the picture are cut off."
        case .integer: return "Whole-number sizes only: crispest, but leaves borders."
        case .stretch: return "Fills the area and distorts the picture."
        }
    }
}

/// What to do about the black margins some cores draw inside their own frame.
enum CropMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case off = "Off", auto = "Auto", overscan = "Overscan"
    var id: String { rawValue }
    var note: String {
        switch self {
        case .off: return "Show the core's whole frame."
        case .auto: return "Trims black borders that stay black for several seconds."
        case .overscan: return "Trims the part of the frame old TVs never showed."
        }
    }
}

/// Where touch controls sit relative to the picture (iPhone and iPad).
enum ControlsPlacement: String, Codable, CaseIterable, Identifiable, Sendable {
    case skinDefault = "Skin default", overPicture = "Over the picture", skinFrame = "Skin's own frame"
    var id: String { rawValue }
}

/// Pixels trimmed from each edge of the core's frame.
struct CropInsets: Equatable, Codable, Sendable {
    var left = 0, top = 0, right = 0, bottom = 0
    static let zero = CropInsets()
    var isZero: Bool { self == .zero }

    func size(width: Int, height: Int) -> (w: Int, h: Int) { (max(1, width - left - right), max(1, height - top - bottom)) }
    /// The kept part of a frame of `width` x `height`, as 0...1 fractions (origin and size).
    func normalized(width: Int, height: Int) -> (ox: Float, oy: Float, sx: Float, sy: Float) {
        guard width > 0, height > 0 else { return (0, 0, 1, 1) }
        let s = size(width: width, height: height)
        return (Float(left) / Float(width), Float(top) / Float(height), Float(s.w) / Float(width), Float(s.h) / Float(height))
    }
    /// Never trims more than `fraction` of a side.
    func clamped(width: Int, height: Int, fraction: Float) -> CropInsets {
        let mx = Int((Float(width) * fraction).rounded(.down)), my = Int((Float(height) * fraction).rounded(.down))
        return CropInsets(left: min(max(0, left), mx), top: min(max(0, top), my), right: min(max(0, right), mx), bottom: min(max(0, bottom), my))
    }
}

enum PictureGeometry {
    /// Display aspect of the kept part of a frame, given the aspect of the whole frame. Trimming 8 of 240 rows from a 4:3 frame
    /// makes the picture a little wider; pixels keep their shape.
    static func croppedAspect(frameAspect: Float, width: Int, height: Int, crop: CropInsets) -> Float {
        guard width > 0, height > 0, frameAspect > 0 else { return frameAspect }
        let s = crop.size(width: width, height: height)
        return frameAspect * (Float(s.w) / Float(width)) / (Float(s.h) / Float(height))
    }

    /// Size the picture is drawn at inside `view` (pixels or points). `texture` is the kept part of the frame in pixels.
    /// Fill screen and stretch may exceed the view: the overflow is cut off by the view's edges.
    static func drawSize(view: (Float, Float), texture: (Float, Float), aspect: Float, scaling: PictureScaling) -> (Float, Float) {
        let (vw, vh) = view, (tw, _) = texture
        guard vw > 0, vh > 0, aspect > 0 else { return (max(vw, 0), max(vh, 0)) }
        var w = min(vw, vh * aspect), h = w / aspect
        switch scaling {
        case .integer:
            let k = floor(min(vw / tw, vh * aspect / tw))
            if k >= 1 { w = tw * k; h = w / aspect }
        case .stretch: w = vw; h = vh
        case .fillScreen: w = max(vw, vh * aspect); h = w / aspect
        case .aspectFit, .fillWidth: break
        }
        return (w, h)
    }

    /// Where the picture lands in the view: top-left origin and size. Fill width pins to the top, everything else is centred.
    static func place(view: (Float, Float), texture: (Float, Float), aspect: Float, scaling: PictureScaling) -> CGRect {
        let (w, h) = drawSize(view: view, texture: texture, aspect: aspect, scaling: scaling)
        let x = (view.0 - w) / 2
        let y = scaling == .fillWidth ? 0 : (view.1 - h) / 2
        return CGRect(x: Double(x), y: Double(y), width: Double(w), height: Double(h))
    }
}

/// Per-system "overscan" trims: the part of the frame consumer TVs of the time hid. Fractions of the frame, so they hold at any core
/// resolution.
enum OverscanPresets {
    static func insets(system: String?, width: Int, height: Int) -> CropInsets {
        let f: (l: Float, t: Float, r: Float, b: Float)
        switch system {
        case "nes": f = (0, 8.0 / 240, 0, 8.0 / 240)
        case "snes", "genesis": f = (0, 8.0 / 224, 0, 8.0 / 224)
        case "psx": f = (8.0 / 320, 8.0 / 240, 8.0 / 320, 8.0 / 240)
        case "n64": f = (0.02, 0.025, 0.02, 0.025)
        case "sms": f = (8.0 / 256, 0, 0, 0)          // the blank left column many games leave
        case "pce", "atari7800": f = (0.02, 0.03, 0.02, 0.03)
        case "atari2600": f = (0, 0.03, 0, 0.03)
        default: return .zero                          // handhelds and the DS have no overscan
        }
        let out = CropInsets(left: Int((f.l * Float(width)).rounded()), top: Int((f.t * Float(height)).rounded()),
                             right: Int((f.r * Float(width)).rounded()), bottom: Int((f.b * Float(height)).rounded()))
        return out.clamped(width: width, height: height, fraction: 0.1)
    }

    /// The most Auto will ever trim from one side, as a fraction of the frame. 0 means Auto never trims that system.
    static func autoLimit(system: String?) -> Float {
        switch system {
        case "nds": return 0                           // two screens in one frame; the touch mapping must stay exact
        case "gb", "gbc", "gba", "lynx", "gg": return 0.08
        default: return 0.14                           // a 16:9 letterbox inside a 4:3 frame is 12.5% a side
        }
    }
}
