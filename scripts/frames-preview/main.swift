// SPDX-License-Identifier: AGPL-3.0-or-later
// Renders the wall-piece review sheets to PNG, headless (no window, no simulator): usage `frames-preview <outDir>`.
import SwiftUI
import AppKit

_ = NSApplication.shared
let out = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? ".", isDirectory: true)
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

@MainActor func render<V: View>(_ view: V, width: CGFloat, to name: String) {
    let r = ImageRenderer(content: view.frame(width: width).environment(\.colorScheme, .dark))
    r.scale = 2
    guard let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:]) else { print("FAILED \(name)"); return }
    try? png.write(to: out.appendingPathComponent(name))
    print("wrote \(name) \(Int(img.size.width))x\(Int(img.size.height))")
}

MainActor.assumeIsolated {
    render(FramesGallery(show: .handhelds, scale: 1.3), width: 1100, to: "handhelds.png")
    render(FramesGallery(show: .consoles, scale: 1.3), width: 1100, to: "consoles.png")
    // One row at the wall's real cell size (about 150 pt wide), to judge legibility at the size people see.
    render(FramesGallery(show: .all, scale: 0.7), width: 900, to: "all-small.png")
}
