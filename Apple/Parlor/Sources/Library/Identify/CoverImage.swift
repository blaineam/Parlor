// SPDX-License-Identifier: AGPL-3.0-or-later
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Turns whatever picture the user chose (photo, screenshot, pasted image, file) into the small cover Parlor stores.
/// Pure ImageIO, so it behaves the same on iOS, macOS and tvOS and is tested without a UI.
enum CoverImage {
    /// How the picture is framed. `original` keeps its shape; the others crop to a fixed shape around a focus point.
    enum Shape: String, CaseIterable, Identifiable, Sendable {
        case original = "Whole picture", square = "Square", portrait = "Portrait"
        var id: String { rawValue }
        /// Width / height of the result, nil = as the picture is.
        var aspect: Double? { switch self { case .original: nil; case .square: 1; case .portrait: 3.0 / 4.0 } }
    }

    /// Longest edge stored. Big enough for a 3x tile on a Mac, small enough to sync (about 60 to 150 KB as JPEG).
    static let maxEdge = 720
    /// A hard stop for absurd inputs (a 200 MP panorama): never decoded past this many pixels on the long edge.
    static let decodeEdge = 4096

    /// Decodes with the camera orientation applied and no more than `edge` pixels on the long edge.
    static func decode(_ data: Data, maxEdge edge: Int = decodeEdge) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(src) > 0 else { return nil }
        // Never enlarge: the thumbnail call scales small pictures up to the limit otherwise.
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let pw = (props?[kCGImagePropertyPixelWidth] as? Int) ?? edge, ph = (props?[kCGImagePropertyPixelHeight] as? Int) ?? edge
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: max(1, min(edge, max(pw, ph))),
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }

    /// The crop rectangle (in pixels) for a shape: the largest window of that aspect, placed by `focusX`/`focusY` in 0...1
    /// (0 = left/top edge, 0.5 = centre, 1 = right/bottom edge).
    static func cropRect(width w: Int, height h: Int, shape: Shape, focusX: Double = 0.5, focusY: Double = 0.5) -> CGRect {
        guard let a = shape.aspect, w > 0, h > 0 else { return CGRect(x: 0, y: 0, width: w, height: h) }
        let fx = min(1, max(0, focusX)), fy = min(1, max(0, focusY))
        var cw = Double(w), ch = Double(h)
        if cw / ch > a { cw = ch * a } else { ch = cw / a }
        let x = (Double(w) - cw) * fx, y = (Double(h) - ch) * fy
        return CGRect(x: x.rounded(), y: y.rounded(), width: max(1, cw.rounded()), height: max(1, ch.rounded()))
    }

    /// Crops, scales to `maxEdge` and encodes. JPEG unless the picture has transparency (then PNG).
    static func render(_ image: CGImage, shape: Shape, focusX: Double = 0.5, focusY: Double = 0.5, maxEdge edge: Int = maxEdge) -> Data? {
        let r = cropRect(width: image.width, height: image.height, shape: shape, focusX: focusX, focusY: focusY)
        guard let cropped = image.cropping(to: r) else { return nil }
        let scale = min(1, Double(edge) / Double(max(cropped.width, cropped.height)))
        let w = max(1, Int((Double(cropped.width) * scale).rounded())), h = max(1, Int((Double(cropped.height) * scale).rounded()))
        let alpha: Bool = { switch cropped.alphaInfo { case .none, .noneSkipFirst, .noneSkipLast: false; default: true } }()
        let info = alpha ? CGImageAlphaInfo.premultipliedLast.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let out = ctx.makeImage() else { return nil }
        let type = alpha ? UTType.png : UTType.jpeg
        let buf = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(buf, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, out, alpha ? nil : [kCGImageDestinationLossyCompressionQuality: 0.84] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? buf as Data : nil
    }

    /// Whole pipeline for stored bytes. nil when the data is not a picture.
    static func process(_ data: Data, shape: Shape, focusX: Double = 0.5, focusY: Double = 0.5, maxEdge edge: Int = maxEdge) -> Data? {
        guard let img = decode(data) else { return nil }
        return render(img, shape: shape, focusX: focusX, focusY: focusY, maxEdge: edge)
    }

    /// File extension for bytes produced by `render`.
    static func fileExtension(for data: Data) -> String { data.prefix(4) == Data([0x89, 0x50, 0x4E, 0x47]) ? "png" : "jpg" }
}
