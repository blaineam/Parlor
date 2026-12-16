// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Request building for the list endpoints: one place so the query is tested.
enum RommQuery {
    static let pageSize = 100

    /// `GET /api/roms?...` for one platform page. `group_by_meta_id` shows one entry per game; the index sidecars are off
    /// (they list every matching id and cost the server); `with_files` is on so multi-file games are known.
    static func roms(platformID: Int?, search: String, offset: Int, limit: Int = pageSize, firstPage: Bool) -> [URLQueryItem] {
        var q: [URLQueryItem] = []
        if let p = platformID { q.append(URLQueryItem(name: "platform_ids", value: String(p))) }
        let s = search.trimmingCharacters(in: .whitespacesAndNewlines)
        if !s.isEmpty { q.append(URLQueryItem(name: "search_term", value: s)) }
        q += [
            URLQueryItem(name: "order_by", value: "name"), URLQueryItem(name: "order_dir", value: "asc"),
            URLQueryItem(name: "group_by_meta_id", value: "true"),
            URLQueryItem(name: "with_files", value: "true"),
            URLQueryItem(name: "with_char_index", value: "false"), URLQueryItem(name: "with_rom_id_index", value: "false"),
            URLQueryItem(name: "with_provider_metadata", value: "false"),
            URLQueryItem(name: "with_total", value: firstPage ? "true" : "false"),
            URLQueryItem(name: "limit", value: String(limit)), URLQueryItem(name: "offset", value: String(offset)),
        ]
        return q
    }

    /// The form body of `POST /api/token`. Percent-encodes so a password with `&`, `+` or `=` survives.
    static func passwordGrantBody(username: String, password: String, scopes: [String]) -> Data {
        form([("grant_type", "password"), ("username", username), ("password", password), ("scope", scopes.joined(separator: " "))])
    }
    static func refreshGrantBody(refreshToken: String) -> Data { form([("grant_type", "refresh_token"), ("refresh_token", refreshToken)]) }

    static let scopes = ["me.read", "roms.read", "platforms.read"]

    private static func form(_ pairs: [(String, String)]) -> Data {
        var allowed = CharacterSet.alphanumerics; allowed.insert(charactersIn: "-._~")
        return Data(pairs.map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }.joined(separator: "&").utf8)
    }
}
