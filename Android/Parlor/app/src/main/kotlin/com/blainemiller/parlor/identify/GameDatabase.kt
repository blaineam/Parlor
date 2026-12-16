// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.identify

import com.blainemiller.parlor.library.SystemInfo
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.File
import java.io.IOException
import java.net.URLEncoder
import java.util.concurrent.TimeUnit

/**
 * Identifies games against the libretro-database DATs (No-Intro for cartridges, Redump for discs; CC-BY-SA-4.0,
 * https://github.com/libretro/libretro-database). The same source and approach as the Apple app: DATs are downloaded only when the player asks
 * (Identify) or when games are imported, cached on the device and never bundled; a lookup with [download] false reads only the cache, so it is
 * safe offline. Every lookup says why it failed, so the screen can say "offline" or "no database for this system" instead of nothing.
 */
class GameDatabase(
    private val dir: File,
    private val transport: Transport = Transport.Http,
    /** Where the DAT folders live; the CI lane points this at a local stand-in server. */
    var base: String = DEFAULT_BASE,
    private val now: () -> Long = System::currentTimeMillis,
) {
    sealed interface Failure {
        data object NoDatabase : Failure
        data object NotDownloaded : Failure
        data class Offline(val message: String) : Failure
        data class NotPublished(val status: Int) : Failure
        data object Unreadable : Failure
    }

    sealed interface Lookup {
        data class Found(val match: DatIndex.Match) : Lookup
        data object NoMatch : Lookup
        data class Unavailable(val why: Failure) : Lookup
    }

    fun interface Transport {
        /** Returns the body and the HTTP status; throws [IOException] when there is no connection. */
        @Throws(IOException::class) fun get(url: String): Pair<ByteArray, Int>
        object Http : Transport {
            private val client = OkHttpClient.Builder().callTimeout(60, TimeUnit.SECONDS).build()
            override fun get(url: String): Pair<ByteArray, Int> =
                client.newCall(Request.Builder().url(url).header("User-Agent", "Parlor-Android").build()).execute().use { (it.body?.bytes() ?: ByteArray(0)) to it.code }
        }
    }

    data class Query(val digests: List<RomHasher.Digest> = emptyList(), val crcs: List<String> = emptyList(), val serial: String? = null, val fileName: String? = null)

    private val cache = LinkedHashMap<String, DatIndex>()
    private val lastFailure = HashMap<String, Pair<Failure, Long>>()
    init { dir.mkdirs() }

    /** The libretro-database name of a system's list, or empty when no list covers it (Flash movies, Chip-8). */
    fun databaseName(s: SystemInfo): String = nameOf(s)

    fun url(folder: String, database: String) = "${base.trimEnd('/')}/metadat/$folder/${URLEncoder.encode(database, "UTF-8").replace("+", "%20")}.dat"
    private fun file(database: String) = File(dir, "$database.dat")

    private fun readCached(database: String): DatIndex? {
        val f = file(database); if (!f.exists() || f.length() == 0L) return null
        val bytes = f.readBytes()
        val text = runCatching { Charsets.UTF_8.newDecoder().decode(java.nio.ByteBuffer.wrap(bytes)).toString() }.getOrElse { String(bytes, Charsets.ISO_8859_1) }
        val idx = DatIndex(DatParser.parse(text))
        return idx.takeIf { it.count > 0 }
    }

    fun hasList(s: SystemInfo): Boolean { val n = databaseName(s); return n.isNotEmpty() && (cache.containsKey(n) || file(n).exists()) }

    /** The DAT index for a system. With [download] false only the on-device cache is used. Blocking: call off the main thread. */
    @Synchronized fun index(s: SystemInfo, download: Boolean): Result<DatIndex> {
        val name = databaseName(s)
        if (name.isEmpty()) return Result.failure(FailureException(Failure.NoDatabase))
        cache[name]?.let { return Result.success(it) }
        readCached(name)?.let { remember(name, it); return Result.success(it) }
        if (!download) return Result.failure(FailureException(Failure.NotDownloaded))
        // Do not hammer a server that just failed: one retry per system per minute.
        lastFailure[name]?.let { (f, at) -> if (now() - at < 60_000) return Result.failure(FailureException(f)) }
        var failure: Failure = Failure.NotPublished(404)
        for (folder in FOLDERS) {
            try {
                val (data, status) = transport.get(url(folder, name))
                if (status == 200) {
                    val f = file(name); val tmp = File(dir, "$name.tmp"); tmp.writeBytes(data); tmp.renameTo(f)
                    readCached(name)?.let { lastFailure.remove(name); remember(name, it); return Result.success(it) }
                    f.delete(); failure = Failure.Unreadable
                } else if (status == 404) continue
                else failure = Failure.NotPublished(status)
            } catch (e: IOException) {
                val f = Failure.Offline(e.message ?: e.javaClass.simpleName); lastFailure[name] = f to now()
                return Result.failure(FailureException(f))
            }
        }
        lastFailure[name] = failure to now()
        return Result.failure(FailureException(failure))
    }

    class FailureException(val failure: Failure) : Exception(failure.toString())

    /** Keeps the three most recently used indexes in memory: a big DAT is tens of thousands of entries. */
    private fun remember(name: String, idx: DatIndex) { cache[name] = idx; while (cache.size > 3) cache.remove(cache.keys.first()) }

    fun lookup(q: Query, s: SystemInfo, download: Boolean): Lookup {
        val r = index(s, download)
        val idx = r.getOrNull() ?: return Lookup.Unavailable((r.exceptionOrNull() as? FailureException)?.failure ?: Failure.Unreadable)
        return idx.match(q.digests, q.crcs, q.serial, q.fileName)?.let { Lookup.Found(it) } ?: Lookup.NoMatch
    }

    /** A user-initiated retry may skip the one-minute back-off. */
    @Synchronized fun forgetFailure(s: SystemInfo) { lastFailure.remove(databaseName(s)) }

    /** Other regions of the same title (from the cached list only), for artwork fall-backs. */
    fun siblings(name: String, s: SystemInfo): List<String> = index(s, false).getOrNull()?.siblings(name)?.map { it.name } ?: emptyList()

    /** Searches one system's list by title (downloading it when [download] and missing). */
    fun search(query: String, s: SystemInfo, download: Boolean, preferredRegions: List<String> = emptyList(), limit: Int = 80): Pair<List<GameCandidate>, Failure?> {
        val r = index(s, download)
        val idx = r.getOrNull() ?: return emptyList<GameCandidate>() to ((r.exceptionOrNull() as? FailureException)?.failure ?: Failure.Unreadable)
        return GameSearch.rank(query, idx, s.id, preferredRegions, limit) to null
    }

    companion object {
        /** [databaseName] without an instance: the list name, or empty when no list covers the system. */
        fun nameOf(s: SystemInfo): String = s.hashDatabase.takeIf { it.isNotEmpty() && !it.contains("no database", true) && s.id != "chip8" && s.id != "uzebox" }.orEmpty()
        const val DEFAULT_BASE = "https://raw.githubusercontent.com/libretro/libretro-database/master"
        /** libretro-database folders that hold DATs: cartridge systems are in no-intro, disc systems in redump. */
        val FOLDERS = listOf("no-intro", "redump")
    }
}
