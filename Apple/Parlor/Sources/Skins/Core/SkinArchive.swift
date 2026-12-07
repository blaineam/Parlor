// SPDX-License-Identifier: AGPL-3.0-or-later
import Compression
import CryptoKit
import Foundation
import ImageIO

/// Why a skin was refused. Messages are shown to the player.
struct SkinInvalid: LocalizedError, Equatable {
    let reason: String
    var errorDescription: String? { "This skin can't be used: \(reason)" }
}

/// Limits applied to every skin that did not come from our own code. Imports are never trusted.
enum SkinLimits {
    static let skinJSONBytes = 512_000
    static let manifestBytes = 64_000
    static let assetBytes = 4_000_000
    static let totalAssetBytes = 12_000_000
    static let imagePixels = 4096
    static let layouts = 8, controls = 64, screens = 2, systems = 16, decor = 128
    static let assetExtensions: Set<String> = ["png", "jpg", "jpeg", "pdf"]
}

/// Structural validation of a decoded skin. Returns a sanitised copy (origin forced to `installed`).
enum SkinValidator {
    static func isSafeName(_ s: String, max: Int = 64) -> Bool {
        !s.isEmpty && s.utf8.count <= max && !s.hasPrefix(".") && s.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "._-".unicodeScalars.contains($0)) }
    }
    private static func text(_ s: String, max: Int) -> Bool {
        s.count <= max && s.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) }
    }
    private static func num(_ v: Double, _ r: ClosedRange<Double>) -> Bool { v.isFinite && r.contains(v) }

    /// `assets` maps file name to its size in bytes (already extracted). Referenced assets must exist.
    static func validate(_ input: Skin, assets: [String: Int]) throws -> Skin {
        var skin = input
        func bad(_ r: String) -> SkinInvalid { SkinInvalid(reason: r) }
        guard skin.format == 1 else { throw bad("it needs a newer version of Parlor") }
        guard isSafeName(skin.id, max: 80) else { throw bad("its id is not valid") }
        guard !skin.name.trimmingCharacters(in: .whitespaces).isEmpty, text(skin.name, max: 60), text(skin.author, max: 60) else { throw bad("its name is not valid") }
        guard (1...SkinLimits.systems).contains(skin.systems.count),
              skin.systems.allSatisfy({ !$0.isEmpty && $0.count <= 16 && $0.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber) } })
        else { throw bad("its system list is not valid") }
        guard (1...SkinLimits.layouts).contains(skin.layouts.count) else { throw bad("it has no layouts or too many") }
        var seen = Set<String>()
        for l in skin.layouts {
            guard seen.insert("\(l.device.rawValue)/\(l.orientation.rawValue)").inserted else { throw bad("it repeats a layout") }
            guard num(l.mappingSize.w, 100...4000), num(l.mappingSize.h, 100...4000) else { throw bad("a layout size is out of range") }
            let w = l.mappingSize.w, h = l.mappingSize.h
            guard (1...SkinLimits.screens).contains(l.screens.count) else { throw bad("a layout needs one or two screens") }
            guard l.controls.count <= SkinLimits.controls else { throw bad("a layout has too many controls") }
            func frameOK(_ f: SkinRect) -> Bool { num(f.x, -w...(2 * w)) && num(f.y, -h...(2 * h)) && num(f.w, 1...(2 * w)) && num(f.h, 1...(2 * h)) }
            for s in l.screens {
                guard frameOK(s.frame), (0...1).contains(s.index) else { throw bad("a screen frame is out of range") }
                if let c = s.source, !(num(c.x, 0...1) && num(c.y, 0...1) && num(c.w, 0.01...1) && num(c.h, 0.01...1)) { throw bad("a screen crop is out of range") }
            }
            guard RGBA(hex: l.background.color) != nil, l.background.color2.map({ RGBA(hex: $0) != nil }) ?? true else { throw bad("a background colour is not valid") }
            var ids = Set<String>()
            for c in l.controls {
                guard isSafeName(c.id, max: 40), ids.insert(c.id).inserted else { throw bad("a control id is not valid") }
                guard frameOK(c.frame) else { throw bad("a control is out of range") }
                guard c.inputs.count <= 8, c.kind != .button || !c.inputs.isEmpty else { throw bad("a button has no input") }
                let e = c.hitExtend
                guard [e.top, e.left, e.bottom, e.right].allSatisfy({ num($0, 0...200) }) else { throw bad("a touch area is out of range") }
                let st = c.style
                guard RGBA(hex: st.fill) != nil, RGBA(hex: st.pressedFill) != nil, RGBA(hex: st.text) != nil, st.stroke.map({ RGBA(hex: $0) != nil }) ?? true,
                      (st.label ?? "").count <= 12, text(st.label ?? "", max: 12),
                      text(st.look ?? "", max: 16), text(st.caption ?? "", max: 12), st.captionColor.map({ RGBA(hex: $0) != nil }) ?? true,
                      c.angle.map({ num($0, -360...360) }) ?? true else { throw bad("a control style is not valid") }
            }
            guard (l.decor?.count ?? 0) <= SkinLimits.decor else { throw bad("a layout has too many shapes") }
            for d in l.decor ?? [] {
                guard frameOK(d.frame), d.angle.map({ num($0, -360...360) }) ?? true else { throw bad("a shell shape is out of range") }
                guard RGBA(hex: d.fill) != nil, d.fill2.map({ RGBA(hex: $0) != nil }) ?? true, d.stroke.map({ RGBA(hex: $0) != nil }) ?? true else { throw bad("a shell colour is not valid") }
            }
            guard l.pictureLimit.map({ num($0, 0...(2 * h)) }) ?? true else { throw bad("a layout size is out of range") }
            if let a = l.background.asset {
                guard isSafeName(a), SkinLimits.assetExtensions.contains((a as NSString).pathExtension.lowercased()) else { throw bad("a background file name is not allowed") }
                guard let size = assets[a] else { throw bad("a background image is missing") }
                guard size <= SkinLimits.assetBytes else { throw bad("a background image is too large") }
            }
        }
        skin.origin = .installed
        return skin
    }

    /// File signature must match the extension: only PNG, JPEG and PDF pictures, never anything executable.
    static func validateAsset(name: String, data: Data) throws {
        let ext = (name as NSString).pathExtension.lowercased()
        let head = [UInt8](data.prefix(8))
        let ok: Bool
        switch ext {
        case "png": ok = head.starts(with: [0x89, 0x50, 0x4E, 0x47])
        case "jpg", "jpeg": ok = head.starts(with: [0xFF, 0xD8, 0xFF])
        case "pdf": ok = head.starts(with: [0x25, 0x50, 0x44, 0x46])
        default: ok = false
        }
        guard ok, data.count <= SkinLimits.assetBytes else { throw SkinInvalid(reason: "a picture is not a valid image") }
        if ext != "pdf" {
            guard let src = CGImageSourceCreateWithData(data as CFData, nil),
                  let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
                  let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int,
                  w > 0, h > 0, w <= SkinLimits.imagePixels, h <= SkinLimits.imagePixels
            else { throw SkinInvalid(reason: "a picture is too large or unreadable") }
        }
    }
}

/// `.parlorskin`: a ZIP holding `skin.json`, `manifest.json` (versioned, with SHA-256 hashes) and flat picture files.
enum SkinArchive {
    struct Manifest: Codable, Equatable {
        var kind = "parlorskin"
        var version = 1
        var skin = "skin.json"
        /// File name -> SHA-256 (hex).
        var files: [String: String]
        /// SHA-256 over the sorted `name:hash` lines. Detects damage, not authorship.
        var hash: String
    }

    static let fileExtension = "parlorskin"

    static func sha(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }
    static func combinedHash(_ files: [String: String]) -> String {
        sha(Data(files.keys.sorted().map { "\($0):\(files[$0]!)" }.joined(separator: "\n").utf8))
    }

    /// Validate and pack. Output is deterministic for the same input.
    static func pack(skin: Skin, assets: [String: Data]) throws -> Data {
        var skin = skin; skin.origin = .installed
        let used = Set(skin.layouts.compactMap(\.background.asset))
        let kept = assets.filter { used.contains($0.key) }
        _ = try SkinValidator.validate(skin, assets: kept.mapValues(\.count))
        for (n, d) in kept { try SkinValidator.validateAsset(name: n, data: d) }
        guard kept.values.reduce(0, { $0 + $1.count }) <= SkinLimits.totalAssetBytes else { throw SkinInvalid(reason: "its pictures are too large") }
        let json = try skin.encoded()
        guard json.count <= SkinLimits.skinJSONBytes else { throw SkinInvalid(reason: "it is too large") }
        var hashes = kept.mapValues { sha($0) }; hashes["skin.json"] = sha(json)
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        let manifest = try enc.encode(Manifest(files: hashes, hash: combinedHash(hashes)))
        var files: [(String, Data)] = [("manifest.json", manifest), ("skin.json", json)]
        files += kept.keys.sorted().map { ($0, kept[$0]!) }
        return ZipWriter.write(files)
    }

    /// Read an untrusted archive. Throws `SkinInvalid` (or ZIP errors) for anything unexpected.
    static func unpack(_ data: Data) throws -> (skin: Skin, assets: [String: Data]) {
        let zip = try ZipArchive(data: data)
        guard let se = zip.entry(named: "skin.json"), se.uncompressedSize <= SkinLimits.skinJSONBytes else { throw SkinInvalid(reason: "it has no readable skin.json") }
        let json = try zip.data(for: se)
        guard let decoded = try? Skin.decode(json) else { throw SkinInvalid(reason: "its skin.json is not valid") }
        var manifest: Manifest?
        if let me = zip.entry(named: "manifest.json") {
            guard me.uncompressedSize <= SkinLimits.manifestBytes, let m = try? JSONDecoder().decode(Manifest.self, from: try zip.data(for: me)),
                  m.kind == "parlorskin", m.version == 1 else { throw SkinInvalid(reason: "its manifest is not valid") }
            manifest = m
        }
        let wanted = Set(decoded.layouts.compactMap(\.background.asset))
        var assets: [String: Data] = [:], total = 0
        for e in zip.entries where wanted.contains(e.name) {
            guard !e.name.contains("/"), e.uncompressedSize <= SkinLimits.assetBytes else { throw SkinInvalid(reason: "a background image is too large") }
            total += e.uncompressedSize
            guard total <= SkinLimits.totalAssetBytes else { throw SkinInvalid(reason: "its pictures are too large") }
            let d = try zip.data(for: e)
            try SkinValidator.validateAsset(name: e.name, data: d)
            assets[e.name] = d
        }
        let skin = try SkinValidator.validate(decoded, assets: assets.mapValues(\.count))
        if let m = manifest {
            var actual = assets.mapValues { sha($0) }; actual["skin.json"] = sha(json)
            guard m.files == actual, m.hash == combinedHash(m.files) else { throw SkinInvalid(reason: "it was damaged or changed after it was exported") }
        }
        return (skin, assets)
    }

    /// File name for sharing, e.g. `Neon Night.parlorskin`.
    static func fileName(for skin: Skin) -> String {
        let base = skin.name.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || $0 == " " ? Character($0) : "-" }
        let s = String(base).trimmingCharacters(in: .whitespaces)
        return (s.isEmpty ? "Skin" : String(s.prefix(40))) + "." + fileExtension
    }
    static func isSkinFile(_ url: URL) -> Bool { ["parlorskin", "deltaskin"].contains(url.pathExtension.lowercased()) }
}

/// Minimal ZIP writer: deflate for text, stored for pictures. Fixed timestamps keep output deterministic.
enum ZipWriter {
    private static let table: [UInt32] = (0..<256).map { i in
        var c = UInt32(i); for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }; return c
    }
    static func crc32(_ d: Data) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        for b in d { c = table[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
        return ~c
    }
    private static func deflate(_ d: Data) -> Data? {
        guard d.count > 64 else { return nil }
        var out = Data(count: d.count)
        let n = out.withUnsafeMutableBytes { dst in
            d.withUnsafeBytes { src in
                compression_encode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, d.count, src.bindMemory(to: UInt8.self).baseAddress!, d.count, nil, COMPRESSION_ZLIB)
            }
        }
        return n > 0 && n < d.count ? out.prefix(n) : nil
    }
    private static func le(_ d: inout Data, _ v: UInt32, _ bytes: Int) { for i in 0..<bytes { d.append(UInt8((v >> (8 * UInt32(i))) & 0xFF)) } }

    static func write(_ files: [(name: String, data: Data)]) -> Data {
        var out = Data(), central = Data()
        for (name, data) in files {
            let nameBytes = Data(name.utf8)
            let isText = ["json"].contains((name as NSString).pathExtension.lowercased())
            let packed = isText ? deflate(data) : nil
            let body = packed ?? data, method: UInt32 = packed == nil ? 0 : 8
            let offset = UInt32(out.count), crc = crc32(data)
            le(&out, 0x0403_4b50, 4); le(&out, 20, 2); le(&out, 0x0800, 2); le(&out, method, 2); le(&out, 0, 2); le(&out, 0x21, 2)
            le(&out, crc, 4); le(&out, UInt32(body.count), 4); le(&out, UInt32(data.count), 4); le(&out, UInt32(nameBytes.count), 2); le(&out, 0, 2)
            out.append(nameBytes); out.append(body)
            le(&central, 0x0201_4b50, 4); le(&central, 20, 2); le(&central, 20, 2); le(&central, 0x0800, 2); le(&central, method, 2); le(&central, 0, 2); le(&central, 0x21, 2)
            le(&central, crc, 4); le(&central, UInt32(body.count), 4); le(&central, UInt32(data.count), 4); le(&central, UInt32(nameBytes.count), 2)
            le(&central, 0, 2); le(&central, 0, 2); le(&central, 0, 2); le(&central, 0, 2); le(&central, 0, 4); le(&central, offset, 4)
            central.append(nameBytes)
        }
        let cdOffset = UInt32(out.count)
        out.append(central)
        le(&out, 0x0605_4b50, 4); le(&out, 0, 2); le(&out, 0, 2); le(&out, UInt32(files.count), 2); le(&out, UInt32(files.count), 2)
        le(&out, UInt32(central.count), 4); le(&out, cdOffset, 4); le(&out, 0, 2)
        return out
    }
}

/// Shrinks a picked picture to keep skins small: longest side capped, re-encoded as JPEG.
enum SkinImageTools {
    static func downsample(_ data: Data, maxDimension: Int = 1600, targetBytes: Int = 1_200_000) -> Data? {
        guard let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: maxDimension, kCGImageSourceShouldCacheImmediately: true]
        guard let img = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        for q in [0.82, 0.7, 0.55, 0.4] {
            let out = NSMutableData()
            guard let dst = CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(dst, img, [kCGImageDestinationLossyCompressionQuality: q] as CFDictionary)
            if CGImageDestinationFinalize(dst), out.length <= targetBytes || q == 0.4 { return out as Data }
        }
        return nil
    }
}
