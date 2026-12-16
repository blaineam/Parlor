// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.flash

import org.json.JSONObject
import java.io.File
import java.util.zip.CRC32

/**
 * A movie's saved data. Flash keeps Local Shared Objects; Ruffle stores them in the page's `localStorage`, which the page reports
 * as one JSON object of key to value. The app keeps that object in one file per game, in app-private storage, and hands it
 * back before the movie loads. The web view's own storage is cleared around every session so games never see each other's.
 */
object FlashSaves {
    const val FOLDER = "flash-saves"
    /** A save bigger than this is refused (a movie that fills storage must not fill the phone). */
    const val MAX_BYTES = 8 * 1024 * 1024

    /** The file name for a game id. Plain ids are kept; anything else is reduced to safe characters plus a checksum so two odd ids never share a file. */
    fun fileName(gameId: String): String {
        val plain = Regex("^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$")
        if (plain.matches(gameId) && ".." !in gameId) return "$gameId.json"
        val safe = gameId.map { if (it.isLetterOrDigit() && it.code < 128) it else '_' }.joinToString("").trim('_', '.').take(40).ifEmpty { "game" }
        val crc = CRC32().also { it.update(gameId.toByteArray(Charsets.UTF_8)) }.value
        return "$safe-${"%08x".format(crc)}.json"
    }

    fun fileFor(filesDir: File, gameId: String) = File(File(filesDir, FOLDER), fileName(gameId))

    /** The page's report as a clean JSON object text, or null when it is not an object of strings or is too large. */
    fun validate(text: String?): String? {
        if (text == null || text.length > MAX_BYTES) return null
        val o = try { JSONObject(text) } catch (_: Exception) { return null }
        val clean = JSONObject()
        for (k in o.keys()) {
            val v = o.opt(k)
            if (v !is String) return null
            clean.put(k, v)
        }
        val out = clean.toString()
        return if (out.length > MAX_BYTES) null else out
    }

    fun read(filesDir: File, gameId: String): JSONObject {
        val f = fileFor(filesDir, gameId)
        return runCatching { JSONObject(validate(f.readText()) ?: "{}") }.getOrDefault(JSONObject())
    }

    fun write(filesDir: File, gameId: String, json: String): Boolean {
        val clean = validate(json) ?: return false
        val f = fileFor(filesDir, gameId)
        f.parentFile?.mkdirs()
        val tmp = File(f.path + ".tmp")
        return runCatching { tmp.writeText(clean); tmp.renameTo(f) }.getOrDefault(false)
    }

    fun delete(filesDir: File, gameId: String) { fileFor(filesDir, gameId).delete() }
}
