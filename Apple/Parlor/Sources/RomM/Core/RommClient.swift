// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum RommError: Error, Equatable {
    case notRomm
    case unreachable(String)
    case transportBlocked
    case badCredentials
    case accountDisabled
    case forbidden
    case noFile
    case server(Int)
    case badResponse
    case cancelled

    var message: String {
        switch self {
        case .notRomm: "That address answered, but it doesn't look like a RomM server."
        case .unreachable(let m): "Couldn't reach the server: \(m)"
        case .transportBlocked: "Plain http:// only works to addresses on your local network. Use the server's IP address, a .local name, or an https:// address."
        case .badCredentials: "The user name or password isn't right. If your RomM only signs in with SSO, create a local user for Parlor in RomM."
        case .accountDisabled: "That RomM account is disabled."
        case .forbidden: "That RomM account can't view games (it needs the View ROMs and View platforms permissions)."
        case .noFile: "RomM has no file for this game."
        case .server(let c): "The server answered with an error (\(c))."
        case .badResponse: "The server's answer wasn't what RomM sends. Check the address (and the path, if RomM is behind a proxy)."
        case .cancelled: "Cancelled."
        }
    }
}

/// Talks to one RomM server, directly. Nothing else is contacted. The password is held only for the sign-in call; the
/// OAuth2 tokens live in memory for this run (see docs/ROMM.md "Authentication").
actor RommClient {
    let address: RommAddress
    private let username: String
    private let password: String
    private let session: URLSession
    private var token: RommToken?
    private var tokenExpires: Date = .distantPast

    /// `session` is injectable for tests. The default has no cookie jar, no cache and no credentials store.
    init(address: RommAddress, username: String, password: String, session: URLSession? = nil) {
        self.address = address; self.username = username; self.password = password
        self.session = session ?? RommClient.makeSession()
    }

    static func makeSession() -> URLSession {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil; c.httpShouldSetCookies = false; c.urlCredentialStorage = nil; c.urlCache = nil
        c.timeoutIntervalForRequest = 30; c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }

    // MARK: sign-in

    /// No auth: is this a RomM server? Returns its version.
    func heartbeat() async throws -> RommHeartbeat {
        var r = URLRequest(url: address.api("heartbeat")); r.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, resp) = try await send(r)
        guard (200..<300).contains(resp.statusCode) else { throw resp.statusCode == 404 ? RommError.notRomm : RommError.server(resp.statusCode) }
        guard let hb = try? RommJSON.decoder().decode(RommHeartbeat.self, from: data), hb.version != nil else { throw RommError.notRomm }
        return hb
    }

    private func tokenRequest(_ body: Data) -> URLRequest {
        var r = URLRequest(url: address.api("token")); r.httpMethod = "POST"; r.httpBody = body
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type"); r.setValue("application/json", forHTTPHeaderField: "Accept")
        return r
    }

    private func store(_ t: RommToken) { token = t; tokenExpires = Date().addingTimeInterval(TimeInterval(max(60, (t.expires ?? 900)) - 30)) }

    func signIn() async throws {
        let (data, resp) = try await send(tokenRequest(RommQuery.passwordGrantBody(username: username, password: password, scopes: RommQuery.scopes)))
        switch resp.statusCode {
        case 200: break
        case 401: throw RommError.badCredentials
        case 403: throw RommError.accountDisabled
        case 404, 405: throw RommError.notRomm
        default: throw RommError.server(resp.statusCode)
        }
        guard let t = try? RommJSON.decoder().decode(RommToken.self, from: data) else { throw RommError.badResponse }
        store(t)
    }

    private func refresh() async -> Bool {
        guard let rt = token?.refreshToken else { return false }
        guard let (data, resp) = try? await send(tokenRequest(RommQuery.refreshGrantBody(refreshToken: rt))), resp.statusCode == 200,
              let t = try? RommJSON.decoder().decode(RommToken.self, from: data) else { return false }
        store(t); return true
    }

    private func ensureToken() async throws {
        if token != nil, Date() < tokenExpires { return }
        if token != nil, await refresh() { return }
        try await signIn()
    }

    // MARK: requests

    private func send(_ r: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (d, resp) = try await session.data(for: r)
            guard let h = resp as? HTTPURLResponse else { throw RommError.badResponse }
            return (d, h)
        } catch let e as RommError { throw e }
        catch { throw Self.map(error) }
    }

    static func map(_ e: Error) -> RommError {
        if e is CancellationError { return .cancelled }
        let ns = e as NSError
        if ns.domain == NSURLErrorDomain {
            switch ns.code {
            case NSURLErrorCancelled: return .cancelled
            case NSURLErrorAppTransportSecurityRequiresSecureConnection: return .transportBlocked
            default: return .unreachable(ns.localizedDescription)
            }
        }
        return .unreachable(ns.localizedDescription)
    }

    private func authorized(_ url: URL, accept: String = "application/json") -> URLRequest {
        var r = URLRequest(url: url)
        r.setValue("Bearer \(token?.accessToken ?? "")", forHTTPHeaderField: "Authorization"); r.setValue(accept, forHTTPHeaderField: "Accept")
        return r
    }

    /// One authenticated GET; signs in first, and once more if the server says the token is no good.
    private func get(_ url: URL, accept: String = "application/json") async throws -> Data {
        try await ensureToken()
        var (data, resp) = try await send(authorized(url, accept: accept))
        if resp.statusCode == 401 { token = nil; try await ensureToken(); (data, resp) = try await send(authorized(url, accept: accept)) }
        try Self.check(resp)
        return data
    }

    static func check(_ resp: HTTPURLResponse) throws {
        switch resp.statusCode {
        case 200..<300: return
        case 401: throw RommError.badCredentials
        case 403: throw RommError.forbidden
        case 404: throw RommError.noFile
        default: throw RommError.server(resp.statusCode)
        }
    }

    func platforms() async throws -> [RommPlatform] {
        let data = try await get(address.api("platforms"))
        guard let p = try? RommJSON.decoder().decode([RommPlatform].self, from: data) else { throw RommError.badResponse }
        return p
    }

    func roms(platformID: Int?, search: String, offset: Int) async throws -> RommPage<RommRom> {
        let url = address.api("roms", query: RommQuery.roms(platformID: platformID, search: search, offset: offset, firstPage: offset == 0))
        let data = try await get(url)
        guard let p = try? RommJSON.decoder().decode(RommPage<RommRom>.self, from: data) else { throw RommError.badResponse }
        return p
    }

    /// A cover from this server only (`resolve(serverPath:)` refuses anything else). nil when there is none.
    func cover(serverPath: String) async -> Data? {
        guard let url = address.resolve(serverPath: serverPath), let d = try? await get(url, accept: "image/*"), !d.isEmpty else { return nil }
        return d
    }

    // MARK: download

    /// Downloads one game into `directory` and returns the file (a zip for multi-file games). `progress` is 0...1.
    func download(_ rom: RommRom, into directory: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        guard rom.isDownloadable else { throw RommError.noFile }
        try await ensureToken()
        let url = address.api("roms/\(rom.id)/content/\(RommAddress.encodeSegment(rom.contentPathName))")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let dest = directory.appendingPathComponent(rom.downloadFileName)
        try? FileManager.default.removeItem(at: dest)
        let req = authorized(url, accept: "*/*")
        let session = self.session
        let box = TaskBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<URL, Error>) in
                let obs = ObsBox()
                let task = session.downloadTask(with: req) { tmp, resp, err in
                    obs.clear()   // the closure holding it keeps the observation alive until the transfer is over
                    if let err { cont.resume(throwing: Self.map(err)); return }
                    guard let h = resp as? HTTPURLResponse, let tmp else { cont.resume(throwing: RommError.badResponse); return }
                    do {
                        try Self.check(h)
                        if (h.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased().hasPrefix("text/html") { throw RommError.badResponse }
                        try FileManager.default.moveItem(at: tmp, to: dest)
                        cont.resume(returning: dest)
                    } catch let e as RommError { cont.resume(throwing: e) } catch { cont.resume(throwing: Self.map(error)) }
                }
                obs.value = task.progress.observe(\.fractionCompleted) { p, _ in progress(p.fractionCompleted) }
                box.set(task)
                task.resume()
            }
        } onCancel: { box.cancel() }
    }
}

/// Lets the cancellation handler reach the running transfer.
private final class TaskBox: @unchecked Sendable {
    private let lock = NSLock()
    private var task: URLSessionTask?
    private var cancelled = false
    func set(_ t: URLSessionTask) { lock.lock(); task = t; let c = cancelled; lock.unlock(); if c { t.cancel() } }
    func cancel() { lock.lock(); cancelled = true; let t = task; lock.unlock(); t?.cancel() }
}

private final class ObsBox: @unchecked Sendable {
    var value: NSKeyValueObservation?
    func clear() { value?.invalidate(); value = nil }
}
