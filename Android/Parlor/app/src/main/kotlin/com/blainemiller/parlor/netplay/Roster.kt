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
) {
    val freeSlots: List<Int> get() = (0 until maxPlayers).filter { s -> members.none { s in it.slots } }
    val players: List<Member> get() = members.filter { !it.spectator }
    val platforms: List<String> get() = members.map { it.platform }.filter { it.isNotEmpty() }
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
        else copy(members = members.toMutableList().also { it.removeAt(i) })
    }

    /** Start of the match: seats are compacted so slot numbers run from 0 (an unowned slot would never confirm). */
    fun started(): Roster {
        var next = 0
        val m = members.map { if (it.spectator) it else { val n = it.slots.size; val s = (next until next + n).toList(); next += n; it.copy(slots = s) } }
        return copy(members = m, started = true)
    }

    fun toJson(): JSONObject = JSONObject().put("k", "pl").put("t", "roster")
        .put("game", JSONObject().put("core", core).put("title", title).put("crc", crc).put("max", maxPlayers))
        .put("started", started).put("delay", delay).put("pred", maxPrediction)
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
            return Roster(g.optString("core", ""), g.optString("title", ""), g.optString("crc", ""), g.optInt("max", 4).coerceIn(1, 4),
                j.optBoolean("started"), j.optInt("delay", 2).coerceIn(0, 8), j.optInt("pred", 12).coerceIn(0, 24), members)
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
}
