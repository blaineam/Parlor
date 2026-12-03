// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Online play for Nintendo DS and PSP, the pure part (Foundation only, so the logic tests compile it).
//
// What this is: the player may point a core at COMMUNITY-RUN servers that other emulators already use (PPSSPP Ad Hoc servers; the
// replacement Nintendo Wi-Fi Connection DNS servers). Parlor does not run, endorse or log any of them. Rules this file enforces:
//   * Off by default, per system, and never on until the player has accepted the one-time privacy notice.
//   * Nothing here touches the network. `OnlineProbe` (a separate file) only runs when the player taps "Test connection".
//   * The result is a plain [core option: value] map merged AFTER the core settings resolution (see `OnlineOptions.launch`), and every key
//     it sets is hidden from the generic Core settings screen (`CoreOptionPolicy`, reason `.onlineOwned`), so there is exactly one way to turn
//     networking on. Sources, dates and risks for every server below are in docs/ONLINE.md.
import Foundation
#if canImport(Darwin)
import Darwin
#endif

// MARK: - Systems

enum OnlineSystem: String, CaseIterable, Identifiable, Sendable {
    case nds, psp
    var id: String { rawValue }
    init?(systemID: String) { self.init(rawValue: systemID) }

    var name: String { self == .nds ? "Nintendo DS" : "PlayStation Portable" }
    var shortName: String { self == .nds ? "DS" : "PSP" }
    /// What the player is choosing: a DNS server for the DS, an Ad Hoc server for the PSP.
    var serverNoun: String { self == .nds ? "Wi-Fi Connection server" : "Ad Hoc server" }

    /// Cores that can do it. The DS core Parlor ships today (melonDS 0.9.3, libretro) has no Wi-Fi at all; "melonds_ds" is
    /// the newer melonDS DS core (see docs/ONLINE.md) and is the only DS core whose options this file knows.
    var coreIDs: [String] { self == .nds ? ["melonds_ds"] : ["ppsspp"] }
    static func system(forCore id: String) -> OnlineSystem? { allCases.first { $0.coreIDs.contains(id) } }
}

// MARK: - Servers

struct OnlineServer: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    /// A host name or an IPv4 address. For the DS: the DNS server's address.
    let host: String
    let region: String
    let note: String
    /// Where the server is documented (also listed with date and risks in docs/ONLINE.md).
    let source: String
    /// PSP only: the value of the core's own server list when the core has the host built in ("socom.cc").
    var corePreset: String? = nil
    static let customID = "custom"
}

enum OnlineCatalog {
    /// Last time the lists below were checked by hand (docs/ONLINE.md). Servers come and go; nothing here is a promise.
    static let reviewed = "2026-12-03"
    static let pspPort = 27312

    /// PPSSPP's own public Ad Hoc server list (https://www.ppsspp.org/docs/multiplayer/adhoc-servers/, mirrored at https://ppsspp.org/adhoc.html).
    /// Only servers that accepted a TCP connection on the Ad Hoc port from the build machine on the review date are offered, and only
    /// ones not marked "Relay": PPSSPP's libretro core speaks the classic PRO Ad Hoc protocol and has no relay-mode switch.
    static let psp: [OnlineServer] = [
        .init(id: "socom", name: "Socom Adhoc Server", host: "socom.cc", region: "France", note: "The server PPSSPP's own core lists first.", source: "https://ppsspp.org/adhoc.html", corePreset: "socom.cc"),
        .init(id: "mgn", name: "Madness Gaming Network", host: "psp.mgn.pub", region: "Alaska, USA", note: "", source: "https://ppsspp.org/adhoc.html"),
        .init(id: "eahub", name: "EA Nation Hub", host: "eahub.eu", region: "France", note: "", source: "https://ppsspp.org/adhoc.html"),
        .init(id: "psihate", name: "Psi-Hate", host: "psi-hate.com", region: "Minnesota, USA", note: "", source: "https://ppsspp.org/adhoc.html"),
        .init(id: "gamesnexus", name: "Games Nexus", host: "adhoc.gamesnexus.ovh", region: "Milan, Italy", note: "", source: "https://ppsspp.org/adhoc.html"),
        .init(id: "neko", name: "Neko PSP", host: "cat.wjg.jp", region: "Japan", note: "", source: "https://ppsspp.org/adhoc.html"),
    ]

    /// Replacement Nintendo Wi-Fi Connection services. Used as the console's DNS server. The three addresses are the ones the melonDS DS
    /// core itself offers (https://github.com/JesseTG/melonds-ds, src/libretro/config/definitions/firmware.hpp).
    static let nds: [OnlineServer] = [
        .init(id: "kaeru", name: "Kaeru WFC", host: "178.62.43.212", region: "Europe", note: "Most Wi-Fi Connection DS games; also DSi-enhanced titles.", source: "https://kaeru.world/projects/wfc"),
        .init(id: "wiimmfi", name: "Wiimmfi", host: "95.217.77.181", region: "Europe", note: "The long-running Nintendo Wi-Fi Connection revival (Mario Kart DS and more).", source: "https://wiimmfi.de"),
        .init(id: "altwfc", name: "AltWFC", host: "172.104.88.237", region: "USA", note: "A separate community server.", source: "https://github.com/JesseTG/melonds-ds"),
    ]

    static func servers(_ s: OnlineSystem) -> [OnlineServer] { s == .nds ? nds : psp }
    static func server(_ s: OnlineSystem, id: String) -> OnlineServer? { servers(s).first { $0.id == id } }
    static func defaultServer(_ s: OnlineSystem) -> OnlineServer { servers(s)[0] }
}

// MARK: - What the player typed

/// A server address typed by the player, checked before anything uses it.
enum OnlineHostInput {
    enum Problem: Error, Equatable, Sendable {
        case empty, hasScheme, hasPort, hasSpaces, ipv6, notAHost, privateAddress(String)
        var message: String {
            switch self {
            case .empty: return "Type the server's address, for example play.example.org."
            case .hasScheme: return "Leave out http:// or https://: just the name or number, like play.example.org."
            case .hasPort: return "Leave out the port. PSP Ad Hoc servers always use port \(OnlineCatalog.pspPort)."
            case .hasSpaces: return "An address has no spaces."
            case .ipv6: return "This core only understands IPv4 addresses (like 203.0.113.7) and host names."
            case .notAHost: return "That does not look like a server address. Use a host name (play.example.org) or an IPv4 number (203.0.113.7)."
            case .privateAddress(let a): return "\(a) is an address on a home or local network. That is fine for a friend's server on the same Wi-Fi, but your device will ask permission to use the local network."
            }
        }
        /// A private address is allowed; the player is told what it means.
        var blocking: Bool { if case .privateAddress = self { return false } else { return true } }
    }

    /// Returns the cleaned address, or the reason it cannot be used. `.privateAddress` is a warning: the address is still returned by `normalized`.
    static func check(_ raw: String) -> (host: String?, problem: Problem?) {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return (nil, .empty) }
        if t.contains("://") { return (nil, .hasScheme) }
        if t.rangeOfCharacter(from: .whitespacesAndNewlines) != nil { return (nil, .hasSpaces) }
        if t.contains("[") || t.filter({ $0 == ":" }).count > 1 { return (nil, .ipv6) }
        if t.contains(":") { return (nil, .hasPort) }
        let h = t.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        if let v4 = ipv4Octets(h) {
            if v4 == [0, 0, 0, 0] || v4[0] == 0 || v4[0] >= 224 { return (nil, .notAHost) }
            if isPrivate(v4) { return (h, .privateAddress(h)) }
            return (h, nil)
        }
        if h.allSatisfy({ $0.isNumber || $0 == "." }) { return (nil, .notAHost) }   // 999.1.1.1, 1.2.3
        if h == "localhost" { return (h, .privateAddress(h)) }
        let labels = h.split(separator: ".", omittingEmptySubsequences: false)
        let ok = !h.isEmpty && h.count <= 253 && labels.allSatisfy { l in
            !l.isEmpty && l.count <= 63 && !l.hasPrefix("-") && !l.hasSuffix("-") && l.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }
        return ok && labels.count >= 2 ? (h, nil) : (nil, .notAHost)
    }

    static func normalized(_ raw: String) -> String? { check(raw).host }

    static func ipv4Octets(_ s: String) -> [Int]? {
        let p = s.split(separator: ".", omittingEmptySubsequences: false)
        guard p.count == 4 else { return nil }
        var out: [Int] = []
        for x in p {
            guard !x.isEmpty, x.count <= 3, x.allSatisfy({ $0.isASCII && $0.isNumber }), let n = Int(x), n <= 255 else { return nil }
            out.append(n)
        }
        return out
    }
    static func isPrivate(_ o: [Int]) -> Bool {
        o[0] == 10 || o[0] == 127 || (o[0] == 192 && o[1] == 168) || (o[0] == 172 && (16...31).contains(o[1])) || (o[0] == 169 && o[1] == 254)
    }
}

// MARK: - The player's choices

struct OnlineProfile: Equatable, Sendable {
    var enabled = false
    var serverID: String
    var customHost = ""
    /// Last IPv4 a host name resolved to (PSP, custom or preset servers the core has no built-in entry for). Refreshed whenever the player tests or starts a game.
    var lastResolved = ""
}

/// Stored in `UserDefaults` under `online.*`, NOT under `display.`, so none of it travels with iCloud sync or the mirror folder: turning
/// networking on is a decision for this device, and a synced switch would switch it on somewhere the notice was never read.
struct OnlineStore {
    let defaults: UserDefaults
    static let shared = OnlineStore(defaults: .standard)
    /// Bump when the notice text changes in a way that needs a new yes.
    static let noticeVersion = 1
    static let nicknameLimit = 10   // the DS name limit; PSP allows more, one rule is simpler

    private func key(_ s: OnlineSystem, _ f: String) -> String { "online.\(s.rawValue).\(f)" }

    func profile(_ s: OnlineSystem) -> OnlineProfile {
        let id = defaults.string(forKey: key(s, "server")) ?? ""
        let valid = id == OnlineServer.customID || OnlineCatalog.server(s, id: id) != nil
        return OnlineProfile(enabled: defaults.bool(forKey: key(s, "enabled")),
                             serverID: valid ? id : OnlineCatalog.defaultServer(s).id,
                             customHost: defaults.string(forKey: key(s, "custom")) ?? "",
                             lastResolved: defaults.string(forKey: key(s, "resolved")) ?? "")
    }
    func setEnabled(_ s: OnlineSystem, _ on: Bool) { defaults.set(on, forKey: key(s, "enabled")) }
    func setServer(_ s: OnlineSystem, _ id: String) { defaults.set(id, forKey: key(s, "server")); defaults.removeObject(forKey: key(s, "resolved")) }
    func setCustom(_ s: OnlineSystem, _ host: String) { defaults.set(host, forKey: key(s, "custom")); defaults.removeObject(forKey: key(s, "resolved")) }
    func setResolved(_ s: OnlineSystem, _ ip: String) { defaults.set(ip, forKey: key(s, "resolved")) }

    var noticeAccepted: Bool { defaults.integer(forKey: "online.notice") >= Self.noticeVersion }
    func acceptNotice() { defaults.set(Self.noticeVersion, forKey: "online.notice") }
    func revokeNotice() { defaults.removeObject(forKey: "online.notice") }

    var nickname: String { defaults.string(forKey: "online.nickname") ?? "" }
    func setNickname(_ n: String) { defaults.set(Self.cleanNickname(n), forKey: "online.nickname") }
    /// Letters, digits, space, dash and underscore; trimmed; at most 10 characters; nothing else ever reaches a server.
    static func cleanNickname(_ n: String) -> String {
        let ok = n.unicodeScalars.filter { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == " " || $0 == "-" || $0 == "_") }
        return String(String(String.UnicodeScalarView(ok)).trimmingCharacters(in: .whitespaces).prefix(nicknameLimit))
    }

    /// Whether a game on `s` may use the network right now: the player turned it on AND accepted the notice AND a core that can do it is installed.
    func isActive(_ s: OnlineSystem, coreInstalled: Bool) -> Bool { profile(s).enabled && noticeAccepted && coreInstalled }
}

// MARK: - From choices to core options

struct OnlineLaunch: Equatable, Sendable {
    /// Core option values, applied after the core settings layers.
    var options: [String: String] = [:]
    /// Passed to the core as its frontend user name (libretro GET_USERNAME) through the PARLOR_NICKNAME environment variable; nil = none.
    var nickname: String?
    /// DS only: the text of a `wfc.cfg` line for a custom DNS server.
    var wfcLine: String?
    /// Why the network stayed off even though the switch is on (shown as a notice when the game starts).
    var problem: String?
}

enum OnlineOptions {
    /// The keys Online play owns, per core. Mirrored in `CoreOptionPolicy` (reason `.onlineOwned`) and docs/CORE-QA.md.
    static let pspDigitKeys: [String] = (1...12).map { String(format: "ppsspp_pro_ad_hoc_server_address%02d", $0) }
    static let pspKeys: [String] = ["ppsspp_enable_wlan", "ppsspp_change_pro_ad_hoc_server_address"] + pspDigitKeys
    static let ndsKeys: [String] = ["melonds_network_mode", "melonds_firmware_wfc_dns"]

    /// What a game gets when networking is off, or never asked for: explicit "off" for everything that could open a socket.
    static func off(core: String) -> [String: String] {
        switch core {
        case "ppsspp": return ["ppsspp_enable_wlan": "disabled", "ppsspp_enable_builtin_pro_ad_hoc_server": "disabled", "ppsspp_enable_upnp": "disabled"]
        case "melonds_ds": return ["melonds_network_mode": "disabled"]
        default: return [:]
        }
    }

    /// `resolvedIPv4` is the address a host name resolved to (nil when it could not be resolved, or for a core preset).
    static func launch(core: String, active: Bool, profile: OnlineProfile, nickname: String, resolvedIPv4: String?) -> OnlineLaunch {
        var l = OnlineLaunch(options: off(core: core))
        guard active, let system = OnlineSystem.system(forCore: core) else { return l }
        let custom = profile.serverID == OnlineServer.customID
        let server = custom ? nil : OnlineCatalog.server(system, id: profile.serverID)
        let host = custom ? OnlineHostInput.normalized(profile.customHost) : server?.host
        guard let host else { l.problem = "The \(system.serverNoun) address is not usable. Open Online play to fix it."; return l }
        let nick = OnlineStore.cleanNickname(nickname)
        l.nickname = nick.isEmpty ? nil : nick

        switch system {
        case .psp:
            l.options["ppsspp_enable_wlan"] = "enabled"
            if let preset = server?.corePreset {
                l.options["ppsspp_change_pro_ad_hoc_server_address"] = preset
            } else if host == "localhost" {
                l.options["ppsspp_change_pro_ad_hoc_server_address"] = "localhost"
            } else {
                let ip = OnlineHostInput.ipv4Octets(host) != nil ? host : resolvedIPv4
                guard let ip, let digits = pspDigits(ip) else {
                    l.options = off(core: core); l.nickname = nil
                    l.problem = "Could not find \(host) on the internet, so online play stayed off for this game. Check the address or your connection, then try again."
                    return l
                }
                l.options["ppsspp_change_pro_ad_hoc_server_address"] = "IP address"
                for (k, d) in zip(pspDigitKeys, digits) { l.options[k] = d }
            }
        case .nds:
            l.options["melonds_network_mode"] = "indirect"
            l.options["melonds_firmware_wfc_dns"] = host
            if custom || server == nil { l.wfcLine = wfcLine(ip: host, name: "Parlor custom server") }
        }
        return l
    }

    /// The host name that must be turned into an address for the PSP core (it only knows socom.cc, localhost and typed-in IPv4 numbers).
    static func hostNeedingLookup(_ p: OnlineProfile) -> String? {
        let custom = p.serverID == OnlineServer.customID
        let server = custom ? nil : OnlineCatalog.server(.psp, id: p.serverID)
        if server?.corePreset != nil { return nil }
        guard let host = custom ? OnlineHostInput.normalized(p.customHost) : server?.host else { return nil }
        if host == "localhost" || OnlineHostInput.ipv4Octets(host) != nil { return nil }
        return host
    }

    /// "203.0.113.7" -> twelve single-digit values "2","0","3","0","1","1","3","0","0","0","0","7" (the core takes the address one digit at a time).
    static func pspDigits(_ ip: String) -> [String]? {
        guard let o = OnlineHostInput.ipv4Octets(ip) else { return nil }
        return o.flatMap { String(format: "%03d", $0).map(String.init) }
    }

    /// One line for melonDS DS's `wfc.cfg`: `xxx.xxx.xxx.xxx="name"`.
    static func wfcLine(ip: String, name: String) -> String? {
        guard OnlineHostInput.ipv4Octets(ip) != nil else { return nil }
        let clean = name.filter { $0.isLetter || $0.isNumber || $0 == " " || $0 == "-" }
        return "\(ip)=\"\(clean)\""
    }

    /// Combines the core settings layers with Online play. Online play wins for the keys it owns, and an old stored value for one of them (a denied key) never gets through.
    static func merge(settings: [String: String], online: OnlineLaunch, core: String) -> [String: String] {
        var out = settings
        for k in owned(core: core) { out[k] = nil }
        for (k, v) in online.options { out[k] = v }
        return out
    }

    static func owned(core: String) -> [String] {
        switch core {
        case "ppsspp": return pspKeys + ["ppsspp_enable_builtin_pro_ad_hoc_server", "ppsspp_enable_upnp"]
        case "melonds_ds": return ndsKeys
        default: return []
        }
    }
}

// MARK: - Per-game suggestions

enum OnlineGameHints {
    struct Hint: Equatable, Sendable { let title: String; let text: String }

    /// Community-reported, not tested by Parlor. Matched on the game's title, lower-cased.
    private static let psp: [(String, String)] = [
        ("monster hunter", "Ad Hoc is under the Gathering Hub's Ad Hoc menu. Everyone picks the same server, then joins the same room."),
        ("god eater", "Ad Hoc missions: one player hosts, the others join from the Ad Hoc menu."),
        ("phantasy star portable", "Ad Hoc play: use the Wireless / Ad Hoc entry in the lobby menu."),
        ("tekken", "Ad Hoc versus: one player creates a room, the other joins."),
        ("dissidia", "Ad Hoc battles: create or join from the Communication menu."),
        ("socom", "The Socom Adhoc Server was made for these games."),
        ("peace walker", "Co-op Ops over Ad Hoc: host or join from the Co-Op menu."),
    ]
    private static let nds: [(String, String)] = [
        ("mario kart ds", "Nintendo Wi-Fi Connection: pick a room under Nintendo WFC. Works with Wiimmfi."),
        ("pokemon", "Wi-Fi Club, GTS and battles use Nintendo WFC. Kaeru WFC and Wiimmfi cover most Pokemon titles."),
        ("pok\u{e9}mon", "Wi-Fi Club, GTS and battles use Nintendo WFC. Kaeru WFC and Wiimmfi cover most Pokemon titles."),
        ("animal crossing", "Visiting friends uses Nintendo WFC with a friend code."),
        ("tetris ds", "Online matches use Nintendo WFC."),
        ("metroid prime hunters", "Online matches use Nintendo WFC."),
    ]

    static func hint(system: OnlineSystem, title: String) -> Hint? {
        let t = title.lowercased()
        let table = system == .psp ? psp : nds
        guard let m = table.first(where: { t.contains($0.0) }) else { return nil }
        return Hint(title: "Suggested for this game", text: m.1 + " Community reports; Parlor has not tested every title.")
    }

    static func general(_ s: OnlineSystem) -> String {
        switch s {
        case .psp: return "Ad Hoc games only: the ones with a Wireless, Ad Hoc or Local Wi-Fi menu. Games that need Sony's old PlayStation Network servers (Infrastructure mode) are not supported by this core. Everyone in a room must use the same server."
        case .nds: return "Games that used Nintendo Wi-Fi Connection. The server you pick decides which games work, and Wi-Fi-connection setup inside the game is skipped: Parlor points the console at the server for you."
        }
    }
}

// MARK: - Words

enum OnlineText {
    static let noticeTitle = "Before you go online"
    static let notice = "Online play connects this game to a server run by volunteers. Parlor does not run, check or log these servers, and is not affiliated with them. Your IP address and your nickname are visible to the server and to the other players. Anything you type in the game's own chat is too. Servers can change their rules, or disappear, without notice."
    static let whatItIs = "Parlor can point a game at the community servers other emulators already use, so your matches work with players on those emulators too. It is off until you turn it on, and Parlor never contacts a server by itself: the first connection happens when the game asks for one."
    static let consent = "I understand, turn it on"

    static func unavailable(_ s: OnlineSystem) -> String {
        switch s {
        case .nds: return "This build's DS core (melonDS 0.9.3) has no Wi-Fi, so DS online play is not possible yet. The settings below are saved and ready for when a DS core with Wi-Fi ships."
        case .psp: return "The PSP core is not installed in this build."
        }
    }
}

// MARK: - Probes (the pure parts: packets and address lookup)

/// Minimal DNS A-record query and answer parser, used by "Test connection" for the DS: ask the community DNS server for
/// `nas.nintendowifi.net`. A working replacement answers with an address that is not Nintendo's old (dead) one.
enum OnlineDNS {
    static let probeName = "nas.nintendowifi.net"

    static func query(name: String = probeName, id: UInt16 = 0x5041) -> Data {
        var d = Data([UInt8(id >> 8), UInt8(id & 0xff), 0x01, 0x00, 0, 1, 0, 0, 0, 0, 0, 0])   // recursion desired, one question
        for label in name.split(separator: ".") { d.append(UInt8(label.utf8.count)); d.append(contentsOf: label.utf8) }
        d.append(contentsOf: [0, 0, 1, 0, 1])   // root, type A, class IN
        return d
    }

    /// The IPv4 addresses in a response to `query`, or nil when it is malformed, for another id, or an error.
    static func parseA(_ r: Data, id: UInt16 = 0x5041) -> [String]? {
        let b = [UInt8](r)
        guard b.count >= 12, UInt16(b[0]) << 8 | UInt16(b[1]) == id, b[2] & 0x80 != 0, b[3] & 0x0f == 0 else { return nil }
        let qd = Int(b[4]) << 8 | Int(b[5]), an = Int(b[6]) << 8 | Int(b[7])
        var i = 12
        func skipName() -> Bool {
            while i < b.count {
                let l = Int(b[i])
                if l == 0 { i += 1; return true }
                if l & 0xC0 == 0xC0 { i += 2; return i <= b.count }
                i += l + 1
            }
            return false
        }
        for _ in 0..<qd { guard skipName(), i + 4 <= b.count else { return nil }; i += 4 }
        var out: [String] = []
        for _ in 0..<an {
            guard skipName(), i + 10 <= b.count else { return out.isEmpty ? nil : out }
            let type = Int(b[i]) << 8 | Int(b[i + 1]), len = Int(b[i + 8]) << 8 | Int(b[i + 9])
            i += 10
            guard i + len <= b.count else { return out.isEmpty ? nil : out }
            if type == 1, len == 4 { out.append("\(b[i]).\(b[i + 1]).\(b[i + 2]).\(b[i + 3])") }
            i += len
        }
        return out
    }
}

enum OnlineResolve {
    /// First IPv4 address for `host` (blocking; callers run it off the main thread). nil when it does not resolve.
    static func ipv4(_ host: String) -> String? {
        if OnlineHostInput.ipv4Octets(host) != nil { return host }
        #if canImport(Darwin)
        var hints = addrinfo(); hints.ai_family = AF_INET; hints.ai_socktype = SOCK_STREAM
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &res) == 0, let first = res else { return nil }
        defer { freeaddrinfo(res) }
        var addr = sockaddr_in()
        memcpy(&addr, first.pointee.ai_addr, MemoryLayout<sockaddr_in>.size)
        var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        var a = addr.sin_addr
        return inet_ntop(AF_INET, &a, &buf, socklen_t(INET_ADDRSTRLEN)).map { String(cString: $0) }
        #else
        return nil
        #endif
    }
}
