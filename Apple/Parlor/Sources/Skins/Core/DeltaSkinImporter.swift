// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Clean-room reader for user-supplied `.deltaskin` files, written from the publicly documented
/// layout (a ZIP holding `info.json` plus PDF/PNG assets). It shares no code with any other project.
/// Only files the user picks are read; nothing is bundled, downloaded or mirrored. See docs/SKINS.md.
enum DeltaSkinImporter {
    enum ImportError: Error, Equatable { case notASkin, unsupportedSystem(String), noUsableLayout, tooLarge }

    struct Result {
        var skin: Skin
        /// Asset files to copy into the skin folder, keyed by file name.
        var assets: [String: Data]
    }

    static let maxInfoBytes = 2_000_000
    static let maxAssetBytes = 24_000_000
    static let allowedAssetExtensions: Set<String> = ["pdf", "png", "jpg", "jpeg"]

    /// Map the trailing component of a game type identifier to Parlor system ids.
    static func systems(forGameType id: String) -> [String]? {
        switch id.split(separator: ".").last?.lowercased() ?? "" {
        case "nes": ["nes"]
        case "snes": ["snes"]
        case "gbc": ["gb", "gbc"]
        case "gb": ["gb"]
        case "gba": ["gba"]
        default: nil
        }
    }

    static func importSkin(zipData: Data, idPrefix: String = "imp") throws -> Result {
        let zip = try ZipArchive(data: zipData)
        guard let infoEntry = zip.entry(named: "info.json"), infoEntry.uncompressedSize <= maxInfoBytes,
              let infoData = try? zip.data(for: infoEntry) else { throw ImportError.notASkin }
        return try convert(infoJSON: infoData, idPrefix: idPrefix) { name in
            guard let e = zip.entry(named: name), e.uncompressedSize <= maxAssetBytes else { return nil }
            return try? zip.data(for: e)
        }
    }

    /// Separated from the ZIP layer so tests can drive it with plain dictionaries.
    static func convert(infoJSON: Data, idPrefix: String, asset: (String) -> Data?) throws -> Result {
        guard let root = try? JSONSerialization.jsonObject(with: infoJSON) as? [String: Any] else { throw ImportError.notASkin }
        guard let gameType = root["gameTypeIdentifier"] as? String else { throw ImportError.notASkin }
        guard let systems = systems(forGameType: gameType) else { throw ImportError.unsupportedSystem(gameType) }
        let name = (root["name"] as? String) ?? "Imported skin"
        let ident = (root["identifier"] as? String) ?? UUID().uuidString
        var translucent = (root["translucent"] as? Bool) ?? false
        var assets: [String: Data] = [:]
        var layouts: [SkinLayout] = []

        let reps = root["representations"] as? [String: Any] ?? [:]
        for (deviceKey, devVal) in reps {
            guard let device: SkinDevice = deviceKey == "iphone" ? .phone : deviceKey == "ipad" ? .pad : nil,
                  let variants = devVal as? [String: Any] else { continue }
            for (variantKey, varVal) in variants {
                // splitView is an iPad multitasking layout we do not use.
                guard variantKey == "standard" || variantKey == "edgeToEdge", let orients = varVal as? [String: Any] else { continue }
                for (orientKey, oVal) in orients {
                    guard let orientation = SkinOrientation(rawValue: orientKey), let rep = oVal as? [String: Any] else { continue }
                    if rep["translucent"] as? Bool == true { translucent = true }
                    if let l = layout(from: rep, device: device, orientation: orientation, fit: variantKey == "edgeToEdge" ? .fullScreen : .safeArea,
                                      translucent: translucent, asset: asset, assets: &assets) { layouts.append(l) }
                }
            }
        }
        guard !layouts.isEmpty else { throw ImportError.noUsableLayout }
        // Prefer safe-area layouts when both variants exist for the same device/orientation.
        var seen = Set<String>()
        layouts = layouts.sorted { $0.fit == .safeArea && $1.fit != .safeArea }.filter { seen.insert("\($0.device)-\($0.orientation)").inserted }
        let skin = Skin(id: "\(idPrefix).\(ident)", name: name, author: "", systems: systems, translucent: translucent,
                        layouts: layouts, origin: .importedForeign)
        return Result(skin: skin, assets: assets)
    }

    private static func rect(_ v: Any?) -> SkinRect? {
        guard let d = v as? [String: Any], let x = num(d["x"]), let y = num(d["y"]), let w = num(d["width"]), let h = num(d["height"]) else { return nil }
        return SkinRect(x: x, y: y, w: w, h: h)
    }
    private static func num(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue }

    private static func layout(from rep: [String: Any], device: SkinDevice, orientation: SkinOrientation, fit: SkinFit,
                               translucent: Bool, asset: (String) -> Data?, assets: inout [String: Data]) -> SkinLayout? {
        guard let ms = rep["mappingSize"] as? [String: Any], let mw = num(ms["width"]), let mh = num(ms["height"]), mw > 0, mh > 0 else { return nil }
        var bg = SkinBackground(color: "#00000000", asset: nil)
        if let a = rep["assets"] as? [String: Any] {
            let candidates = ["resizable", "large", "medium", "small"].compactMap { a[$0] as? String }
            for file in candidates {
                let ext = (file as NSString).pathExtension.lowercased()
                guard allowedAssetExtensions.contains(ext), !file.contains(".."), !file.hasPrefix("/"), let data = asset(file) else { continue }
                let safe = (file as NSString).lastPathComponent
                assets[safe] = data; bg.asset = safe; break
            }
        }
        var controls: [SkinControl] = []
        for (i, item) in ((rep["items"] as? [[String: Any]]) ?? []).enumerated() {
            guard let frame = rect(item["frame"]) else { continue }
            var ext = SkinInsets.zero
            if let e = item["extendedEdges"] as? [String: Any] {
                ext = SkinInsets(top: num(e["top"]) ?? 0, left: num(e["left"]) ?? 0, bottom: num(e["bottom"]) ?? 0, right: num(e["right"]) ?? 0)
            }
            var style = ControlStyle(); style.hidden = true
            if let inputs = item["inputs"] as? [String] {
                let parsed = inputs.compactMap { SkinInput(name: $0) }
                guard !parsed.isEmpty else { continue }
                controls.append(SkinControl(id: "item\(i)", kind: .button, inputs: parsed, frame: frame, shape: .rect, hitExtend: ext, style: style))
            } else if let dict = item["inputs"] as? [String: Any] {
                if dict["up"] != nil || dict["left"] != nil {
                    controls.append(SkinControl(id: "item\(i)", kind: .dpad, frame: frame, shape: .rect, hitExtend: ext, style: style))
                } else if dict["x"] != nil {
                    // Thumbstick: the item frame is the touch area; the knob size comes from `thumbstick`.
                    controls.append(SkinControl(id: "item\(i)", kind: .stick, frame: frame, shape: .circle, hitExtend: ext, style: style, mapsToDpad: false))
                }
            }
        }
        var screens: [SkinScreen] = []
        for (i, s) in ((rep["screens"] as? [[String: Any]]) ?? []).enumerated() {
            guard let out = rect(s["outputFrame"]) else { continue }
            screens.append(SkinScreen(index: i, frame: out, source: nil, anchor: SkinAnchor(h: .center, v: .center)))
        }
        guard !screens.isEmpty else { return nil }
        // Imported skins are authored for the whole mapping rectangle; keep every element centre anchored.
        var l = SkinLayout(device: device, orientation: orientation, mappingSize: SkinSize(w: mw, h: mh), fit: fit,
                           background: bg, screens: screens, controls: controls)
        l.background.color = (rep["translucent"] as? Bool ?? translucent) ? "#00000000" : "#000000"
        return l
    }
}
