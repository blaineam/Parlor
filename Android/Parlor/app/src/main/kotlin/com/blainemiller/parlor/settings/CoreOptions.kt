// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.settings

import com.blainemiller.parlor.Native
import org.json.JSONObject
import java.io.File

/** One option a libretro core declares (v0, v1 or v2: the host normalises them, see ph_options_json). */
data class CoreOption(
    val key: String, val desc: String, val info: String, val category: String, val default: String, val value: String,
    val values: List<Pair<String, String>>, val visible: Boolean, val restart: Boolean,
) {
    fun label(v: String) = values.firstOrNull { it.first == v }?.second ?: v
}

data class CoreCatalog(val dynamic: Boolean, val categories: Map<String, String>, val options: List<CoreOption>) {
    companion object {
        fun parse(json: String?): CoreCatalog? {
            if (json.isNullOrBlank()) return null
            return try {
                val o = JSONObject(json)
                val cats = o.optJSONArray("categories")?.let { a -> (0 until a.length()).associate { a.getJSONObject(it).let { c -> c.getString("key") to c.optString("desc") } } } ?: emptyMap()
                val opts = o.optJSONArray("options")?.let { a ->
                    (0 until a.length()).map { i ->
                        val x = a.getJSONObject(i)
                        val vs = x.optJSONArray("values")?.let { v -> (0 until v.length()).map { j -> v.getJSONObject(j).let { it.getString("value") to it.optString("label", it.getString("value")).ifEmpty { it.getString("value") } } } } ?: emptyList()
                        CoreOption(x.getString("key"), x.optString("desc").ifEmpty { x.getString("key") }, x.optString("info"), x.optString("category"), x.optString("default"), x.optString("value"),
                            vs, x.optBoolean("visible", true), x.optString("apply") == "restart")
                    }
                } ?: emptyList()
                CoreCatalog(o.optBoolean("dynamic"), cats, opts)
            } catch (_: Exception) { null }
        }
    }
}

/**
 * Options Parlor manages itself or that the platform cannot run, hidden from the list (the Apple app's CoreOptionPolicy, for the cores that
 * exist on Android). Generic fragments catch a renderer or dynarec switch in a core nobody has looked at yet.
 */
object CoreOptionPolicy {
    private val keys = mapOf(
        "pcsx_rearmed" to setOf("pcsx_rearmed_bios"),
        "atari800" to setOf("atari800_rdevice", "atari800_cfg"),
    )
    private val fragments = listOf("opengl", "vulkan", "d3d", "hw_render", "dynarec", "recompiler", "_jit", "-jit", "_drc", "-drc")
    fun denied(core: String, key: String): Boolean = keys[core]?.contains(key) == true || fragments.any { key.contains(it) }
}

/**
 * The player's own option values, kept per core (every game of that core) and per game. Parlor's defaults live in the host; what is saved
 * here is only what the player changed, so it survives Parlor updating its defaults.
 */
class CoreOptionStore(private val dir: File) {
    init { dir.mkdirs() }
    private fun file(core: String) = File(dir, "$core.json")
    private fun read(core: String): JSONObject = try { JSONObject(file(core).readText()) } catch (_: Exception) { JSONObject() }
    private fun write(core: String, o: JSONObject) { val t = File(dir, "$core.tmp"); t.writeText(o.toString()); t.renameTo(file(core)) }
    private fun map(o: JSONObject?): Map<String, String> = o?.let { j -> j.keys().asSequence().associateWith { j.getString(it) } } ?: emptyMap()

    fun user(core: String): Map<String, String> = map(read(core).optJSONObject("user"))
    fun game(core: String, game: String): Map<String, String> = map(read(core).optJSONObject("games")?.optJSONObject(game))
    /** What the player wants for [game]: the core-wide values with the game's own on top. */
    fun resolved(core: String, game: String?): Map<String, String> = user(core) + (game?.let { game(core, it) } ?: emptyMap())

    fun set(core: String, game: String?, key: String, value: String) = edit(core, game) { it.put(key, value) }
    fun clear(core: String, game: String?, key: String) = edit(core, game) { it.remove(key) }
    private fun edit(core: String, game: String?, f: (JSONObject) -> Unit) {
        val o = read(core)
        if (game == null) f(o.optJSONObject("user") ?: JSONObject().also { o.put("user", it) })
        else { val g = o.optJSONObject("games") ?: JSONObject().also { o.put("games", it) }; f(g.optJSONObject(game) ?: JSONObject().also { g.put(game, it) }) }
        write(core, o)
    }
}

/** Reads a core's declared options without a game (settings) and remembers the last catalog a running game declared (cores that only declare options once a game is loaded). */
class CoreOptionProbe(private val cacheDir: File) {
    init { cacheDir.mkdirs() }
    fun save(core: String, json: String?) { if (!json.isNullOrBlank()) File(cacheDir, "$core.json").writeText(json) }
    fun cached(core: String): CoreCatalog? = CoreCatalog.parse(File(cacheDir, "$core.json").takeIf { it.exists() }?.readText())

    /** Opens the core just to read what it declares. Only call with no game running (cores are process-global). */
    @Synchronized fun probe(core: String, corePath: String, systemDir: File, saveDir: File, values: Map<String, String>): CoreCatalog? {
        val h = Native.open(corePath, systemDir.absolutePath, saveDir.absolutePath)
        if (h == 0L) return cached(core)
        try {
            for ((k, v) in values) Native.setOption(h, k, v)
            val j = Native.optionsJson(h)
            val c = CoreCatalog.parse(j)
            if (c != null && c.options.isNotEmpty()) { save(core, j); return c }
        } finally { Native.close(h) }
        return cached(core)
    }
}
