// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.romm

import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import java.net.URI
import java.net.URISyntaxException

/** Why a typed server address was refused. The UI turns each into a translated sentence. */
enum class AddressError { EMPTY, INVALID, UNSUPPORTED_SCHEME, CREDENTIALS_IN_URL, PLAIN_HTTP,
    /** `http://100.x.y.z`: a Tailscale address. The network security config is domain-only, so use the machine's `.ts.net` name or https. */
    TAILSCALE_IP }

/**
 * Where plain `http://` is acceptable. Parlor never trusts the open internet with a password in clear text.
 * [ANDROID] is the set the app's network security config (res/xml/network_security_config.xml) opens, and nothing else: Android
 * cannot open an IP range, so a bare address or a single-label name needs https on this platform. [DESKTOP] has no platform gate and
 * accepts every address on the owner's own network.
 */
enum class HttpPolicy { ANDROID, DESKTOP }

object RommHostPolicy {
    /** Suffixes the network security config permits cleartext for. Keep in step with res/xml/network_security_config.xml (a test checks it). */
    val ANDROID_SUFFIXES = listOf("local", "lan", "home.arpa", "internal", "localdomain", "ts.net")

    fun allowsPlainHttp(rawHost: String, policy: HttpPolicy): Boolean {
        val host = rawHost.lowercase().trim('[', ']')
        if (host.isEmpty()) return false
        if (host == "localhost") return true
        if (policy == HttpPolicy.ANDROID) return ANDROID_SUFFIXES.any { host.endsWith(".$it") }
        ipv4(host)?.let { return isPrivate(it) }
        if (host.contains(':')) return host == "::1" || host.startsWith("fc") || host.startsWith("fd") || host.startsWith("fe80")
        if (!host.contains('.')) return true
        return ANDROID_SUFFIXES.any { host.endsWith(".$it") }
    }

    /** A Tailscale address (100.64.0.0/10). */
    fun isTailscaleIp(host: String): Boolean = ipv4(host.trim('[', ']'))?.let { it[0] == 100 && it[1] in 64..127 } ?: false

    /** For the live hint under the address field: the host when `http://100.x.y.z...` has been typed. */
    fun tailscaleIpTyped(text: String): String? {
        val t = text.trim()
        if (!t.lowercase().startsWith("http://")) return null
        val host = runCatching { URI(t).host }.getOrNull()?.trim('[', ']') ?: return null
        return host.takeIf { isTailscaleIp(it) }
    }

    fun ipv4(s: String): List<Int>? {
        val p = s.split('.')
        if (p.size != 4) return null
        return p.map { x -> x.toIntOrNull()?.takeIf { it in 0..255 && it.toString() == x } ?: return null }
    }

    private fun isPrivate(a: List<Int>) = when {
        a[0] == 10 || a[0] == 127 -> true
        a[0] == 192 && a[1] == 168 -> true
        a[0] == 169 && a[1] == 254 -> true
        a[0] == 172 && a[1] in 16..31 -> true
        a[0] == 100 && a[1] in 64..127 -> true   // Tailscale / carrier-grade NAT range
        else -> false
    }
}

sealed interface AddressResult { data class Ok(val address: RommAddress) : AddressResult; data class Bad(val error: AddressError, val host: String = "") : AddressResult }

/** A validated RomM server address: scheme + host (+ port) (+ the sub-path of a reverse proxy). */
class RommAddress private constructor(val base: HttpUrl) {
    val host: String get() = base.host
    val isPlainHttp: Boolean get() = !base.isHttps
    /** Short, password-free text for lists and logs. */
    val display: String get() = base.host + (if (base.port != HttpUrl.defaultPort(base.scheme)) ":${base.port}" else "") + base.encodedPath.trimEnd('/')

    /** `<base>/api/<segments>` with query parameters; the server may live under a sub-path. Segments are percent-encoded one by one. */
    fun api(path: String, query: List<Pair<String, String>> = emptyList()): HttpUrl {
        val b = base.newBuilder().addPathSegment("api")
        for (seg in path.split('/').filter { it.isNotEmpty() }) b.addPathSegment(seg)
        for ((k, v) in query) b.addQueryParameter(k, v)
        return b.build()
    }

    /** One path segment that is not split on `/` (a game's file name). */
    fun apiWithName(path: String, name: String): HttpUrl {
        val b = base.newBuilder().addPathSegment("api")
        for (seg in path.split('/').filter { it.isNotEmpty() }) b.addPathSegment(seg)
        return b.addPathSegment(name).build()
    }

    /**
     * A server-relative path such as `/assets/romm/resources/...?ts=2026-01-01 10:00:00` as an absolute URL on **this server only**.
     * An absolute URL (a provider's own image host) or another host is refused: Parlor never fetches third-party images.
     */
    fun resolve(serverPath: String): HttpUrl? {
        val s = serverPath.trim()
        if (s.isEmpty() || !s.startsWith("/") || s.startsWith("//")) return null
        val rel = s.substringBefore('?'); val q = if (s.contains('?')) s.substringAfter('?') else null
        val b = base.newBuilder()
        for (seg in rel.split('/').filter { it.isNotEmpty() }) b.addPathSegment(seg)
        if (q != null) b.encodedQuery(q.replace(" ", "%20"))
        return b.build()
    }

    override fun equals(other: Any?) = other is RommAddress && other.base == base
    override fun hashCode() = base.hashCode()
    override fun toString() = display

    companion object {
        fun parse(text: String, policy: HttpPolicy): AddressResult {
            var t = text.trim()
            if (t.isEmpty()) return AddressResult.Bad(AddressError.EMPTY)
            if (!t.contains("://")) t = "https://$t"
            val uri = try { URI(t) } catch (_: URISyntaxException) { return AddressResult.Bad(AddressError.INVALID) }
            val scheme = uri.scheme?.lowercase() ?: return AddressResult.Bad(AddressError.INVALID)
            val host = uri.host?.trim('[', ']')?.takeIf { it.isNotEmpty() } ?: return AddressResult.Bad(AddressError.INVALID)
            if (scheme != "http" && scheme != "https") return AddressResult.Bad(AddressError.UNSUPPORTED_SCHEME)
            if (uri.userInfo != null) return AddressResult.Bad(AddressError.CREDENTIALS_IN_URL)
            if (scheme == "http" && policy == HttpPolicy.ANDROID && RommHostPolicy.isTailscaleIp(host)) return AddressResult.Bad(AddressError.TAILSCALE_IP, host)
            if (scheme == "http" && !RommHostPolicy.allowsPlainHttp(host, policy)) return AddressResult.Bad(AddressError.PLAIN_HTTP, host)
            var path = (uri.rawPath ?: "").trimEnd('/')
            if (path.endsWith("/api")) path = path.removeSuffix("/api")
            val port = if (uri.port > 0) ":${uri.port}" else ""
            val url = "$scheme://${if (host.contains(':')) "[$host]" else host}$port$path".toHttpUrlOrNull() ?: return AddressResult.Bad(AddressError.INVALID)
            return AddressResult.Ok(RommAddress(url))
        }
    }
}
