// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.library

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import com.blainemiller.parlor.identify.GameDatabase
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.File
import java.net.URLEncoder
import java.util.UUID
import java.util.concurrent.TimeUnit

/**
 * Game covers. A picture the player picks is downscaled and stored on the device. "Find cover" asks the community libretro-thumbnails
 * project for box art by the game's name, only when the player taps it; nothing is bundled or re-hosted and nothing is sent but the
 * game's name and system (in the URL). A cover the player chose is never replaced by a lookup.
 */
class Covers(private val ctx: Context) {
    val dir = File(ctx.filesDir, "covers").also { it.mkdirs() }
    fun file(g: Game): File? = g.cover.takeIf { it.isNotEmpty() }?.let { File(dir, it) }?.takeIf { it.exists() }

    sealed interface Outcome {
        data class Fetched(val name: String) : Outcome
        data object NotAvailable : Outcome
        data object KeptCustom : Outcome
        data class Offline(val why: String) : Outcome
        data class Failed(val why: String) : Outcome
    }

    private val http = OkHttpClient.Builder().callTimeout(20, TimeUnit.SECONDS).build()

    /** The picture at [uri], scaled to at most [MAX_EDGE] on its long side and stored as a JPEG. Returns the stored file name. */
    fun fromUri(uri: Uri): String? {
        val bytes = runCatching { ctx.contentResolver.openInputStream(uri)?.use { it.readBytes() } }.getOrNull() ?: return null
        return store(bytes)
    }

    fun store(bytes: ByteArray): String? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
        val sample = Integer.highestOneBit((maxOf(bounds.outWidth, bounds.outHeight) / DECODE_EDGE).coerceAtLeast(1))
        val bmp = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, BitmapFactory.Options().apply { inSampleSize = sample }) ?: return null
        val scale = minOf(1f, MAX_EDGE.toFloat() / maxOf(bmp.width, bmp.height))
        val out = if (scale < 1f) Bitmap.createScaledBitmap(bmp, (bmp.width * scale).toInt().coerceAtLeast(1), (bmp.height * scale).toInt().coerceAtLeast(1), true) else bmp
        val name = UUID.randomUUID().toString().take(12) + ".jpg"
        File(dir, name).outputStream().use { out.compress(Bitmap.CompressFormat.JPEG, 88, it) }
        return name
    }

    fun delete(name: String) { if (name.isNotEmpty()) File(dir, name).delete() }

    /** Candidate names for the lookup: the database name first (identified games; it is the thumbnail repository's own spelling), then the file's name, then the shown title, then other regions of the same title. */
    fun names(g: Game): List<String> = (listOf(g.databaseTitle, g.file.substringBeforeLast('.'), g.title) + (if (g.databaseTitle.isNotBlank()) siblings(g) else emptyList())).filter { it.isNotBlank() }.distinct()

    /** Other regions of the identified title from the cached database list (offline only), tried after the game's own name. */
    var siblings: (Game) -> List<String> = { emptyList() }

    /** Looks the cover up (blocking: call off the main thread). Box art, then title screen, then in-game snap. */
    fun fetch(g: Game): Outcome {
        if (g.coverCustom) return Outcome.KeptCustom
        val db = lookupSystem(Systems.byId(g.systemId))
        if (db.isEmpty()) return Outcome.NotAvailable
        var errors = 0; var lastError = ""
        for (kind in KINDS) for (n in names(g)) for (u in urls(db, n, kind)) {
            try {
                http.newCall(Request.Builder().url(u).header("User-Agent", "Parlor-Android").build()).execute().use { r ->
                    errors = 0
                    if (r.code == 200) {
                        val b = r.body?.bytes() ?: return@use
                        if (isPng(b)) store(b)?.let { return Outcome.Fetched(it) }
                    }
                }
            } catch (e: Exception) { lastError = e.message ?: e.javaClass.simpleName; if (++errors >= 2) return Outcome.Offline(lastError) }
        }
        return if (lastError.isNotEmpty()) Outcome.Offline(lastError) else Outcome.NotAvailable
    }

    companion object {
        const val MAX_EDGE = 720
        /** The thumbnails repository name to look a system's covers up under, or empty when none applies: a Flash movie (a web system) or a system with no database never goes to the network. */
        fun lookupSystem(s: SystemInfo?): String = if (s == null || s.isWeb) "" else if (GameDatabase.nameOf(s).isEmpty()) "" else s.hashDatabase
        private const val DECODE_EDGE = 2048
        val KINDS = listOf("Named_Boxarts", "Named_Titles", "Named_Snaps")
        /** libretro-thumbnails file and repository names replace these characters with "_". */
        fun fileName(name: String) = name.map { if (it in "&*/:`<>?\\|\"") '_' else it }.joinToString("")
        private fun enc(s: String) = URLEncoder.encode(s, "UTF-8").replace("+", "%20")
        fun urls(system: String, game: String, kind: String): List<String> {
            if (system.isEmpty() || game.isEmpty()) return emptyList()
            val file = enc(fileName(game) + ".png"); val repo = enc(fileName(system).replace(' ', '_'))
            return listOf("https://thumbnails.libretro.com/${enc(fileName(system))}/$kind/$file",
                "https://raw.githubusercontent.com/libretro-thumbnails/$repo/master/$kind/$file")
        }
        private fun isPng(d: ByteArray) = d.size > 100 && d[0] == 0x89.toByte() && d[1] == 0x50.toByte() && d[2] == 0x4E.toByte() && d[3] == 0x47.toByte()
    }
}
