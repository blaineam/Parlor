// SPDX-License-Identifier: AGPL-3.0-or-later
// Renders every system's media object (large + 20/40 pt icons) to a contact sheet PNG.
// Build and run:  Tools/media-sheet/run.sh [out.png]
import SwiftUI
import AppKit

@MainActor func sheet() -> some View {
    let cols = 6
    return VStack(alignment: .leading, spacing: 28) {
        ForEach(0..<((SystemLooks.all.count + cols - 1) / cols), id: \.self) { row in
            HStack(alignment: .top, spacing: 28) {
                ForEach(SystemLooks.all.dropFirst(row * cols).prefix(cols), id: \.id) { look in
                    VStack(spacing: 8) {
                        MediaObject(look: look, title: "Starlane").frame(width: 260, height: 260)
                        HStack(spacing: 10) {
                            SystemIcon(look: look, size: 20); SystemIcon(look: look, size: 40)
                            Text(look.id).font(.system(size: 14, design: .monospaced)).foregroundStyle(.white.opacity(0.8))
                        }
                    }.frame(width: 260)
                }
            }
        }
    }
    .padding(40)
    .background(Color(red: 0.04, green: 0.03, blue: 0.1))
}

@main struct Sheet { @MainActor static func main() {
    let out = CommandLine.arguments.dropFirst().first ?? "media-contact-sheet.png"
    let r = ImageRenderer(content: sheet())
    r.scale = 1.5
    guard let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:]) else { print("render failed"); exit(1) }
    try? png.write(to: URL(fileURLWithPath: out))
    print("wrote", out)
} }
