// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.ra

import com.blainemiller.parlor.Native
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.net.URLDecoder
import java.util.concurrent.TimeUnit

/**
 * HTTP for rcheevos, same behaviour as Apple's RANetwork: never blocks play (short timeouts, off the emulation thread); remembers the
 * last good login2/gameid/patch/startsession answers so a game played online before still has its achievements offline; queues
 * unlock submissions in an outbox and sends them when the network and the login are back. The token is never written to the outbox
 * or the cache; it is re-attached from the vault when sending.
 */
class RaNetwork(private val dir: File, private val tokenFor: (String) -> String?) {
    private val http = OkHttpClient.Builder().connectTimeout(8, TimeUnit.SECONDS).readTimeout(10, TimeUnit.SECONDS).callTimeout(30, TimeUnit.SECONDS).build()
    private val lock = Any()
    @Volatile var userAgent = "Parlor"
    @Volatile var onOutboxChanged: (Int) -> Unit = {}
    private val cacheDir = File(dir, "cache").also { it.mkdirs() }
    private val outboxFile = File(dir, "outbox.json")

    data class Entry(val url: String, val body: String, val user: String, val created: Long)

    /** Runs on a worker thread. Answers through [done] with (status, body); status 0 = no answer. */
    fun perform(url: String, post: String?, done: (Int, ByteArray?) -> Unit) {
        val r = field("r", post) ?: field("r", url.substringAfter('?', "")) ?: ""
        val b = Request.Builder().url(url).header("User-Agent", userAgent)
        if (post != null) b.post(post.toRequestBody("application/x-www-form-urlencoded".toMediaType()))
        val isSubmit = r == "awardachievement" || r == "submitlbentry"
        try {
            http.newCall(b.build()).execute().use { resp ->
                val status = resp.code; val data = resp.body?.bytes()
                if (status in 1..499 && data != null) {
                    if (status == 200) cacheName(r, post)?.let { store(it, r, data) }
                    done(status, data); return
                }
            }
        } catch (_: Exception) { }
        offline(r, url, post, isSubmit, done)
    }

    private fun store(key: String, r: String, data: ByteArray) {
        val o = try { JSONObject(String(data)) } catch (_: Exception) { return }
        if (!o.optBoolean("Success")) return
        if (r == "login2") o.put("Token", "")   // the token only ever lives in the vault
        File(cacheDir, key).writeText(o.toString())
    }

    private fun offline(r: String, url: String, post: String?, isSubmit: Boolean, done: (Int, ByteArray?) -> Unit) {
        if (isSubmit && post != null) {
            field("u", post)?.let { enqueue(Entry(url, without("t", post), it, System.currentTimeMillis())) }
            done(0, null); return   // rcheevos keeps retrying in-session; the outbox covers quitting the app
        }
        val key = cacheName(r, post); val f = key?.let { File(cacheDir, it) }
        if (f == null || !f.exists()) { done(0, null); return }
        val o = try { JSONObject(f.readText()) } catch (_: Exception) { done(0, null); return }
        when (r) {
            "login2" -> { val t = field("u", post)?.let(tokenFor); if (t == null) { done(0, null); return }; o.put("Token", t) }
            "startsession" -> { mergeLocalUnlocks(o); o.put("ServerNow", System.currentTimeMillis() / 1000) }
        }
        done(200, o.toString().toByteArray())
    }

    /** An offline session must not re-announce what was already earned offline. */
    private fun mergeLocalUnlocks(o: JSONObject) {
        val soft = o.optJSONArray("Unlocks") ?: JSONArray(); val hard = o.optJSONArray("HardcoreUnlocks") ?: JSONArray()
        fun has(a: JSONArray, id: Int) = (0 until a.length()).any { a.getJSONObject(it).optInt("ID") == id }
        for (e in outbox().filter { field("r", it.body) == "awardachievement" }) {
            val a = field("a", e.body)?.toIntOrNull() ?: continue
            val row = JSONObject().put("ID", a).put("When", e.created / 1000)
            if (field("h", e.body) == "1" && !has(hard, a)) hard.put(row)
            if (!has(soft, a)) soft.put(JSONObject(row.toString()))
        }
        o.put("Unlocks", soft).put("HardcoreUnlocks", hard)
    }

    fun outbox(): List<Entry> = synchronized(lock) { read() }
    private fun read(): List<Entry> = try {
        val a = JSONArray(outboxFile.readText())
        (0 until a.length()).map { a.getJSONObject(it).let { o -> Entry(o.getString("url"), o.getString("body"), o.getString("user"), o.optLong("created")) } }
    } catch (_: Exception) { emptyList() }
    private fun write(items: List<Entry>) {
        val a = JSONArray(); items.forEach { a.put(JSONObject().put("url", it.url).put("body", it.body).put("user", it.user).put("created", it.created)) }
        val tmp = File(dir, "outbox.tmp"); tmp.writeText(a.toString()); tmp.renameTo(outboxFile)
    }
    private fun enqueue(e: Entry) {
        val n = synchronized(lock) { val l = read().toMutableList(); if (l.none { it.body == e.body }) { l.add(e); write(l) }; l.size }
        onOutboxChanged(n)
    }

    /** Sends queued submissions for [user]. Safe to call repeatedly; runs on a worker thread. */
    fun flushOutbox(user: String, token: String) {
        for (item in outbox().filter { it.user == user }) {
            val req = Request.Builder().url(item.url).header("User-Agent", userAgent)
                .post("${item.body}&t=$token".toRequestBody("application/x-www-form-urlencoded".toMediaType())).build()
            val done = try {
                http.newCall(req).execute().use { resp ->
                    val code = resp.code; val text = resp.body?.string().orEmpty()
                    when {
                        code == 200 -> runCatching { JSONObject(text) }.getOrNull()?.let { it.optBoolean("Success") || it.optString("Error").contains("already", true) } ?: false
                        code in 400..499 && code != 408 && code != 429 -> true   // will never succeed; do not retry forever
                        else -> false
                    }
                }
            } catch (_: Exception) { false }
            if (!done) continue
            val n = synchronized(lock) { val rest = read().filter { it.body != item.body }; write(rest); rest.size }
            onOutboxChanged(n)
        }
    }

    private fun cacheName(r: String, body: String?): String? = when (r) {
        "login2" -> field("u", body)?.let { "login2-${safe(it)}" }
        "gameid" -> field("m", body)?.let { "gameid-${safe(it)}" }
        "patch", "startsession" -> field("g", body)?.let { "$r-${safe(it)}" }
        else -> null
    }
    private fun safe(s: String) = s.map { if (it.isLetterOrDigit()) it else '_' }.joinToString("")

    companion object {
        fun field(key: String, body: String?): String? {
            if (body == null) return null
            for (kv in body.split('&')) { val i = kv.indexOf('='); if (i > 0 && kv.substring(0, i) == key) return URLDecoder.decode(kv.substring(i + 1), "UTF-8") }
            return null
        }
        fun without(key: String, body: String) = body.split('&').filter { !it.startsWith("$key=") }.joinToString("&")
    }
}
