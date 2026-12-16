// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest
@testable import ParlorRommCore

/// A fake RomM: answers URLSession requests from a closure, and records them.
final class StubRomm: URLProtocol {
    typealias Handler = (URLRequest, Data?) -> (Int, [String: String], Data)
    nonisolated(unsafe) static var handler: Handler = { _, _ in (404, [:], Data()) }
    nonisolated(unsafe) static var log: [(method: String, path: String, auth: String?, body: String)] = []
    private static let lock = NSLock()

    static func reset(_ h: @escaping Handler) { lock.lock(); handler = h; log = []; lock.unlock() }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        var body: Data?
        if let s = request.httpBodyStream {
            s.open(); defer { s.close() }
            var d = Data(); var buf = [UInt8](repeating: 0, count: 4096)
            while s.hasBytesAvailable { let n = s.read(&buf, maxLength: buf.count); if n <= 0 { break }; d.append(buf, count: n) }
            body = d
        } else { body = request.httpBody }
        Self.lock.lock()
        Self.log.append((request.httpMethod ?? "GET", (request.url?.path.removingPercentEncoding ?? request.url?.path ?? "") + (request.url?.query.map { "?" + $0 } ?? ""), request.value(forHTTPHeaderField: "Authorization"), body.map { String(decoding: $0, as: UTF8.self) } ?? ""))
        let h = Self.handler; Self.lock.unlock()
        let (code, headers, data) = h(request, body)
        let resp = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class RommClientTests: XCTestCase {
    var tmp: URL!
    override func setUp() { tmp = FileManager.default.temporaryDirectory.appendingPathComponent("romm-test-\(UUID().uuidString)"); try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true) }
    override func tearDown() { try? FileManager.default.removeItem(at: tmp) }

    func client(password: String = "pw") -> RommClient {
        let c = URLSessionConfiguration.ephemeral; c.protocolClasses = [StubRomm.self]
        return RommClient(address: RommAddress(base: URL(string: "https://romm.test/r")!), username: "ana", password: password, session: URLSession(configuration: c))
    }
    static func tokenReply(_ r: URLRequest, _ body: Data?) -> (Int, [String: String], Data)? {
        guard r.url?.path == "/r/api/token" else { return nil }
        let b = String(decoding: body ?? Data(), as: UTF8.self)
        if b.contains("grant_type=password") { return b.contains("password=pw") ? (200, [:], Data(RommFixtures.token.utf8)) : (401, [:], Data(#"{"detail":"Invalid username or password"}"#.utf8)) }
        if b.contains("refresh_token=RT-1") { return (200, [:], Data(RommFixtures.token2.utf8)) }
        return (401, [:], Data())
    }

    func testHeartbeatAndNotRomm() async throws {
        StubRomm.reset { r, _ in r.url!.path == "/r/api/heartbeat" ? (200, [:], Data(RommFixtures.heartbeat.utf8)) : (404, [:], Data()) }
        let hb = try await client().heartbeat()
        XCTAssertEqual(hb.version, "2.3.1")
        StubRomm.reset { _, _ in (200, [:], Data("<html>router login</html>".utf8)) }
        do { _ = try await client().heartbeat(); XCTFail() } catch { XCTAssertEqual(error as? RommError, .notRomm) }
    }

    func testSignInThenBearerOnEveryCallAndNoPasswordOutsideTheTokenCall() async throws {
        StubRomm.reset { r, b in Self.tokenReply(r, b) ?? (200, [:], Data(RommFixtures.platforms.utf8)) }
        let p = try await client().platforms()
        XCTAssertEqual(p.count, 6)
        let log = StubRomm.log
        XCTAssertEqual(log.map(\.path), ["/r/api/token", "/r/api/platforms"])
        XCTAssertEqual(log[0].method, "POST"); XCTAssertTrue(log[0].body.contains("scope=me.read%20roms.read%20platforms.read"))
        XCTAssertEqual(log[1].auth, "Bearer AT-1")
        XCTAssertFalse(log[1].path.contains("pw") || (log[1].auth ?? "").contains("pw"), "the password is only ever sent to /api/token")
    }

    func testWrongPasswordIsBadCredentials() async {
        StubRomm.reset { r, b in Self.tokenReply(r, b) ?? (200, [:], Data("[]".utf8)) }
        do { _ = try await client(password: "nope").platforms(); XCTFail() } catch { XCTAssertEqual(error as? RommError, .badCredentials) }
    }

    func testExpiredTokenIsRefreshedOnce() async throws {
        var first = true
        StubRomm.reset { r, b in
            if let t = Self.tokenReply(r, b) { return t }
            if first { first = false; return (401, [:], Data()) }   // the server no longer likes AT-1
            return (200, [:], Data(RommFixtures.platforms.utf8))
        }
        _ = try await client().platforms()
        let paths = StubRomm.log.map(\.path)
        XCTAssertEqual(paths, ["/r/api/token", "/r/api/platforms", "/r/api/token", "/r/api/platforms"])
    }

    func testRomsPageUsesFilterQueryAndDecodes() async throws {
        StubRomm.reset { r, b in Self.tokenReply(r, b) ?? (200, [:], Data(RommFixtures.romsPage.utf8)) }
        let page = try await client().roms(platformID: 1, search: "mario", offset: 0)
        XCTAssertEqual(page.items.count, 4)
        let q = StubRomm.log.last!.path
        XCTAssertTrue(q.hasPrefix("/r/api/roms?"), q); XCTAssertTrue(q.contains("platform_ids=1")); XCTAssertTrue(q.contains("search_term=mario"))
    }

    func testBadJSONIsBadResponse() async {
        StubRomm.reset { r, b in Self.tokenReply(r, b) ?? (200, [:], Data("<html>".utf8)) }
        do { _ = try await client().platforms(); XCTFail() } catch { XCTAssertEqual(error as? RommError, .badResponse) }
    }

    func testForbiddenAndServerErrors() async {
        StubRomm.reset { r, b in Self.tokenReply(r, b) ?? (403, [:], Data()) }
        do { _ = try await client().platforms(); XCTFail() } catch { XCTAssertEqual(error as? RommError, .forbidden) }
        StubRomm.reset { r, b in Self.tokenReply(r, b) ?? (502, [:], Data()) }
        do { _ = try await client().platforms(); XCTFail() } catch { XCTAssertEqual(error as? RommError, .server(502)) }
    }

    func testCoverOnlyFromThisServer() async {
        StubRomm.reset { r, b in Self.tokenReply(r, b) ?? (200, [:], Data([1, 2, 3])) }
        let c = client()
        let d = await c.cover(serverPath: "/assets/romm/resources/roms/1/101/cover/small.webp?ts=2026-01-01 10:00:00")
        XCTAssertEqual(d, Data([1, 2, 3]))
        XCTAssertEqual(StubRomm.log.last?.path.hasPrefix("/r/assets/romm/resources/roms/1/101/cover/small.webp"), true)
        let n = StubRomm.log.count
        let none = await c.cover(serverPath: "https://images.igdb.com/x.jpg")
        XCTAssertNil(none); XCTAssertEqual(StubRomm.log.count, n, "no request is made for a third-party image")
    }

    func testDownloadSingleFile() async throws {
        let rom = RommRom(id: 101, fsName: "Super Mario World (USA).sfc", platformSlug: "snes", files: [RommFile(id: 1, fileName: "Super Mario World (USA).sfc")])
        StubRomm.reset { r, b in Self.tokenReply(r, b) ?? (200, ["Content-Type": "application/octet-stream"], Data(repeating: 7, count: 2048)) }
        let url = try await client().download(rom, into: tmp) { _ in }
        XCTAssertEqual(url.lastPathComponent, "Super Mario World (USA).sfc")
        XCTAssertEqual(try Data(contentsOf: url).count, 2048)
        XCTAssertEqual(StubRomm.log.last?.path, "/r/api/roms/101/content/Super Mario World (USA).sfc"   /* URL.path is decoded */)
        XCTAssertEqual(StubRomm.log.last?.auth, "Bearer AT-1")
    }

    func testDownloadMultiFileIsNamedZip() async throws {
        let rom = RommRom(id: 102, fsName: "Final Fantasy VII (USA)", platformSlug: "psx", files: [RommFile(id: 1, fileName: "a.cue"), RommFile(id: 2, fileName: "a.bin")])
        StubRomm.reset { r, b in Self.tokenReply(r, b) ?? (200, ["Content-Type": "application/zip"], Data("PK".utf8)) }
        let url = try await client().download(rom, into: tmp) { _ in }
        XCTAssertEqual(url.lastPathComponent, "Final Fantasy VII (USA).zip")
        XCTAssertEqual(StubRomm.log.last?.path, "/r/api/roms/102/content/Final Fantasy VII (USA)")
    }

    func testDownloadErrors() async {
        let rom = RommRom(id: 1, fsName: "a.sfc", platformSlug: "snes")
        StubRomm.reset { r, b in Self.tokenReply(r, b) ?? (404, [:], Data()) }
        do { _ = try await client().download(rom, into: tmp) { _ in }; XCTFail() } catch { XCTAssertEqual(error as? RommError, .noFile) }
        StubRomm.reset { r, b in Self.tokenReply(r, b) ?? (200, ["Content-Type": "text/html"], Data("<html>sign in</html>".utf8)) }
        do { _ = try await client().download(rom, into: tmp) { _ in }; XCTFail() } catch { XCTAssertEqual(error as? RommError, .badResponse) }
        var physical = rom; physical.hasFileOnDisk = false
        do { _ = try await client().download(physical, into: tmp) { _ in }; XCTFail() } catch { XCTAssertEqual(error as? RommError, .noFile) }
    }

    func testTransportErrorsAreMapped() {
        XCTAssertEqual(RommClient.map(URLError(.appTransportSecurityRequiresSecureConnection)), .transportBlocked)
        XCTAssertEqual(RommClient.map(URLError(.cancelled)), .cancelled)
        if case .unreachable = RommClient.map(URLError(.cannotConnectToHost)) {} else { XCTFail() }
    }
}
