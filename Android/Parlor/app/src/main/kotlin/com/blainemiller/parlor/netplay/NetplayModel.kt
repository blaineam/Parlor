// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.netplay

import android.content.SharedPreferences
import android.os.Handler
import android.os.Looper
import androidx.annotation.StringRes
import androidx.compose.runtime.*
import com.blainemiller.parlor.R
import com.blainemiller.parlor.library.Game
import org.json.JSONObject
import java.util.UUID
import kotlin.concurrent.thread

/** A sentence for the screen: a string resource (so it is translated), or the plain-language reason the Rust allow-list gave. */
class UiMsg(@StringRes val res: Int = 0, val args: List<Any> = emptyList(), val raw: String? = null) {
    companion object {
        private val unknown = Regex("^Remote play hasn't been tested with the (.+) core yet")
        private val blocked = Regex("^Remote play is off for the (.+?) core: (.*)$", RegexOption.DOT_MATCHES_ALL)
        private val platform = Regex("^The (.+?) core has not been proven to play identically")
        private val native = Regex("^The (.+?) core works for remote play between devices running the same version")
        /** The allow-list's own sentences are English (they come from Rust); the ones this build can show are matched and shown from translated resources. */
        fun fromAllow(text: String): UiMsg {
            unknown.find(text)?.let { return UiMsg(R.string.np_allow_unknown, listOf(it.groupValues[1])) }
            blocked.find(text)?.let { m ->
                return if (m.groupValues[2].contains("GBA emulation does not replay")) UiMsg(R.string.np_allow_blocked_gba, listOf(m.groupValues[1])) else UiMsg(R.string.np_allow_blocked, listOf(m.groupValues[1]))
            }
            platform.find(text)?.let { return UiMsg(R.string.np_allow_platform, listOf(it.groupValues[1])) }
            native.find(text)?.let { return UiMsg(R.string.np_allow_native, listOf(it.groupValues[1])) }
            return UiMsg(raw = text)
        }
    }
}

/**
 * Everything about one "play with friends" session: the relay lobby, the host-owned roster, ready/start, and the Rust netcode driver.
 * No accounts: identity is a random per-session token plus a display name. Mirrors the Apple `NetplayModel`.
 * All calls and callbacks run on the main thread (the relay client posts its events there).
 */
class NetplayModel(
    private val prefs: SharedPreferences,
    /** Finds the library game for a room: (core id, crc32, title). */
    private val findGame: (String, String, String) -> Game?,
    /** Core id of a library game, in the allow-list's vocabulary. */
    private val coreOf: (Game) -> String,
    /** The player's library, for the pre-game lobby (only core id, crc, title and system id of netplay-capable games ever leave the device). */
    private val library: () -> List<Game> = { emptyList() },
    relayBase: String = BASE,
) {
    enum class Phase { Menu, Connecting, Lobby, Playing, Ended }

    var phase by mutableStateOf(Phase.Menu); private set
    var roster by mutableStateOf(Roster()); private set
    var error by mutableStateOf<UiMsg?>(null); private set
    var endedWhy by mutableStateOf<UiMsg?>(null); private set
    var isHost by mutableStateOf(false); private set
    var game by mutableStateOf<Game?>(null); private set
    var code by mutableStateOf<String?>(null); private set
    var peers by mutableStateOf<List<Peer>>(emptyList()); private set
    var conn by mutableStateOf(Conn.Idle); private set
    var driver: NetplayDriver? = null; private set
    var notice by mutableStateOf<UiMsg?>(null)
    var waiting by mutableStateOf(false); private set
    var rttMs by mutableIntStateOf(0); private set
    var couch by mutableIntStateOf(1)
    var spectate by mutableStateOf(false)
    var ready by mutableStateOf(false); private set
    /** Pre-game lobby: the games every seated player has (the host computes it; guests receive it). */
    var common by mutableStateOf<List<LibEntry>>(emptyList()); private set
    /** True in a room this device opened without a game (so the host may go back to picking). */
    var lobbyRoom by mutableStateOf(false); private set
    var playerName by mutableStateOf(prefs.getString("netplay.playerName", null) ?: "Player"); private set

    /** The activity starts the game when the match begins (the driver is already created). */
    var onLaunch: ((Game, NetplayDriver) -> Unit)? = null

    private val token = UUID.randomUUID().toString()
    private val main = Handler(Looper.getMainLooper())
    private var myId = -1
    private var hostId = -1
    private var lastMyId = -2
    private var lastHello = 0L
    private var joinedAfterStart = false
    private var lastStall = 0
    private var ticking = false
    /** Host only: each seated member's last `lib`, by token. */
    private val libs = HashMap<String, List<LibEntry>>()
    private var lastLibSig = 0
    private val relay = RelayClient(relayBase) { onRelay(it) }

    val myMember: Member? get() = roster.members.firstOrNull { it.token == token }
    val inviteUrl: String? get() = code?.let { "$BASE/parlor/?c=$it" }
    val canStart: Boolean get() = isHost && !roster.pre && roster.allReady && roster.players.any { it.slots.isNotEmpty() }
    fun nameOf(m: Member): String? = peers.firstOrNull { it.id == m.peerId }?.name
    val connected: Boolean get() = conn == Conn.Connected

    fun rename(n: String) {
        val t = n.trim().take(20); if (t.isEmpty()) return
        playerName = t; prefs.edit().putString("netplay.playerName", t).apply()
        relay.setName(t)
    }

    // ---- entry points -------------------------------------------------------------------------------------------------

    fun host(g: Game) {
        val core = coreOf(g)
        NetplayDriver.unavailableReason(core, g.systemId)?.let { endedWhy = UiMsg.fromAllow(it); phase = Phase.Ended; return }
        phase = Phase.Connecting; game = g; isHost = true; error = null
        thread {
            val c = relay.newCode()
            main.post {
                if (phase != Phase.Connecting) return@post
                if (c == null) { endedWhy = UiMsg(R.string.np_err_unreachable); phase = Phase.Ended; return@post }
                code = c
                if (com.blainemiller.parlor.BuildConfig.DEBUG) android.util.Log.i("Parlor", "netplay room $c")   // the CI stand-in guest reads the code from here
                roster = Roster(core = core, title = g.title, crc = g.crc32, maxPlayers = NetplayDriver.maxPlayers(core))
                relay.connect(c, playerName)
            }
        }
    }

    /** Opens a room with no game chosen yet: everyone picks one together (docs/NETPLAY.md, "Pre-game lobby"). */
    fun hostLobby() {
        phase = Phase.Connecting; game = null; isHost = true; lobbyRoom = true; error = null; common = emptyList(); libs.clear()
        thread {
            val c = relay.newCode()
            main.post {
                if (phase != Phase.Connecting) return@post
                if (c == null) { endedWhy = UiMsg(R.string.np_err_unreachable); phase = Phase.Ended; return@post }
                code = c
                if (com.blainemiller.parlor.BuildConfig.DEBUG) android.util.Log.i("Parlor", "netplay room $c")
                roster = Roster(pre = true)
                relay.connect(c, playerName)
            }
        }
    }

    fun join(raw: String) {
        val c = InviteLink.normalize(raw)
        if (c.length !in 4..8) { error = UiMsg(R.string.np_err_code); return }
        phase = Phase.Connecting; isHost = false; error = null; code = c
        relay.connect(c, playerName)
    }

    fun leave() {
        ticking = false; main.removeCallbacksAndMessages(null)
        val d = driver; driver = null
        relay.close(emitIdle = false)
        // A driver handed to the emulator is closed with it; one that never launched is closed here.
        if (phase != Phase.Playing) d?.close()
        phase = Phase.Menu; roster = Roster(); code = null; peers = emptyList(); game = null; ready = false; error = null; endedWhy = null
        common = emptyList(); libs.clear(); lobbyRoom = false; lastLibSig = 0
        conn = Conn.Idle; myId = -1; hostId = -1; lastMyId = -2; joinedAfterStart = false; notice = null; waiting = false; rttMs = 0
    }

    // ---- relay events ---------------------------------------------------------------------------------------------------

    private fun dbg(m: String) { if (com.blainemiller.parlor.BuildConfig.DEBUG) android.util.Log.i("Parlor", "netplay $m") }

    private fun onRelay(e: RelayEvent) {
        dbg("relay " + e.toString().take(160))
        when (e) {
            is RelayEvent.State -> conn = e.state
            is RelayEvent.Welcome -> {
                myId = e.me; hostId = e.host; peers = e.peers
                if (phase == Phase.Connecting) { phase = Phase.Lobby; startHousekeeping() }
                if (isHost) {
                    roster = if (myMember == null) roster.hello(token, myId, couch, false, PLATFORM)
                    else roster.copy(members = roster.members.map { if (it.token == token) it.copy(peerId = myId) else it })
                    if (roster.pre) publishCommon()
                    publish()
                } else { sendHello(); sendLib() }
            }
            is RelayEvent.Joined -> peers = (peers.filter { it.id != e.peer.id } + e.peer).sortedBy { it.id }
            is RelayEvent.Renamed -> peers = peers.map { if (it.id == e.id) it.copy(name = e.name) else it }
            is RelayEvent.Left -> {
                peers = peers.filter { it.id != e.id }; hostId = e.host
                if (isHost) { roster = roster.disconnected(e.id); if (roster.pre) publishCommon(); publish() }
                else if (roster.members.firstOrNull()?.peerId == e.id && (phase == Phase.Lobby || phase == Phase.Playing)) end(UiMsg(R.string.np_host_left))
            }
            is RelayEvent.Message -> receive(e.from, e.data)
            is RelayEvent.Failed -> {
                val msg = UiMsg(when (e.why) { RelayFail.NotFound -> R.string.np_err_notfound; RelayFail.Full -> R.string.np_err_full; RelayFail.BadCode -> R.string.np_err_code; RelayFail.Unreachable -> R.string.np_err_unreachable })
                if (phase == Phase.Connecting && !isHost) { phase = Phase.Menu; error = msg } else end(msg)
            }
        }
    }

    private fun end(why: UiMsg) {
        if (phase == Phase.Ended) return
        endedWhy = why; phase = Phase.Ended; ticking = false
    }

    // ---- lobby control ----------------------------------------------------------------------------------------------------

    private fun receive(from: Int, j: JSONObject) {
        when (j.optString("k")) {
            "np" -> driver?.handle(from, j.toString())
            "pl" -> control(from, j)
        }
    }

    private fun control(from: Int, j: JSONObject) {
        dbg("control from=$from t=${j.optString("t")} host=$isHost")
        val tok = j.optString("tok", "")
        when (j.optString("t")) {
            "hello" -> if (isHost && tok.isNotEmpty() && tok.length <= 64) {
                val plat = j.optString("plat", "").take(24)
                // A different kind of device is only seated when the core is proven identical there; otherwise say why instead of desyncing later.
                if (!roster.pre && roster.members.none { it.token == tok }) {
                    NetplayDriver.peerProblem(roster.core, game?.systemId ?: "", roster.platforms + plat)?.let { why ->
                        dbg("refusing $plat: $why")
                        send(Control.refuse(tok, why), from); return
                    }
                }
                roster = roster.hello(tok, from, j.optInt("couch", 1), j.optBoolean("spec"), plat); publish()
                if (roster.pre) publishCommon()
            }
            "lib" -> if (isHost && roster.members.any { it.token == tok && it.peerId == from && !it.spectator }) {
                libs[tok] = Lobby.decodeGames(j.optJSONArray("games"))
                if (roster.pre) publishCommon()
            }
            "common" -> if (!isHost) common = Lobby.decodeGames(j.optJSONArray("games"))
            "suggest" -> if (isHost && roster.pre && roster.members.any { it.token == tok && it.peerId == from && !it.spectator }) {
                Lobby.validateSuggest(common, j.optString("core", ""), j.optString("crc", ""))?.let { roster = roster.suggest(tok, it); publish() }
            }
            "unsuggest" -> if (isHost && roster.members.any { it.token == tok && it.peerId == from }) { roster = roster.unsuggest(tok); publish() }
            "refuse" -> if (!isHost && tok == token) end(UiMsg(raw = j.optString("why", "").take(300).ifEmpty { null }, res = R.string.np_refused))
            "ready" -> if (isHost && tok.isNotEmpty()) { roster = roster.setReady(tok, j.optBoolean("on")); publish() }
            "couch" -> if (isHost && tok.isNotEmpty()) { roster = roster.setCouch(tok, j.optInt("n", 1)); if (roster.pre) publishCommon(); publish() }
            "roster" -> if (!isHost) {
                val r = Roster.decode(j) ?: return
                if (roster.members.isEmpty() && r.started) joinedAfterStart = true
                val changed = r.core != roster.core || r.crc != roster.crc || r.pre != roster.pre
                roster = r
                if (changed) {
                    // The host picked a game, or went back to picking: the old match-up no longer applies, and ready was cleared.
                    game = null; error = null
                    ready = myMember?.ready ?: false
                }
                resolveGame()
                if (r.started && phase == Phase.Lobby && driver == null && myMember != null && game != null) launch()
            }
        }
    }

    private fun send(j: JSONObject, to: Int? = null) { relay.send(j.toString(), to) }
    private fun publish() { if (isHost) send(roster.toJson()) }

    private fun sendHello() {
        if (myId < 0) return
        lastHello = System.currentTimeMillis()
        send(Control.hello(token, couch, spectate, roster.core, roster.crc))
    }

    // ---- pre-game lobby -----------------------------------------------------------------------------------------------------

    /** This player's netplay-capable games: only core id, crc, title and system id; never a path or a file. */
    private fun ownLib(): List<LibEntry> = Lobby.outgoing(library().mapNotNull { g ->
        val core = coreOf(g)
        if (core.isEmpty() || NetplayDriver.unavailableReason(core, g.systemId) != null) null else LibEntry(core, g.crc32, g.title, g.systemId)
    })

    private fun libSignature(): Int = library().fold(0) { h, g -> 31 * h + g.id.hashCode() + 7 * g.crc32.hashCode() }

    private fun sendLib() {
        if (myId < 0 || isHost || spectate) return
        lastLibSig = libSignature()
        send(Control.lib(token, ownLib()))
    }

    /** Host: recompute the games every seated player has and tell everyone. Nothing is stored beyond this session's memory. */
    private fun publishCommon() {
        if (!isHost) return
        lastLibSig = libSignature()
        val mine = ownLib()
        val others = roster.players.filter { it.token != token }.map { libs[it.token] ?: emptyList() }
        val platforms = roster.platforms
        common = Lobby.common(mine, others) { e ->
            NetplayDriver.peerProblem(e.core, e.sys, platforms + PLATFORM) == null
        }
        send(Control.common(common))
    }

    /** "Let's play this": a member's suggestion (the host applies it to its own roster; a guest asks the host). */
    fun suggest(e: LibEntry) {
        if (!roster.pre) return
        if (isHost) { roster = roster.suggest(token, e); publish() } else send(Control.suggest(token, e.core, e.crc))
    }

    fun withdraw() {
        if (isHost) { roster = roster.unsuggest(token); publish() } else send(Control.unsuggest(token))
    }

    /** Host: the table plays this game (a suggestion or any game in [common]). */
    fun choose(e: LibEntry) {
        if (!isHost || !roster.pre) return
        val canon = Lobby.validateSuggest(common, e.core, e.crc) ?: return
        val g = findGame(canon.core, canon.crc, canon.title) ?: return
        NetplayDriver.unavailableReason(canon.core, g.systemId)?.let { error = UiMsg.fromAllow(it); return }
        error = null; game = g; ready = false
        roster = roster.choose(canon, NetplayDriver.maxPlayers(canon.core)); publish()
    }

    /** Host: pick again, until the match has started. */
    fun backToPicking() {
        if (!isHost || !lobbyRoom || roster.started || roster.pre) return
        game = null; ready = false; error = null
        roster = roster.backToPicking(); publishCommon(); publish()
    }

    fun setCouchCount(n: Int) {
        couch = n
        if (isHost) { roster = roster.setCouch(token, n); publish() } else send(Control.couch(token, n))
    }

    fun setMyReady(on: Boolean) {
        ready = on
        if (isHost) { roster = roster.setReady(token, on); publish() } else send(Control.ready(token, on))
    }

    /** The guest needs the same game: match the host's core (and file, when both know it) in the library, and check the allow-list for this table. */
    private fun resolveGame() {
        if (isHost) return
        if (roster.pre || roster.core.isEmpty()) { game = null; error = null; return }   // nothing chosen yet
        if (game == null || coreOf(game!!) != roster.core) {
            game = findGame(roster.core, roster.crc, roster.title); error = null
            val g = game
            if (g == null) { error = UiMsg(R.string.np_need_game, listOf(roster.title)); return }
            NetplayDriver.unavailableReason(roster.core, g.systemId)?.let { error = UiMsg.fromAllow(it); game = null; return }
            NetplayDriver.peerProblem(roster.core, g.systemId, roster.platforms + PLATFORM)?.let { error = UiMsg.fromAllow(it); game = null }
        }
    }

    // ---- housekeeping (a few times a second) ---------------------------------------------------------------------------------

    private fun startHousekeeping() {
        if (ticking) return
        ticking = true
        val r = object : Runnable { override fun run() { if (!ticking) return; housekeeping(); main.postDelayed(this, 250) } }
        main.postDelayed(r, 250)
    }

    private fun housekeeping() {
        if (myId != lastMyId && myId >= 0) {
            lastMyId = myId
        }
        if (!isHost && myMember == null && connected && System.currentTimeMillis() - lastHello > 1500) sendHello()
        val sig = libSignature()
        if (sig != lastLibSig && connected && myId >= 0) {
            // The library changed: tell the host again (guest) or recompute the shared list (host).
            if (isHost && roster.pre) publishCommon()
            else if (!isHost && myMember != null && !spectate && myMember?.spectator != true) sendLib()
            else lastLibSig = sig
        }
        if (isHost) {
            val alive = peers.map { it.id }.toSet()
            val gone = roster.members.filter { it.peerId >= 0 && it.peerId !in alive && it.token != token }
            if (gone.isNotEmpty()) { gone.forEach { roster = roster.disconnected(it.peerId) }; if (roster.pre) publishCommon(); publish() }
        }
        val d = driver
        if (d != null) {
            val st = d.status()
            rttMs = st.rttMs.toInt()
            waiting = st.stallTicks > lastStall + 20
            lastStall = st.stallTicks
            for (e in st.events) when (e.optString("type")) {
                "desync" -> notice = UiMsg(R.string.np_desync)
                "resynced" -> notice = UiMsg(R.string.np_resynced)
                "error" -> end(UiMsg(raw = e.optString("message").ifEmpty { null }, res = R.string.np_stopped))
            }
            if (notice != null) { val n = notice; main.postDelayed({ if (notice === n) notice = null }, 2500) }
        }
    }

    // ---- start ------------------------------------------------------------------------------------------------------------------

    fun start() {
        if (!isHost || !canStart) return
        roster = roster.started(); publish(); launch()
    }

    private fun launch() {
        val me = myMember ?: return; val g = game ?: return
        if (driver != null) return
        val slots = maxOf(1, roster.members.sumOf { it.slots.size })
        val d = NetplayDriver.create(slots, me.slots, 0, me.spectator, roster.delay, roster.maxPrediction, joinedAfterStart && !me.spectator)
        if (d == null) { end(UiMsg(R.string.np_cant_start)); return }
        d.send = { to, text -> relay.send(text, to) }
        driver = d
        phase = Phase.Playing
        onLaunch?.invoke(g, d)
    }

    companion object { const val BASE = "https://tether-relay.wemiller.workers.dev" }
}
