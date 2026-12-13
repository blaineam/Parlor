// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.identify

import com.blainemiller.parlor.library.Game
import com.blainemiller.parlor.library.LibraryStore
import com.blainemiller.parlor.library.SystemInfo
import com.blainemiller.parlor.library.Systems
import java.io.File

/** What identifies a game's content: hashes of the clean dump, a disc serial, and the file name. */
data class Fingerprint(val digests: List<RomHasher.Digest> = emptyList(), val serial: String? = null, val fileName: String = "")

/**
 * Puts a database identity on a game: one code path for the automatic matcher (imports, the editor's Identify) and for the player's own pick, so
 * both leave the same fields behind. Matches by the content hashes of the clean dump first, then the disc serial, then the file name.
 */
class Identifier(private val db: GameDatabase, private val store: LibraryStore) {
    sealed interface Outcome {
        data class Matched(val method: DatIndex.Method, val name: String) : Outcome
        data object NotInDatabase : Outcome
        data class Unavailable(val why: GameDatabase.Failure) : Outcome
        data object FileUnreadable : Outcome
        data object Bundled : Outcome
        data object UserChosen : Outcome
        data object UnknownSystem : Outcome
    }

    /** The fingerprint of a game in the library: cartridges are re-hashed from the stored file (headers and byte-order variants honoured); discs reuse the stored CRC plus the disc serial and name. */
    fun fingerprint(g: Game): Fingerprint? {
        val f = store.path(g); if (!f.exists()) return null
        return fingerprint(g.systemId, f, isDisc(g), g.crc32, g.file)
    }

    private fun isDisc(g: Game) = g.discs.size > 1 || g.file.substringAfterLast('.').lowercase() in DISC_EXT

    /** The disc image behind a cue sheet or playlist (the first file it names), or the file itself. */
    private fun image(entry: File): File {
        val dir = entry.parentFile
        val named = when (entry.extension.lowercase()) {
            "cue" -> Regex("""(?im)^\s*FILE\s+(?:"([^"]+)"|(\S+))""").find(runCatching { entry.readText(Charsets.ISO_8859_1) }.getOrDefault(""))?.let { it.groupValues[1].ifEmpty { it.groupValues[2] } }
            "m3u" -> runCatching { entry.readLines().map { it.trim() }.firstOrNull { it.isNotEmpty() && !it.startsWith("#") } }.getOrNull()
            else -> null
        }
        return named?.let { File(dir, it.substringAfterLast('/').substringAfterLast('\\')) }?.takeIf { it.exists() } ?: entry
    }

    fun fingerprint(systemId: String, entry: File, disc: Boolean, storedCrc: String, fileName: String): Fingerprint? {
        if (!disc) { val d = RomHasher.digests(systemId, entry); return if (d.isNullOrEmpty()) null else Fingerprint(d, null, fileName) }
        val img = image(entry)
        val hex = storedCrc.take(8)
        val chd = img.extension.equals("chd", true)
        val hashes = if (!chd && hex.length == 8 && hex.all { it.isLetterOrDigit() && it.lowercaseChar() in "0123456789abcdef" }) listOf(RomHasher.Digest(hex.uppercase(), "")) else emptyList()
        val serial = if (systemId == "psx" && !chd) DiscSerial.playStationSerial(img) else null
        return Fingerprint(hashes, serial, fileName)
    }

    /**
     * Fills a game's details from the database. Safe offline when [download] is false (cached lists only). The game in the library is updated on a
     * match; says why it stayed unidentified otherwise. Blocking: call off the main thread.
     */
    fun identify(g: Game, download: Boolean, given: Fingerprint? = null): Outcome {
        val system = Systems.byId(g.systemId) ?: return Outcome.UnknownSystem
        if (g.starter) return Outcome.Bundled
        if (g.identityPinned) return Outcome.UserChosen
        val fp = given ?: fingerprint(g) ?: return Outcome.FileUnreadable
        return when (val r = db.lookup(GameDatabase.Query(fp.digests, listOf(g.crc32), fp.serial, fp.fileName), system, download)) {
            is GameDatabase.Lookup.Unavailable -> Outcome.Unavailable(r.why)
            GameDatabase.Lookup.NoMatch -> Outcome.NotInDatabase
            is GameDatabase.Lookup.Found -> { store.update(g.id) { apply(r.match.entry, it, pin = false, keepManualTitle = true) }; Outcome.Matched(r.match.method, r.match.entry.name) }
        }
    }

    companion object {
        private val DISC_EXT = setOf("cue", "m3u", "chd", "iso", "img", "pbp")

        /** Sets title, database name, region and year from [e]; the file name is never touched. [pin]: the player chose this, so automatic identification never changes it again. */
        fun apply(e: DatEntry, g: Game, pin: Boolean, keepManualTitle: Boolean = false): Game {
            val keep = keepManualTitle && g.titleCustom
            return g.copy(
                title = if (keep) g.title else TitleCleaner.displayTitle(e.name), titleCustom = if (keep) g.titleCustom else false,
                databaseTitle = e.name, region = e.regionLabel, year = e.year ?: g.year, identified = true, identityPinned = pin || g.identityPinned,
            )
        }

        /** "Not in the list": the title stays as the player has it, the game stays unidentified and automatic identification stops trying. */
        fun markNotListed(g: Game) = g.copy(identified = false, databaseTitle = "", identityPinned = true)

        /** Lets automatic identification look at the game again. */
        fun releasePin(g: Game) = g.copy(identityPinned = false)
    }
}
