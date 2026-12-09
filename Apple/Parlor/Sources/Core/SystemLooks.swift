// SPDX-License-Identifier: AGPL-3.0-or-later
//
// SystemLooks: presentation data for each game system (media format, era, colour story, lettering voice, native
// resolution, boot behaviour). Pure data, Foundation-only, so Android and the web read the same table from
// data/system-looks.json and draw the same objects (see docs/SYSTEMS-UX.md, "Portable rendering").
// Everything here describes ORIGINAL, generic artwork parameters: no logos, no console silhouettes, no brand schemes.
//
// Regenerate the mirror:  scripts/gen-systems-json.sh
//
import Foundation

enum Era: String, Codable, CaseIterable, Sendable, Identifiable {
    case bit8, bit16, bit3d, handheld, web
    var id: String { rawValue }
    var title: String {
        switch self { case .bit8: "8-bit"; case .bit16: "16-bit"; case .bit3d: "32/64-bit"; case .handheld: "Handheld"; case .web: "Web" }
    }
    /// Years the era's hardware was on sale (approximate).
    var span: String {
        switch self { case .bit8: "1977–1995"; case .bit16: "1987–2003"; case .bit3d: "1994–2006"; case .handheld: "1989–2014"; case .web: "1996–2020" }
    }
    /// One plain sentence for the era header.
    var blurb: String {
        switch self {
        case .bit8: "Cartridges and cards, a few colours at a time."
        case .bit16: "Wider cartridges, richer sound, the arcade at home."
        case .bit3d: "The jump to 3D, on discs and cartridges."
        case .handheld: "Games in your pocket, from four shades to two screens."
        case .web: "Browser games that kept playing after the plug-in left, now offline on your device."
        }
    }
}

enum MediaKind: String, Codable, Sendable { case cart, card, disc, caddy }
enum MediaGrip: String, Codable, Sendable { case none, ridges, lip, grooves }
/// Silhouette AND construction of a cartridge, card or caddy: one named drawing per real media format (grip ribs, notches, shell seams,
/// label recess, contact edge), original vector art with no marks, lettering or logos (see `MediaArt.swift`). Nil = the plain rounded body
/// from `shoulder`/`notch`.
enum MediaOutline: String, Codable, Sendable { case nes, snes, n64, gb, gba, genesis, ds, umd, atari2600, atari7800, gg, sms, pce, lynx, sg1000, hexcard, sdcard, atari5200, floppy, ngp, wswan, vb, minicart, jaguar, webcard }
enum MediaNotch: String, Codable, Sendable { case none, topLeft, topRight }
enum Material: String, Codable, Sendable { case matte, gloss, translucent, metal }
/// Era voice for system lettering. `bitmap` = our own 3x5 pixel font, `round` = soft heavy italic, `chunk` = 90s extruded, `clean` = tracked light caps.
enum Voice: String, Codable, Sendable { case bitmap, round, chunk, clean }
/// Boot behaviour family: `crt` warm-up and scanline roll, `insert` cartridge slides in, `spin` disc spin-up, `drop` handheld logo drop.
enum BootKind: String, Codable, Sendable { case crt, insert, spin, drop }
enum Wave: String, Codable, Sendable { case square, triangle, sine }

struct MediaSpec: Codable, Hashable, Sendable {
    var kind: MediaKind
    /// Body width / height (era-accurate proportion of the real object, stylised).
    var aspect: Double
    /// Relative physical size on a shelf (DS card is smaller than a cartridge). 1 = cartridge.
    var size: Double
    /// Top corner chamfer as a fraction of width (0 = none).
    var shoulder: Double
    var notch: MediaNotch
    var grip: MediaGrip
    /// Label recess as fractions of the body: x, y, width, height. Discs use it as the label circle bounding box.
    var label: [Double]
    /// Optional silhouette; omitted from the JSON when nil.
    var outline: MediaOutline? = nil
}

struct ShellSpec: Codable, Hashable, Sendable {
    /// Plastic colours `#RRGGBB`: body, shade (edges, grip), label plate, printed ink. Never yellow, never a maker's exact scheme.
    var body: String
    var shade: String
    var plate: String
    var ink: String
    var material: Material
}

struct NativeScreen: Codable, Hashable, Sendable {
    var width: Int
    var height: Int
    /// Stacked screens (Nintendo DS = 2).
    var screens: Int
    var text: String { screens > 1 ? "\(width)×\(height) ×\(screens)" : "\(width)×\(height)" }
}

struct Chime: Codable, Hashable, Sendable {
    var wave: Wave
    /// MIDI note numbers, played in order.
    var notes: [Int]
    var stepMs: Int
}

struct SystemLook: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var era: Era
    /// Original hardware's commercial life, approximate and factual.
    var years: String
    var native: NativeScreen
    var media: MediaSpec
    var shell: ShellSpec
    var voice: Voice
    var boot: BootKind
    /// Boot-card palette, dark to light. Its length is the "colours on screen" feel of the era.
    var palette: [String]
    var chime: Chime
}

enum SystemLooks {
    private static func m(_ k: MediaKind, _ a: Double, size: Double = 1, shoulder: Double = 0, notch: MediaNotch = .none,
                          grip: MediaGrip = .none, label: [Double], outline: MediaOutline? = nil) -> MediaSpec {
        MediaSpec(kind: k, aspect: a, size: size, shoulder: shoulder, notch: notch, grip: grip, label: label, outline: outline)
    }
    private static func s(_ body: String, _ shade: String, _ plate: String, _ ink: String, _ mat: Material) -> ShellSpec {
        ShellSpec(body: body, shade: shade, plate: plate, ink: ink, material: mat)
    }
    private static func n(_ w: Int, _ h: Int, _ screens: Int = 1) -> NativeScreen { NativeScreen(width: w, height: h, screens: screens) }
    private static func c(_ w: Wave, _ notes: [Int], _ ms: Int) -> Chime { Chime(wave: w, notes: notes, stepMs: ms) }

    static let all: [SystemLook] = [
        SystemLook(id: "nes", era: .bit8, years: "1983–1995", native: n(256, 240),
                   media: m(.cart, 0.896, grip: .ridges, label: [0.405, 0.02, 0.465, 0.66], outline: .nes),
                   shell: s("#9C9C96", "#6F6F6C", "#34343A", "#E9E9E4", .matte), voice: .bitmap, boot: .insert,
                   palette: ["#14141F", "#2E2E5E", "#5C5CC8", "#E9E9E4"], chime: c(.square, [72, 76, 79, 84], 90)),
        SystemLook(id: "snes", era: .bit16, years: "1990–2003", native: n(256, 224),
                   media: m(.cart, 1.429, label: [0.095, 0.06, 0.84, 0.42], outline: .snes),
                   shell: s("#B6B8BE", "#8A8D98", "#4A4670", "#F1F1F5", .matte), voice: .round, boot: .crt,
                   palette: ["#101028", "#2B2B5E", "#4D4FA8", "#7F86E0", "#B6B8BE", "#F1F1F5"], chime: c(.triangle, [67, 71, 74, 79, 83], 110)),
        SystemLook(id: "n64", era: .bit3d, years: "1996–2002", native: n(320, 240),
                   media: m(.cart, 1.468, grip: .lip, label: [0.235, 0.07, 0.51, 0.865], outline: .n64),
                   shell: s("#6E6F78", "#474852", "#23232B", "#E6E6EE", .translucent), voice: .chunk, boot: .insert,
                   palette: ["#08080F", "#1A1B3A", "#2F3F7A", "#3C79B8", "#63B5C9", "#9FE0D8", "#D6F2EE", "#FFFFFF"], chime: c(.triangle, [60, 67, 72, 76], 140)),
        SystemLook(id: "psx", era: .bit3d, years: "1994–2006", native: n(320, 240),
                   media: m(.disc, 1.0, label: [0.09, 0.09, 0.82, 0.82]),
                   shell: s("#C9CDD6", "#7C8392", "#20242E", "#F2F4F8", .metal), voice: .chunk, boot: .spin,
                   palette: ["#05070D", "#1A2036", "#34436E", "#5C7DB5", "#9DB6DE", "#E6EEF8"], chime: c(.sine, [55, 62, 69, 74, 81], 170)),
        SystemLook(id: "psp", era: .handheld, years: "2004–2014", native: n(480, 272),
                   media: m(.caddy, 1.0, label: [0.20, 0.14, 0.60, 0.60], outline: .umd),
                   shell: s("#4A4E5A", "#2F323B", "#1E2128", "#EEF1F6", .translucent), voice: .clean, boot: .spin,
                   palette: ["#04070C", "#0E2230", "#164B5E", "#1FB5C9", "#7FD8E4", "#E4F6F9"], chime: c(.sine, [69, 74, 76, 81], 150)),
        SystemLook(id: "genesis", era: .bit16, years: "1988–1997", native: n(320, 224),
                   media: m(.cart, 1.44, grip: .ridges, label: [0.13, 0.03, 0.74, 0.72], outline: .genesis),
                   shell: s("#24252B", "#121317", "#3A4A66", "#E4E7EE", .matte), voice: .round, boot: .crt,
                   palette: ["#0A0A14", "#16264A", "#2A58A8", "#2D9CDB", "#8CC9EE", "#E4E7EE"], chime: c(.square, [57, 64, 69, 76], 120)),
        SystemLook(id: "sms", era: .bit8, years: "1985–1992", native: n(256, 192),
                   media: m(.card, 0.632, size: 0.85, label: [0.08, 0.065, 0.84, 0.64], outline: .sms),
                   shell: s("#3B3F4B", "#262932", "#6A2F3A", "#F0E9EC", .matte), voice: .bitmap, boot: .insert,
                   palette: ["#16101A", "#4A2336", "#9C3C58", "#E9D6DC"], chime: c(.square, [64, 67, 71, 76], 90)),
        SystemLook(id: "sg1000", era: .bit8, years: "1983–1990", native: n(256, 192),
                   media: m(.cart, 0.90, size: 0.85, shoulder: 0.05, label: [0.12, 0.10, 0.76, 0.52], outline: .sg1000),
                   shell: s("#2B3350", "#1A2038", "#C24F72", "#F1E9EE", .matte), voice: .bitmap, boot: .insert,
                   palette: ["#0F1226", "#2A2F6B", "#4D55C4", "#D4527E", "#E9A9BF", "#F1E9EE"], chime: c(.square, [60, 67, 72, 79], 85)),
        SystemLook(id: "gg", era: .handheld, years: "1990–1997", native: n(160, 144),
                   media: m(.cart, 0.986, size: 0.8, grip: .lip, label: [0.096, 0.185, 0.81, 0.585], outline: .gg),
                   shell: s("#1F2228", "#0F1115", "#3E5A4A", "#E6EEE9", .matte), voice: .bitmap, boot: .drop,
                   palette: ["#0B1411", "#1F4033", "#3E8466", "#A8E0C6"], chime: c(.square, [72, 76, 79], 80)),
        SystemLook(id: "atari2600", era: .bit8, years: "1977–1992", native: n(160, 192),
                   media: m(.cart, 0.837, grip: .grooves, label: [0.095, 0.035, 0.81, 0.82], outline: .atari2600),
                   shell: s("#2B2A2E", "#19191C", "#6D3F3A", "#EAE6E5", .matte), voice: .bitmap, boot: .insert,
                   palette: ["#120F12", "#4B2A2A", "#9C4D45", "#EAE6E5"], chime: c(.square, [55, 59, 62], 110)),
        SystemLook(id: "atari5200", era: .bit8, years: "1982–1984", native: n(320, 192),
                   media: m(.cart, 1.51, size: 1.0, grip: .ridges, label: [0.10, 0.10, 0.80, 0.48], outline: .atari5200),
                   shell: s("#262B3A", "#161A26", "#B2506C", "#F0E6EA", .matte), voice: .bitmap, boot: .insert,
                   palette: ["#10111C", "#3B2440", "#8B3A63", "#C9617F", "#E8A8BA", "#F0E6EA"], chime: c(.square, [58, 65, 70, 77], 95)),
        SystemLook(id: "atari800", era: .bit8, years: "1979–1992", native: n(320, 192),
                   media: m(.card, 1.0, size: 0.9, label: [0.12, 0.05, 0.76, 0.28], outline: .floppy),
                   shell: s("#2A2C33", "#17181D", "#4D6A8C", "#E4ECF4", .matte), voice: .bitmap, boot: .crt,
                   palette: ["#0B1020", "#1B2D52", "#3F6196", "#6B8FB5", "#B7CDE3", "#E4ECF4"], chime: c(.triangle, [57, 64, 69, 76], 100)),
        SystemLook(id: "chip8", era: .bit8, years: "1977–today", native: n(128, 64),
                   media: m(.card, 1.0, size: 0.9, label: [0.10, 0.10, 0.80, 0.34], outline: .hexcard),
                   shell: s("#1C2B2A", "#101A1A", "#2FA595", "#E2F2EF", .matte), voice: .bitmap, boot: .crt,
                   palette: ["#08100F", "#12312E", "#1F6B62", "#2FA595", "#8FD6CB", "#E2F2EF"], chime: c(.square, [62, 69, 74, 81], 90)),
        SystemLook(id: "uzebox", era: .bit8, years: "2008–today", native: n(360, 224),
                   media: m(.card, 0.8, size: 0.7, label: [0.12, 0.10, 0.62, 0.50], outline: .sdcard),
                   shell: s("#14211A", "#0B130F", "#4FA66B", "#E6F2EA", .matte), voice: .bitmap, boot: .crt,
                   palette: ["#08110C", "#12301F", "#2A6B45", "#4FA66B", "#9BD4AF", "#E6F2EA"], chime: c(.square, [64, 71, 76, 83], 90)),
        SystemLook(id: "atari7800", era: .bit8, years: "1986–1992", native: n(320, 192),
                   media: m(.cart, 0.844, grip: .grooves, label: [0.08, 0.05, 0.84, 0.88], outline: .atari7800),
                   shell: s("#232329", "#121216", "#3E6B73", "#E4EEF0", .matte), voice: .bitmap, boot: .insert,
                   palette: ["#0A1214", "#1B3B40", "#34A7A0", "#E4EEF0"], chime: c(.square, [60, 64, 67, 72], 100)),
        SystemLook(id: "lynx", era: .handheld, years: "1989–1995", native: n(160, 102),
                   media: m(.card, 0.96, size: 0.8, label: [0.02, 0.12, 0.96, 0.57], outline: .lynx),
                   shell: s("#3C3F46", "#24262B", "#2E5E57", "#E3EEEC", .matte), voice: .bitmap, boot: .drop,
                   palette: ["#08120F", "#14352E", "#3FB37F", "#D6F3E6"], chime: c(.triangle, [62, 69, 74], 100)),
        SystemLook(id: "gb", era: .handheld, years: "1989–2003", native: n(160, 144),
                   media: m(.cart, 0.884, size: 0.8, grip: .ridges, label: [0.122, 0.28, 0.77, 0.585], outline: .gb),
                   shell: s("#A7A9A8", "#7A7C7B", "#4E6A60", "#EEF2F0", .matte), voice: .bitmap, boot: .drop,
                   palette: ["#0B2E2A", "#1D5C4F", "#4FA58A", "#B7E4D2"], chime: c(.square, [79, 84], 120)),
        SystemLook(id: "gbc", era: .handheld, years: "1998–2003", native: n(160, 144),
                   media: m(.cart, 0.884, size: 0.8, grip: .ridges, label: [0.122, 0.28, 0.77, 0.585], outline: .gb),
                   shell: s("#7A5DB8", "#4F3A86", "#2F2354", "#F0EAFA", .translucent), voice: .bitmap, boot: .drop,
                   palette: ["#120A24", "#3A2370", "#7A5DB8", "#B65FD6", "#E9C9F5", "#FFFFFF"], chime: c(.square, [76, 81, 84, 88], 80)),
        SystemLook(id: "gba", era: .handheld, years: "2001–2010", native: n(240, 160),
                   media: m(.cart, 1.671, size: 0.8, grip: .ridges, label: [0.12, 0.21, 0.77, 0.60], outline: .gba),
                   shell: s("#4F5FC9", "#33408F", "#1E2766", "#EEF0FF", .translucent), voice: .round, boot: .drop,
                   palette: ["#080A1E", "#1E2766", "#3B4DB8", "#5B6CF0", "#98A5F7", "#E8EBFF"], chime: c(.triangle, [69, 76, 81, 88], 90)),
        SystemLook(id: "nds", era: .handheld, years: "2004–2013", native: n(256, 192, 2),
                   media: m(.card, 0.943, size: 0.6, label: [0.10, 0.11, 0.82, 0.80], outline: .ds),
                   shell: s("#5E636E", "#3D414A", "#252932", "#EEF1F6", .gloss), voice: .clean, boot: .drop,
                   palette: ["#060810", "#1A2030", "#34415C", "#5C70A0", "#9AA5B8", "#E6EAF2"], chime: c(.sine, [72, 79, 84, 91], 100)),
        SystemLook(id: "pce", era: .bit16, years: "1987–1994", native: n(256, 224),
                   media: m(.card, 0.637, size: 0.75, label: [0.07, 0.06, 0.86, 0.62], outline: .pce),
                   shell: s("#E1E3EA", "#B4B8C4", "#2F5D8A", "#F4F6FA", .gloss), voice: .round, boot: .crt,
                   palette: ["#0C0F1C", "#2A1F4A", "#7A3A9C", "#E04F9B", "#F29CC9", "#F4F6FA"], chime: c(.square, [65, 72, 77, 84], 100)),
        SystemLook(id: "supergrafx", era: .bit16, years: "1989–1991", native: n(256, 224),
                   media: m(.card, 0.637, size: 0.75, label: [0.07, 0.06, 0.86, 0.62], outline: .pce),
                   shell: s("#23252E", "#12131A", "#C94F6B", "#F4E9EC", .gloss), voice: .round, boot: .crt,
                   palette: ["#0C0A14", "#2A1530", "#7A2D55", "#C94F6B", "#F09AB0", "#F4E9EC"], chime: c(.square, [67, 74, 79, 86], 100)),
        SystemLook(id: "ngpc", era: .handheld, years: "1998–2000", native: n(160, 152),
                   media: m(.cart, 0.875, size: 0.7, grip: .lip, label: [0.12, 0.14, 0.76, 0.46], outline: .ngp),
                   shell: s("#2F4B8C", "#1D3466", "#C6D8F2", "#F2F6FC", .translucent), voice: .clean, boot: .drop,
                   palette: ["#0A1226", "#1D3466", "#3A66B8", "#4C8FD6", "#A7C8EE", "#F2F6FC"], chime: c(.triangle, [69, 76, 81], 90)),
        SystemLook(id: "wswan", era: .handheld, years: "1999–2003", native: n(224, 144),
                   media: m(.cart, 0.643, size: 0.72, label: [0.10, 0.10, 0.80, 0.50], outline: .wswan),
                   shell: s("#E9E6E2", "#BFBAB4", "#D9694A", "#2A1F1B", .gloss), voice: .clean, boot: .drop,
                   palette: ["#190F0C", "#4A2A22", "#9C4A36", "#D9694A", "#EDB09C", "#F7ECE7"], chime: c(.sine, [72, 76, 79, 84], 90)),
        SystemLook(id: "vb", era: .bit3d, years: "1995–1996", native: n(384, 224),
                   media: m(.cart, 1.667, size: 0.95, grip: .ridges, label: [0.08, 0.14, 0.84, 0.52], outline: .vb),
                   shell: s("#26181B", "#120A0C", "#D8344A", "#FBE9EC", .matte), voice: .chunk, boot: .insert,
                   palette: ["#0E0305", "#3A0A12", "#8A1426", "#D8344A", "#F08A98", "#FBE9EC"], chime: c(.triangle, [48, 55, 60], 120)),
        SystemLook(id: "pokemini", era: .handheld, years: "2001–2002", native: n(96, 64),
                   media: m(.cart, 0.867, size: 0.55, label: [0.12, 0.16, 0.76, 0.46], outline: .minicart),
                   shell: s("#4B88C7", "#2F5E94", "#F2F6FB", "#13263F", .translucent), voice: .round, boot: .drop,
                   palette: ["#0A1626", "#1E3C63", "#356FA8", "#5BA8D9", "#B3D6EE", "#F2F6FB"], chime: c(.square, [76, 83, 88], 80)),
        SystemLook(id: "jaguar", era: .bit3d, years: "1993–1996", native: n(352, 240),
                   media: m(.cart, 1.395, size: 1.0, grip: .ridges, label: [0.10, 0.12, 0.80, 0.52], outline: .jaguar),
                   shell: s("#1B1C21", "#0D0D10", "#D04A3A", "#F3E8E6", .matte), voice: .chunk, boot: .insert,
                   palette: ["#0C0707", "#3A1612", "#8E2E22", "#D04A3A", "#EE9A8E", "#F3E8E6"], chime: c(.triangle, [43, 50, 55, 62], 120)),
        SystemLook(id: "flash", era: .web, years: "1996–2020", native: n(550, 400),
                   media: m(.card, 1.45, size: 0.95, label: [0.10, 0.22, 0.80, 0.52], outline: .webcard),
                   shell: s("#2A2340", "#161226", "#C44DA8", "#F3E7F0", .matte), voice: .clean, boot: .insert,
                   palette: ["#0E0A1A", "#2A2340", "#6C3F86", "#C44DA8", "#E6A5D6", "#F3E7F0"], chime: c(.sine, [64, 71, 76, 83], 100)),
    ]

    static func look(_ id: String) -> SystemLook? { all.first { $0.id == id } }

    /// Neutral look for unknown systems and the Parlor Arcade shelf (a grey card, no era).
    static let fallback = SystemLook(
        id: "parlor", era: .handheld, years: "", native: n(320, 240),
        media: m(.card, 1.3, label: [0.1, 0.16, 0.8, 0.62]), shell: s("#4A4A58", "#30303B", "#1E1E28", "#F0F0F6", .matte),
        voice: .round, boot: .crt, palette: ["#0B0A1A", "#262250", "#9A6BFF", "#FFF3EA"], chime: c(.sine, [72, 79], 120))

    struct Document: Codable { var looks: [SystemLook] }

    /// Canonical JSON for `data/system-looks.json`: sorted keys, 2-space indent, trailing newline.
    static func jsonData() throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var d = try enc.encode(Document(looks: all))
        d.append(0x0A)
        return d
    }
}
