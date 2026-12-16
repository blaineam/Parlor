// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.library

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

data class Game(
    val id: String, val title: String, val systemId: String, val file: String,
    val crc32: String, val addedAt: Long, val lastPlayed: Long = 0, val starter: Boolean = false,
    /** Alternate files (multi-disc sets), the first is the entry point. */
    val discs: List<String> = emptyList(),
    val favorite: Boolean = false,
    /** Cover picture in files/covers/ (empty = none: the system's own media is drawn). A cover the player chose is never replaced by a lookup. */
    val cover: String = "", val coverCustom: Boolean = false,
    /** The title was edited by the player, so nothing renames it again. */
    val titleCustom: Boolean = false,
    /** The database's name for the game (a No-Intro / Redump name, "Sonic The Hedgehog (USA, Europe)"), the region and the year it names; empty when unidentified. */
    val databaseTitle: String = "", val region: String = "", val year: Int = 0, val identified: Boolean = false,
    /** The player chose this identity (or "not in the list"), so automatic identification never changes it again. */
    val identityPinned: Boolean = false,
    /** Where the game came from when it is a copy of a game on the player's own server (`romm:<server>:<id>`); empty for files the player added. */
    val source: String = "",
)

/** Library index: one JSON file in app-private storage; game files live under files/games/<id>/. */
class LibraryStore(private val ctx: Context) {
    private val index = File(ctx.filesDir, "library.json")
    val gamesDir = File(ctx.filesDir, "games").also { it.mkdirs() }
    private var items = mutableListOf<Game>()

    init { load() }

    @Synchronized fun all(): List<Game> = items.toList()
    @Synchronized fun byId(id: String) = items.firstOrNull { it.id == id }
    fun path(g: Game) = File(File(gamesDir, g.id), g.file)

    @Synchronized fun add(g: Game) { items.add(g); save() }
    @Synchronized fun touch(id: String) { items = items.map { if (it.id == id) it.copy(lastPlayed = System.currentTimeMillis()) else it }.toMutableList(); save() }
    @Synchronized fun remove(id: String) {
        items.firstOrNull { it.id == id }?.takeIf { it.cover.isNotEmpty() }?.let { File(File(ctx.filesDir, "covers"), it.cover).delete() }
        items.removeAll { it.id == id }; File(gamesDir, id).deleteRecursively(); com.blainemiller.parlor.flash.FlashSaves.delete(ctx.filesDir, id); save()
    }
    /** Changes one game (favorite, title, cover) and saves. */
    @Synchronized fun update(id: String, f: (Game) -> Game) { items = items.map { if (it.id == id) f(it) else it }.toMutableList(); save() }
    @Synchronized fun hasCrc(crc: String, systemId: String) = items.any { it.crc32 == crc && it.systemId == systemId }

    private fun load() {
        items = runCatching {
            val a = JSONArray(index.readText())
            (0 until a.length()).map { a.getJSONObject(it) }.map { o ->
                Game(o.getString("id"), o.getString("title"), o.getString("system"), o.getString("file"), o.optString("crc32"),
                    o.optLong("added"), o.optLong("played"), o.optBoolean("starter"),
                    o.optJSONArray("discs")?.let { d -> (0 until d.length()).map { d.getString(it) } } ?: emptyList(),
                    o.optBoolean("favorite"), o.optString("cover"), o.optBoolean("coverCustom"), o.optBoolean("titleCustom"),
                    o.optString("dbTitle"), o.optString("region"), o.optInt("year"), o.optBoolean("identified"), o.optBoolean("identityPinned"), o.optString("source"))
            }.toMutableList()
        }.getOrDefault(mutableListOf())
    }

    private fun save() {
        val a = JSONArray()
        for (g in items) a.put(JSONObject().put("id", g.id).put("title", g.title).put("system", g.systemId).put("file", g.file)
            .put("crc32", g.crc32).put("added", g.addedAt).put("played", g.lastPlayed).put("starter", g.starter).put("discs", JSONArray(g.discs))
            .put("favorite", g.favorite).put("cover", g.cover).put("coverCustom", g.coverCustom).put("titleCustom", g.titleCustom)
            .put("dbTitle", g.databaseTitle).put("region", g.region).put("year", g.year).put("identified", g.identified).put("identityPinned", g.identityPinned).put("source", g.source))
        val tmp = File(index.path + ".tmp"); tmp.writeText(a.toString()); tmp.renameTo(index)
    }

    /** Seeds the freely licensed starter pack from assets/starter/ once (re-run adds only missing entries). */
    fun seedStarter() {
        val cat = runCatching { JSONArray(ctx.assets.open("starter/starter.json").bufferedReader().readText()) }.getOrNull() ?: return
        for (i in 0 until cat.length()) {
            val o = cat.getJSONObject(i)
            val id = "starter-" + o.getString("id")
            if (byId(id) != null) continue
            if (o.getString("system") == "parlor") {   // Parlor Arcade: a built-in core, no file; `file` names the core
                add(Game(id, o.getString("title"), "parlor", o.getString("core"), "", System.currentTimeMillis(), starter = true)); continue
            }
            val file = o.getString("file")
            val dir = File(gamesDir, id).also { it.mkdirs() }
            val dst = File(dir, file)
            ctx.assets.open("starter/$file").use { s -> dst.outputStream().use { s.copyTo(it) } }
            add(Game(id, o.getString("title"), o.getString("system"), file, Crc.of(dst), System.currentTimeMillis(), starter = true))
        }
    }
}

object Crc {
    fun of(f: File): String {
        val c = java.util.zip.CRC32(); val buf = ByteArray(1 shl 20)
        f.inputStream().use { s -> while (true) { val n = s.read(buf); if (n < 0) break; c.update(buf, 0, n) } }
        return "%08X".format(c.value)
    }
}

/** Title shown for a file with no database match: file name without extension and region tags. */
fun cleanTitle(file: String): String {
    var s = file.substringBeforeLast('.').replace('_', ' ')
    while (true) { val n = s.replace(Regex("\\s*[(\\[][^)\\]]*[)\\]]\\s*$"), ""); if (n == s) break; s = n }
    s = s.replace(Regex("^(.+?), (The|A|An)(:|$)"), "$2 $1$3")
    return s.trim().ifEmpty { file }
}
