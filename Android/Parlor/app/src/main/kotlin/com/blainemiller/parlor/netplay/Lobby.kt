// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.netplay

import org.json.JSONArray
import org.json.JSONObject

/** One game as the pre-game lobby sees it: core id, crc, title and system id only (never a path, a file or any other hash). */
data class LibEntry(val core: String, val crc: String, val title: String, val sys: String)

/** A member's suggestion in the roster (`picks`). */
data class Pick(val token: String, val core: String, val crc: String, val title: String, val sys: String,
    /** Whose library the game is from, when it is not a game in common. */
    val own: String = "") {
    val entry: LibEntry get() = LibEntry(core, crc, title, sys)
}

/** A game on an open shelf: [own] is the token of the player whose library it is from. */
data class ShelfRow(val game: LibEntry, val own: String)

/** Puts the pages of one sender's list back together. The relay keeps a sender's order, so a page out of place means a new list began. */
class GamePages {
    private val got = ArrayList<LibEntry>()

    /** The whole list once the last page is in, else null. */
    fun add(j: JSONObject, max: Int): List<LibEntry>? {
        val a = j.optJSONArray("games")
        val games = Lobby.decodeGames(a, max)
        if (!j.has("n")) { got.clear(); return games }
        val o = j.optInt("o", 0)
        if (o == 0) got.clear()
        // `o` counts games as sent; an entry this side refused still counts, so the test is "not behind".
        if (o < got.size || (o > 0 && got.isEmpty())) { got.clear(); return null }
        got += games.take(max - got.size)
        if (o + (a?.length() ?: 0) < j.optInt("n", 0)) return null
        return got.toList().also { got.clear() }
    }
}

/** Pure logic of the pre-game lobby (docs/NETPLAY.md, "Pre-game lobby (no game chosen yet)"). */
object Lobby {
    const val MAX_LIB = 300
    const val MAX_TITLE = 60
    const val MAX_PICKS = 8
    /** The most games one player offers the table from their own library. */
    const val MAX_SHELF = 1000
    /** The relay drops a message over 16 KB without a word, so a longer list goes out in pages of at most this many bytes of games. */
    const val PAGE_BYTES = 12_000
    /** Pages are spaced this far apart, so the relay's limit of 40 messages a second never drops one. */
    const val PAGE_GAP_MS = 40L
    /** How long a streamed game waits for its owner to come back before the room picks again. */
    const val OWNER_GRACE_MS = 45_000L

    /** Bounds a game a stranger sent; null when it names no core. */
    fun clean(e: LibEntry): LibEntry? {
        if (e.core.isEmpty() || e.core.length > 64) return null
        return LibEntry(e.core, e.crc.take(16), e.title.take(MAX_TITLE), e.sys.take(32))
    }

    /** Same core and, when both sides know a crc, the same crc. */
    fun same(a: LibEntry, b: LibEntry): Boolean =
        a.core == b.core && (a.crc.isEmpty() || b.crc.isEmpty() || a.crc.equals(b.crc, ignoreCase = true))

    /** The very entry of a player's library: many games there have no crc (discs, for one), so the title decides between them. */
    fun sameEntry(a: LibEntry, b: LibEntry): Boolean = a.core == b.core && a.crc.equals(b.crc, ignoreCase = true) && a.title == b.title

    /**
     * Whether the table may pick from anyone's library: only when two or more are seated and nothing is in common besides the free games that
     * come with Parlor ([shared] = the common games that do not). Everyone seated must be able to play a streamed game and someone must be
     * able to stream one; otherwise the answer says why not.
     */
    fun shelf(members: List<Member>, shared: Int): Shelf {
        val seated = members.filter { !it.spectator }
        return when {
            seated.size < 2 || shared > 0 -> Shelf.Closed
            seated.any { it.caps == null } -> Shelf.Old
            seated.any { !it.can(CAP_SEAT) } -> Shelf.Tv
            seated.none { it.can(CAP_STREAM) } -> Shelf.Off
            else -> Shelf.Open
        }
    }

    /**
     * The open shelves as one list, sorted by title: every seated player's games, each marked with its owner. The free games everyone has are
     * left out: [common] lists them already.
     */
    fun shelfRows(r: Roster, shelves: Map<String, List<LibEntry>>, common: List<LibEntry> = emptyList()): List<ShelfRow> =
        if (!r.pre || r.shelf != Shelf.Open) emptyList()
        else r.players.filter { it.can(CAP_STREAM) }.flatMap { m -> shelves[m.token].orEmpty().filter { g -> common.none { sameEntry(it, g) } }.map { ShelfRow(it, m.token) } }
            .sortedWith(compareBy({ it.game.title.lowercase() }, { it.own }))

    fun search(rows: List<ShelfRow>, query: String): List<ShelfRow> = query.trim().let { q -> if (q.isEmpty()) rows else rows.filter { it.game.title.contains(q, ignoreCase = true) } }

    /** Controller ports of a streamed game's system: how many can play at once. The same table as every other platform's remote seat. */
    fun ports(system: String): Int = when (system) {
        "gb", "gbc", "gba", "lynx", "gg", "atari7800", "nds", "psp", "ppsspp", "ngpc", "wswan", "vb", "pokemini" -> 1
        "n64", "bumperbash", "pizzapuck", "sliceshowdown", "toppingpanic", "parlor" -> 4
        "pce", "supergrafx" -> 5
        else -> 2
    }

    /** The way into a streamed game that its owner sent: always the relay's own seat page, never an address from the message. Null when it makes no sense. */
    fun seatInvite(code: String, secret: String): Invite? =
        if (code.isEmpty() || secret.isEmpty() || !code.all { it.isLetterOrDigit() } || !secret.all { it.isLetterOrDigit() }) null
        else InviteLink.parse("${InviteLink.SCHEME}://seat?c=$code&s=$secret")

    /** What a member sends: bounded, no duplicates, at most [MAX_LIB] entries. */
    fun outgoing(games: List<LibEntry>): List<LibEntry> =
        games.mapNotNull { clean(it) }.distinctBy { it.core + "|" + it.crc.lowercase() }.take(MAX_LIB)

    fun gameJson(g: LibEntry): JSONObject = JSONObject().put("core", g.core).put("crc", g.crc).put("title", g.title).put("sys", g.sys)

    /** Decodes a `games` array from the wire, bounded (a stranger in the room is not trusted). */
    fun decodeGames(a: JSONArray?, max: Int = MAX_LIB): List<LibEntry> {
        val out = ArrayList<LibEntry>()
        for (i in 0 until minOf(a?.length() ?: 0, max)) {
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

    /** `lib` goes to the host's relay peer only, never a broadcast: (to, pages), or null when the host's peer id is unknown. */
    fun libEnvelope(token: String, hostPeer: Int, games: List<LibEntry>): Pair<Int, List<JSONObject>>? =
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
