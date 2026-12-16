// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.netplay

import org.json.JSONArray
import org.json.JSONObject

/** One game as the pre-game lobby sees it: core id, crc, title and system id only (never a path, a file or any other hash). */
data class LibEntry(val core: String, val crc: String, val title: String, val sys: String)

/** A member's suggestion in the roster (`picks`). */
data class Pick(val token: String, val core: String, val crc: String, val title: String, val sys: String) {
    val entry: LibEntry get() = LibEntry(core, crc, title, sys)
}

/** Pure logic of the pre-game lobby (docs/NETPLAY.md, "Pre-game lobby (no game chosen yet)"). */
object Lobby {
    const val MAX_LIB = 300
    const val MAX_TITLE = 60
    const val MAX_PICKS = 8

    /** Bounds a game a stranger sent; null when it names no core. */
    fun clean(e: LibEntry): LibEntry? {
        if (e.core.isEmpty() || e.core.length > 64) return null
        return LibEntry(e.core, e.crc.take(16), e.title.take(MAX_TITLE), e.sys.take(32))
    }

    /** Same core and, when both sides know a crc, the same crc. */
    fun same(a: LibEntry, b: LibEntry): Boolean =
        a.core == b.core && (a.crc.isEmpty() || b.crc.isEmpty() || a.crc.equals(b.crc, ignoreCase = true))

    /** What a member sends: bounded, no duplicates, at most [MAX_LIB] entries. */
    fun outgoing(games: List<LibEntry>): List<LibEntry> =
        games.mapNotNull { clean(it) }.distinctBy { it.core + "|" + it.crc.lowercase() }.take(MAX_LIB)

    fun gamesJson(games: List<LibEntry>): JSONArray = JSONArray().also { a ->
        outgoing(games).forEach { a.put(JSONObject().put("core", it.core).put("crc", it.crc).put("title", it.title).put("sys", it.sys)) }
    }

    /** Decodes a `games` array from the wire, bounded (a stranger in the room is not trusted). */
    fun decodeGames(a: JSONArray?): List<LibEntry> {
        val out = ArrayList<LibEntry>()
        for (i in 0 until minOf(a?.length() ?: 0, MAX_LIB)) {
            val o = a?.optJSONObject(i) ?: continue
            clean(LibEntry(o.optString("core", ""), o.optString("crc", ""), o.optString("title", ""), o.optString("sys", "")))?.let { out += it }
        }
        return out
    }

    /**
     * The games every seated player has: the host's own library entries that each other player also has (same core and,
     * when both know a crc, same crc), kept only if [allowed] (the allow-list check for this table), sorted by title, at most [MAX_LIB].
     * A player whose library has not arrived yet is passed as an empty list, which empties the result; the host avoids that by using [commonIfReady].
     */
    fun common(own: List<LibEntry>, others: List<List<LibEntry>>, allowed: (LibEntry) -> Boolean): List<LibEntry> =
        outgoing(own).filter(allowed)
            .filter { e -> others.all { lib -> lib.any { same(e, it) } } }
            .sortedWith(compareBy({ it.title.lowercase() }, { it.core }, { it.crc }))
            .take(MAX_LIB)

    /** The host's check of a `suggest`: only a game in `common` is accepted; returns the canonical entry, or null. */
    fun validateSuggest(common: List<LibEntry>, core: String, crc: String): LibEntry? =
        common.firstOrNull { same(it, LibEntry(core, crc, "", "")) }

    /** How long the host waits for a seated player's `lib` before computing without it (docs/NETPLAY.md, D2). */
    const val COMMON_WAIT_MS = 3000L

    /** Seated (non-spectator) members, other than the host, whose `lib` has not arrived. */
    fun missingLibs(seated: List<String>, libs: Map<String, List<LibEntry>>): List<String> = seated.filter { it !in libs }

    /**
     * The host's list to broadcast, or null while it should keep the previous one: a seated player's `lib` is still missing and
     * [waitedMs] is under [COMMON_WAIT_MS]. After that a missing player is left out of the calculation (and the host recomputes when the lib arrives).
     */
    fun commonIfReady(own: List<LibEntry>, seated: List<String>, libs: Map<String, List<LibEntry>>, waitedMs: Long, allowed: (LibEntry) -> Boolean): List<LibEntry>? {
        if (missingLibs(seated, libs).isNotEmpty() && waitedMs < COMMON_WAIT_MS) return null
        return common(own, seated.mapNotNull { libs[it] }, allowed)
    }

    /** A guest sends `lib` only while the room is pre-game, once the host has seated it as a player, and once per connection / pre-game spell. */
    fun shouldSendLib(isHost: Boolean, pre: Boolean, seated: Boolean, spectator: Boolean, alreadySent: Boolean): Boolean =
        !isHost && pre && seated && !spectator && !alreadySent

    /** `lib` goes to the host's relay peer only, never a broadcast: (to, message), or null when the host's peer id is unknown. */
    fun libEnvelope(token: String, hostPeer: Int, games: List<LibEntry>): Pair<Int, JSONObject>? =
        if (hostPeer < 0) null else hostPeer to Control.lib(token, games)

    /** Same crc: either side unknown (empty), or equal ignoring case. */
    fun crcMatches(a: String, b: String): Boolean = a.isEmpty() || b.isEmpty() || a.equals(b, ignoreCase = true)

    /**
     * The library game for a core and crc. An exact crc wins; otherwise a game whose crc (or the requested one) is unknown matches,
     * so anything offered in `common` can always be resolved.
     */
    fun <T> findMatch(items: List<T>, core: String, crc: String, coreOf: (T) -> String, crcOf: (T) -> String): T? {
        val sameCore = items.filter { coreOf(it) == core }
        return sameCore.firstOrNull { crc.isNotEmpty() && crcOf(it).equals(crc, ignoreCase = true) } ?: sameCore.firstOrNull { crcMatches(crcOf(it), crc) }
    }
}
