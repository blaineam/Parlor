// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest
@testable import ParlorRommCore

final class RommAddressTests: XCTestCase {
    func ok(_ s: String, file: StaticString = #filePath, line: UInt = #line) -> RommAddress? {
        if case .success(let a) = RommAddress.parse(s) { return a }
        XCTFail("expected \(s) to parse", file: file, line: line); return nil
    }
    func err(_ s: String) -> RommAddressError? { if case .failure(let e) = RommAddress.parse(s) { return e }; return nil }

    func testSchemeDefaultsToHTTPSAndSlashesAreTrimmed() {
        XCTAssertEqual(ok("romm.example.com")?.base.absoluteString, "https://romm.example.com")
        XCTAssertEqual(ok("  https://romm.example.com/  ")?.base.absoluteString, "https://romm.example.com")
        XCTAssertEqual(ok("https://x.org:8443/romm/")?.base.absoluteString, "https://x.org:8443/romm")
        XCTAssertEqual(ok("https://x.org/romm/api")?.base.absoluteString, "https://x.org/romm", "a pasted API root is accepted")
    }

    func testRejectsGarbageAndCredentialsInTheAddress() {
        XCTAssertEqual(err(""), .empty)
        XCTAssertEqual(err("ftp://host"), .unsupportedScheme)
        XCTAssertEqual(err("https://user:pw@host"), .credentialsInURL)
        XCTAssertEqual(err("https://"), .invalid)
    }

    func testPlainHTTPOnlyOnPrivateNetworks() {
        for h in ["http://192.168.1.50:8080", "http://10.0.0.10", "http://172.16.4.2", "http://172.31.255.1", "http://127.0.0.1:3000", "http://localhost",
                  "http://nas", "http://romm.local", "http://nas.lan:8080", "http://[::1]:8080", "http://[fd12:3456::1]", "http://169.254.1.1"] {
            XCTAssertNotNil(ok(h), h)
        }
        for h in ["http://example.com", "http://8.8.8.8", "http://172.32.0.1", "http://192.169.0.1", "http://100.128.0.1", "http://romm.example.org:8080", "http://[2001:db8::1]"] {
            guard case .plainHTTPNotAllowed? = err(h) else { XCTFail("\(h) must need https"); continue }
        }
    }

    func testTailscaleNamesWorkOverHTTPButTailscaleIPsNeedAName() {
        // The ATS exception domain for ts.net (project.yml) opens MagicDNS names, short and long.
        XCTAssertNotNil(ok("http://home.tail1234.ts.net:8080"))
        XCTAssertNotNil(ok("http://HOME.Tail1234.TS.NET"))
        XCTAssertNotNil(ok("http://home"), "a short MagicDNS name is a bare name")
        XCTAssertNil(err("https://home.tail1234.ts.net"))
        XCTAssertNotNil(err("http://example.com.ts.net.evil.com"), "only a name that ends in .ts.net")
        // ATS cannot list an IP range, so a Tailscale IP needs https or the machine's name, with its own hint.
        XCTAssertEqual(err("http://100.101.102.103"), .tailscaleAddress(host: "100.101.102.103"))
        XCTAssertEqual(err("http://100.64.0.1:8080"), .tailscaleAddress(host: "100.64.0.1"))
        XCTAssertNil(err("https://100.101.102.103"))
        XCTAssertEqual(RommHostPolicy.tailscaleIPTyped("http://100.101.102.103:8080/romm"), "100.101.102.103")
        XCTAssertNil(RommHostPolicy.tailscaleIPTyped("https://100.101.102.103"))
        XCTAssertNil(RommHostPolicy.tailscaleIPTyped("http://192.168.1.5"))
        XCTAssertNil(RommHostPolicy.tailscaleIPTyped("http://100.128.0.1"))
    }

    func testIPv4Parsing() {
        XCTAssertEqual(RommHostPolicy.ipv4("1.2.3.4"), [1, 2, 3, 4])
        XCTAssertNil(RommHostPolicy.ipv4("1.2.3"))
        XCTAssertNil(RommHostPolicy.ipv4("1.2.3.256"))
        XCTAssertNil(RommHostPolicy.ipv4("01.2.3.4"))
    }

    func testAPIURLKeepsSubPathAndEncodesSegments() throws {
        let a = try XCTUnwrap(ok("https://x.org/romm"))
        XCTAssertEqual(a.api("platforms").absoluteString, "https://x.org/romm/api/platforms")
        let u = a.api("roms/7/content/Zelda & Link: 100%?.zip")
        XCTAssertEqual(u.absoluteString, "https://x.org/romm/api/roms/7/content/Zelda%20%26%20Link%3A%20100%25%3F.zip")
        let q = a.api("roms", query: [URLQueryItem(name: "search_term", value: "pac man")])
        XCTAssertTrue(q.absoluteString.hasSuffix("/api/roms?search_term=pac%20man"))
    }

    func testResolveOnlyServerRelativePaths() throws {
        let a = try XCTUnwrap(ok("https://x.org/romm"))
        let u = a.resolve(serverPath: "/assets/romm/resources/roms/1/2/cover/big.webp?ts=2026-01-01 10:00:00")
        XCTAssertEqual(u?.host, "x.org")
        XCTAssertTrue(u?.path.hasPrefix("/romm/assets/romm/resources/roms/1/2/cover/big.webp") == true)
        XCTAssertNil(a.resolve(serverPath: "https://images.igdb.com/a.jpg"), "third-party images are never fetched")
        XCTAssertNil(a.resolve(serverPath: "//evil.example/a.jpg"))
        XCTAssertNil(a.resolve(serverPath: ""))
        XCTAssertNil(a.resolve(serverPath: "assets/x.jpg"))
    }
}

final class RommDecodingTests: XCTestCase {
    func testHeartbeat() throws {
        let hb = try RommJSON.decoder().decode(RommHeartbeat.self, from: Data(RommFixtures.heartbeat.utf8))
        XCTAssertEqual(hb.version, "2.3.1")
        XCTAssertNil((try? RommJSON.decoder().decode(RommHeartbeat.self, from: Data("{}".utf8)))?.version)
    }

    func testToken() throws {
        let t = try RommJSON.decoder().decode(RommToken.self, from: Data(RommFixtures.token.utf8))
        XCTAssertEqual(t.accessToken, "AT-1"); XCTAssertEqual(t.refreshToken, "RT-1"); XCTAssertEqual(t.expires, 900)
    }

    func testPlatformsAndRunnableFilter() throws {
        let p = try RommJSON.decoder().decode([RommPlatform].self, from: Data(RommFixtures.platforms.utf8))
        XCTAssertEqual(p.count, 6)
        XCTAssertEqual(p[1].displayName, "PS One", "custom name wins")
        let shown = RommPlatformMap.runnable(p).map(\.slug)
        // Dreamcast (not runnable), GBA (no games) and NES (missing from disk) are hidden; the rest sorted by name.
        XCTAssertEqual(shown, ["gb", "psx", "snes"])   // Game Boy, PS One, Super Nintendo...
        XCTAssertFalse(shown.contains("dc"))
    }

    func testRomPageAndGameRules() throws {
        let page = try RommJSON.decoder().decode(RommPage<RommRom>.self, from: Data(RommFixtures.romsPage.utf8))
        XCTAssertEqual(page.total, 4); XCTAssertEqual(page.items.count, 4)
        let mario = page.items[0], ff7 = page.items[1], mystery = page.items[2], box = page.items[3]

        XCTAssertEqual(mario.title, "Super Mario World")
        XCTAssertFalse(mario.downloadsAsZip)
        XCTAssertEqual(mario.downloadFileName, "Super Mario World (USA).sfc")
        XCTAssertEqual(mario.contentPathName, "Super Mario World (USA).sfc")
        XCTAssertEqual(mario.releaseYear, 1990, "seconds")
        XCTAssertEqual(mario.metadatum.genres, ["Platform"])
        XCTAssertEqual(mario.sizeBytes, 524288)
        XCTAssertTrue(mario.isDownloadable)

        XCTAssertTrue(ff7.downloadsAsZip, "several files: RomM streams a zip")
        XCTAssertEqual(ff7.downloadFileName, "Final Fantasy VII (USA).zip")
        XCTAssertEqual(ff7.contentPathName, "Final Fantasy VII (USA)")
        XCTAssertEqual(ff7.releaseYear, 1997, "milliseconds")
        XCTAssertEqual(ff7.sizeBytes, 1_400_000_200)

        XCTAssertEqual(mystery.title, "Mystery", "null name falls back to the file name")
        XCTAssertFalse(mystery.downloadsAsZip)

        XCTAssertFalse(box.isDownloadable, "physical / no file: nothing to download")
    }

    func testUnknownOrMissingFieldsDoNotBreakDecoding() throws {
        let r = try RommJSON.decoder().decode(RommRom.self, from: Data(#"{"id":9,"files":"oops","metadatum":5,"brand_new_field":[1,2]}"#.utf8))
        XCTAssertEqual(r.id, 9); XCTAssertTrue(r.files.isEmpty); XCTAssertEqual(r.metadatum, RommMetadata())
    }

    func testSafeFileNames() {
        XCTAssertFalse(RommGameName.safe("../../etc/passwd").contains("/"))
        XCTAssertFalse(RommGameName.safe("../../etc/passwd").hasPrefix("."))
        XCTAssertFalse(RommGameName.safe("a/b\\c:d").contains("/"))
        XCTAssertEqual(RommGameName.safe("..."), "download")
        let hostile = RommRom(id: 1, fsName: "../x.sfc", platformSlug: "snes")
        XCTAssertFalse(hostile.downloadFileName.contains("/"))
    }

    func testServerTagIsStableAndCaseInsensitive() {
        XCTAssertEqual(RommGameName.serverTag("https://A.org"), RommGameName.serverTag("https://a.org"))
        XCTAssertNotEqual(RommGameName.serverTag("https://a.org"), RommGameName.serverTag("https://b.org"))
        XCTAssertEqual(RommGameName.libraryKey(server: "ab12", romID: 7), "romm:ab12:7")
    }
}

final class RommQueryTests: XCTestCase {
    func items(_ q: [URLQueryItem]) -> [String: String] { Dictionary(uniqueKeysWithValues: q.map { ($0.name, $0.value ?? "") }) }

    func testListQuery() {
        let q = items(RommQuery.roms(platformID: 7, search: "  pac man ", offset: 0, firstPage: true))
        XCTAssertEqual(q["platform_ids"], "7"); XCTAssertEqual(q["search_term"], "pac man")
        XCTAssertEqual(q["group_by_meta_id"], "true"); XCTAssertEqual(q["with_files"], "true")
        XCTAssertEqual(q["with_rom_id_index"], "false"); XCTAssertEqual(q["with_char_index"], "false"); XCTAssertEqual(q["with_provider_metadata"], "false")
        XCTAssertEqual(q["with_total"], "true"); XCTAssertEqual(q["limit"], "100"); XCTAssertEqual(q["offset"], "0")
        let later = items(RommQuery.roms(platformID: nil, search: "", offset: 200, firstPage: false))
        XCTAssertNil(later["platform_ids"]); XCTAssertNil(later["search_term"]); XCTAssertEqual(later["with_total"], "false"); XCTAssertEqual(later["offset"], "200")
    }

    func testPasswordGrantBodyEncodesSpecialCharacters() {
        let body = String(decoding: RommQuery.passwordGrantBody(username: "me@home", password: "p&ss+w=rd %", scopes: ["a.read", "b.read"]), as: UTF8.self)
        XCTAssertEqual(body, "grant_type=password&username=me%40home&password=p%26ss%2Bw%3Drd%20%25&scope=a.read%20b.read")
        XCTAssertEqual(String(decoding: RommQuery.refreshGrantBody(refreshToken: "r/t"), as: UTF8.self), "grant_type=refresh_token&refresh_token=r%2Ft")
    }
}

final class RommPlatformMapTests: XCTestCase {
    private func repoFile(_ rel: String) -> URL {
        var u = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { u.deleteLastPathComponent() }   // Tests/RommTests/<file> -> Apple/Parlor -> Apple -> repo
        return u.appendingPathComponent(rel)
    }

    func testTableMatchesTheSharedJSONAndSystemsExist() throws {
        let shared = try JSONSerialization.jsonObject(with: Data(contentsOf: repoFile("data/romm-platforms.json"))) as! [String: Any]
        let slugs = shared["slugs"] as! [String: String]
        XCTAssertEqual(RommPlatformMap.table, slugs, "Apple's table drifted from data/romm-platforms.json")
        let systems = try JSONSerialization.jsonObject(with: Data(contentsOf: repoFile("data/systems.json"))) as! [String: Any]
        let ids = Set((systems["systems"] as! [[String: Any]]).compactMap { $0["id"] as? String })
        for (slug, id) in slugs { XCTAssertTrue(ids.contains(id), "\(slug) maps to unknown system \(id)") }
    }

    func testLookupIsCaseInsensitiveAndUnknownIsHidden() {
        XCTAssertEqual(RommPlatformMap.systemID(forSlug: "SNES"), "snes")
        XCTAssertEqual(RommPlatformMap.systemID(forSlug: "tg16"), "pce")
        XCTAssertNil(RommPlatformMap.systemID(forSlug: "dc"))
        XCTAssertNil(RommPlatformMap.systemID(forSlug: "ngc"), "ngc is the GameCube, not Neo Geo Pocket Color")
    }
}
