// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.ra

import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.security.MessageDigest

/** One leaderboard of the running game, and one row of its top scores. */
data class RaBoard(val id: Int, val title: String, val detail: String, val lowerIsBetter: Boolean)
data class RaEntry(val rank: Int, val user: String, val score: String)

/** What is kept of a game after it was played with RetroAchievements on, so its list can be read outside the game and offline (the Apple app's `RAGameSnapshot`). */
data class RaSnapshot(val summary: RaSummary, val achievements: List<RaAchievement>, val savedAt: Long)

/**
 * Per-game snapshots in `ra/snapshots/<game id>.json` and the badge pictures on disk. No token, password or account name is stored here;
 * signing out deletes the snapshots (they hold the player's unlock times). Badges are public artwork and stay.
 */
class RaSnapshots(private val dir: File) {
    private val snaps = File(dir, "snapshots").also { it.mkdirs() }

    fun save(s: RaSnapshot) {
        val f = File(snaps, "${s.summary.gameId}.json"); val tmp = File(snaps, "${s.summary.gameId}.tmp")
        tmp.writeText(encode(s).toString()); tmp.renameTo(f)
    }
    fun load(gameId: Int): RaSnapshot? = decodeFile(File(snaps, "$gameId.json"))
    /** Most recently played first. */
    fun all(): List<RaSnapshot> = (snaps.listFiles { f -> f.name.endsWith(".json") } ?: emptyArray()).mapNotNull { decodeFile(it) }.sortedByDescending { it.savedAt }
    fun clear() { snaps.listFiles()?.forEach { it.delete() } }

    private fun decodeFile(f: File): RaSnapshot? = try { decode(JSONObject(f.readText())) } catch (_: Exception) { null }

    companion object {
        fun encode(s: RaSnapshot): JSONObject {
            val g = s.summary
            val a = JSONArray()
            s.achievements.forEach {
                a.put(JSONObject().put("id", it.id).put("t", it.title).put("d", it.detail).put("p", it.points).put("ty", it.type).put("us", it.unlockedSoft).put("uh", it.unlockedHard)
                    .put("ut", it.unlockTime).put("pr", it.progress).put("b", it.badge))
            }
            return JSONObject().put("v", 1).put("saved", s.savedAt).put("game", JSONObject().put("id", g.gameId).put("t", g.title).put("b", g.badge).put("n", g.total).put("u", g.unlocked)
                .put("pt", g.pointsTotal).put("pu", g.pointsUnlocked).put("rp", g.richPresence)).put("ach", a)
        }
        fun decode(o: JSONObject): RaSnapshot {
            val g = o.getJSONObject("game")
            val sum = RaSummary(g.getInt("id"), g.getString("t"), g.optString("b"), g.getInt("n"), g.getInt("u"), g.getInt("pt"), g.getInt("pu"), g.optBoolean("rp"))
            val arr = o.getJSONArray("ach")
            val list = (0 until arr.length()).map { i -> arr.getJSONObject(i).let {
                RaAchievement(it.getInt("id"), it.getString("t"), it.getString("d"), it.getInt("p"), it.optInt("ty"), it.optBoolean("us"), it.optBoolean("uh"), it.optLong("ut"), it.optString("pr"), it.optString("b"))
            } }
            return RaSnapshot(sum, list, o.optLong("saved"))
        }
        /** The badge file name for a picture address: a hash, so no address or account detail is in a file name. */
        fun badgeName(url: String): String = MessageDigest.getInstance("SHA-1").digest(url.toByteArray()).joinToString("") { "%02x".format(it) } + ".img"
    }
}
