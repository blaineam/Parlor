// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Looks up the real cartridge or disc label scan for a game on screenscraper.fr (community database; scans belong to their
/// publishers and uploaders, and Parlor only caches one small copy per game on the player's own devices).
///
/// Sent to the server, only when the player turned "Real cartridge and disc art" on: the game's database title (or file name),
/// its CRC-32 / SHA-1 and byte size, and the system. Never the player's name, library, saves or any device identifier.
enum ScreenScraperClient {
    enum Outcome: Sendable, Equatable {
        case found(Data)            // normalised PNG bytes
        case notFound               // reachable, but no scan for this game
        case quota(String)          // daily or per-minute limit: stop and retry later
        case rejected(String)       // credentials refused: stop for this launch
        case offline(String)
        case failed(String)
    }

    typealias Transport = @Sendable (URL) async throws -> (Data, Int)
    nonisolated(unsafe) static var transport: Transport = { url in
        var req = URLRequest(url: url, timeoutInterval: 25)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, resp) = try await URLSession.shared.data(for: req)
        return (data, (resp as? HTTPURLResponse)?.statusCode ?? 0)
    }
    /// ScreenScraper asks a single thread per user and a small gap between calls; one call at most every `minInterval` seconds.
    nonisolated(unsafe) static var minInterval: TimeInterval = 1.5
    nonisolated(unsafe) private static var lastCall = Date.distantPast
    /// A scan is a label, not a poster: a few hundred px is plenty and keeps the synced bytes small.
    static let maxPixel = 512

    // MARK: system ids and media choice (pure)

    /// screenscraper.fr `systemeid` for each Parlor system. Every number was checked against ScreenScraper's own system list (the
    /// `systemesListe` dump kept in the Skyscraper project's screenscraper_platforms.json), never typed from memory: 109 SG-1000, 40 Atari 5200,
    /// 43 Atari 8bit, 216 Uzebox, 105 PC Engine SuperGrafx, 82 Neo-Geo Pocket Color (25 is the mono model), 46 WonderSwan Color (45 is the mono
    /// one), 11 Virtual Boy, 211 Pokemon mini, 27 Jaguar. CHIP-8 has no ScreenScraper system, so it is not looked up.
    static let systemIDs: [String: Int] = [
        "nes": 3, "snes": 4, "n64": 14, "psx": 57, "psp": 61, "genesis": 1, "sms": 2, "gg": 21, "atari2600": 26,
        "atari7800": 41, "lynx": 28, "gb": 9, "gbc": 10, "gba": 12, "nds": 15, "pce": 31, "sg1000": 109, "atari5200": 40, "atari800": 43,
        "uzebox": 216, "supergrafx": 105, "ngpc": 82, "wswan": 46, "vb": 11, "pokemini": 211, "jaguar": 27,
    ]
    /// The label picture of the physical media ("support-2D"); the texture variants are cut-outs for 3D boxes.
    static let mediaType = "support-2D"
    /// Region preference: the one most players expect first, then the rest.
    static let regionOrder = ["us", "wor", "eu", "uk", "ss", "jp", "fr", "de", "au"]

    /// The service's own host or a subdomain of it: a bare `hasSuffix` also let `evilscreenscraper.fr` through.
    static func isScreenScraperHost(_ host: String?) -> Bool {
        guard let h = host?.lowercased() else { return false }
        return h == "screenscraper.fr" || h.hasSuffix(".screenscraper.fr")
    }

    /// The scan URL out of a `jeuInfos.php` JSON response, or nil.
    static func mediaURL(in json: Data) -> URL? {
        guard let root = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any],
              let resp = root["response"] as? [String: Any], let jeu = resp["jeu"] as? [String: Any],
              let medias = jeu["medias"] as? [[String: Any]] else { return nil }
        let cands = medias.filter { ($0["type"] as? String) == mediaType && ($0["url"] as? String)?.isEmpty == false }
        func rank(_ m: [String: Any]) -> Int { regionOrder.firstIndex(of: (m["region"] as? String) ?? "") ?? regionOrder.count }
        guard let best = cands.min(by: { rank($0) < rank($1) }), let s = best["url"] as? String, let u = URL(string: s), u.scheme == "https", isScreenScraperHost(u.host) else { return nil }
        return u
    }

    /// `jeuInfos.php` request for a game, or nil when it cannot be identified (unknown system, or no title/hash to send).
    static func lookupURL(config: ScreenScraperConfig, systemID: String, title: String, fileName: String, crc32: String, sha1: String, size: Int) -> URL? {
        guard let sys = systemIDs[systemID] else { return nil }
        let name = title.isEmpty ? fileName : title
        guard !name.isEmpty || !crc32.isEmpty || !sha1.isEmpty else { return nil }
        var c = URLComponents(string: "https://api.screenscraper.fr/api2/jeuInfos.php")!
        var q = [URLQueryItem(name: "devid", value: config.devID), URLQueryItem(name: "devpassword", value: config.devPassword),
                 URLQueryItem(name: "softname", value: config.softName), URLQueryItem(name: "output", value: "json"),
                 URLQueryItem(name: "systemeid", value: String(sys)), URLQueryItem(name: "romtype", value: "rom")]
        if !crc32.isEmpty { q.append(URLQueryItem(name: "crc", value: crc32.uppercased())) }
        if !sha1.isEmpty { q.append(URLQueryItem(name: "sha1", value: sha1.uppercased())) }
        if !name.isEmpty { q.append(URLQueryItem(name: "romnom", value: name)) }
        if size > 0 { q.append(URLQueryItem(name: "romtaille", value: String(size))) }
        c.queryItems = q
        return c.url
    }

    /// Shrinks any decodable picture to a PNG no larger than `maxPixel` on its long side. Nil when it is not an image.
    static func normalize(_ data: Data) -> Data? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: maxPixel]
        guard let img = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        let out = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dst, img, nil)
        return CGImageDestinationFinalize(dst) ? out as Data : nil
    }

    // MARK: network

    private static func throttle() async {
        let wait = minInterval - Date().timeIntervalSince(lastCall)
        if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
        lastCall = Date()
    }

    private static func statusOutcome(_ status: Int) -> Outcome? {
        switch status {
        case 200: nil
        case 404: .notFound
        case 429, 430, 431: .quota("ScreenScraper's request limit was reached (HTTP \(status))")
        case 401, 403: .rejected("ScreenScraper refused the developer credentials (HTTP \(status))")
        default: .failed("ScreenScraper answered HTTP \(status)")
        }
    }

    /// One game: lookup, then the picture. Two throttled calls.
    static func fetchScan(config: ScreenScraperConfig, game: Game) async -> Outcome {
        guard let url = lookupURL(config: config, systemID: game.systemID, title: game.databaseTitle, fileName: game.fileName, crc32: game.crc32, sha1: game.sha1, size: game.sizeBytes) else { return .notFound }
        do {
            await throttle()
            let (body, status) = try await transport(url)
            if let o = statusOutcome(status) { return o }
            // ScreenScraper answers some misses with HTTP 200 and a plain-text "Erreur" body.
            guard let media = mediaURL(in: body) else { return .notFound }
            await throttle()
            let (img, st2) = try await transport(media)
            if let o = statusOutcome(st2) { return o }
            guard let png = normalize(img) else { return .failed("The scan was not a picture") }
            return .found(png)
        } catch {
            return .offline(error.localizedDescription)
        }
    }
}
