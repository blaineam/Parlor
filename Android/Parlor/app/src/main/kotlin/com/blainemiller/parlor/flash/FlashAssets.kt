// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.flash

import java.io.File

/**
 * What the sealed Flash web view may fetch, as pure functions (docs/FLASH-ANDROID.md, "Sealed room").
 *
 * The page lives at one internal https origin that no real server answers for: every request to it is answered by
 * [FlashActivity] from the app's own assets, and every request to anywhere else is refused before it leaves the process.
 * The allow-list is exact: the page, the five runtime files by name, and the one movie. Nothing is resolved from a path.
 */
object FlashAssets {
    /** The reserved host Android's own asset loaders use; it is never resolved by DNS because every request is intercepted. */
    const val HOST = "appassets.androidplatform.net"
    const val ORIGIN = "https://$HOST"
    const val PAGE_URL = "$ORIGIN/index.html"
    /** The pinned Ruffle web build (scripts/ruffle-web-pin.txt); FlashPinTest keeps this list and the pin file in step. */
    const val VERSION = "0.6.0"
    val runtimeFiles = listOf("ruffle.js", "core.ruffle.c80159b526e567babaf5.js", "826bb0938097485a2c9d.wasm", "LICENSE_MIT", "LICENSE_APACHE")
    /** Where the Gradle build puts the page and the runtime inside the APK assets. */
    const val ASSET_DIR = "flash"
    const val ASSET_PAGE = "$ASSET_DIR/player.html"
    fun assetOf(name: String) = "$ASSET_DIR/ruffle/$name"

    sealed class Route {
        object Page : Route()
        object Movie : Route()
        data class Runtime(val name: String) : Route()
        object Denied : Route()
    }

    /** Decides one request. Anything that is not exactly the page, a runtime file or the movie, over https to [HOST], is [Route.Denied]. */
    fun route(method: String?, scheme: String?, host: String?, port: Int, rawPath: String?): Route {
        if (method != null && !method.equals("GET", ignoreCase = true)) return Route.Denied
        if (scheme != "https" || host != HOST || (port != -1 && port != 443)) return Route.Denied
        val path = rawPath ?: return Route.Denied
        // Plain names only: no encoded characters, backslashes, dot segments or doubled slashes, so there is nothing to resolve.
        if (!path.startsWith("/") || '%' in path || '\\' in path || '\u0000' in path || "//" in path) return Route.Denied
        return when {
            path == "/" || path == "/index.html" -> Route.Page
            path == "/movie.swf" -> Route.Movie
            path.startsWith("/ruffle/") -> path.removePrefix("/ruffle/").let { if (it in runtimeFiles) Route.Runtime(it) else Route.Denied }
            else -> Route.Denied
        }
    }

    /** MIME type by file name. `.wasm` must be application/wasm or streaming instantiation fails (Android's own guesser does not know it). */
    fun mime(name: String): String = when (name.substringAfterLast('.', "").lowercase()) {
        "html" -> "text/html"
        "js" -> "text/javascript"
        "wasm" -> "application/wasm"
        "swf" -> "application/x-shockwave-flash"
        else -> "text/plain"
    }

    /** The page's policy: nothing but the page's own origin, blobs and data URLs, no frames, objects, forms or base tags, no network. */
    fun contentSecurityPolicy(): String = listOf(
        "default-src 'none'",
        "script-src 'self' 'unsafe-inline' 'unsafe-eval' 'wasm-unsafe-eval' blob:",
        "style-src 'self' 'unsafe-inline'",
        "img-src 'self' blob: data:",
        "media-src 'self' blob: data:",
        "font-src 'self' blob: data:",
        "worker-src 'self' blob:",
        "connect-src 'self' blob: data:",
        "frame-src 'none'", "object-src 'none'", "form-action 'none'", "base-uri 'none'",
    ).joinToString("; ")

    /** True when [file] is inside [root] once both are resolved (the movie must come from the app's own games folder). */
    fun isInside(root: File, file: File): Boolean {
        val r = root.canonicalFile; val f = file.canonicalFile
        return f.path.startsWith(r.path + File.separator)
    }
}
