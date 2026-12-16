// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.romm

import org.json.JSONArray
import org.json.JSONObject
import java.util.Calendar
import java.util.TimeZone

// Decoded shapes of the RomM API (docs/ROMM.md lists the endpoints, read from RomM's own source). Decoding is lenient: only the id is
// required, so a newer or older server never breaks the list.

data class RommToken(val accessToken: String, val refreshToken: String?, val expiresSeconds: Int)

data class RommPlatform(val id: Int, val slug: String, val name: String, val customName: String?, val romCount: Int, val missingFromFs: Boolean) {
    val displayName: String get() = customName?.takeIf { it.isNotBlank() } ?: name
}

data class RommFile(val id: Int, val fileName: String, val sizeBytes: Long, val missingFromFs: Boolean)

data class RommRom(
    val id: Int, val name: String?, val fsName: String, val fsNameNoExt: String, val fsSizeBytes: Long,
    val platformId: Int, val platformSlug: String, val platformDisplayName: String, val summary: String,
    val pathCoverSmall: String, val pathCoverLarge: String, val regions: List<String>,
    val genres: List<String>, val companies: List<String>, val firstReleaseDate: Long?,
    val files: List<RommFile>, val hasFileOnDisk: Boolean, val isPhysical: Boolean, val isMetadataOnly: Boolean, val missingFromFs: Boolean,
) {
    /** Nothing to download: a physical-only entry, a metadata-only entry, or a file the server lost. */
    val isDownloadable: Boolean get() = hasFileOnDisk && !isPhysical && !isMetadataOnly && !missingFromFs
    val title: String get() = name?.trim()?.takeIf { it.isNotEmpty() } ?: fsNameNoExt.ifEmpty { fsName }
    /** RomM streams a zip when the game has more than one file (or a folder of files); one file is served as it is. */
    val downloadsAsZip: Boolean get() = files.count { !it.missingFromFs } > 1
    val sizeBytes: Long get() = files.filter { !it.missingFromFs }.sumOf { it.sizeBytes }.takeIf { it > 0 } ?: fsSizeBytes
    /** The `{file_name}` path segment of `/api/roms/{id}/content/{file_name}`. */
    val contentPathName: String get() = if (downloadsAsZip) fsNameNoExt.ifEmpty { fsName } else fsName
    /** The file name Parlor saves the download under: one clean path component, never a path from the server. */
    val downloadFileName: String get() = safeName((if (downloadsAsZip) contentPathName + ".zip" else fsName).ifEmpty { "romm-$id" })
    /** The library link kept on the downloaded game, so a second tap finds it again instead of downloading twice. */
    fun libraryKey(serverTag: String) = "romm:$serverTag:$id"
    /** Year of first release, from seconds or (when the number is too big to be seconds) milliseconds. */
    val releaseYear: Int? get() {
        var t = firstReleaseDate ?: return null
        if (t == 0L) return null
        if (kotlin.math.abs(t) > 100_000_000_000L) t /= 1000
        val y = Calendar.getInstance(TimeZone.getTimeZone("UTC")).apply { timeInMillis = t * 1000 }.get(Calendar.YEAR)
        return y.takeIf { it in 1950..2100 }
    }
}

data class RommPage(val items: List<RommRom>, val total: Int?, val limit: Int, val offset: Int)

fun safeName(s: String): String {
    var t = s.replace('/', '-').replace('\\', '-').replace(':', '-')
    t = t.filter { !it.isISOControl() }.trim('.', ' ')
    return t.ifEmpty { "download" }.take(180)
}

/** A short stable id for a server address (FNV-1a, 8 hex). */
fun serverTag(address: String): String {
    var h = 2166136261L
    for (b in address.lowercase().toByteArray(Charsets.UTF_8)) { h = (h xor (b.toLong() and 0xFF)) * 16777619L and 0xFFFFFFFFL }
    return "%08x".format(h)
}

object RommJson {
    fun token(text: String): RommToken? = runCatching {
        val o = JSONObject(text)
        RommToken(o.getString("access_token"), o.optString("refresh_token").takeIf { it.isNotEmpty() }, o.optInt("expires", 900))
    }.getOrNull()

    /** `GET /api/heartbeat`: the server version, or null when the answer is not RomM's. */
    fun version(text: String): String? = runCatching { JSONObject(text).getJSONObject("SYSTEM").getString("VERSION") }.getOrNull()

    fun platforms(text: String): List<RommPlatform>? = runCatching {
        val a = JSONArray(text)
        (0 until a.length()).map { a.getJSONObject(it) }.map { o ->
            RommPlatform(o.getInt("id"), o.optString("slug"), o.optString("name").ifEmpty { o.optString("slug") },
                o.optString("custom_name").takeIf { it.isNotEmpty() && !o.isNull("custom_name") }, o.optInt("rom_count"), o.optBoolean("missing_from_fs"))
        }
    }.getOrNull()

    fun page(text: String): RommPage? = runCatching {
        val o = JSONObject(text); val a = o.getJSONArray("items")
        val items = (0 until a.length()).map { rom(a.getJSONObject(it)) }
        RommPage(items, if (o.has("total") && !o.isNull("total")) o.getInt("total") else null, o.optInt("limit", items.size), o.optInt("offset"))
    }.getOrNull()

    private fun strings(a: JSONArray?): List<String> = if (a == null) emptyList() else (0 until a.length()).mapNotNull { a.optString(it).takeIf { s -> s.isNotEmpty() } }
    private fun str(o: JSONObject, k: String) = if (o.isNull(k)) "" else o.optString(k)

    fun rom(o: JSONObject): RommRom {
        val m = o.optJSONObject("metadatum")
        val files = o.optJSONArray("files")?.let { a -> (0 until a.length()).mapNotNull { a.optJSONObject(it) }.map { f ->
            RommFile(f.getInt("id"), str(f, "file_name"), f.optLong("file_size_bytes"), f.optBoolean("missing_from_fs")) } } ?: emptyList()
        return RommRom(
            o.getInt("id"), if (o.isNull("name")) null else o.optString("name"), str(o, "fs_name"), str(o, "fs_name_no_ext"), o.optLong("fs_size_bytes"),
            o.optInt("platform_id"), str(o, "platform_slug"), str(o, "platform_display_name"), str(o, "summary"),
            str(o, "path_cover_small"), str(o, "path_cover_large"), strings(o.optJSONArray("regions")),
            strings(m?.optJSONArray("genres")), strings(m?.optJSONArray("companies")),
            if (m == null || m.isNull("first_release_date")) null else m.optLong("first_release_date"),
            files, o.optBoolean("has_file_on_disk", true), o.optBoolean("is_physical"), o.optBoolean("is_metadata_only"), o.optBoolean("missing_from_fs"),
        )
    }
}

/** RomM platform slug -> Parlor system id, from the shared `data/romm-platforms.json`. A platform not in it is hidden: Parlor cannot run it. */
class RommPlatformMap(private val table: Map<String, String>) {
    fun systemId(slug: String): String? = table[slug.lowercase()]
    /** The platforms the library shows: runnable ones, with games, in name order. */
    fun runnable(all: List<RommPlatform>): List<RommPlatform> =
        all.filter { systemId(it.slug) != null && !it.missingFromFs && it.romCount > 0 }.sortedBy { it.displayName.lowercase() }

    companion object {
        fun parse(json: String): RommPlatformMap {
            val s = JSONObject(json).getJSONObject("slugs")
            return RommPlatformMap(s.keys().asSequence().associateWith { s.getString(it) })
        }
    }
}

/** Request building for the list endpoints: one place so the query is tested. */
object RommQuery {
    const val PAGE_SIZE = 100
    val SCOPES = listOf("me.read", "roms.read", "platforms.read")

    /** `group_by_meta_id` shows one entry per game; the index sidecars are off (they list every matching id and cost the server); `with_files` is on so multi-file games are known. */
    fun roms(platformId: Int?, search: String, offset: Int, firstPage: Boolean, limit: Int = PAGE_SIZE): List<Pair<String, String>> = buildList {
        if (platformId != null) add("platform_ids" to platformId.toString())
        search.trim().takeIf { it.isNotEmpty() }?.let { add("search_term" to it) }
        add("order_by" to "name"); add("order_dir" to "asc"); add("group_by_meta_id" to "true"); add("with_files" to "true")
        add("with_char_index" to "false"); add("with_rom_id_index" to "false"); add("with_provider_metadata" to "false")
        add("with_total" to firstPage.toString()); add("limit" to limit.toString()); add("offset" to offset.toString())
    }
}
