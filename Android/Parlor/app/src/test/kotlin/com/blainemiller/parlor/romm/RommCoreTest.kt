// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.romm

import org.json.JSONObject
import java.io.File
import kotlin.test.*

class RommCoreTest {
    private val module = File(System.getProperty("user.dir"))   // the :app directory during unit tests
    private val repo = module.resolve("../../..").canonicalFile

    private fun ok(text: String, p: HttpPolicy = HttpPolicy.ANDROID) = (RommAddress.parse(text, p) as AddressResult.Ok).address
    private fun bad(text: String, p: HttpPolicy = HttpPolicy.ANDROID) = (RommAddress.parse(text, p) as AddressResult.Bad).error

    // ---- address

    @Test fun schemeDefaultsToHttpsAndSlashesAreTrimmed() {
        assertEquals("https://romm.example.com/", ok("romm.example.com").base.toString())
        assertEquals("https://romm.example.com/", ok("  https://romm.example.com///  ").base.toString())
        assertEquals("https://romm.example.com/romm", ok("https://romm.example.com/romm/api/").base.toString().trimEnd('/'))
    }

    @Test fun garbageAndCredentialsInTheAddressAreRefused() {
        assertEquals(AddressError.EMPTY, bad("   "))
        assertEquals(AddressError.UNSUPPORTED_SCHEME, bad("ftp://romm.example.com"))
        assertEquals(AddressError.CREDENTIALS_IN_URL, bad("https://me:secret@romm.example.com"))
        assertEquals(AddressError.INVALID, bad("https://"))
    }

    @Test fun androidOpensPlainHttpOnlyForTheNamesTheNetworkConfigPermits() {
        for (h in listOf("localhost", "nas.local", "romm.lan", "box.home.arpa", "x.internal", "x.localdomain", "romm.tail1234.ts.net")) assertTrue(RommHostPolicy.allowsPlainHttp(h, HttpPolicy.ANDROID), h)
        for (h in listOf("192.168.1.5", "10.0.0.2", "100.64.1.1", "nas", "romm.example.com", "evil-local.com", "127.0.0.1")) assertFalse(RommHostPolicy.allowsPlainHttp(h, HttpPolicy.ANDROID), h)
        assertEquals(AddressError.PLAIN_HTTP, bad("http://192.168.1.5:8080"))
        assertEquals(AddressError.PLAIN_HTTP, bad("http://romm.example.com"))
        assertEquals("nas.local:8080", ok("http://nas.local:8080").display)
        assertTrue(ok("http://nas.local").isPlainHttp)
    }

    @Test fun tailscaleNamesWorkOverHttpButTailscaleIpsNeedAName() {
        // The network security config opens ts.net and its subdomains, so MagicDNS names (short or long) behave like .local.
        assertEquals("home.tail1234.ts.net:8080", ok("http://home.tail1234.ts.net:8080").display)
        assertTrue(ok("http://HOME.Tail1234.TS.NET").isPlainHttp)
        assertEquals(AddressError.PLAIN_HTTP, bad("http://home.tail1234.ts.net.evil.com"))
        // A static config cannot name an IP range, so a Tailscale address gets its own hint instead of a failed request.
        assertEquals(AddressError.TAILSCALE_IP, bad("http://100.101.102.103"))
        assertEquals(AddressError.TAILSCALE_IP, bad("http://100.64.0.1:8080"))
        assertEquals(AddressError.PLAIN_HTTP, bad("http://100.128.0.1"))
        assertFalse(RommAddress.parse("https://100.101.102.103", HttpPolicy.ANDROID) is AddressResult.Bad)
        assertEquals("100.101.102.103", RommHostPolicy.tailscaleIpTyped("http://100.101.102.103:8080/romm"))
        assertNull(RommHostPolicy.tailscaleIpTyped("https://100.101.102.103"))
        assertNull(RommHostPolicy.tailscaleIpTyped("http://192.168.1.5"))
        assertNull(RommHostPolicy.tailscaleIpTyped("http://100.128.0.1"))
    }

    @Test fun desktopAcceptsEveryAddressOnTheOwnersNetwork() {
        for (h in listOf("192.168.1.5", "10.1.2.3", "172.16.0.9", "172.31.255.1", "100.100.1.1", "169.254.1.1", "127.0.0.1", "::1", "fd12::1", "fe80::1", "nas", "nas.local", "x.ts.net"))
            assertTrue(RommHostPolicy.allowsPlainHttp(h, HttpPolicy.DESKTOP), h)
        for (h in listOf("8.8.8.8", "172.32.0.1", "172.15.0.1", "100.128.0.1", "11.0.0.1", "romm.example.com", "1.2.3.4.5.com", "256.1.1.1"))
            assertFalse(RommHostPolicy.allowsPlainHttp(h, HttpPolicy.DESKTOP), h)
        assertEquals("http://[::1]:8080/", ok("http://[::1]:8080", HttpPolicy.DESKTOP).base.toString())
    }

    @Test fun ipv4Parsing() {
        assertEquals(listOf(10, 0, 0, 1), RommHostPolicy.ipv4("10.0.0.1"))
        assertNull(RommHostPolicy.ipv4("10.0.0"))
        assertNull(RommHostPolicy.ipv4("10.0.0.01"))
        assertNull(RommHostPolicy.ipv4("a.b.c.d"))
    }

    @Test fun apiUrlKeepsSubPathAndEncodesSegments() {
        val a = ok("https://example.com/romm")
        assertEquals("https://example.com/romm/api/platforms", a.api("platforms").toString())
        assertEquals("https://example.com/romm/api/roms?limit=100&search_term=a%20b", a.api("roms", listOf("limit" to "100", "search_term" to "a b")).toString())
        val u = a.apiWithName("roms/7/content", "Zelda: A/B (USA).gba")
        assertEquals(listOf("romm", "api", "roms", "7", "content", "Zelda: A/B (USA).gba"), u.pathSegments)
    }

    @Test fun resolveOnlyServerRelativePaths() {
        val a = ok("https://example.com")
        val u = a.resolve("/assets/romm/resources/roms/1/101/cover/small.webp?ts=2026-01-01 10:00:00")!!
        assertEquals("example.com", u.host)
        assertEquals("/assets/romm/resources/roms/1/101/cover/small.webp", u.encodedPath)
        assertEquals("2026-01-01 10:00:00", u.queryParameter("ts"))
        assertNull(a.resolve("https://images.igdb.com/x.jpg"))
        assertNull(a.resolve("//evil.example/x.jpg"))
        assertNull(a.resolve(""))
        assertNull(a.resolve("relative/path"))
    }

    // ---- decoding

    @Test fun heartbeatAndToken() {
        assertEquals("2.3.1", RommJson.version(RommFixtures.HEARTBEAT))
        assertNull(RommJson.version("""{"hello":"world"}"""))
        assertNull(RommJson.version("<html>"))
        val t = RommJson.token(RommFixtures.TOKEN)!!
        assertEquals("AT-1", t.accessToken); assertEquals("RT-1", t.refreshToken); assertEquals(900, t.expiresSeconds)
        assertNull(RommJson.token("""{"detail":"nope"}"""))
    }

    @Test fun platformsAndTheRunnableFilter() {
        val all = RommJson.platforms(RommFixtures.PLATFORMS)!!
        assertEquals(6, all.size)
        assertEquals("PS One", all[1].displayName)
        assertEquals("Super Nintendo Entertainment System", all[0].displayName)
        val map = RommPlatformMap.parse(repo.resolve("data/romm-platforms.json").readText())
        // dc: Parlor cannot run it; gba: no games; nes: missing from disk.
        assertEquals(listOf("PS One", "Game Boy", "Super Nintendo Entertainment System").sortedBy { it.lowercase() }, map.runnable(all).map { it.displayName })
    }

    @Test fun romPageAndGameRules() {
        val page = RommJson.page(RommFixtures.ROMS_PAGE)!!
        assertEquals(4, page.items.size); assertEquals(4, page.total)
        val (mario, ff7, mystery, box) = page.items
        assertEquals("Super Mario World", mario.title)
        assertTrue(mario.isDownloadable); assertFalse(mario.downloadsAsZip)
        assertEquals("Super Mario World (USA).sfc", mario.downloadFileName)
        assertEquals("Super Mario World (USA).sfc", mario.contentPathName)
        assertEquals(1990, mario.releaseYear)
        assertEquals(listOf("Platform"), mario.genres); assertEquals(listOf("Nintendo"), mario.companies)
        assertEquals("/assets/romm/resources/roms/1/101/cover/small.webp?ts=2026-01-01 10:00:00", mario.pathCoverSmall)

        assertTrue(ff7.downloadsAsZip)
        assertEquals("Final Fantasy VII (USA).zip", ff7.downloadFileName)
        assertEquals("Final Fantasy VII (USA)", ff7.contentPathName)
        assertEquals(1400000200L, ff7.sizeBytes)
        assertEquals(1997, ff7.releaseYear)   // milliseconds are accepted too

        assertEquals("Mystery", mystery.title)   // null name falls back to the file name
        assertFalse(box.isDownloadable)           // physical-only entries have nothing to download
    }

    @Test fun unknownOrMissingFieldsDoNotBreakDecoding() {
        val p = RommJson.page("""{"items":[{"id":1,"fs_name":"a.gb","platform_slug":"gb","brand_new_field":{"x":1}}],"limit":100,"offset":0}""")!!
        assertEquals("a.gb", p.items[0].title)
        assertNull(p.total)
        assertNull(RommJson.page("not json"))
    }

    @Test fun safeFileNamesAreOneCleanComponent() {
        assertEquals("a-b", safeName("a/b"))
        assertEquals("a-b", safeName("a\\b"))
        assertEquals("download", safeName("..."))
        assertFalse(safeName("../../etc/passwd").contains("/"))
        assertFalse(safeName("../../etc/passwd").startsWith("."))
        assertEquals("download", safeName(""))
        assertFalse(safeName("x".repeat(500)).length > 180)
    }

    @Test fun serverTagIsStableAndCaseInsensitive() {
        assertEquals(serverTag("https://Example.com/"), serverTag("https://example.com/"))
        assertNotEquals(serverTag("https://example.com/"), serverTag("https://example.org/"))
        assertEquals(8, serverTag("x").length)
        assertEquals("romm:${serverTag("x")}:5", RommJson.page(RommFixtures.ROMS_PAGE)!!.items[0].copy(id = 5).libraryKey(serverTag("x")))
    }

    @Test fun listQuery() {
        val q = RommQuery.roms(3, "  zelda ", 200, firstPage = false).toMap()
        assertEquals("3", q["platform_ids"]); assertEquals("zelda", q["search_term"]); assertEquals("200", q["offset"]); assertEquals("100", q["limit"])
        assertEquals("true", q["group_by_meta_id"]); assertEquals("true", q["with_files"]); assertEquals("false", q["with_total"])
        assertEquals("false", q["with_char_index"]); assertEquals("false", q["with_rom_id_index"])
        val first = RommQuery.roms(null, "", 0, firstPage = true).toMap()
        assertFalse(first.containsKey("platform_ids")); assertFalse(first.containsKey("search_term")); assertEquals("true", first["with_total"])
    }

    // ---- shared platform table

    @Test fun tableMatchesTheSharedJsonAndEverySystemExists() {
        val text = repo.resolve("data/romm-platforms.json").readText()
        val slugs = JSONObject(text).getJSONObject("slugs")
        val map = RommPlatformMap.parse(text)
        val ids = JSONObject(repo.resolve("data/systems.json").readText()).getJSONArray("systems").let { a -> (0 until a.length()).map { a.getJSONObject(it).getString("id") }.toSet() }
        assertTrue(slugs.length() > 20)
        for (k in slugs.keys()) { assertEquals(slugs.getString(k), map.systemId(k)); assertTrue(slugs.getString(k) in ids, "$k -> ${slugs.getString(k)} is not a Parlor system") }
    }

    @Test fun lookupIsCaseInsensitiveAndUnknownIsHidden() {
        val map = RommPlatformMap.parse(repo.resolve("data/romm-platforms.json").readText())
        assertEquals("snes", map.systemId("SNES"))
        assertEquals("pce", map.systemId("tg16"))
        assertNull(map.systemId("dc")); assertNull(map.systemId("ngc")); assertNull(map.systemId(""))
    }

    // ---- the network security config and the policy agree

    private fun domains(f: File) = Regex("""<domain[^>]*>([^<]+)</domain>""").findAll(f.readText()).map { it.groupValues[1].trim() }.toSet()

    @Test fun networkSecurityConfigMatchesThePolicy() {
        val expected = (RommHostPolicy.ANDROID_SUFFIXES + "localhost").toSet()
        val main = module.resolve("src/main/res/xml/network_security_config.xml")
        assertEquals(expected, domains(main))
        assertTrue(Regex("""<base-config\s+cleartextTrafficPermitted="false"""").containsMatchIn(main.readText()), "everything else stays https-only")
        assertEquals(expected + "127.0.0.1", domains(module.resolve("src/debug/res/xml/network_security_config.xml")))
        assertTrue(module.resolve("src/main/AndroidManifest.xml").readText().contains("""android:networkSecurityConfig="@xml/network_security_config""""))
    }
}
