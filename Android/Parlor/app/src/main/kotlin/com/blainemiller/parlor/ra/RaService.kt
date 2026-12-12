// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.ra

import android.content.Context
import android.util.Log
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.mutableStateListOf
import com.blainemiller.parlor.Native
import com.blainemiller.parlor.R
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors

/** RetroAchievements console ids (rcheevos rc_consoles.h), as on Apple. Null where RA has no set for the system. */
object RaConsole {
    fun of(systemId: String): Int? = when (systemId) {
        "nes" -> 7; "snes" -> 3; "gb" -> 4; "gbc" -> 6; "gba" -> 5; "atari2600" -> 25; "atari7800" -> 51; "atari5200" -> 50; "lynx" -> 13
        "pce", "supergrafx" -> 8; "ngpc" -> 14; "wswan" -> 53; "vb" -> 28; "pokemini" -> 24; "jaguar" -> 17; "uzebox" -> 80; "psx" -> 12
        "genesis" -> 1; "sg1000" -> 33; "n64" -> 2; "ds" -> 18; "psp" -> 41
        else -> null
    }
}

data class RaAchievement(
    val id: Int, val title: String, val detail: String, val points: Int, val type: Int, val unlockedSoft: Boolean, val unlockedHard: Boolean,
    val unlockTime: Long, val progress: String, val badge: String,
) { val unlocked get() = unlockedSoft || unlockedHard }

data class RaSummary(val gameId: Int, val title: String, val badge: String, val total: Int, val unlocked: Int, val pointsTotal: Int, val pointsUnlocked: Int, val richPresence: Boolean)

/** On-screen notification. The palette is mint / cyan / violet: never yellow or gold. */
data class RaToast(val kind: Kind, val title: String, val subtitle: String, val points: Int = 0, val badge: String = "", val id: String = UUID.randomUUID().toString()) {
    enum class Kind { Achievement, Leaderboard, Info, Warning, Completed }
}

sealed interface RaLogin {
    data object SignedOut : RaLogin
    data object SigningIn : RaLogin
    data class SignedIn(val name: String, val score: Int) : RaLogin
    data class Failed(val message: String) : RaLogin
}
sealed interface RaGameState {
    data object None : RaGameState
    data object Loading : RaGameState
    data object Ready : RaGameState
    data class Unavailable(val reason: Reason) : RaGameState
    enum class Reason { NoSet, CoreNotAllowed, NotSignedIn, Server }
}

/**
 * RetroAchievements for the running game. rcheevos (via the host shim) does the rules and hashing; this supplies HTTP, the
 * Keystore-sealed token, notifications and the offline behaviour. [frame]/[idle]/[reset] run on the emulation thread (under the
 * emulator's core lock); everything that touches observable state runs on the main thread (events are polled there).
 */
object RaService {
    private const val TAG = "Parlor"
    private lateinit var app: Context
    private lateinit var prefs: android.content.SharedPreferences
    private lateinit var vault: RaVault
    private lateinit var network: RaNetwork
    private lateinit var snapshots: RaSnapshots
    private val workers = Executors.newCachedThreadPool()
    private val main = android.os.Handler(android.os.Looper.getMainLooper())
    private var started = false
    private var deferredProgress: ByteArray? = null
    private var consoleOfGame = 0

    var enabled by mutableStateOf(true)
    /** Hardcore: no save-state loading, cheats or rewind while a game is loaded with RA. */
    var hardcoreWanted by mutableStateOf(false)
    var showNotifications by mutableStateOf(true)
    var login by mutableStateOf<RaLogin>(RaLogin.SignedOut); private set
    var gameState by mutableStateOf<RaGameState>(RaGameState.None); private set
    var summary by mutableStateOf<RaSummary?>(null); private set
    val toasts = mutableStateListOf<RaToast>()
    var pending by mutableIntStateOf(0); private set
    var hardcoreOn by mutableStateOf(false); private set
    /** Games played once with RetroAchievements on, most recent first: their lists can be read outside a game and offline. */
    var savedGames by mutableStateOf<List<RaSnapshot>>(emptyList()); private set
    /** Top scores of the leaderboard last asked for; null while loading, [lbFailed] when the fetch did not answer. */
    var lbEntries by mutableStateOf<List<RaEntry>?>(null); private set
    var lbFailed by mutableStateOf(false); private set
    private var lbWanted = -1
    /** The player resets the emulated system when hardcore switches on mid-game. */
    @Volatile var onResetRequested: (() -> Unit)? = null
    private var username: String?
        get() = prefs.getString("user", null)
        set(v) { prefs.edit().putString("user", v).apply() }

    @Synchronized fun init(ctx: Context) {
        if (started) return
        app = ctx.applicationContext
        prefs = app.getSharedPreferences("ra", Context.MODE_PRIVATE)
        vault = RaVault(app)
        enabled = prefs.getBoolean("enabled", true); hardcoreWanted = prefs.getBoolean("hardcore", false); showNotifications = prefs.getBoolean("toasts", true)
        val raDir = File(app.filesDir, "ra").also { it.mkdirs() }
        network = RaNetwork(raDir) { u -> vault.token(u) }
        snapshots = RaSnapshots(raDir); RaBadges.dir = File(raDir, "badges").also { it.mkdirs() }
        network.onOutboxChanged = { n -> main.post { pending = n } }
        pending = network.outbox().size
        refreshSaved()
        val clause = Native.raStart()
        network.userAgent = "Parlor/${com.blainemiller.parlor.BuildConfig.VERSION_NAME} $clause"
        started = true
        pump()
    }

    fun changeEnabled(v: Boolean) { enabled = v; prefs.edit().putBoolean("enabled", v).apply() }
    fun changeHardcore(v: Boolean) { hardcoreWanted = v; prefs.edit().putBoolean("hardcore", v).apply(); Native.raSetHardcore(if (v) 1 else 0); hardcoreOn = hardcoreActive }
    fun changeNotifications(v: Boolean) { showNotifications = v; prefs.edit().putBoolean("toasts", v).apply() }

    /** Debug builds only: point rcheevos at a local test server (the CI lane); null restores the real host. */
    fun debugHost(host: String?) { Native.raSetHost(host) }

    // ---- account ----
    fun signIn(user: String, password: String) {
        login = RaLogin.SigningIn; username = user
        Native.raLoginPassword(user, password)
    }
    fun resumeSession() {
        val u = username ?: return
        if (!enabled || (login != RaLogin.SignedOut && login !is RaLogin.Failed)) return
        val t = vault.token(u) ?: return
        login = RaLogin.SigningIn
        Native.raLoginToken(u, t)
    }
    fun signOut() {
        Native.raUnload(); Native.raLogout()
        username?.let { vault.delete(it) }
        snapshots.clear(); savedGames = emptyList()
        username = null; login = RaLogin.SignedOut; gameState = RaGameState.None; summary = null
    }
    val hasSavedAccount get() = username != null
    val signedIn get() = login is RaLogin.SignedIn
    /** Hardcore will probably apply to the game about to start (the load is asynchronous): skip resume and cheats up front. */
    val hardcoreLikely get() = enabled && hardcoreWanted && hasSavedAccount
    val hardcoreActive: Boolean get() = (gameState == RaGameState.Ready || gameState == RaGameState.Loading) && Native.raHardcore() == 1
    /** True when the rules say cheats / state loading / rewind are off right now. */
    val locked get() = hardcoreLikely || hardcoreActive

    // ---- game lifecycle ----
    /** Hash and identify the game and start the achievement session. Never blocks: results arrive as events. */
    fun begin(systemId: String, core: Long, path: String, data: ByteArray?) {
        gameState = RaGameState.None; summary = null
        if (!enabled) return
        val console = RaConsole.of(systemId) ?: run { gameState = RaGameState.Unavailable(RaGameState.Reason.NoSet); return }
        resumeSession()
        if (!hasSavedAccount) return
        if (Native.raSystemAllowed(Native.coreName(core), console) != 1) { gameState = RaGameState.Unavailable(RaGameState.Reason.CoreNotAllowed); return }
        consoleOfGame = console
        gameState = RaGameState.Loading
        Native.raSetHardcore(if (hardcoreWanted) 1 else 0)
        Native.raLoadGame(core, console, path, data)
    }

    fun end() {
        if (gameState != RaGameState.None) Native.raUnload()
        gameState = RaGameState.None; summary = null; onResetRequested = null; deferredProgress = null; hardcoreOn = false
    }

    // Emulation thread.
    fun frame() { if (gameState == RaGameState.Ready || gameState == RaGameState.Loading) Native.raFrame() }
    fun idle() { if (gameState != RaGameState.None) Native.raIdle() }
    fun reset() { if (gameState != RaGameState.None) Native.raReset() }

    /** Frames to wait before pausing is allowed in hardcore (0 = fine). */
    fun framesUntilPauseAllowed(): Int = if (hardcoreActive) Native.raFramesUntilPause() else 0

    // ---- progress carried in save states (softcore) ----
    fun progressData(): ByteArray? = if (gameState == RaGameState.Ready) Native.raProgress() else null
    /** Null when the state has no sidecar (saved before RA was on): achievements re-arm from scratch. */
    fun restoreProgress(d: ByteArray?) {
        if (gameState != RaGameState.Ready) { deferredProgress = d; return }
        Native.raRestoreProgress(d)
    }

    fun achievements(): List<RaAchievement> {
        if (gameState != RaGameState.Ready) return emptyList()
        val a = Native.raAchievements()
        return (0 until a.size / 12).map { i ->
            val o = i * 12
            val u = a[o + 2].toIntOrNull() ?: 0
            RaAchievement(a[o].toIntOrNull() ?: 0, a[o + 7], a[o + 8], a[o + 1].toIntOrNull() ?: 0, a[o + 3].toIntOrNull() ?: 0, u and 1 != 0, u and 2 != 0,
                a[o + 6].toLongOrNull() ?: 0, a[o + 9], a[o + 10])
        }
    }
    fun richPresence(): String = if (gameState == RaGameState.Ready) Native.raRichPresence() else ""

    fun leaderboards(): List<RaBoard> {
        if (gameState != RaGameState.Ready) return emptyList()
        val a = Native.raLeaderboards()
        return (0 until a.size / 4).map { i -> val o = i * 4; RaBoard(a[o].toIntOrNull() ?: 0, a[o + 2], a[o + 3], a[o + 1] == "1") }
    }
    /** Asks RetroAchievements for the top 10 (needs a connection; the answer arrives as an event). */
    fun fetchLeaderboard(id: Int) { lbWanted = id; lbEntries = null; lbFailed = false; if (gameState == RaGameState.Ready) Native.raFetchLeaderboard(id, 10) else lbFailed = true }

    private fun refreshSaved() { savedGames = snapshots.all() }
    fun savedGame(gameId: Int): RaSnapshot? = savedGames.firstOrNull { it.summary.gameId == gameId }

    /** Keeps the list as it is now (and the badge pictures) so it opens offline and outside the game. */
    private fun saveSnapshot() {
        val sum = summary ?: return
        val list = achievements()
        if (list.isEmpty()) return
        val snap = RaSnapshot(sum, list, System.currentTimeMillis())
        workers.execute {
            runCatching { snapshots.save(snap) }
            (listOf(sum.badge) + list.map { it.badge }).filter { it.isNotEmpty() && !RaBadges.has(it) }.forEach { RaBadges.bitmap(it) }
            main.post { refreshSaved() }
        }
    }

    private fun refreshedSummary(): RaSummary? = Native.raGame()?.let { g ->
        RaSummary(g[0].toInt(), g[7], g[8], g[1].toInt(), g[2].toInt(), g[3].toInt(), g[4].toInt(), g[5] != "0")
    }

    // ---- events ----
    private fun pump() {
        while (true) {
            val r = Native.raHttpPoll() ?: break
            val id = r[0]!!.toLong(); val url = r[1]!!; val post = r[2]
            workers.execute { network.perform(url, post) { status, body -> Native.raHttpComplete(id, status, body) } }
        }
        while (true) { handle(Native.raPoll() ?: break) }
        main.postDelayed(::pump, 150)
    }

    private fun push(t: RaToast) {
        if (!showNotifications) return
        Log.i(TAG, "ra toast shown: ${t.kind} ${t.title}")
        toasts.add(t); if (toasts.size > 4) toasts.removeAt(0)
        main.postDelayed({ toasts.removeAll { it.id == t.id } }, 4500)
    }

    private fun handle(e: Array<String>) {
        val type = e[0].toInt(); val id = e[1].toIntOrNull() ?: 0; val points = e[2].toIntOrNull() ?: 0
        val result = e[5].toIntOrNull() ?: 0; val title = e[6]; val text = e[7]; val url = e[8]
        when (type) {
            1 -> if (result == 0) {   // login ok: text is the token
                username?.let { vault.save(it, text) }
                login = RaLogin.SignedIn(title, points)
                username?.let { u -> vault.token(u)?.let { t -> workers.execute { network.flushOutbox(u, t) } } }
            } else {
                login = RaLogin.Failed(text)
                if (gameState == RaGameState.Loading) gameState = RaGameState.Unavailable(RaGameState.Reason.NotSignedIn)
            }
            2 -> if (result == 0) {   // game loaded
                summary = refreshedSummary(); gameState = RaGameState.Ready
                deferredProgress?.let { Native.raRestoreProgress(it); deferredProgress = null }
                hardcoreOn = Native.raHardcore() == 1
                saveSnapshot()
                Log.i(TAG, "ra game ready hardcore=$hardcoreOn")
                summary?.let { push(RaToast(RaToast.Kind.Info, it.title, str(R.string.ra_toast_loaded, it.unlocked, it.total, str(if (hardcoreOn) R.string.ra_hardcore_word else R.string.ra_softcore_word)), badge = it.badge)) }
            } else gameState = RaGameState.Unavailable(RaGameState.Reason.Server)
            3 -> { push(RaToast(RaToast.Kind.Achievement, title, text, points, url)); summary = refreshedSummary() ?: summary; saveSnapshot(); Log.i(TAG, "ra unlocked $id") }
            4 -> push(RaToast(RaToast.Kind.Leaderboard, str(R.string.ra_lb_started), title))
            5 -> push(RaToast(RaToast.Kind.Warning, str(R.string.ra_lb_failed), title))
            6 -> push(RaToast(RaToast.Kind.Leaderboard, str(R.string.ra_lb_submitted), title))
            16 -> { Log.i(TAG, "ra reset requested"); push(RaToast(RaToast.Kind.Info, str(R.string.ra_hc_on), str(R.string.ra_hc_reset))); onResetRequested?.invoke() }
            17 -> push(RaToast(RaToast.Kind.Completed, str(R.string.ra_completed), title))
            18 -> push(RaToast(RaToast.Kind.Warning, str(R.string.ra_server_error), text))
            19 -> push(RaToast(RaToast.Kind.Warning, str(R.string.ra_offline), str(R.string.ra_offline_sub)))
            21 -> if (id != lbWanted) Unit else if (result == 0) {
                val a = Native.raLeaderboardEntries()
                lbEntries = (0 until a.size / 3).map { i -> RaEntry(a[i * 3].toIntOrNull() ?: 0, a[i * 3 + 1], a[i * 3 + 2]) }; lbFailed = false
                Log.i(TAG, "ra leaderboard $id entries=${lbEntries?.size}")
            } else { lbEntries = null; lbFailed = true; Log.i(TAG, "ra leaderboard $id failed") }
            20 -> push(RaToast(RaToast.Kind.Info, str(R.string.ra_online), str(R.string.ra_online_sub)))
        }
    }

    private fun str(id: Int, vararg a: Any) = app.getString(id, *a)

    fun dismiss(t: RaToast) { toasts.removeAll { it.id == t.id } }
}
