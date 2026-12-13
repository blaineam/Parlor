// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.identify

import java.text.Normalizer

/** One game in a libretro-database DAT (No-Intro for cartridges, Redump for discs; CC-BY-SA-4.0). Port of the Apple app's `DatEntry`. */
data class DatEntry(
    val name: String, val region: String = "", val crc: String = "", val sha1: String = "", val serial: String = "", val size: Long = 0,
) {
    /** Release year when the name says so ("(1994)", "(1994-05-01)"). */
    val year: Int? get() = YEAR.find(name)?.value?.substring(1, 5)?.toIntOrNull()

    /** "USA, Europe" from the DAT's region field, or from the region tags in the name, in the order the name wrote them. */
    val regionLabel: String get() {
        if (region.isNotEmpty()) return region
        val out = ArrayList<String>()
        for (m in PAREN.findAll(name)) for (part in m.groupValues[1].split(',')) {
            val k = part.trim()
            if (k.lowercase() in KNOWN_REGIONS && k !in out) out += k
        }
        return out.joinToString(", ")
    }

    private companion object {
        val YEAR = Regex("""\((19|20)\d{2}(-\d{2}(-\d{2})?)?\)""")
        val PAREN = Regex("""\(([^)]*)\)""")
        val KNOWN_REGIONS = setOf("usa", "europe", "japan", "world", "asia", "australia", "brazil", "canada", "china", "france", "germany", "italy", "korea", "netherlands", "russia", "spain", "sweden", "taiwan", "uk")
    }
}

/**
 * Parser for the clrmamepro-style DATs in libretro-database. A `rom ( ... )` entry may be wrapped over several lines (the SHA-1 often sits on
 * the next line) and file names contain parentheses, so entries are collected until the brackets outside quotes balance.
 */
object DatParser {
    private val QUOTED = Regex(""""[^"]*"""")
    private val NAME_FIELD = Regex("""name "[^"]*"""")
    private val CRC = Regex("""\bcrc [0-9A-Fa-f]{1,8}\b""")
    private val SHA1 = Regex("""\bsha1 [0-9A-Fa-f]{40}\b""")
    private val SIZE = Regex("""\bsize [0-9]+\b""")
    private val SERIAL = Regex("""serial "[^"]*"""")

    fun parse(text: String): List<DatEntry> {
        val out = ArrayList<DatEntry>()
        var game = ""; var region = ""; var gameSerial = ""
        var buf: String? = null
        fun finish(b: String) {
            val stripped = b.replace(NAME_FIELD, "")
            fun field(r: Regex) = r.find(stripped)?.value?.split(' ')?.last()
            val crc = field(CRC)?.let { "0".repeat(maxOf(0, 8 - it.length)) + it.uppercase() } ?: ""
            val sha = field(SHA1)?.lowercase() ?: ""
            val size = field(SIZE)?.toLongOrNull() ?: 0L
            var serial = SERIAL.find(stripped)?.value?.let { unquote(it, "serial ") } ?: ""
            if (serial.isEmpty()) serial = gameSerial
            if (game.isNotEmpty() && !(crc.isEmpty() && sha.isEmpty())) out += DatEntry(game, region, crc, sha, serial, size)
        }
        fun balanced(s: String): Boolean { val t = s.replace(QUOTED, ""); return t.count { it == '(' } <= t.count { it == ')' } }
        for (raw in text.lineSequence()) {
            val line = raw.trim()
            val b = buf
            if (b != null) { val n = "$b $line"; if (balanced(n)) { finish(n); buf = null } else buf = n; continue }
            if (line.startsWith("game (") || line.startsWith("machine (") || line.startsWith("resource (")) { game = ""; region = ""; gameSerial = "" }
            else if (line.startsWith("name \"")) game = unquote(line, "name ")
            else if (line.startsWith("region \"")) region = unquote(line, "region ")
            else if (line.startsWith("serial \"")) gameSerial = unquote(line, "serial ")
            else if (line.startsWith("rom (")) { if (balanced(line)) finish(line) else buf = line }
        }
        return out
    }

    fun unquote(line: String, after: String): String {
        val rest = line.drop(after.length)
        val a = rest.indexOf('"'); if (a < 0) return ""
        val b = rest.indexOf('"', a + 1); if (b < 0) return ""
        return rest.substring(a + 1, b)
    }
}

/** Names the way the databases and the thumbnail repositories spell them, so "Sonic_The_Hedgehog_(USA,_Europe).md" and "Sonic The Hedgehog (USA, Europe)" compare equal. */
object TitleKey {
    private const val SEPARATORS = "&*/:`<>?\\|\"~_"
    private val BRACKETS = Regex("""\[[^\]]*]""")
    private val SPACES = Regex("""\s+""")
    private val PARENS = Regex("""\([^)]*\)""")

    /** Lower-case, tags like [!] and [b1] dropped, separators and runs of spaces collapsed. */
    fun exact(s: String): String {
        var t = s.replace(BRACKETS, " ")
        t = t.map { if (it in SEPARATORS) ' ' else it }.joinToString("")
        return t.replace(SPACES, " ").trim().lowercase()
    }

    /** [exact] with every (parenthesised tag) removed: the bare title. */
    fun base(s: String) = exact(s.replace(PARENS, " "))

    /** The parenthesised tags of a name, lower-cased ("(USA, Europe) (Rev 1)" -> usa, europe, rev 1). */
    fun tags(s: String): Set<String> {
        val out = LinkedHashSet<String>()
        for (m in Regex("""\(([^)]*)\)""").findAll(s.replace('_', ' '))) for (p in m.groupValues[1].split(',')) out += p.trim().lowercase()
        return out
    }

    /** Serial in a comparable form: "SLUS_006.64" and "SLUS-00664" both become "SLUS00664". */
    fun serial(s: String) = s.uppercase().filter { it.isLetterOrDigit() }
}

/** Turns a database name like "Tetris (World) (Rev 1)" into the title to show. */
object TitleCleaner {
    fun displayTitle(name: String): String {
        var s = name
        val tail = Regex("""\s*\([^)]*\)\s*$""")
        while (true) { val n = s.replace(tail, ""); if (n == s) break; s = n }
        s = s.replace(" - ", ": ")
        s = s.replace(Regex("""^(.+?), (The|A|An)(:|$)"""), "$2 $1$3")
        return s.ifEmpty { name }
    }
}

/** A parsed DAT with lookups by SHA-1, CRC-32, serial and name. */
class DatIndex(val entries: List<DatEntry>) {
    enum class Method { SHA1, CRC, SERIAL, NAME, SIMILAR_NAME }
    data class Match(val entry: DatEntry, val method: Method)

    /** [TitleKey.base] of every entry, aligned with [entries]: what search compares against. */
    val baseKeys: List<String>
    private val bySha1 = HashMap<String, Int>(); private val byCrc = HashMap<String, Int>(); private val bySerial = HashMap<String, Int>()
    private val byName = HashMap<String, MutableList<Int>>(); private val byBase = HashMap<String, MutableList<Int>>()
    val count get() = entries.size

    init {
        val cache = HashMap<String, String>()
        baseKeys = entries.map { e -> cache.getOrPut(e.name) { TitleKey.base(e.name) } }
        val seen = HashSet<String>()
        for ((i, e) in entries.withIndex()) {
            if (e.sha1.isNotEmpty()) bySha1.putIfAbsent(e.sha1, i)
            if (e.crc.isNotEmpty()) byCrc.putIfAbsent(e.crc, i)
            if (e.serial.isNotEmpty()) bySerial.putIfAbsent(TitleKey.serial(e.serial), i)
            if (seen.add(e.name)) { byName.getOrPut(TitleKey.exact(e.name)) { ArrayList() } += i; byBase.getOrPut(baseKeys[i]) { ArrayList() } += i }
        }
    }

    private fun regionOrder(name: String): Int { val t = TitleKey.tags(name); return REGION_RANK.indexOfFirst { it in t }.let { if (it < 0) REGION_RANK.size else it } }

    /** Best match: content hashes first (exact), then the disc serial, then the file name. */
    fun match(digests: List<RomHasher.Digest> = emptyList(), crcs: List<String> = emptyList(), serial: String? = null, fileName: String? = null): Match? {
        for (d in digests) if (d.sha1.isNotEmpty()) bySha1[d.sha1.lowercase()]?.let { return Match(entries[it], Method.SHA1) }
        for (c in digests.map { it.crc32 } + crcs) if (c.isNotEmpty()) byCrc[c.uppercase()]?.let { return Match(entries[it], Method.CRC) }
        if (!serial.isNullOrEmpty()) bySerial[TitleKey.serial(serial)]?.let { return Match(entries[it], Method.SERIAL) }
        if (!fileName.isNullOrEmpty()) {
            val stem = fileName.substringBeforeLast('.', fileName)
            byName[TitleKey.exact(stem)]?.firstOrNull()?.let { return Match(entries[it], Method.NAME) }
            // Same title, other region/revision: prefer the one sharing the most tags with the file, then the usual region order.
            val base = TitleKey.base(stem)
            if (base.isNotEmpty()) byBase[base]?.let { ids ->
                val want = TitleKey.tags(stem)
                val best = ids.minWithOrNull(compareBy<Int>({ -want.intersect(TitleKey.tags(entries[it].name)).size }, { regionOrder(entries[it].name) }))
                if (best != null) return Match(entries[best], Method.SIMILAR_NAME)
            }
        }
        return null
    }

    /** Other entries with the same bare title as [name] (other regions), best region first. For artwork fall-backs. */
    fun siblings(name: String): List<DatEntry> = (byBase[TitleKey.base(name)] ?: emptyList<Int>()).map { entries[it] }.filter { it.name != name }.sortedBy { regionOrder(it.name) }

    companion object { val REGION_RANK = listOf("usa", "world", "europe", "japan") }
}

/** One possible identity for a game: an entry of a No-Intro / Redump list. */
data class GameCandidate(val entry: DatEntry, val systemId: String, val score: Double = 0.0) {
    val title get() = TitleCleaner.displayTitle(entry.name)
    val region get() = entry.regionLabel
    val year get() = entry.year
}

/**
 * Ranks database entries against what the user typed. Words, not characters: "mario 3" finds "Super Mario Bros. 3", articles and punctuation are
 * ignored, a region word in the query prefers that region, and a title that equals the query beats one that merely contains it.
 */
object GameSearch {
    private val STOP = setOf("the", "a", "an")
    private val REGION_WORDS = setOf("usa", "europe", "japan", "world", "asia", "australia", "brazil", "korea", "germany", "france", "spain", "italy")
    private val REGION_ORDER = listOf("usa", "world", "europe", "japan")

    fun words(s: String): List<String> {
        val folded = Normalizer.normalize(s, Normalizer.Form.NFD).replace(Regex("\\p{Mn}+"), "").lowercase()
        val out = ArrayList<String>(); val cur = StringBuilder()
        for (ch in folded) { if (ch.isLetterOrDigit()) cur.append(ch) else if (cur.isNotEmpty()) { out += cur.toString(); cur.clear() } }
        if (cur.isNotEmpty()) out += cur.toString()
        val kept = out.filter { it !in STOP }
        return kept.ifEmpty { out }
    }

    private fun regionRank(name: String, preferred: List<String>): Int {
        val tags = TitleKey.tags(name)
        for ((i, r) in (preferred.map { it.lowercase() } + REGION_ORDER).withIndex()) if (r in tags) return i
        return 99
    }

    /** Score of one title against the query words, null when it does not match. Higher is better. */
    fun score(q: List<String>, title: List<String>, strict: Boolean = true): Double? {
        if (q.isEmpty() || title.isEmpty()) return null
        if (q == title) return 1000.0
        val jq = q.joinToString(" "); val jt = title.joinToString(" ")
        var total = 0.0; var misses = 0
        if (jt.startsWith("$jq ")) total += 400 - (title.size - q.size) * 6
        else if (jt.contains(jq)) total += 150 - (title.size - q.size) * 4
        for (t in q) {
            if (t in title) total += 12
            else if (title.any { it.startsWith(t) }) total += 7
            else if (t.length >= 3 && jt.contains(t)) total += 3
            else misses++
        }
        if (misses > 0) {
            if (strict) return null
            if (q.size < 3 || misses.toDouble() / q.size > 0.4) return null
            total -= misses * 25
        }
        total -= maxOf(0, title.size - q.size) * 1.5
        return total
    }

    fun rank(query: String, index: DatIndex, systemId: String, preferredRegions: List<String> = emptyList(), limit: Int = 80): List<GameCandidate> {
        val raw = query.trim()
        if (raw.isEmpty()) return emptyList()
        var qWords = words(TitleKey.base(raw)); if (qWords.isEmpty()) qWords = words(raw)
        val want = TitleKey.tags(raw).filter { it in REGION_WORDS }.toMutableList()
        if (qWords.size > 1) { for (w in qWords) if (w in REGION_WORDS) want += w; qWords = qWords.filter { it !in REGION_WORDS } }
        if (qWords.isEmpty()) qWords = words(raw)
        val prefer = want + preferredRegions
        fun run(strict: Boolean): List<GameCandidate> {
            val seen = HashSet<String>(); val out = ArrayList<GameCandidate>()
            for ((i, e) in index.entries.withIndex()) {
                if (!seen.add(e.name)) continue
                var s = score(qWords, words(index.baseKeys[i]), strict) ?: continue
                val tags = TitleKey.tags(e.name)
                for (r in want) if (r in tags) s += 30
                s += maxOf(0, 4 - regionRank(e.name, prefer)) * 2
                out += GameCandidate(e, systemId, s)
            }
            return out
        }
        var found = run(true); if (found.isEmpty()) found = run(false)
        return found.sortedWith(Comparator { a, b ->
            if (a.score != b.score) return@Comparator b.score.compareTo(a.score)
            val ra = regionRank(a.entry.name, prefer); val rb = regionRank(b.entry.name, prefer)
            if (ra != rb) return@Comparator ra.compareTo(rb)
            if (a.entry.name.length != b.entry.name.length) return@Comparator a.entry.name.length.compareTo(b.entry.name.length)
            a.entry.name.compareTo(b.entry.name)
        }).take(limit)
    }
}
