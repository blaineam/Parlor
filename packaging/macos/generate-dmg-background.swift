// Draws the DMG window background: Parlor's ink-to-indigo field, the app icon as a faint watermark, a drag arrow and two lines of text.
// Palette from docs/BRAND.md (ink, indigo, glow; teal and pink accents). Only the Parlor icon is used: no console art or trade dress.
// usage: swift generate-dmg-background.swift <icon.png> <out.png>   (660x400 points, written at 2x)
import AppKit

let args = CommandLine.arguments
guard args.count == 3, let icon = NSImage(contentsOfFile: args[1]) else { FileHandle.standardError.write(Data("usage: <icon.png> <out.png>\n".utf8)); exit(2) }
let w = 660, h = 400, scale = 2
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w * scale, pixelsHigh: h * scale, bitsPerSample: 8,
    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = NSSize(width: w, height: h)   // 144 dpi so Finder shows it at 660x400 points
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
func c(_ hex: Int, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a)
}
NSGradient(colors: [c(0x0B0720), c(0x1C1056), c(0x3A2490)], atLocations: [0, 0.6, 1], colorSpace: .sRGB)!
    .draw(in: NSRect(x: 0, y: 0, width: w, height: h), angle: -35)
// Neon glows behind the two icon slots (pink left, teal right). Radial from a centre point so the glow fades to nothing inside a circle:
// NSGradient.draw(in: rect, relativeCenterPosition:) stops at the rect edge with the glow still visible, which showed as lit squares.
func glow(_ hex: Int, _ a: CGFloat, center: NSPoint, radius: CGFloat) {
    NSGradient(colors: [c(hex, a), c(hex, 0)])!.draw(fromCenter: center, radius: 0, toCenter: center, radius: radius, options: [])
}
glow(0xFF4D9D, 0.26, center: NSPoint(x: 165, y: 215), radius: 140)
glow(0x2EE6C8, 0.24, center: NSPoint(x: 495, y: 215), radius: 140)
icon.draw(in: NSRect(x: 380, y: -110, width: 420, height: 420), from: .zero, operation: .sourceOver, fraction: 0.06)

let title = NSAttributedString(string: "Neon Parlor", attributes: [
    .font: NSFont.systemFont(ofSize: 32, weight: .bold), .foregroundColor: c(0xFFF3EA)])
title.draw(at: NSPoint(x: (CGFloat(w) - title.size().width) / 2, y: 330))
let hint = NSAttributedString(string: "Drag Neon Parlor to Applications", attributes: [
    .font: NSFont.systemFont(ofSize: 14, weight: .regular), .foregroundColor: c(0xFFF3EA, 0.8)])
hint.draw(at: NSPoint(x: (CGFloat(w) - hint.size().width) / 2, y: 62))

// Finder draws icon labels in the system label colour (black in light appearance) and a script cannot change it, so each label sits on a
// light plate: readable on the dark art. Icons are 100pt centred at y=215 (from the bottom), labels fall about 63pt below the icon centre.
for x in [165, 495] {
    let plate = NSBezierPath(roundedRect: NSRect(x: CGFloat(x) - 62, y: 138, width: 124, height: 24), xRadius: 12, yRadius: 12)
    c(0xF3EEFF, 0.94).setFill(); plate.fill()
}

// Arrow between the two icon slots (app at x=165, Applications at x=495; icons are 100pt; y from the bottom: 215)
let arrow = NSBezierPath()
arrow.lineWidth = 5; arrow.lineCapStyle = .round; arrow.lineJoinStyle = .round
arrow.move(to: NSPoint(x: 260, y: 215)); arrow.line(to: NSPoint(x: 400, y: 215))
arrow.move(to: NSPoint(x: 378, y: 237)); arrow.line(to: NSPoint(x: 402, y: 215)); arrow.line(to: NSPoint(x: 378, y: 193))
c(0x2EE6C8, 0.95).setStroke(); arrow.stroke()
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2]))
