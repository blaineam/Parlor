// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.netplay

import com.blainemiller.parlor.Native
import org.json.JSONObject

/**
 * One Rust netplay session (`pn_*`). Thread-safe: the emulation thread ticks it while the main thread feeds relay
 * messages in and reads status. Same contract as the Apple `NetplayDriver`.
 */
class NetplayDriver private constructor(private var s: Long, val localSlots: List<Int>) {
    data class Status(
        val frame: Int = 0, val confirmed: Int = 0, val stallTicks: Int = 0, val rollbacks: Int = 0,
        val synced: Boolean = false, val failed: Boolean = false, val rttMs: Double = 0.0, val advantage: Double = 0.0,
        val events: List<JSONObject> = emptyList(),
    )

    private val lock = Any()
    private val origin = System.nanoTime()
    /** Relay delivery, set by the model. Called on the emulation thread: it must only hand the text to the network. */
    @Volatile var send: ((to: Int?, text: String) -> Unit)? = null

    private val nowMs get() = (System.nanoTime() - origin) / 1_000_000

    fun handle(from: Int, text: String) {
        synchronized(lock) { if (s != 0L) Native.pnHandle(s, from.toLong(), text.toByteArray(Charsets.UTF_8), nowMs) }
    }

    /** One network frame on the emulation thread. 1 advanced, 0 stalled, 2 waiting for state, -1 failed. */
    fun tick(core: Long, masks: IntArray): Int {
        val out = ArrayList<Pair<Int?, String>>()
        val r = synchronized(lock) {
            if (s == 0L) return -1
            val r = Native.pnTick(s, core, masks, nowMs)
            val to = LongArray(1)
            while (true) {
                val b = Native.pnNextOut(s, nowMs, to) ?: break
                out += (if (to[0] >= 0) to[0].toInt() else null) to String(b, Charsets.UTF_8)
            }
            r
        }
        val f = send
        for ((to, text) in out) f?.invoke(to, text)
        return r
    }

    val timeScale: Double get() = synchronized(lock) { if (s == 0L) 1.0 else Native.pnTimeScale(s) }

    fun status(): Status = synchronized(lock) {
        if (s == 0L) return Status()
        val b = Native.pnStatus(s) ?: return Status()
        val o = try { JSONObject(String(b, Charsets.UTF_8)) } catch (e: Exception) { return Status() }
        val ev = o.optJSONArray("events")
        Status(o.optInt("frame"), o.optInt("confirmed"), o.optInt("stall_ticks"), o.optInt("rollbacks"), o.optBoolean("synced"), o.optBoolean("failed"),
            o.optDouble("rtt_ms", 0.0), o.optDouble("advantage", 0.0), (0 until (ev?.length() ?: 0)).mapNotNull { ev!!.optJSONObject(it) })
    }

    fun close() { synchronized(lock) { if (s != 0L) { Native.pnFree(s); s = 0 } } }

    companion object {
        fun create(slots: Int, localSlots: List<Int>, hostSlot: Int, spectator: Boolean, delay: Int, maxPrediction: Int, join: Boolean): NetplayDriver? {
            val cfg = JSONObject().put("slots", slots).put("local", org.json.JSONArray(localSlots)).put("host", hostSlot).put("spectator", spectator)
                .put("delay", delay).put("maxpred", maxPrediction).put("hash_interval", 30).put("join", join)
            val h = Native.pnNew(cfg.toString())
            return if (h == 0L) null else NetplayDriver(h, localSlots)
        }

        /** Whether a game's core is on the Rust allow-list. */
        fun unavailableReason(coreId: String, systemId: String): String? = Native.pnCheckContent(coreId, systemId)
        fun peerProblem(coreId: String, systemId: String, platforms: List<String>): String? = Native.pnCheckPeers(coreId, systemId, platforms.joinToString(","))
        fun maxPlayers(coreId: String): Int = Native.pnMaxPlayers(coreId)
    }
}

/** The game's core id in the netplay allow-list's vocabulary: the libretro core for its system, or the arcade game's own core. */
fun coreIdOf(g: com.blainemiller.parlor.library.Game): String =
    if (g.systemId == "parlor") g.file else com.blainemiller.parlor.library.Systems.byId(g.systemId)?.core ?: ""
