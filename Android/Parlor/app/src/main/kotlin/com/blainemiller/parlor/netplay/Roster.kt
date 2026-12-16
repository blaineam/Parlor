// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.netplay

import org.json.JSONArray
import org.json.JSONObject

/** Which kind of device this build is, in the allow-list's vocabulary (docs/NETPLAY.md, "Cross-platform parity"). */
const val PLATFORM = "android-arm64"

data class Member(
    val token: String,
    /** Current relay peer id; -1 while disconnected (the seat is kept for rejoin). */
    val peerId: Int,
    val ready: Boolean = false,
    val spectator: Boolean = false,
    val slots: List<Int> = emptyList(),
    /** [PLATFORM] of this member's device; "" for an older build that did not say. */
    val platform: String = "",
)

/**
 * The host-owned room: who sits where. Same rules as the Apple `Roster`: seats are slots 0...3 handed out in join order,
 * a member keeps its seat across reconnects (matched by token, not relay peer id), and latecomers to a running match only watch.
 */
data class Roster(
    val core: String = "", val title: String = "", val crc: String = "", val maxPlayers: Int = 4,
    val started: Boolean = false, val delay: Int = 2, val maxPrediction: Int = 12,
    val members: List<Member> = emptyList(),
    /** Pre-game lobby: no game is chosen yet (docs/NETPLAY.md, "Pre-game lobby"). */
    val pre: Boolean = false,
    /** Suggestions (at most [Lobby.MAX_PICKS], newest last), one per member. */
    val picks: List<Pick> = emptyList(),
    /** Host side only (never on the wire): players moved to watching because the chosen core had too few seats, with the couch count they had. */
    val demoted: Map<String, Int> = emptyMap(),
) {
    val freeSlots: List<Int> get() = (0 until maxPlayers).filter { s -> members.none { s in it.slots } }
    val players: List<Member> get() = members.filter { !it.spectator }
    val platforms: List<String> get() = members.map { it.platform }.filter { it.isNotEmpty() }
    /** True when [from] is the relay peer that holds [token]'s seat: a message that names a token is trusted only from that peer. */
    fun owns(token: String, from: Int): Boolean = token.isNotEmpty() && members.any { it.token == token && it.peerId == from }
    val allReady: Boolean get() = players.isNotEmpty() && players.all { it.ready }

    fun hello(token: String, peerId: Int, couch: Int, spectate: Boolean, platform: String = ""): Roster {
        val i = members.indexOfFirst { it.token == token }
        if (i >= 0) return copy(members = members.toMutableList().also {
            it[i] = it[i].copy(peerId = peerId, platform = platform.ifEmpty { it[i].platform })
        })
        if (started) return copy(members = members + Member(token, peerId, ready = true, spectator = true, platform = platform))
        val m = if (spectate) Member(token, peerId, ready = true, spectator = true, platform = platform) else {
            val free = freeSlots
            if (free.isEmpty()) Member(token, peerId, ready = true, spectator = true, platform = platform)   // the table is full: watch
            else Member(token, peerId, slots = free.take(couch.coerceIn(1, maxPlayers)), platform = platform)
        }
        return copy(members = members + m)
    }

    fun setCouch(token: String, n: Int): Roster {
        val i = members.indexOfFirst { it.token == token }
        if (started || i < 0 || members[i].spectator) return this
        val others = members.toMutableList().also { it[i] = it[i].copy(slots = emptyList()) }
        val free = (0 until maxPlayers).filter { s -> others.none { s in it.slots } }
        val slots = free.take(n.coerceIn(1, maxPlayers))
        others[i] = if (slots.isEmpty()) others[i].copy(spectator = true, ready = true) else others[i].copy(slots = slots)
        return copy(members = others)
    }

    fun setReady(token: String, on: Boolean): Roster {
        val i = members.indexOfFirst { it.token == token }
        if (i < 0 || members[i].spectator) return this
        return copy(members = members.toMutableList().also { it[i] = it[i].copy(ready = on) })
    }

    /** A connection dropped. Before the match the member is removed (seat freed); during it the seat is kept. */
    fun disconnected(peerId: Int): Roster {
        val i = members.indexOfFirst { it.peerId == peerId }
        if (i < 0) return this
        return if (started) copy(members = members.toMutableList().also { it[i] = it[i].copy(peerId = -1) })
        else {
            val left = members.toMutableList().also { it.removeAt(i) }
            copy(members = left, picks = picks.filter { p -> left.any { it.token == p.token } }, demoted = demoted.filterKeys { t -> left.any { it.token == t } })
        }
    }

    /** A member's suggestion replaces their previous one; newest last, oldest dropped past [Lobby.MAX_PICKS]. */
    fun suggest(token: String, g: LibEntry): Roster {
        if (!pre || started || members.none { it.token == token }) return this
        return copy(picks = (picks.filter { it.token != token } + Pick(token, g.core, g.crc, g.title, g.sys)).takeLast(Lobby.MAX_PICKS))
    }

    fun unsuggest(token: String): Roster = if (picks.any { it.token == token }) copy(picks = picks.filter { it.token != token }) else this

    /**
     * The host chose a game: sets it, leaves the pre-game state, clears suggestions and every player's ready, and re-seats players for the game's seat count in join order.
     * Players left without a seat watch and are remembered in [demoted], so the next choose seats them again if there is room; a watcher who joined as one never gets a seat.
     */
    fun choose(g: LibEntry, max: Int): Roster {
        if (started) return this
        val m = max.coerceIn(1, 4)
        val seatable = members.map { !it.spectator || it.token in demoted }
        val want = members.mapIndexed { i, mem -> if (!seatable[i]) 0 else if (mem.spectator) maxOf(1, demoted[mem.token] ?: 1) else maxOf(1, mem.slots.size) }
        val kept = members.mapIndexed { i, mem -> if (!seatable[i] || mem.spectator) emptyList() else mem.slots.filter { s -> s < m } }
        val taken = kept.flatten().toMutableSet()
        val nowDemoted = LinkedHashMap<String, Int>()
        val out = members.mapIndexed { i, mem ->
            if (!seatable[i]) mem else {
                val more = (0 until m).filter { it !in taken }.take(maxOf(0, want[i] - kept[i].size))
                taken += more
                val slots = kept[i] + more
                if (slots.isEmpty()) { nowDemoted[mem.token] = want[i]; mem.copy(slots = emptyList(), spectator = true, ready = true) }
                else mem.copy(slots = slots, spectator = false, ready = false)
            }
        }
        return copy(core = g.core, title = g.title, crc = g.crc, maxPlayers = m, members = out, pre = false, picks = emptyList(), demoted = nowDemoted)
    }

    /** The host changed their mind before the match started: no game again, ready cleared. */
    fun backToPicking(): Roster = if (started) this else
        copy(core = "", title = "", crc = "", maxPlayers = 4, pre = true, picks = emptyList(), members = members.map { if (it.spectator) it else it.copy(ready = false) })

    /** Start of the match: seats are compacted so slot numbers run from 0 (an unowned slot would never confirm). */
    fun started(): Roster {
        var next = 0
        val m = members.map { if (it.spectator) it else { val n = it.slots.size; val s = (next until next + n).toList(); next += n; it.copy(slots = s) } }
        return copy(members = m, started = true)
    }

    fun toJson(): JSONObject = JSONObject().put("k", "pl").put("t", "roster")
        .put("game", JSONObject().put("core", core).put("title", title).put("crc", crc).put("max", maxPlayers))
        .put("started", started).put("delay", delay).put("pred", maxPrediction)
        .put("pre", pre).put("picks", JSONArray().also { a -> picks.forEach { p ->
            a.put(JSONObject().put("tok", p.token).put("core", p.core).put("crc", p.crc).put("title", p.title).put("sys", p.sys))
        } })
        .put("members", JSONArray().also { a -> members.forEach { m ->
            a.put(JSONObject().put("tok", m.token).put("peer", m.peerId).put("ready", m.ready).put("spec", m.spectator).put("plat", m.platform)
                .put("slots", JSONArray(m.slots)))
        } })

    companion object {
        /** Decode a roster a host sent. Everything is bounded: a stranger in the room is not trusted. */
        fun decode(j: JSONObject): Roster? {
            val g = j.optJSONObject("game") ?: return null
            val ms = j.optJSONArray("members") ?: return null
            val members = ArrayList<Member>()
            for (i in 0 until minOf(ms.length(), 16)) {
                val m = ms.optJSONObject(i) ?: continue
                val tok = m.optString("tok", ""); if (tok.isEmpty() || tok.length > 64) continue
                val sa = m.optJSONArray("slots")
                val slots = (0 until (sa?.length() ?: 0)).map { sa!!.optInt(it, -1) }.filter { it in 0..3 }
                members += Member(tok, m.optInt("peer", -1), m.optBoolean("ready"), m.optBoolean("spec"), slots, m.optString("plat", "").take(24))
            }
            val pa = j.optJSONArray("picks")
            val picks = ArrayList<Pick>()
            for (i in 0 until minOf(pa?.length() ?: 0, Lobby.MAX_PICKS)) {
                val p = pa?.optJSONObject(i) ?: continue
                val tok = p.optString("tok", ""); if (tok.isEmpty() || tok.length > 64) continue
                val e = Lobby.clean(LibEntry(p.optString("core", ""), p.optString("crc", ""), p.optString("title", ""), p.optString("sys", ""))) ?: continue
                picks += Pick(tok, e.core, e.crc, e.title, e.sys)
            }
            return Roster(g.optString("core", ""), g.optString("title", ""), g.optString("crc", ""), g.optInt("max", 4).coerceIn(1, 4),
                j.optBoolean("started"), j.optInt("delay", 2).coerceIn(0, 8), j.optInt("pred", 12).coerceIn(0, 24), members,
                j.optBoolean("pre"), picks)
        }
    }
}

/** Lobby control messages (`k = "pl"`). Hosts own the roster; guests send hello/ready/couch. */
object Control {
    fun hello(token: String, couch: Int, spectate: Boolean, core: String, crc: String): JSONObject =
        JSONObject().put("k", "pl").put("t", "hello").put("tok", token).put("couch", couch).put("spec", spectate).put("core", core).put("crc", crc).put("plat", PLATFORM)
    fun refuse(token: String, why: String): JSONObject = JSONObject().put("k", "pl").put("t", "refuse").put("tok", token).put("why", why)
    fun ready(token: String, on: Boolean): JSONObject = JSONObject().put("k", "pl").put("t", "ready").put("tok", token).put("on", on)
    fun couch(token: String, n: Int): JSONObject = JSONObject().put("k", "pl").put("t", "couch").put("tok", token).put("n", n)
    /** Pre-game lobby (docs/NETPLAY.md): the player's own netplay-capable games (core, crc, title, system id only), member to host. */
    fun lib(token: String, games: List<LibEntry>): JSONObject = JSONObject().put("k", "pl").put("t", "lib").put("tok", token).put("games", Lobby.gamesJson(games))
    /** The games every seated player has, host to everyone. */
    fun common(games: List<LibEntry>): JSONObject = JSONObject().put("k", "pl").put("t", "common").put("games", Lobby.gamesJson(games))
    fun suggest(token: String, core: String, crc: String): JSONObject = JSONObject().put("k", "pl").put("t", "suggest").put("tok", token).put("core", core).put("crc", crc)
    fun unsuggest(token: String): JSONObject = JSONObject().put("k", "pl").put("t", "unsuggest").put("tok", token)
}
