// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.cheats

import com.blainemiller.parlor.Native
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.net.URLEncoder
import java.util.UUID
import java.util.concurrent.TimeUnit

/** How a cheat is being applied right now: the core's own cheat support, a direct memory poke, or not at all. */
enum class CheatMode(val raw: Int) { NONE(0), CORE(1), POKE(2); companion object { fun of(i: Int) = entries.firstOrNull { it.raw == i } ?: NONE } }

data class Cheat(val id: String = UUID.randomUUID().toString(), val desc: String, val code: String, val enabled: Boolean = false, val source: String = "custom")

/** The systems the Rust cheat engine understands, and the libretro-database folder each one's community codes live in (same as the Apple app). */
object CheatSystems {
    private val folders = mapOf(
        "nes" to "Nintendo - Nintendo Entertainment System", "snes" to "Nintendo - Super Nintendo Entertainment System",
        "gb" to "Nintendo - Game Boy", "gbc" to "Nintendo - Game Boy Color", "gba" to "Nintendo - Game Boy Advance",
        "genesis" to "Sega - Mega Drive - Genesis", "psx" to "Sony - PlayStation", "n64" to "Nintendo - Nintendo 64",
    )
    /** The host's id for [systemId], or null when cheats are not available for it. */
    fun hostId(systemId: String): String? = systemId.takeIf { it in folders }
    fun folder(systemId: String): String? = folders[systemId]
}

/** One game's cheat list, stored as JSON in files/cheats/<game id>.json. */
class CheatStore(dir: File, gameId: String) {
    private val file = File(dir.also { it.mkdirs() }, gameId.replace(Regex("[^A-Za-z0-9._-]"), "_") + ".json")
    var cheats: List<Cheat> = emptyList(); private set
    var attribution: String? = null; private set

    init {
        runCatching {
            val o = JSONObject(file.readText())
            attribution = o.optString("attribution", "").ifEmpty { null }
            val a = o.optJSONArray("cheats") ?: JSONArray()
            cheats = (0 until a.length()).map { a.getJSONObject(it) }.map {
                Cheat(it.optString("id").ifEmpty { UUID.randomUUID().toString() }, it.optString("desc"), it.optString("code"), it.optBoolean("enabled"), it.optString("source", "custom"))
            }.filter { it.code.isNotBlank() }
        }
    }

    private fun save() {
        val a = JSONArray(); cheats.forEach { a.put(JSONObject().put("id", it.id).put("desc", it.desc).put("code", it.code).put("enabled", it.enabled).put("source", it.source)) }
        val tmp = File(file.path + ".tmp"); tmp.writeText(JSONObject().put("cheats", a).put("attribution", attribution ?: JSONObject.NULL).toString()); tmp.renameTo(file)
    }
    fun upsert(c: Cheat) { cheats = if (cheats.any { it.id == c.id }) cheats.map { if (it.id == c.id) c else it } else cheats + c; save() }
    fun remove(id: String) { cheats = cheats.filter { it.id != id }; save() }
    fun setEnabled(id: String, on: Boolean) { cheats = cheats.map { if (it.id == id) it.copy(enabled = on) else it }; save() }

    /** Merges downloaded codes (skipping any already present) and notes where they came from. Returns how many were added. */
    fun addDownloaded(found: List<Cheat>, from: String): Int {
        val have = cheats.map { it.code.uppercase() }.toSet()
        val fresh = found.filter { it.code.uppercase() !in have }
        cheats = cheats + fresh; attribution = from; save(); return fresh.size
    }
}

data class Analysis(val valid: Boolean, val format: String, val error: String)

/** Thin Kotlin face of the Rust cheat tools. */
object CheatCodec {
    fun analyze(systemId: String, code: String, h: Long = 0L): Analysis {
        val sys = CheatSystems.hostId(systemId) ?: return Analysis(false, "Unknown", "")
        val j = runCatching { JSONObject(Native.cheatAnalyze(h, sys, code) ?: "") }.getOrNull() ?: return Analysis(false, "Unknown", "")
        return Analysis(j.optBoolean("valid"), j.optString("format", "Unknown"), j.optString("error"))
    }

    fun parseCht(text: String): List<Cheat> {
        val a = runCatching { JSONArray(Native.chtParse(text) ?: "[]") }.getOrNull() ?: return emptyList()
        return (0 until a.length()).map { a.getJSONObject(it) }.map { Cheat(desc = it.optString("desc"), code = it.optString("code"), enabled = false, source = "database") }.filter { it.code.isNotBlank() }
    }

    /** Replaces the active cheats on the running core; returns how each enabled cheat was applied. */
    fun apply(h: Long, systemId: String, list: List<Cheat>): Map<String, CheatMode> {
        val sys = CheatSystems.hostId(systemId) ?: return emptyMap()
        Native.cheatClear(h)
        val out = HashMap<String, CheatMode>()
        list.forEachIndexed { i, c -> if (c.enabled) out[c.id] = CheatMode.of(Native.cheatSet(h, i, 1, sys, c.code)) }
        return out
    }
}

/** Community codes from libretro-database (CC BY-SA 4.0). Only fetched when the player asks, per game; never bundled. */
object CheatDatabase {
    const val LICENSE = "libretro-database cheats, CC BY-SA 4.0"
    private const val RAW = "https://raw.githubusercontent.com/libretro/libretro-database/master/cht"
    private const val API = "https://api.github.com/repos/libretro/libretro-database/git/trees/master:cht%2F"
    class Failure(val kind: Kind) : Exception(kind.name) { enum class Kind { OFFLINE, NOT_FOUND, UNSUPPORTED } }
    data class File(val name: String, val folder: String) { val title get() = name.removeSuffix(".cht") }

    private val http by lazy { OkHttpClient.Builder().callTimeout(15, TimeUnit.SECONDS).build() }
    private fun enc(s: String) = URLEncoder.encode(s, "UTF-8").replace("+", "%20")

    private fun get(url: String): Pair<ByteArray, Int> = try {
        http.newCall(Request.Builder().url(url).header("User-Agent", "Parlor (cheat download, user-initiated)").build()).execute().use { it.body?.bytes()!! to it.code }
    } catch (e: Exception) { throw Failure(Failure.Kind.OFFLINE) }

    /** Candidate files for a game: the exact name first, then close matches. Blocking: call off the main thread. */
    fun find(title: String, systemId: String): List<File> {
        val folder = CheatSystems.folder(systemId) ?: throw Failure(Failure.Kind.UNSUPPORTED)
        if (get("$RAW/${enc(folder)}/${enc(title)}.cht").second == 200) return listOf(File("$title.cht", folder))
        val (d, status) = get(API + enc(folder))
        if (status != 200) throw Failure(Failure.Kind.NOT_FOUND)
        val tree = runCatching { JSONObject(String(d)).getJSONArray("tree") }.getOrNull() ?: throw Failure(Failure.Kind.NOT_FOUND)
        val all = (0 until tree.length()).map { tree.getJSONObject(it).optString("path") }.filter { it.endsWith(".cht") }
        val want = tokens(title).toSet()
        val scored = all.map { f -> val have = tokens(f.removeSuffix(".cht")).toSet(); f to (if (want.isEmpty()) 0.0 else want.intersect(have).size.toDouble() / want.union(have).size) }
            .filter { it.second >= 0.5 }.sortedByDescending { it.second }.take(8)
        if (scored.isEmpty()) throw Failure(Failure.Kind.NOT_FOUND)
        return scored.map { File(it.first, folder) }
    }

    /** "Super Mario Land (World) (Rev 1)" -> [super, mario, land] */
    internal fun tokens(s: String): List<String> = s.substringBefore("(").lowercase().split(Regex("[^\\p{L}\\p{N}]+")).filter { it.isNotEmpty() }

    fun download(f: File): List<Cheat> {
        val (d, status) = get("$RAW/${enc(f.folder)}/${enc(f.name)}")
        if (status != 200) throw Failure(Failure.Kind.NOT_FOUND)
        val parsed = CheatCodec.parseCht(String(d, Charsets.UTF_8))
        if (parsed.isEmpty()) throw Failure(Failure.Kind.NOT_FOUND)
        return parsed
    }
}
