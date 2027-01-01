// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.romm

import okhttp3.FormBody
import okhttp3.Interceptor
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import java.io.File
import java.io.IOException
import java.util.concurrent.TimeUnit

/** Why a call to the RomM server failed. */
sealed class RommError(val kind: Kind, val detail: String = "") : Exception(kind.name) {
    enum class Kind { NOT_ROMM, UNREACHABLE, BAD_CREDENTIALS, ACCOUNT_DISABLED, FORBIDDEN, NO_FILE, SERVER, BAD_RESPONSE, CANCELLED, CLEARTEXT_BLOCKED }
    class Failed(kind: Kind, detail: String = "") : RommError(kind, detail)
}

/**
 * OkHttp's own redirect following is off, so the sign-in form and the tokens only ever reach the server the user typed. A redirect to the
 * same scheme, host and port (a trailing slash, a reverse proxy's path) is still followed; one that would turn a POST into a GET is not.
 */
internal object SameServerRedirects : Interceptor {
    override fun intercept(chain: Interceptor.Chain): Response {
        var request = chain.request()
        var response = chain.proceed(request)
        var hops = 0
        while (hops++ < 5) {
            if (response.code !in listOf(301, 302, 303, 307, 308)) break
            val to = response.header("Location")?.let { request.url.resolve(it) } ?: break
            val from = request.url
            if (to.scheme != from.scheme || to.host != from.host || to.port != from.port) break
            if (request.method != "GET" && request.method != "HEAD" && response.code !in listOf(307, 308)) break
            request = request.newBuilder().url(to).build()
            response.close()
            response = chain.proceed(request)
        }
        return response
    }
}

/**
 * Talks to one RomM server, directly. Nothing else is contacted. The password is held only for the sign-in call; the OAuth2 tokens live
 * in memory for this run (docs/ROMM.md, "Authentication"). Blocking calls: run them off the main thread.
 */
class RommClient(val address: RommAddress, private val username: String, private val password: String, private val http: OkHttpClient = defaultHttp()) {
    @Volatile private var token: RommToken? = null
    @Volatile private var tokenExpires = 0L

    companion object {
        /** No cookie jar, no cache, no authenticator: the Bearer header is set by hand on each call. Redirects stay on this server ([SameServerRedirects]). */
        fun defaultHttp(): OkHttpClient = OkHttpClient.Builder().connectTimeout(15, TimeUnit.SECONDS).readTimeout(60, TimeUnit.SECONDS)
            .callTimeout(0, TimeUnit.SECONDS).followRedirects(false).followSslRedirects(false).addInterceptor(SameServerRedirects).build()

        private fun fail(k: RommError.Kind, d: String = ""): Nothing = throw RommError.Failed(k, d)
    }

    private fun <T> call(req: Request, use: (Response) -> T): T {
        try { return http.newCall(req).execute().use(use) }
        catch (e: RommError) { throw e }
        catch (e: java.util.concurrent.CancellationException) { fail(RommError.Kind.CANCELLED) }
        catch (e: IOException) {
            if (e.message?.contains("Canceled", true) == true) fail(RommError.Kind.CANCELLED)
            if (e is java.net.UnknownServiceException && e.message?.contains("CLEARTEXT", true) == true) fail(RommError.Kind.CLEARTEXT_BLOCKED)
            fail(RommError.Kind.UNREACHABLE, e.message ?: e.javaClass.simpleName)
        }
    }

    /** No auth: is this a RomM server? Returns its version. */
    fun heartbeat(): String = call(Request.Builder().url(address.api("heartbeat")).header("Accept", "application/json").build()) { r ->
        if (r.code == 404) fail(RommError.Kind.NOT_ROMM)
        if (!r.isSuccessful) fail(RommError.Kind.SERVER, r.code.toString())
        RommJson.version(r.body?.string().orEmpty()) ?: fail(RommError.Kind.NOT_ROMM)
    }

    private fun tokenRequest(body: FormBody) = Request.Builder().url(address.api("token")).header("Accept", "application/json").post(body).build()

    private fun store(t: RommToken) { token = t; tokenExpires = System.currentTimeMillis() + (maxOf(60, t.expiresSeconds) - 30) * 1000L }

    fun signIn() {
        val body = FormBody.Builder().add("grant_type", "password").add("username", username).add("password", password).add("scope", RommQuery.SCOPES.joinToString(" ")).build()
        call(tokenRequest(body)) { r ->
            when (r.code) {
                200 -> store(RommJson.token(r.body?.string().orEmpty()) ?: fail(RommError.Kind.BAD_RESPONSE))
                401 -> fail(RommError.Kind.BAD_CREDENTIALS)
                403 -> fail(RommError.Kind.ACCOUNT_DISABLED)
                404, 405 -> fail(RommError.Kind.NOT_ROMM)
                else -> fail(RommError.Kind.SERVER, r.code.toString())
            }
        }
    }

    private fun refresh(): Boolean {
        val rt = token?.refreshToken ?: return false
        return try {
            call(tokenRequest(FormBody.Builder().add("grant_type", "refresh_token").add("refresh_token", rt).build())) { r ->
                val t = if (r.code == 200) RommJson.token(r.body?.string().orEmpty()) else null
                if (t != null) store(t)
                t != null
            }
        } catch (_: RommError) { false }
    }

    private fun ensureToken() {
        if (token != null && System.currentTimeMillis() < tokenExpires) return
        if (token != null && refresh()) return
        signIn()
    }

    private fun authorized(url: okhttp3.HttpUrl, accept: String = "application/json") =
        Request.Builder().url(url).header("Authorization", "Bearer ${token?.accessToken.orEmpty()}").header("Accept", accept).build()

    private fun <T : Any> get(url: okhttp3.HttpUrl, accept: String = "application/json", use: (Response) -> T): T {
        ensureToken()
        val first: T? = call(authorized(url, accept)) { r -> if (r.code == 401) null else { check(r); use(r) } }
        if (first != null) return first
        token = null; ensureToken()   // the server no longer likes the token: sign in once more
        return call(authorized(url, accept)) { r -> check(r); use(r) }
    }

    private fun check(r: Response) {
        when (r.code) {
            in 200..299 -> {}
            401 -> fail(RommError.Kind.BAD_CREDENTIALS)
            403 -> fail(RommError.Kind.FORBIDDEN)
            404 -> fail(RommError.Kind.NO_FILE)
            else -> fail(RommError.Kind.SERVER, r.code.toString())
        }
    }

    fun platforms(): List<RommPlatform> = get(address.api("platforms")) { r -> RommJson.platforms(r.body?.string().orEmpty()) ?: fail(RommError.Kind.BAD_RESPONSE) }

    fun roms(platformId: Int?, search: String, offset: Int): RommPage =
        get(address.api("roms", RommQuery.roms(platformId, search, offset, firstPage = offset == 0))) { r -> RommJson.page(r.body?.string().orEmpty()) ?: fail(RommError.Kind.BAD_RESPONSE) }

    /** A cover from this server only ([RommAddress.resolve] refuses anything else). null when there is none. */
    fun cover(serverPath: String): ByteArray? {
        val url = address.resolve(serverPath) ?: return null
        return try { get(url, "image/*") { r -> r.body?.bytes() ?: ByteArray(0) }.takeIf { it.isNotEmpty() } } catch (_: RommError) { null }
    }

    /** Downloads one game into [dir] and returns the file (a zip for multi-file games). [progress] is 0..1 (or -1 when the size is unknown). */
    fun download(rom: RommRom, dir: File, cancelled: () -> Boolean = { false }, progress: (Float) -> Unit = {}): File {
        if (!rom.isDownloadable) fail(RommError.Kind.NO_FILE)
        ensureToken()
        dir.mkdirs()
        val dest = File(dir, rom.downloadFileName)
        val part = File(dir, rom.downloadFileName + ".part")
        val url = address.apiWithName("roms/${rom.id}/content", rom.contentPathName)
        val ok = call(authorized(url, "*/*")) { r ->
            check(r)
            if (r.header("Content-Type")?.lowercase()?.startsWith("text/html") == true) fail(RommError.Kind.BAD_RESPONSE)
            val total = r.body?.contentLength() ?: -1L
            var done = 0L
            r.body!!.byteStream().use { i -> part.outputStream().use { o ->
                val buf = ByteArray(1 shl 16)
                while (true) {
                    if (cancelled()) { part.delete(); fail(RommError.Kind.CANCELLED) }
                    val n = i.read(buf); if (n < 0) break
                    o.write(buf, 0, n); done += n
                    progress(if (total > 0) (done.toFloat() / total).coerceAtMost(1f) else -1f)
                }
            } }
            true
        }
        if (!ok || !part.renameTo(dest)) fail(RommError.Kind.UNREACHABLE, "could not save the download")
        return dest
    }
}
