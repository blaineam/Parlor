// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

// RomM library source: the server address the owner types, and the rule for when plain http:// is acceptable.
// Pure Foundation (compiled by `swift test` as ParlorRommCore). docs/ROMM.md has the full picture.

enum RommAddressError: Error, Equatable {
    case empty
    case invalid
    case unsupportedScheme
    case credentialsInURL
    /// `http://` to a host that is not on a private network: use https://.
    case plainHTTPNotAllowed(host: String)
    /// `http://100.x.y.z`: a Tailscale address. ATS cannot be opened for an IP range, so use the machine's `.ts.net` name or https.
    case tailscaleAddress(host: String)

    var message: String {
        switch self {
        case .empty: "Type the address of your RomM server."
        case .invalid: "That doesn't look like a web address."
        case .unsupportedScheme: "Use an http:// or https:// address."
        case .credentialsInURL: "Leave the user name and password out of the address; type them in their own fields."
        case .plainHTTPNotAllowed(let h): "\(h) is not on a private network, so Parlor needs https:// to protect your password."
        case .tailscaleAddress(let h): "\(h) is a Tailscale address. Use your Tailscale name, like machine.tailnet.ts.net, or turn on tailscale serve for https."
        }
    }
}

/// When a plain `http://` server is acceptable: only a machine on the owner's own network (home LAN, loopback, link-local,
/// a Tailscale address, a bare host name, `.local`). Anything on the open internet must be https://.
enum RommHostPolicy {
    static func allowsPlainHTTP(host rawHost: String) -> Bool {
        let host = rawHost.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host.isEmpty { return false }
        if let v4 = ipv4(host) { return isPrivate(v4) }
        if host.contains(":") { return isPrivateV6(host) }
        if host == "localhost" || !host.contains(".") { return true }
        // `.ts.net` (Tailscale MagicDNS) is opened by an ATS exception domain for ts.net (project.yml), so it is as good as `.local`.
        return [".local", ".lan", ".home.arpa", ".internal", ".localdomain", ".ts.net"].contains { host.hasSuffix($0) }
    }

    static func ipv4(_ s: String) -> [Int]? {
        let p = s.split(separator: ".", omittingEmptySubsequences: false)
        guard p.count == 4 else { return nil }
        var out: [Int] = []
        for x in p { guard let n = Int(x), (0...255).contains(n), String(n) == x else { return nil }; out.append(n) }
        return out
    }

    /// A Tailscale address (100.64.0.0/10). Plain http to it is not possible on Apple: ATS has no IP-range exception.
    static func isTailscaleIP(_ host: String) -> Bool {
        guard let a = ipv4(host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))) else { return false }
        return a[0] == 100 && (64...127).contains(a[1])
    }

    /// For the live hint under the address field: the host when the owner has typed `http://100.x.y.z...`.
    static func tailscaleIPTyped(_ text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.lowercased().hasPrefix("http://"), let c = URLComponents(string: t), let h = c.host, isTailscaleIP(h) else { return nil }
        return h
    }

    private static func isPrivate(_ a: [Int]) -> Bool {
        switch (a[0], a[1]) {
        case (10, _), (127, _), (192, 168), (169, 254): true
        case (172, 16...31): true
        default: false
        }
    }

    private static func isPrivateV6(_ h: String) -> Bool {
        if h == "::1" { return true }
        if h.hasPrefix("fc") || h.hasPrefix("fd") || h.hasPrefix("fe80") { return true }
        return false
    }
}

/// A validated RomM server address: scheme + host (+ port) (+ the sub-path of a reverse proxy).
struct RommAddress: Equatable, Hashable {
    let base: URL

    var host: String { base.host ?? "" }
    var isPlainHTTP: Bool { base.scheme == "http" }
    /// Short, password-free text for lists and logs.
    var display: String { (base.host ?? "") + (base.port.map { ":\($0)" } ?? "") + (base.path == "" ? "" : base.path) }

    /// Parses what the owner typed. A missing scheme means https://.
    static func parse(_ text: String) -> Result<RommAddress, RommAddressError> {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return .failure(.empty) }
        if !t.contains("://") { t = "https://" + t }
        guard var c = URLComponents(string: t), let scheme = c.scheme?.lowercased(), let host = c.host, !host.isEmpty else { return .failure(.invalid) }
        guard scheme == "http" || scheme == "https" else { return .failure(.unsupportedScheme) }
        if c.user != nil || c.password != nil { return .failure(.credentialsInURL) }
        if scheme == "http", RommHostPolicy.isTailscaleIP(host) { return .failure(.tailscaleAddress(host: host)) }
        if scheme == "http", !RommHostPolicy.allowsPlainHTTP(host: host) { return .failure(.plainHTTPNotAllowed(host: host)) }
        c.scheme = scheme; c.query = nil; c.fragment = nil
        var path = c.path
        while path.hasSuffix("/") { path.removeLast() }
        if path.hasSuffix("/api") { path.removeLast(4) }   // someone pasted the API root
        c.path = path
        guard let url = c.url else { return .failure(.invalid) }
        return .success(RommAddress(base: url))
    }

    /// `<base>/api/<path>` with the query items; the server may live under a sub-path.
    func api(_ path: String, query: [URLQueryItem] = []) -> URL {
        var c = URLComponents(url: base, resolvingAgainstBaseURL: false)!
        c.percentEncodedPath = base.path + "/api/" + path.split(separator: "/", omittingEmptySubsequences: true).map { Self.encodeSegment(String($0)) }.joined(separator: "/")
        c.queryItems = query.isEmpty ? nil : query
        return c.url!
    }

    /// A server-relative path such as `/assets/romm/resources/...?ts=` to an absolute URL on **this server only**.
    /// Absolute URLs (a provider's own image host) and other hosts are refused: Parlor never fetches third-party images.
    func resolve(serverPath p: String) -> URL? {
        // RomM writes `?ts=2026-01-01 10:00:00` (a space) into cover paths, so spaces are encoded first.
        let s = p.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "%20")
        guard !s.isEmpty, s.hasPrefix("/"), !s.hasPrefix("//") else { return nil }
        guard let rel = URLComponents(string: s) else { return nil }
        var c = URLComponents(url: base, resolvingAgainstBaseURL: false)!
        c.percentEncodedPath = base.path + rel.percentEncodedPath
        c.percentEncodedQuery = rel.percentEncodedQuery
        return c.url
    }

    /// One path segment, with `/` and everything else unsafe percent-encoded.
    static func encodeSegment(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }
}
