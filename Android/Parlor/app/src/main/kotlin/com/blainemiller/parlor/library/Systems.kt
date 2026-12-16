// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.library

import android.content.Context
import org.json.JSONObject
import java.io.File

/** One system from the shared `data/systems.json` (copied into the APK assets at build time). */
data class SystemInfo(
    val id: String, val name: String, val shortName: String, val accent: Long,
    val extensions: List<String>, val core: String, val status: String,
    /** BIOS file names the core can use (all optional or none; docs/CORE-QA-ANDROID.md "BIOS policy"). */
    val biosFiles: List<String> = emptyList(), val biosKind: String = "none", val biosNote: String = "",
    val summary: String = "",
    /** libretro-thumbnails / libretro-database system name (`hashDatabase`), used for the cover lookup. */
    val hashDatabase: String = "",
    /** True for a web runtime (Ruffle for Flash): played in a web view from files bundled in the app, not by a libretro core. */
    val isWeb: Boolean = false,
) {
    val experimental get() = status == "experimental"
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
        // Cores that are a web runtime (Ruffle for Flash) are played in a sealed web view (flash/FlashActivity), not by a libretro core.
        val cores = root.optJSONArray("cores")
        val webCores = (0 until (cores?.length() ?: 0)).map { cores!!.getJSONObject(it) }
            .filter { it.optString("runtime") == "web" }.map { it.getString("id") }.toSet()
        val arcade = SystemInfo("parlor", "Parlor Arcade", "Arcade", 0xFF8E7CF0, emptyList(), "", "shipping",
            summary = "Parlor's own games, built in. No files to add.")
        all = (0 until arr.length()).map { arr.getJSONObject(it) }.map { o ->
            val ex = o.getJSONArray("extensions")
            val bios = o.optJSONObject("bios"); val bf = bios?.optJSONArray("files")
            SystemInfo(
                o.getString("id"), o.getString("name"), o.getString("shortName"),
                o.optString("accent", "#8E7CF0").removePrefix("#").toLong(16) or 0xFF000000,
                (0 until ex.length()).map { ex.getString(it).lowercase() },
                o.getString("defaultCore"), o.optString("status", "shipping"),
                if (bf == null) emptyList() else (0 until bf.length()).map { bf.getString(it) }, bios?.optString("kind", "none") ?: "none", bios?.optString("note", "") ?: "",
                o.optString("summary", ""), o.optString("hashDatabase", ""), o.getString("defaultCore") in webCores,
            )
        } + arcade
    }

    /** Extensions claimed by more than one system (".bin", ".cue" style) never decide alone. */
    private val byExt: Map<String, List<SystemInfo>> get() =
        all.flatMap { s -> s.extensions.map { it to s } }.groupBy({ it.first }, { it.second })

    val romExtensions: Set<String> get() = byExt.keys

    /** The system that wants a BIOS file of this name (case-insensitive), or null. A BIOS is never a game. */
    fun biosOwner(fileName: String): SystemInfo? = all.firstOrNull { s -> s.biosFiles.any { it.equals(fileName, ignoreCase = true) } }

    /**
     * Detects the system of a ROM: header sniff first (works for renamed files), then the extension.
     * [head] is the first bytes of the (already unzipped) file, at least 0x150 when available.
     */
    fun detect(fileName: String, head: ByteArray): SystemInfo? {
        val ext = fileName.substringAfterLast('.', "").lowercase()
        // A .swf is a Flash movie only when its first bytes say so; the extension alone never decides.
        if (ext == "swf") return if (com.blainemiller.parlor.flash.FlashSwf.isMovie(head)) byId("flash") else null
        sniff(ext, head)?.let { id -> byId(id)?.let { return it } }
        return byExt[ext]?.firstOrNull()
    }

    private fun sniff(ext: String, h: ByteArray): String? {
        fun at(o: Int, s: String) = h.size >= o + s.length && s.indices.all { h[o + it] == s[it].code.toByte() }
        if (at(0, "NES\u001A")) return "nes"
        if (at(0x100, "SEGA") || at(0x100, " SEGA")) return "genesis"
        if (at(0x7FF0, "TMR SEGA")) return if (ext == "gg") "gg" else "sms"
        if (at(0, "LYNX")) return "lynx"
        if (at(0, "UZEBOX")) return "uzebox"
        if (h.size > 0x65 && at(1, "ATARI7800")) return "atari7800"
        if (h.size > 0x150 && (h[0x104].toInt() and 0xFF) == 0xCE && (h[0x105].toInt() and 0xFF) == 0xED) {
            return if (ext == "gb" && (h[0x143].toInt() and 0xFF) != 0x80 && (h[0x143].toInt() and 0xFF) != 0xC0) "gb" else if (ext == "gb") "gbc" else null
        }
        if (h.size > 0xB4 && (h[0xB2].toInt() and 0xFF) == 0x96 && ext == "gba") return "gba"
        if (at(0x09, "COPYRIGHT BY SNK") || at(0x09, " LICENSED BY SNK")) return "ngpc"
        return null
    }
}
