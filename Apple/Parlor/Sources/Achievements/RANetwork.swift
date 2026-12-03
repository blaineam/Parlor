// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// HTTP for rcheevos, with offline behavior:
///  * never blocks play (short timeouts, everything async);
///  * remembers the last good `login2`/`gameid`/`patch`/`startsession` answers so a game you have
///    played online before still has its achievements with no network;
///  * queues unlock/leaderboard submissions in an outbox file and sends them when the network and
///    the login are back. The auth token is never written to the outbox; it is re-attached from the
///    Keychain when sending.
final class RANetwork: @unchecked Sendable {
    struct OutboxEntry: Codable, Equatable {
        var url: String
        var body: String       // form body without t=
        var user: String
        var created: Date
    }

    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 10
        c.timeoutIntervalForResource = 30
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }()
    private let lock = NSLock()
    private let dir = LibraryPaths.dir("RetroAchievements")
    private var outboxURL: URL { dir.appendingPathComponent("outbox.json") }
    private func cacheURL(_ name: String) -> URL {
        let d = dir.appendingPathComponent("cache", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d.appendingPathComponent(name)
    }

    var userAgent = "Parlor"
    /// Current user and token provider, used for offline login and outbox replay.
    var currentUser: () -> String? = { nil }
    var onOutboxChanged: (Int) -> Void = { _ in }

    // MARK: form helpers

    static func field(_ key: String, in body: String?) -> String? {
        guard let body else { return nil }
        for kv in body.split(separator: "&") {
            let p = kv.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            if p.count == 2, p[0] == key { return String(p[1]).removingPercentEncoding ?? String(p[1]) }
        }
        return nil
    }

    private static func without(_ key: String, in body: String) -> String {
        body.split(separator: "&").filter { !$0.hasPrefix("\(key)=") }.joined(separator: "&")
    }

    private func safe(_ s: String) -> String { s.map { $0.isLetter || $0.isNumber ? $0 : "_" }.map(String.init).joined() }

    private func cacheName(_ r: String, _ body: String?) -> String? {
        switch r {
        case "login2": return Self.field("u", in: body).map { "login2-\(safe($0))" }
        case "gameid": return Self.field("m", in: body).map { "gameid-\(safe($0))" }
        case "patch", "startsession": return Self.field("g", in: body).map { "\(r)-\(safe($0))" }
        default: return nil
        }
    }

    // MARK: request

    func perform(url: String, post: String?, completion: @escaping @Sendable (Int, Data?) -> Void) {
        guard let u = URL(string: url) else { completion(0, nil); return }
        let r = Self.field("r", in: post) ?? Self.field("r", in: URL(string: url)?.query) ?? ""
        var req = URLRequest(url: u)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if let post {
            req.httpMethod = "POST"
            req.httpBody = Data(post.utf8)
            req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        }
        let isSubmit = r == "awardachievement" || r == "submitlbentry"
        session.dataTask(with: req) { [self] data, resp, err in
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let reachable = err == nil && status > 0 && status < 500
            guard reachable, let data else {
                offline(r: r, url: url, post: post, isSubmit: isSubmit, completion: completion)
                return
            }
            if status == 200, let key = cacheName(r, post) { store(key: key, r: r, data: data) }
            completion(status, data)
        }.resume()
    }

    private func store(key: String, r: String, data: Data) {
        guard var obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], (obj["Success"] as? Bool) == true else { return }
        if r == "login2" { obj["Token"] = "" }   // the token only ever lives in the Keychain
        if let d = try? JSONSerialization.data(withJSONObject: obj) { try? d.write(to: cacheURL(key), options: .atomic) }
    }

    private func offline(r: String, url: String, post: String?, isSubmit: Bool, completion: @escaping @Sendable (Int, Data?) -> Void) {
        if isSubmit, let post, let user = Self.field("u", in: post) {
            enqueue(OutboxEntry(url: url, body: Self.without("t", in: post), user: user, created: Date()))
            completion(0, nil)   // rcheevos keeps retrying in-session; the outbox covers quitting the app
            return
        }
        guard let key = cacheName(r, post), let cached = try? Data(contentsOf: cacheURL(key)),
              var obj = (try? JSONSerialization.jsonObject(with: cached)) as? [String: Any] else { completion(0, nil); return }
        switch r {
        case "login2":
            guard let user = Self.field("u", in: post), let token = RAKeychain.token(user: user) else { completion(0, nil); return }
            obj["Token"] = token
        case "startsession":
            mergeLocalUnlocks(into: &obj, post: post)
            obj["ServerNow"] = Int(Date().timeIntervalSince1970)
        default: break
        }
        completion(200, try? JSONSerialization.data(withJSONObject: obj))
    }

    /// Offline sessions must not re-announce what was already earned offline.
    private func mergeLocalUnlocks(into obj: inout [String: Any], post: String?) {
        let pending = outbox().filter { Self.field("r", in: $0.body) == "awardachievement" }
        guard !pending.isEmpty else { return }
        var soft = obj["Unlocks"] as? [[String: Any]] ?? []
        var hard = obj["HardcoreUnlocks"] as? [[String: Any]] ?? []
        for e in pending {
            guard let a = Self.field("a", in: e.body).flatMap(Int.init) else { continue }
            let row: [String: Any] = ["ID": a, "When": Int(e.created.timeIntervalSince1970)]
            if Self.field("h", in: e.body) == "1" { if !hard.contains(where: { ($0["ID"] as? Int) == a }) { hard.append(row) } }
            if !soft.contains(where: { ($0["ID"] as? Int) == a }) { soft.append(row) }
        }
        obj["Unlocks"] = soft
        obj["HardcoreUnlocks"] = hard
    }

    // MARK: outbox

    func outbox() -> [OutboxEntry] {
        lock.lock(); defer { lock.unlock() }
        return readOutbox()
    }
    private func readOutbox() -> [OutboxEntry] {
        (try? JSONDecoder().decode([OutboxEntry].self, from: Data(contentsOf: outboxURL))) ?? []
    }
    private func writeOutbox(_ items: [OutboxEntry]) {
        if let d = try? JSONEncoder().encode(items) { try? d.write(to: outboxURL, options: .atomic) }
    }
    private func enqueue(_ e: OutboxEntry) {
        lock.lock()
        var items = readOutbox()
        if !items.contains(where: { $0.body == e.body }) { items.append(e); writeOutbox(items) }
        let n = items.count
        lock.unlock()
        onOutboxChanged(n)
    }

    /// Sends queued submissions for the signed-in user. Safe to call repeatedly.
    func flushOutbox(user: String, token: String) {
        let items = outbox().filter { $0.user == user }
        for item in items {
            guard let url = URL(string: item.url) else { continue }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.httpBody = Data("\(item.body)&t=\(token)".utf8)
            req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            session.dataTask(with: req) { [self] data, resp, _ in
                let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
                var done = false
                if status == 200, let data, let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                    // Success, or the server already has it (e.g. earned on another device): either way it's settled.
                    done = (o["Success"] as? Bool) == true || ((o["Error"] as? String)?.localizedCaseInsensitiveContains("already") ?? false)
                } else if (400..<500).contains(status), status != 408, status != 429 {
                    done = true // will never succeed; don't retry forever
                }
                guard done else { return }
                lock.lock()
                let rest = readOutbox().filter { $0.body != item.body }
                writeOutbox(rest)
                let n = rest.count
                lock.unlock()
                onOutboxChanged(n)
            }.resume()
        }
    }
}
