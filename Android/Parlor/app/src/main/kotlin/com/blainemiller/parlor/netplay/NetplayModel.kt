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
    /** Every seated player's streamable games by token, while the room's shelves are open (docs/NETPLAY.md, "Anyone's library"). */
    private val shelves = HashMap<String, List<LibEntry>>()
    /** The open shelves as one list, sorted by title, each game with its owner. */
    var shelfGames by mutableStateOf<List<ShelfRow>>(emptyList()); private set
    /** The way into the streamed game this player is in: a friend's device runs it. */
    var seat by mutableStateOf<Invite?>(null); private set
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
    /** This device's own list, computed off the main thread (the allow-list check is a JNI call per game); null until the first pass is done. */
    private var ownLibCache: List<LibEntry>? = null
    private var libGen = 0
    /** Guest: `lib` already sent to the host on this connection / pre-game spell. */
    private var libSent = false
    /** Host: when it started waiting for a seated player's `lib` (0 = not waiting), and whether it has given up and published without it. */
    private var commonWaitSince = 0L
    private var commonGaveUp = false
    /** The free games that come with Parlor, as [LibEntry] keys: everyone has those, so they do not count as something in common. */
    private var freeGames: Set<String> = emptySet()
    /** Lists going out in pages, one every [Lobby.PAGE_GAP_MS]. */
    private val pageQueue = ArrayDeque<Pair<Int?, JSONObject>>()
    private var pumping = false
    /** Pages coming in, by kind and sender. */
    private val pagesIn = HashMap<String, GamePages>()
    /** Host: since when a streamed game's owner has been away (0 = here). */
    private var ownerAway = 0L
    /** Allow-list answers per (core, system, device kinds): the table rarely changes, so the JNI call is not repeated for every game on every publish. */
    private val peerMemo = HashMap<String, Boolean>()
    private val relay = RelayClient(relayBase) { onRelay(it) }

    val myMember: Member? get() = roster.members.firstOrNull { it.token == token }
    val inviteUrl: String? get() = code?.let { "$BASE/parlor/?c=$it" }
    val canStart: Boolean get() = isHost && !roster.pre && roster.allReady && roster.players.any { it.slots.isNotEmpty() }
    /** The name of whoever runs the streamed game, or of any member by token. */
    fun nameOfToken(t: String): String? = roster.members.firstOrNull { it.token == t }?.let { nameOf(it) }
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
        phase = Phase.Connecting; game = null; isHost = true; lobbyRoom = true; error = null; common = emptyList(); libs.clear(); resetLibState()
        refreshOwnLib()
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
        resetLibState(); refreshOwnLib()
        relay.connect(c, playerName)
    }

    fun leave() {
        ticking = false; main.removeCallbacksAndMessages(null)
        val d = driver; driver = null
        relay.close(emitIdle = false)
        // A driver handed to the emulator is closed with it; one that never launched is closed here.
        if (phase != Phase.Playing) d?.close()
        phase = Phase.Menu; roster = Roster(); code = null; peers = emptyList(); game = null; ready = false; error = null; endedWhy = null
        common = emptyList(); libs.clear(); lobbyRoom = false; resetLibState(); libGen++
        shelves.clear(); shelfGames = emptyList(); seat = null; ownerAway = 0; pageQueue.clear(); pumping = false; pagesIn.clear()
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
                    roster = if (myMember == null) roster.hello(token, myId, couch, false, PLATFORM).setCaps(token, MY_CAPS)
                    else roster.copy(members = roster.members.map { if (it.token == token) it.copy(peerId = myId) else it })
                    if (roster.pre) publishCommon()
                    publish()
                } else { libSent = false; sendHello(); maybeSendLib() }   // lib again after a reconnect, once the host has seated us
            }
            is RelayEvent.Joined -> peers = (peers.filter { it.id != e.peer.id } + e.peer).sortedBy { it.id }
            is RelayEvent.Renamed -> peers = peers.map { if (it.id == e.id) it.copy(name = e.name) else it }
            is RelayEvent.Left -> {
                pagesIn.keys.removeAll { it.endsWith("|${e.id}") }
                peers = peers.filter { it.id != e.id }; hostId = e.host
                if (isHost) { roster = roster.disconnected(e.id); pruneLibs(); if (roster.pre) publishCommon(); publish() }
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
                // (A streamed game runs on its owner's device alone, so any kind of device may come in.)
                if (!roster.pre && !roster.streaming && roster.members.none { it.token == tok }) {
                    NetplayDriver.peerProblem(roster.core, game?.systemId ?: "", roster.platforms + plat)?.let { why ->
                        dbg("refusing $plat: $why")
                        send(Control.refuse(tok, why), from); return
                    }
                }
                roster = roster.hello(tok, from, j.optInt("couch", 1), j.optBoolean("spec"), plat).setCaps(tok, Roster.decodeCaps(j.optJSONArray("cap"))); publish()
                if (roster.pre) publishCommon()
            }
            // Only the relay peer that holds the seat may speak for its token; a host's list and roster are trusted only from the host's relay peer.
            "lib" -> if (isHost && roster.pre && roster.owns(tok, from) && roster.members.any { it.token == tok && !it.spectator }) {
                pagesIn.getOrPut("lib|$from") { GamePages() }.add(j, Lobby.MAX_LIB)?.let { libs[tok] = it; publishCommon() }
            }
            "common" -> if (!isHost && from == hostId) pagesIn.getOrPut("common|$from") { GamePages() }.add(j, Lobby.MAX_LIB)?.let { common = it; shelfChanged() }
            // A player's library, from the connection that owns the seat, only while the table is open to it.
            "shelf" -> if (roster.pre && roster.shelf == Shelf.Open && roster.owns(tok, from) && roster.canStream(tok))
                pagesIn.getOrPut("shelf|$from") { GamePages() }.add(j, Lobby.MAX_SHELF)?.let { shelves[tok] = it; shelfChanged() }
            // Our way into the streamed game, only from the player the host's roster names as its owner. The page is always the relay's.
            "seat" -> if (roster.streaming && roster.owns(roster.own, from)) Lobby.seatInvite(j.optString("c", ""), j.optString("s", ""))?.let { seat = it }
            "over" -> if (isHost && roster.streaming && tok == roster.own && roster.owns(tok, from)) endStream()
            "suggest" -> if (isHost && roster.pre && roster.owns(tok, from)) {   // any member, spectators included
                val own = j.optString("own", "")
                if (own.isNotEmpty()) {
                    val want = Lobby.clean(LibEntry(j.optString("core", ""), j.optString("crc", ""), j.optString("title", ""), "")) ?: return
                    roster = roster.suggestFrom(tok, own, want, shelves[own].orEmpty()); publish()
                } else Lobby.validateSuggest(common, j.optString("core", ""), j.optString("crc", ""))?.let { roster = roster.suggest(tok, it); publish() }
            }
            "unsuggest" -> if (isHost && roster.owns(tok, from)) { roster = roster.unsuggest(tok); publish() }
            "refuse" -> if (!isHost && tok == token) end(UiMsg(raw = j.optString("why", "").take(300).ifEmpty { null }, res = R.string.np_refused))
            "ready" -> if (isHost && tok.isNotEmpty()) { roster = roster.setReady(tok, j.optBoolean("on")); publish() }
            "couch" -> if (isHost && tok.isNotEmpty()) { roster = roster.setCouch(tok, j.optInt("n", 1)); if (roster.pre) publishCommon(); publish() }
            "roster" -> if (!isHost && from == hostId) {
                val r = Roster.decode(j) ?: return
                if (r.pre && !roster.pre) libSent = false   // a new pre-game spell (the host went back to picking)
                if (roster.members.isEmpty() && r.started) joinedAfterStart = true
                val changed = r.core != roster.core || r.crc != roster.crc || r.title != roster.title || r.own != roster.own || r.pre != roster.pre
                val ended = roster.streaming && roster.started && !(r.streaming && r.started)
                val owner = nameOfToken(roster.own)
                roster = r
                if (ended) leaveStream(owner)
                shelfChanged()
                if (changed) {
                    // The host picked a game, or went back to picking: the old match-up no longer applies, and ready was cleared.
                    game = null; error = null
                    ready = myMember?.ready ?: false
                }
                resolveGame()
                maybeSendLib()
                if (r.streaming) { if (r.started && phase == Phase.Lobby && myMember != null) phase = Phase.Playing }   // the owner's `seat` message brings the way in
                else if (r.started && phase == Phase.Lobby && driver == null && myMember != null && game != null) launch()
            }
        }
    }

    private fun send(j: JSONObject, to: Int? = null) { relay.send(j.toString(), to) }

    /** Queues a list for the relay, replacing an older version of the same list still waiting to go to the same place. */
    private fun sendPages(pages: List<JSONObject>, to: Int?) {
        val t = pages.firstOrNull()?.optString("t") ?: return
        pageQueue.removeAll { it.first == to && it.second.optString("t") == t }
        pages.forEach { pageQueue.addLast(to to it) }
        if (!pumping) { pumping = true; pump() }
    }

    private fun pump() {
        val (to, j) = pageQueue.removeFirstOrNull() ?: run { pumping = false; return }
        send(j, to)
        main.postDelayed({ pump() }, Lobby.PAGE_GAP_MS)
    }

    private fun publish() { if (isHost) send(roster.toJson()) }

    private fun sendHello() {
        if (myId < 0) return
        lastHello = System.currentTimeMillis()
        send(Control.hello(token, couch, spectate, roster.core, roster.crc))
    }

    // ---- pre-game lobby -----------------------------------------------------------------------------------------------------

    /** This player's netplay-capable games: only core id, crc, title and system id; never a path or a file. Runs off the main thread (JNI allow-list check per game). */
    private fun computeOwnLib(games: List<Game>): List<LibEntry> = Lobby.outgoing(games.mapNotNull { g ->
        val core = coreOf(g)
        if (core.isEmpty() || NetplayDriver.unavailableReason(core, g.systemId) != null) null else LibEntry(core, g.crc32, g.title, g.systemId)
    })

    private fun libSignature(): Int = library().fold(0) { h, g -> 31 * h + g.id.hashCode() + 7 * g.crc32.hashCode() }

    private fun resetLibState() { lastLibSig = 0; ownLibCache = null; libSent = false; commonWaitSince = 0; commonGaveUp = false; peerMemo.clear() }

    /** Recompute [ownLibCache] on a worker thread, then tell the host (guest) or recompute the shared list (host). */
    private fun refreshOwnLib() {
        val gen = ++libGen
        val snapshot = library().toList()
        lastLibSig = libSignature()
        freeGames = snapshot.filter { it.starter }.map { freeKey(coreOf(it), it.crc32) }.toSet()
        thread {
            val own = computeOwnLib(snapshot)
            main.post { if (gen == libGen) { ownLibCache = own; ownLibChanged() } }
        }
    }

    private fun freeKey(core: String, crc: String) = core + "|" + crc.lowercase()

    private fun ownLibChanged() {
        if (isHost) { if (roster.pre) publishCommon() }
        else { libSent = false; maybeSendLib() }
    }

    /** Guest: send `lib` to the host once we are seated and the room is pre-game (D1). */
    private fun maybeSendLib() {
        val own = ownLibCache ?: return
        if (myId < 0 || !Lobby.shouldSendLib(isHost, roster.pre, myMember != null, spectate || myMember?.spectator == true, libSent)) return
        val (to, pages) = Lobby.libEnvelope(token, hostId, own) ?: return
        libSent = true
        sendPages(pages, to)
    }

    private fun pruneLibs() { val toks = roster.members.map { it.token }.toSet(); libs.keys.retainAll(toks) }

    private fun peerAllowed(e: LibEntry, platforms: List<String>): Boolean =
        peerMemo.getOrPut(e.core + "|" + e.sys + "|" + platforms.joinToString(",")) { NetplayDriver.peerProblem(e.core, e.sys, platforms) == null }

    /**
     * Host: recompute the games every seated player has and tell everyone. While a seated player's `lib` has not arrived the previous list stays
     * (no empty-list flicker); after [Lobby.COMMON_WAIT_MS] it is computed without them and again when their lib arrives.
     */
    private fun publishCommon() {
        if (!isHost || !roster.pre) return
        val mine = ownLibCache ?: return
        val seated = roster.players.filter { it.token != token }.map { it.token }
        val missing = Lobby.missingLibs(seated, libs).isNotEmpty()
        val now = System.currentTimeMillis()
        if (!missing) { commonWaitSince = 0; commonGaveUp = false } else if (commonWaitSince == 0L) commonWaitSince = now
        val platforms = roster.platforms + PLATFORM
        val list = Lobby.commonIfReady(mine, seated, libs, if (commonWaitSince == 0L) 0L else now - commonWaitSince) { e -> peerAllowed(e, platforms) } ?: return
        if (missing) commonGaveUp = true
        common = list
        sendPages(Control.common(common), null)
        // Nothing in common but the free games everyone has: open every player's library to the table.
        val shelf = Lobby.shelf(roster.members, list.count { freeKey(it.core, it.crc) !in freeGames })
        if (shelf != roster.shelf) {
            // Suggestions from someone's library go away with the shelves.
            roster = roster.copy(shelf = shelf, picks = if (shelf == Shelf.Open) roster.picks else roster.picks.filter { it.own.isEmpty() }); publish()
        }
        shelfChanged()
    }

    // ---- one player's game for the whole table (docs/NETPLAY.md, "Anyone's library") ------------------------------------------------

    /** The shelves or who is seated changed: rebuild the list (and empty it when the shelves close). */
    private fun shelfChanged() {
        if (!roster.pre || roster.shelf != Shelf.Open) shelves.clear() else shelves.keys.retainAll(roster.members.map { it.token }.toSet())
        val rows = Lobby.shelfRows(roster, shelves, common)
        if (rows != shelfGames) shelfGames = rows
    }

    fun suggestFrom(row: ShelfRow) {
        if (!roster.pre) return
        if (isHost) { roster = roster.suggestFrom(token, row.own, row.game, shelves[row.own].orEmpty()); publish() }
        else send(Control.suggestFrom(token, row.own, row.game))
    }

    /** Host: the table plays a game from someone's library, on their device, streamed to everyone else. */
    fun chooseFrom(row: ShelfRow) {
        if (!isHost || !roster.pre) return
        val next = roster.chooseStream(row.own, row.game, Lobby.ports(row.game.sys), shelves[row.own].orEmpty())
        if (!next.streaming) return
        error = null; game = null; ready = false
        roster = next; publish(); shelfChanged()
    }

    /** Host: the streamed game is over (its owner stopped it, is gone, or the host wants another one): everyone picks again. */
    fun endStream() {
        if (!isHost || !roster.streaming) return
        val who = nameOfToken(roster.own)
        roster = roster.endStream()
        ownerAway = 0; ready = false; game = null
        leaveStream(who)
        publishCommon(); publish()
    }

    /** This device is out of the streamed game and back in the room. */
    private fun leaveStream(who: String?) {
        seat = null; libSent = false
        if (phase != Phase.Playing) return
        phase = Phase.Lobby
        val n = if (who != null) UiMsg(R.string.np_stream_ended_by, listOf(who)) else UiMsg(R.string.np_stream_ended)
        notice = n; main.postDelayed({ if (notice === n) notice = null }, 4000)
    }

    /** "Let's play this": a member's suggestion (the host applies it to its own roster; a guest asks the host). */
    fun suggest(e: LibEntry) {
        if (!roster.pre) return
        if (isHost) { val canon = Lobby.validateSuggest(common, e.core, e.crc) ?: return; roster = roster.suggest(token, canon); publish() }
        else send(Control.suggest(token, e.core, e.crc))
    }

    fun withdraw() {
        if (isHost) { roster = roster.unsuggest(token); publish() } else send(Control.unsuggest(token))
    }

    /** Host: the table plays this game (a suggestion or any game in [common]). */
    fun choose(e: LibEntry) {
        if (!isHost || !roster.pre) return
        val canon = Lobby.validateSuggest(common, e.core, e.crc) ?: return
        val g = findGame(canon.core, canon.crc, canon.title)
        if (g == null) { error = UiMsg(R.string.np_host_missing, listOf(canon.title.ifEmpty { canon.core })); return }
        NetplayDriver.unavailableReason(canon.core, g.systemId)?.let { error = UiMsg.fromAllow(it); return }
        error = null; game = g; ready = false
        roster = roster.choose(canon, NetplayDriver.maxPlayers(canon.core)); publish()
    }

    /** Host: pick again, until the match has started. */
    fun backToPicking() {
        if (!isHost || !lobbyRoom || roster.started || roster.pre) return
        game = null; ready = false; error = null
        ownerAway = 0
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
        if (roster.streaming) { game = null; error = null; return }   // one player's copy is enough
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
        if (roster.pre && connected && myId >= 0 && libSignature() != lastLibSig) refreshOwnLib()   // the library changed while the room is picking
        if (isHost && roster.pre && commonWaitSince != 0L && !commonGaveUp) publishCommon()   // the 3 s wait for a late `lib` ran out
        if (isHost) {
            val alive = peers.map { it.id }.toSet()
            val gone = roster.members.filter { it.peerId >= 0 && it.peerId !in alive && it.token != token }
            if (gone.isNotEmpty()) { gone.forEach { roster = roster.disconnected(it.peerId) }; pruneLibs(); if (roster.pre) publishCommon(); publish() }
        }
        if (isHost && roster.streaming) {
            val o = roster.members.firstOrNull { it.token == roster.own }
            val now = System.currentTimeMillis()
            if (o == null) endStream()                                       // left before the start: their game went with them
            else if (o.peerId >= 0) ownerAway = 0
            else if (ownerAway == 0L) ownerAway = now
            else if (now - ownerAway > Lobby.OWNER_GRACE_MS) endStream()     // a phone switching apps or a short network drop gets this long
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
        roster = roster.started(); publish()
        if (roster.streaming) phase = Phase.Playing else launch()   // a streamed game's owner sends our `seat` as soon as it runs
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
