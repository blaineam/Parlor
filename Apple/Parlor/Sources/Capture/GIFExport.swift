// SPDX-License-Identifier: AGPL-3.0-or-later
import AVFoundation
import ImageIO
import UniformTypeIdentifiers

/// Short looping GIF from a saved clip (no extra memory while playing: the clip file is the source).
enum GIFExport {
    enum Failure: Error { case noVideo, destination }

    static func export(clip: URL, to out: URL, seconds: Double = 6, fps: Int = 15, maxWidth: Int = 480) async throws {
        let asset = AVURLAsset(url: clip)
        let dur = try await asset.load(.duration).seconds
        let len = min(seconds, dur), start = max(0, dur - len)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: maxWidth, height: maxWidth)
        gen.requestedTimeToleranceBefore = CMTime(seconds: 0.5 / Double(fps), preferredTimescale: 600)
        gen.requestedTimeToleranceAfter = gen.requestedTimeToleranceBefore
        let n = max(1, Int(len * Double(fps)))
        guard let dest = CGImageDestinationCreateWithURL(out as CFURL, UTType.gif.identifier as CFString, n, nil) else { throw Failure.destination }
        CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        let frameProps = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1.0 / Double(fps)]] as CFDictionary
        var added = 0
        for i in 0..<n {
            let t = CMTime(seconds: start + Double(i) / Double(fps), preferredTimescale: 600)
            if let r = try? await gen.image(at: t) { CGImageDestinationAddImage(dest, r.image, frameProps); added += 1 }
        }
        guard added > 0 else { throw Failure.noVideo }
        guard CGImageDestinationFinalize(dest) else { throw Failure.destination }
    }
}
