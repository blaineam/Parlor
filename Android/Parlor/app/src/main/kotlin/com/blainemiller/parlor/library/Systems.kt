// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.library

import android.content.Context
import org.json.JSONObject
import java.io.File

/** One system from the shared `data/systems.json` (copied into the APK assets at build time). */
data class SystemInfo(
    val id: String, val name: String, val shortName: String, val accent: Long,
    val extensions: List<String>, val core: String, val status: String,
) {
    /** libretro core library for this system in this build, or null when the core is not packaged yet. */
    fun corePath(ctx: Context): String? =
        File(ctx.applicationInfo.nativeLibraryDir, "lib${core}_libretro.so").takeIf { it.exists() }?.absolutePath
}

object Systems {
    private var all: List<SystemInfo> = emptyList()
    val list: List<SystemInfo> get() = all
    fun byId(id: String): SystemInfo? = all.firstOrNull { it.id == id }

    fun load(ctx: Context) {
        if (all.isNotEmpty()) return
        val root = JSONObject(ctx.assets.open("systems.json").bufferedReader().readText())
        val arr = root.getJSONArray("systems")
        all = (0 until arr.length()).map { arr.getJSONObject(it) }.map { o ->
            val ex = o.getJSONArray("extensions")
            SystemInfo(
                o.getString("id"), o.getString("name"), o.getString("shortName"),
                o.optString("accent", "#8E7CF0").removePrefix("#").toLong(16) or 0xFF000000,
                (0 until ex.length()).map { ex.getString(it).lowercase() },
                o.getString("defaultCore"), o.optString("status", "shipping"),
            )
        }
    }

    /** Extensions claimed by more than one system (".bin", ".cue" style) never decide alone. */
    private val byExt: Map<String, List<SystemInfo>> get() =
        all.flatMap { s -> s.extensions.map { it to s } }.groupBy({ it.first }, { it.second })

    val romExtensions: Set<String> get() = byExt.keys

    /**
     * Detects the system of a ROM: header sniff first (works for renamed files), then the extension.
     * [head] is the first bytes of the (already unzipped) file, at least 0x150 when available.
     */
    fun detect(fileName: String, head: ByteArray): SystemInfo? {
        val ext = fileName.substringAfterLast('.', "").lowercase()
        sniff(ext, head)?.let { id -> byId(id)?.let { return it } }
        return byExt[ext]?.firstOrNull()
    }

    private fun sniff(ext: String, h: ByteArray): String? {
        fun at(o: Int, s: String) = h.size >= o + s.length && s.indices.all { h[o + it] == s[it].code.toByte() }
        if (at(0, "NES\u001A")) return "nes"
        if (at(0x100, "SEGA") || at(0x100, " SEGA")) return "genesis"
        if (at(0x7FF0, "TMR SEGA")) return if (ext == "gg") "gg" else "sms"
        if (at(0, "LYNX")) return "lynx"
        if (h.size > 0x65 && at(1, "ATARI7800")) return "atari7800"
        if (h.size > 0x150 && (h[0x104].toInt() and 0xFF) == 0xCE && (h[0x105].toInt() and 0xFF) == 0xED) {
            return if (ext == "gb" && (h[0x143].toInt() and 0xFF) != 0x80 && (h[0x143].toInt() and 0xFF) != 0xC0) "gb" else if (ext == "gb") "gbc" else null
        }
        if (h.size > 0xB4 && (h[0xB2].toInt() and 0xFF) == 0x96 && ext == "gba") return "gba"
        return null
    }
}
