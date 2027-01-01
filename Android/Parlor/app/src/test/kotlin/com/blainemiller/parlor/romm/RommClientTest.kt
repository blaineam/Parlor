// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.romm

import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import okio.Buffer
import java.io.File
import java.util.concurrent.CopyOnWriteArrayList
import kotlin.test.*

/** The client against a scripted server on this machine: no real RomM, so the fixtures follow RomM's own response schemas. */
class RommClientTest {
    private lateinit var server: MockWebServer
    private val seen = CopyOnWriteArrayList<RecordedRequest>()
    private var handler: (RecordedRequest) -> MockResponse = { MockResponse().setResponseCode(404) }

    @BeforeTest fun up() {
        server = MockWebServer()
        server.dispatcher = object : Dispatcher() { override fun dispatch(request: RecordedRequest): MockResponse { seen += request; return handler(request) } }
        server.start()
    }
    @AfterTest fun down() { server.shutdown() }

    private fun client(user: String = "ann", pass: String = "p@ss word&=") =
        RommClient((RommAddress.parse("http://localhost:${server.port}", HttpPolicy.ANDROID) as AddressResult.Ok).address, user, pass)

    private fun json(body: String, code: Int = 200) = MockResponse().setResponseCode(code).setHeader("Content-Type", "application/json").setBody(body)
    private fun kind(block: () -> Unit): RommError.Kind = assertFailsWith<RommError> { block() }.kind
    private fun tmp() = File.createTempFile("romm", "d").let { it.delete(); it.mkdirs(); it }
    private fun rom(i: Int) = RommJson.page(RommFixtures.ROMS_PAGE)!!.items.first { it.id == i }

    @Test fun heartbeatAndNotRomm() {
        handler = { json(RommFixtures.HEARTBEAT) }
        assertEquals("2.3.1", client().heartbeat())
        handler = { MockResponse().setResponseCode(404) }
        assertEquals(RommError.Kind.NOT_ROMM, kind { client().heartbeat() })
        handler = { MockResponse().setBody("<html>hello</html>") }
        assertEquals(RommError.Kind.NOT_ROMM, kind { client().heartbeat() })
    }

    @Test fun signInThenBearerOnEveryCallAndThePasswordOnlyInTheTokenCall() {
        handler = { r -> if (r.path == "/api/token") json(RommFixtures.TOKEN) else json(RommFixtures.PLATFORMS) }
        assertEquals(6, client().platforms().size)
        val token = seen.first { it.path == "/api/token" }
        val body = token.body.readUtf8()
        assertEquals("application/x-www-form-urlencoded", token.getHeader("Content-Type")?.substringBefore(';'))
        assertTrue("grant_type=password" in body); assertTrue("username=ann" in body)
        assertTrue("scope=me.read+roms.read+platforms.read" in body || "scope=me.read%20roms.read%20platforms.read" in body, body)
        // The form field decodes back to exactly what was typed, whichever way the encoder spells the space (+ or %20).
        val fields = body.split("&").associate { it.substringBefore("=") to java.net.URLDecoder.decode(it.substringAfter("="), "UTF-8") }
        assertEquals("p@ss word&=", fields["password"], body)
        assertEquals(4, fields.size, body)
        val call = seen.first { it.path == "/api/platforms" }
        assertEquals("Bearer AT-1", call.getHeader("Authorization"))
        assertFalse(call.requestUrl.toString().contains("ss"), "no password in the URL")
        assertEquals(1, seen.count { it.path == "/api/token" })
    }

    @Test fun wrongPasswordIsBadCredentials() {
        handler = { json("""{"detail":"Incorrect username or password"}""", 401) }
        assertEquals(RommError.Kind.BAD_CREDENTIALS, kind { client().signIn() })
        handler = { json("""{"detail":"Inactive user"}""", 403) }
        assertEquals(RommError.Kind.ACCOUNT_DISABLED, kind { client().signIn() })
    }

    @Test fun aRejectedTokenSignsInOnceMoreThenRetries() {
        var tokens = 0
        handler = { r ->
            when {
                r.path == "/api/token" -> json(if (++tokens == 1) RommFixtures.TOKEN else RommFixtures.TOKEN2)
                r.getHeader("Authorization") == "Bearer AT-2" -> json(RommFixtures.PLATFORMS)
                else -> json("""{"detail":"expired"}""", 401)
            }
        }
        assertEquals(6, client().platforms().size)
        assertEquals(2, tokens)
        // a server that keeps refusing does not loop
        handler = { r -> if (r.path == "/api/token") json(RommFixtures.TOKEN) else json("{}", 401) }
        seen.clear()
        assertEquals(RommError.Kind.BAD_CREDENTIALS, kind { client().platforms() })
        assertEquals(2, seen.count { it.path == "/api/token" })
    }

    @Test fun romsPageUsesTheFilterQueryAndDecodes() {
        handler = { r -> if (r.path == "/api/token") json(RommFixtures.TOKEN) else json(RommFixtures.ROMS_PAGE) }
        val page = client().roms(1, "mario", 0)
        assertEquals(4, page.items.size)
        val u = seen.first { it.path!!.startsWith("/api/roms") }.requestUrl!!
        assertEquals("1", u.queryParameter("platform_ids")); assertEquals("mario", u.queryParameter("search_term"))
        assertEquals("true", u.queryParameter("with_files")); assertEquals("true", u.queryParameter("with_total")); assertEquals("100", u.queryParameter("limit"))
    }

    @Test fun badJsonAndServerErrors() {
        handler = { r -> if (r.path == "/api/token") json(RommFixtures.TOKEN) else MockResponse().setBody("not json") }
        assertEquals(RommError.Kind.BAD_RESPONSE, kind { client().platforms() })
        handler = { r -> if (r.path == "/api/token") json(RommFixtures.TOKEN) else MockResponse().setResponseCode(403) }
        assertEquals(RommError.Kind.FORBIDDEN, kind { client().platforms() })
        handler = { r -> if (r.path == "/api/token") json(RommFixtures.TOKEN) else MockResponse().setResponseCode(500) }
        val e = assertFailsWith<RommError> { client().platforms() }
        assertEquals(RommError.Kind.SERVER, e.kind); assertEquals("500", e.detail)
    }

    @Test fun aRedirectOnTheSameServerIsFollowed() {
        handler = { r ->
            when (r.path) {
                "/api/token" -> MockResponse().setResponseCode(307).setHeader("Location", "/api/token/")
                "/api/token/" -> json(RommFixtures.TOKEN)
                "/api/platforms" -> MockResponse().setResponseCode(301).setHeader("Location", "/api/platforms/")
                else -> json(RommFixtures.PLATFORMS)
            }
        }
        assertEquals(6, client().platforms().size)
        assertTrue("grant_type=password" in seen.first { it.path == "/api/token/" }.body.readUtf8())
        assertEquals("Bearer AT-1", seen.first { it.path == "/api/platforms/" }.getHeader("Authorization"))
    }

    @Test fun aRedirectToAnotherServerIsNotFollowed() {
        val other = MockWebServer().apply { enqueue(json(RommFixtures.TOKEN)); start() }
        try {
            for (code in listOf(302, 307, 308)) {
                handler = { MockResponse().setResponseCode(code).setHeader("Location", "http://localhost:${other.port}/api/token") }
                assertEquals(RommError.Kind.SERVER, kind { client().signIn() })
                assertEquals(RommError.Kind.SERVER, kind { client().heartbeat() })
            }
            assertEquals(0, other.requestCount)
        } finally { other.shutdown() }
    }

    @Test fun unreachableServerIsMapped() {
        val c = client(); server.shutdown()
        assertEquals(RommError.Kind.UNREACHABLE, kind { c.heartbeat() })
        server = MockWebServer()   // so @AfterTest has something to stop
    }

    @Test fun coversComeOnlyFromThisServer() {
        val png = byteArrayOf(1, 2, 3, 4)
        handler = { r -> if (r.path == "/api/token") json(RommFixtures.TOKEN) else MockResponse().setBody(Buffer().write(png)) }
        val c = client()
        assertContentEquals(png, c.cover("/assets/romm/resources/roms/1/101/cover/small.webp?ts=2026-01-01 10:00:00"))
        assertNull(c.cover("https://images.igdb.com/x.jpg"))
        assertEquals(1, seen.count { it.path!!.startsWith("/assets/") })
        assertTrue(seen.none { it.requestUrl!!.host.contains("igdb") })
        handler = { r -> if (r.path == "/api/token") json(RommFixtures.TOKEN) else MockResponse().setResponseCode(404) }
        assertNull(client().cover("/assets/missing.webp"))
    }

    @Test fun downloadSingleFile() {
        val bytes = ByteArray(200_000) { it.toByte() }
        handler = { r -> if (r.path == "/api/token") json(RommFixtures.TOKEN) else MockResponse().setHeader("Content-Type", "application/octet-stream").setBody(Buffer().write(bytes)) }
        var last = 0f
        val dir = tmp()
        val f = client().download(rom(101), dir) { last = it }
        assertEquals("Super Mario World (USA).sfc", f.name)
        assertContentEquals(bytes, f.readBytes())
        assertEquals(1f, last)
        assertEquals(listOf(f.name), dir.list()!!.toList(), "no .part file is left behind")
        val u = seen.last().requestUrl!!
        assertEquals(listOf("api", "roms", "101", "content", "Super Mario World (USA).sfc"), u.pathSegments)
        assertEquals("Bearer AT-1", seen.last().getHeader("Authorization"))
    }

    @Test fun downloadMultiFileIsAZipNamedAfterTheGame() {
        handler = { r -> if (r.path == "/api/token") json(RommFixtures.TOKEN) else MockResponse().setHeader("Content-Type", "application/zip").setBody("PK") }
        val f = client().download(rom(102), tmp())
        assertEquals("Final Fantasy VII (USA).zip", f.name)
        assertEquals("Final Fantasy VII (USA)", seen.last().requestUrl!!.pathSegments.last())
    }

    @Test fun downloadErrorsAndCancel() {
        handler = { r -> if (r.path == "/api/token") json(RommFixtures.TOKEN) else MockResponse().setResponseCode(404) }
        assertEquals(RommError.Kind.NO_FILE, kind { client().download(rom(101), tmp()) })
        assertEquals(RommError.Kind.NO_FILE, kind { client().download(rom(104), tmp()) })   // physical-only: nothing to fetch
        handler = { r -> if (r.path == "/api/token") json(RommFixtures.TOKEN) else MockResponse().setHeader("Content-Type", "text/html").setBody("<html>login</html>") }
        assertEquals(RommError.Kind.BAD_RESPONSE, kind { client().download(rom(101), tmp()) })
        handler = { r -> if (r.path == "/api/token") json(RommFixtures.TOKEN) else MockResponse().setBody(Buffer().write(ByteArray(100_000))) }
        val dir = tmp()
        assertEquals(RommError.Kind.CANCELLED, kind { client().download(rom(101), dir, { true }) })
        assertTrue(dir.list()!!.isEmpty(), "a cancelled download leaves nothing behind")
    }
}
