// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.flash

import java.io.File
import kotlin.test.*

class FlashAssetsTest {
    private fun route(path: String?, method: String? = "GET", scheme: String? = "https", host: String? = FlashAssets.HOST, port: Int = -1) =
        FlashAssets.route(method, scheme, host, port, path)

    @Test fun servesExactlyThePageTheRuntimeAndTheMovie() {
        assertEquals(FlashAssets.Route.Page, route("/index.html"))
        assertEquals(FlashAssets.Route.Page, route("/"))
        assertEquals(FlashAssets.Route.Movie, route("/movie.swf"))
        for (n in FlashAssets.runtimeFiles) assertEquals(FlashAssets.Route.Runtime(n), route("/ruffle/$n"))
    }

    @Test fun refusesEverythingElse() {
        val denied = listOf(
            null, "", "index.html", "/movie.swf/", "/other.swf", "/ruffle/", "/ruffle", "/ruffle/other.js", "/ruffle/../index.html", "/ruffle/ruffle.js/../../x",
            "/ruffle//ruffle.js", "//ruffle/ruffle.js", "/ruffle/ruffle.js%2f..%2f", "/%2e%2e/index.html", "/ruffle\\ruffle.js", "/ruffle/RUFFLE.JS",
            "/ruffle/ruffle.js\u0000.png", "/../etc/passwd", "/player.html", "/flash/player.html", "/ruffle/ruffle.js/",
        )
        for (p in denied) assertEquals(FlashAssets.Route.Denied, route(p), "path $p")
    }

    @Test fun refusesOtherHostsSchemesPortsAndMethods() {
        assertEquals(FlashAssets.Route.Denied, route("/index.html", host = "example.com"))
        assertEquals(FlashAssets.Route.Denied, route("/index.html", host = "evil.appassets.androidplatform.net"))
        assertEquals(FlashAssets.Route.Denied, route("/index.html", host = null))
        assertEquals(FlashAssets.Route.Denied, route("/index.html", scheme = "http"))
        assertEquals(FlashAssets.Route.Denied, route("/index.html", scheme = "file"))
        assertEquals(FlashAssets.Route.Denied, route("/index.html", scheme = "content"))
        assertEquals(FlashAssets.Route.Denied, route("/index.html", scheme = "ws"))
        assertEquals(FlashAssets.Route.Denied, route("/index.html", port = 8080))
        assertEquals(FlashAssets.Route.Denied, route("/index.html", method = "POST"))
        assertEquals(FlashAssets.Route.Page, route("/index.html", port = 443))
        assertEquals(FlashAssets.Route.Page, route("/index.html", method = null))
    }

    @Test fun wasmHasItsOwnMimeType() {
        assertEquals("application/wasm", FlashAssets.mime("826bb0938097485a2c9d.wasm"))
        assertEquals("text/javascript", FlashAssets.mime("ruffle.js"))
        assertEquals("text/html", FlashAssets.mime("index.html"))
        assertEquals("application/x-shockwave-flash", FlashAssets.mime("movie.swf"))
        assertEquals("text/plain", FlashAssets.mime("LICENSE_MIT"))
    }

    @Test fun policyConnectsNowhere() {
        val csp = FlashAssets.contentSecurityPolicy()
        assertTrue(csp.startsWith("default-src 'none'"))
        assertTrue("connect-src 'self' blob: data:" in csp)
        assertTrue("wasm-unsafe-eval" in csp)
        assertTrue("frame-src 'none'" in csp && "object-src 'none'" in csp && "form-action 'none'" in csp && "base-uri 'none'" in csp)
        for (bad in listOf("http:", "https:", "ws:", "wss:", "*")) assertFalse(bad in csp, bad)
    }

    @Test fun theMovieMustBeInsideTheGamesFolder() {
        val root = File.createTempFile("games", "").let { it.delete(); it.mkdirs(); it }
        try {
            val inside = File(root, "abc/movie.swf").also { it.parentFile.mkdirs(); it.writeText("x") }
            val sibling = File(root.path + "-other").also { it.mkdirs() }
            val outside = File(sibling, "x.swf").also { it.writeText("x") }
            assertTrue(FlashAssets.isInside(root, inside))
            assertFalse(FlashAssets.isInside(root, outside))
            assertFalse(FlashAssets.isInside(root, File(root, "abc/../../${sibling.name}/x.swf")))
            assertFalse(FlashAssets.isInside(root, root))
            sibling.deleteRecursively()
        } finally { root.deleteRecursively() }
    }
}
