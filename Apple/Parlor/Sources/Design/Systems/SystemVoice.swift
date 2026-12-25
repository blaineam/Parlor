// SPDX-License-Identifier: AGPL-3.0-or-later
import AVFoundation
import SwiftUI

// MARK: - Lettering voices

/// System lettering in an era-appropriate voice, built from our own pixel font and system fonts only: no font files, no licences.
/// bitmap = 8-bit pixel capitals; round = soft heavy italic (80s/16-bit); chunk = extruded heavy (early-3D 90s); clean = tracked light caps (2000s).
struct SystemLabel: View {
    let text: String
    let voice: Voice
    var size: CGFloat = 17
    var color: Color = Palette.text

    var body: some View {
        switch voice {
        case .bitmap:
            PixelText(text: text, unit: max(1, (size * 0.62 / 5).rounded()), color: color)
        case .round:
            Text(text).font(.system(size: size, weight: .black, design: .rounded).italic()).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.6)
        case .chunk:
            ZStack(alignment: .topLeading) {
                ForEach([3, 2, 1], id: \.self) { i in
                    Text(text).font(Self.chunkFont(size)).foregroundStyle(Color.black.opacity(0.55 - Double(i) * 0.08)).offset(x: CGFloat(i) * size * 0.05, y: CGFloat(i) * size * 0.05)
                }
                Text(text).font(Self.chunkFont(size)).foregroundStyle(color)
            }
            .lineLimit(1).fixedSize()
        case .clean:
            Text(text.uppercased()).font(.system(size: size * 0.86, weight: .light)).tracking(size * 0.16).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.6)
        }
    }

    private static func chunkFont(_ size: CGFloat) -> Font { .system(size: size, weight: .heavy).width(.expanded).italic() }
}

// MARK: - Boot card (native-resolution truth)

/// A tiny original pixel-art "boot card" drawn on a grid with the system's real aspect ratio, pixel density and palette size.
/// Static: drawn once, no timers.
struct BootCard: View {
    let look: SystemLook
    var label: String

    private static let star = [
        "....#....", "...###...", "...###...", ".#######.", "#########", ".#######.", "...###...", "...###...", "....#....",
    ]

    var body: some View {
        let n = look.native
        let cols = min(120, max(40, n.width / 4))
        let total = n.height * n.screens
        let rows = max(20, cols * total / n.width)
        let pal = look.palette.map { Tone.color($0) }
        let text = PixelFont.pixels(label)
        let lcd = look.boot == .drop
        return Canvas { ctx, size in
            let px = size.width / CGFloat(cols), py = size.height / CGFloat(rows)
            func cell(_ x: Int, _ y: Int, _ w: Int = 1, _ h: Int = 1, _ c: Color) {
                ctx.fill(Path(CGRect(x: CGFloat(x) * px, y: CGFloat(y) * py, width: CGFloat(w) * px + 0.5, height: CGFloat(h) * py + 0.5)), with: .color(c))
            }
            // Sky: banded, one band per palette step (the era's colour budget), darkest at top.
            let bands = max(1, pal.count - 1)
            let horizon = Int(Double(rows) * 0.66)
            for b in 0..<bands { cell(0, horizon * b / bands, cols, horizon * (b + 1) / bands - horizon * b / bands + 1, pal[b]) }
            // Floor: two-tone checker.
            for y in horizon..<rows { for x in stride(from: 0, to: cols, by: 4) where ((x / 4) + (y - horizon) / 3) % 2 == 0 { cell(x, y, 4, 1, pal[0]); } }
            for y in horizon..<rows { for x in stride(from: 0, to: cols, by: 4) where ((x / 4) + (y - horizon) / 3) % 2 == 1 { cell(x, y, 4, 1, pal[min(1, pal.count - 1)]) } }
            // Stars from a fixed seed, so every launch draws the same sky.
            var s: UInt32 = 2166136261
            for ch in look.id.utf8 { s = (s ^ UInt32(ch)) &* 16777619 }
            for _ in 0..<14 {
                s = s &* 1664525 &+ 1013904223; let x = Int(s >> 8) % cols
                s = s &* 1664525 &+ 1013904223; let y = Int(s >> 8) % max(1, horizon - 2)
                cell(x, y, 1, 1, pal[max(0, pal.count - 2)].opacity(0.8))
            }
            // Sparkle sprite (original), centred above the horizon.
            let hot = pal[pal.count - 1]
            let sx = cols / 2 - 4, sy = Int(Double(horizon) * 0.5) - 4
            for (j, row) in Self.star.enumerated() { for (i, c) in row.enumerated() where c == "#" { cell(sx + i, sy + j, 1, 1, hot) } }
            // Label in pixel capitals, with a one-pixel drop shadow.
            let unit = cols >= 80 ? 2 : 1
            let tx = (cols - text.columns * unit) / 2, ty = min(rows - 6 * unit - 1, horizon + max(2, (rows - horizon) / 3))
            for (x, y) in text.points { cell(tx + x * unit + 1, ty + y * unit + 1, unit, unit, pal[0]) }
            for (x, y) in text.points { cell(tx + x * unit, ty + y * unit, unit, unit, hot) }
            if n.screens > 1 { cell(0, rows / 2 - 1, cols, 2, .black) }
            // Display texture: scanlines for TVs, a pixel grid for handheld LCDs. Static.
            if lcd {
                for x in 0..<cols { cell(x, 0, 1, rows, Color.black.opacity(0.10)); ctx.fill(Path(CGRect(x: CGFloat(x) * px, y: 0, width: 0.6, height: size.height)), with: .color(.black.opacity(0.16))) }
                for y in 0..<rows { ctx.fill(Path(CGRect(x: 0, y: CGFloat(y) * py, width: size.width, height: 0.6)), with: .color(.black.opacity(0.16))) }
            } else {
                for y in 0..<rows { ctx.fill(Path(CGRect(x: 0, y: CGFloat(y) * py + py * 0.55, width: size.width, height: py * 0.45)), with: .color(.black.opacity(0.22))) }
            }
        }
        .aspectRatio(CGFloat(n.width) / CGFloat(total), contentMode: .fit)
        .accessibilityHidden(true)
    }
}

// MARK: - Boot sequence

/// One-shot boot animation per boot family. Runs on tap or appear; Reduce Motion shows the final frame. No timers while idle.
struct BootPlayer: View {
    let look: SystemLook
    let label: String
    var chime = true
    @State private var phase = 0     // 0 off, 1 warming / inserting, 2 on
    @State private var roll = false
    @State private var run = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        #if os(tvOS)
        // A button, so the remote can land on it (with Parlor's focus look) and press it.
        Button { run += 1 } label: { screen }.buttonStyle(FocusLiftStyle(lift: 1.02, radius: 10))
            .task(id: run) { await play() }
            .accessibilityLabel("\(look.id) boot screen preview")
            .accessibilityHint("Replays the boot animation")
        #else
        screen.contentShape(Rectangle())
            .onTapGesture { run += 1 }
            .task(id: run) { await play() }
            .accessibilityLabel("\(look.id) boot screen preview")
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Replays the boot animation")
        #endif
    }

    private var screen: some View {
        let n = look.native
        let aspect = CGFloat(n.width) / CGFloat(n.height * n.screens)
        return ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.black)
            GeometryReader { g in
                ZStack {
                    BootCard(look: look, label: label)
                        .frame(width: g.size.width, height: g.size.height)
                        .opacity(cardOpacity)
                        .scaleEffect(x: 1, y: look.boot == .crt && phase == 0 ? 0.02 : 1)
                        .offset(y: look.boot == .drop && phase == 0 ? -g.size.height : 0)
                        .brightness(phase == 1 && look.boot == .crt ? 0.5 : 0)
                    if look.boot == .crt && phase == 2 {
                        LinearGradient(colors: [.clear, .white.opacity(0.14), .clear], startPoint: .top, endPoint: .bottom)
                            .frame(height: g.size.height * 0.22).offset(y: roll ? g.size.height * 0.7 : -g.size.height * 0.7).allowsHitTesting(false)
                    }
                    if look.boot == .insert || look.boot == .spin {
                        MediaObject(look: look, title: label).frame(height: g.size.height * 0.55)
                            .rotationEffect(.degrees(look.boot == .spin && phase >= 1 ? 720 : 0))
                            .offset(y: look.boot == .insert ? (phase == 0 ? g.size.height : (phase == 1 ? g.size.height * 0.1 : g.size.height * 0.1)) : 0)
                            .opacity(phase == 2 ? 0 : 1)
                    }
                }
                .clipped()
            }
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous)).padding(10)
        }
        .aspectRatio(aspect * 1.08, contentMode: .fit)
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.white.opacity(0.14), lineWidth: 1))
    }

    private var cardOpacity: Double {
        switch look.boot {
        case .crt: return phase == 0 ? 0.9 : 1
        case .insert: return phase == 2 ? 1 : 0.0
        case .spin: return phase == 2 ? 1 : 0.0
        case .drop: return 1
        }
    }

    @MainActor private func play() async {
        roll = false; phase = 0
        if reduceMotion { phase = 2; return }
        try? await Task.sleep(nanoseconds: 150_000_000)
        if chime { BootChime.play(look.chime) }
        switch look.boot {
        case .crt:
            withAnimation(.easeOut(duration: 0.35)) { phase = 1 }
            try? await Task.sleep(nanoseconds: 400_000_000)
            withAnimation(.easeOut(duration: 0.25)) { phase = 2 }
            try? await Task.sleep(nanoseconds: 100_000_000)
            withAnimation(.linear(duration: 0.7)) { roll = true }
        case .insert:
            withAnimation(.spring(response: 0.5, dampingFraction: 0.75)) { phase = 1 }
            try? await Task.sleep(nanoseconds: 700_000_000)
            withAnimation(.easeIn(duration: 0.3)) { phase = 2 }
        case .spin:
            withAnimation(.easeOut(duration: 1.1)) { phase = 1 }
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            withAnimation(.easeIn(duration: 0.3)) { phase = 2 }
        case .drop:
            withAnimation(.interpolatingSpring(stiffness: 90, damping: 11)) { phase = 1 }
            try? await Task.sleep(nanoseconds: 300_000_000)
            phase = 2
        }
    }
}

// MARK: - Optional chime

/// A short synthesized chime per system (square/triangle/sine arpeggio with a decay): original notes, no samples, ~50 KB of
/// transient PCM only while playing. Off by default (`systems.chime`). iOS and tvOS use the ambient audio category, which
/// follows the silent switch and mixes with other audio.
enum BootChime {
    static let defaultsKey = "systems.chime"
    static var enabled: Bool { UserDefaults.standard.bool(forKey: defaultsKey) }
    nonisolated(unsafe) private static var player: AVAudioPlayer?

    @MainActor static func play(_ chime: Chime) {
        guard enabled else { return }
        #if os(iOS) || os(tvOS)
        try? AVAudioSession.sharedInstance().setCategory(.ambient, mode: .default, options: [.mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        guard let p = try? AVAudioPlayer(data: wav(chime)) else { return }
        p.volume = 0.5
        player = p
        p.play()
    }

    /// 16-bit mono WAV at 22.05 kHz.
    static func wav(_ chime: Chime) -> Data {
        let rate = 22_050
        var pcm = [Int16]()
        for (i, note) in chime.notes.enumerated() {
            let freq = 440 * pow(2, Double(note - 69) / 12)
            let len = rate * chime.stepMs / 1000 + (i == chime.notes.count - 1 ? rate / 3 : 0)
            for k in 0..<len {
                let t = Double(k) / Double(rate)
                let phase = (freq * t).truncatingRemainder(dividingBy: 1)
                let w: Double
                switch chime.wave {
                case .square: w = phase < 0.5 ? 1 : -1
                case .triangle: w = 4 * abs(phase - 0.5) - 1
                case .sine: w = sin(2 * .pi * phase)
                }
                let env = exp(-t * 6) * min(1, Double(k) / 120)
                pcm.append(Int16(max(-1, min(1, w * env * 0.4)) * 32_767))
            }
        }
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append("RIFF".data(using: .ascii)!); u32(UInt32(36 + pcm.count * 2)); d.append("WAVEfmt ".data(using: .ascii)!)
        u32(16); u16(1); u16(1); u32(UInt32(rate)); u32(UInt32(rate * 2)); u16(2); u16(16)
        d.append("data".data(using: .ascii)!); u32(UInt32(pcm.count * 2))
        pcm.withUnsafeBytes { d.append(contentsOf: $0) }
        return d
    }
}
