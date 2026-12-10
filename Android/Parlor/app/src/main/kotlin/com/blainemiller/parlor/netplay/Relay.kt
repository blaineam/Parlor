// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.netplay

import android.os.Handler
import android.os.Looper
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import org.json.JSONObject
import java.util.concurrent.TimeUnit
import kotlin.math.min
import kotlin.math.pow
import kotlin.random.Random

data class Peer(val id: Int, val name: String)

enum class Conn { Idle, Connecting, Connected, Reconnecting }

/** Why the relay could not be used; the UI maps each to a localized sentence. */
enum class RelayFail { Unreachable, NotFound, Full, BadCode }

sealed interface RelayEvent {
    data class State(val state: Conn) : RelayEvent
    /** Sent on every (re)connect. [me] may differ after a reconnect. */
    data class Welcome(val me: Int, val host: Int, val peers: List<Peer>) : RelayEvent
    data class Joined(val peer: Peer) : RelayEvent
    data class Renamed(val id: Int, val name: String) : RelayEvent
    /** [host] is the new host id (host migration), -1 when the room is empty. */
    data class Left(val id: Int, val host: Int) : RelayEvent
    data class Message(val from: Int, val data: JSONObject) : RelayEvent
    /** The first connection could not be made (or reconnecting gave up). */
    data class Failed(val why: RelayFail) : RelayEvent
}

/**
 * Client for the Tether relay (github.com/blaineam/Tether, relay/README.md): `GET /api/new` for a code, then a WebSocket at `/ws/CODE`.
 * Same behaviour as the Apple `RelayClient`: ping every 20 s, reconnect with exponential backoff (0.5 s, cap 8 s, 12 tries).
 * Events arrive on the main thread.
 */
class RelayClient(private val base: String, private val onEvent: (RelayEvent) -> Unit) {
    private val main = Handler(Looper.getMainLooper())
    private val http = OkHttpClient.Builder().pingInterval(20, TimeUnit.SECONDS).connectTimeout(10, TimeUnit.SECONDS).readTimeout(0, TimeUnit.SECONDS).build()
    @Volatile private var socket: WebSocket? = null
    private var code: String? = null
    private var name: String = "Player"
    private var attempt = 0
    private var generation = 0
    @Volatile private var open = false

    private fun emit(e: RelayEvent) { main.post { onEvent(e) } }

    /** Blocking: call off the main thread. Returns a fresh room code, or null. */
    fun newCode(): String? = try {
        http.newCall(Request.Builder().url("$base/api/new").build()).execute().use { r ->
            if (!r.isSuccessful) null else JSONObject(r.body?.string() ?: "").optString("code").takeIf { it.isNotEmpty() }?.let { InviteLink.normalize(it) }
        }
    } catch (e: Exception) { null }

    fun connect(code: String, name: String) {
        close(emitIdle = false)
        this.code = InviteLink.normalize(code); this.name = name; attempt = 0
        emit(RelayEvent.State(Conn.Connecting))
        open(first = true)
    }

    private fun wsUrl(code: String) = base.replaceFirst("https://", "wss://").replaceFirst("http://", "ws://") + "/ws/$code"

    private fun open(first: Boolean) {
        val c = code ?: return
        val gen = ++generation
        socket = http.newWebSocket(Request.Builder().url(wsUrl(c)).build(), object : WebSocketListener() {
            override fun onOpen(ws: WebSocket, response: Response) {
                if (gen != generation) return
                open = true; attempt = 0
                ws.send(JSONObject().put("t", "name").put("name", name).toString())
            }
            override fun onMessage(ws: WebSocket, text: String) { if (gen == generation) handle(text) }
            override fun onClosing(ws: WebSocket, code: Int, reason: String) { ws.close(1000, null) }
            override fun onClosed(ws: WebSocket, code: Int, reason: String) { dropped(gen, first, null) }
            override fun onFailure(ws: WebSocket, t: Throwable, response: Response?) { dropped(gen, first, response?.code) }
        })
    }

    private fun dropped(gen: Int, first: Boolean, status: Int?) {
        if (gen != generation) return
        val wasOpen = open
        open = false
        if (code == null) return
        if (first && !wasOpen) {
            code = null
            emit(RelayEvent.Failed(when (status) { 404 -> RelayFail.NotFound; 400 -> RelayFail.BadCode; 409, 403, 429 -> RelayFail.Full; else -> RelayFail.Unreachable }))
            emit(RelayEvent.State(Conn.Idle)); return
        }
        attempt += 1
        if (attempt > 12) { code = null; emit(RelayEvent.Failed(RelayFail.Unreachable)); emit(RelayEvent.State(Conn.Idle)); return }
        emit(RelayEvent.State(Conn.Reconnecting))
        val delay = min(8.0, 0.5 * 2.0.pow(attempt - 1)) * (1 + Random.nextDouble(-0.25, 0.25))
        main.postDelayed({ if (gen == generation && code != null) open(first = false) }, (delay * 1000).toLong())
    }

    private fun peer(o: JSONObject?): Peer? = if (o == null || !o.has("id")) null else Peer(o.optInt("id"), o.optString("name", "Player").take(40))

    private fun handle(text: String) {
        val o = try { JSONObject(text) } catch (e: Exception) { return }
        when (o.optString("t")) {
            "welcome" -> {
                val arr = o.optJSONArray("peers")
                val peers = (0 until (arr?.length() ?: 0)).mapNotNull { peer(arr!!.optJSONObject(it)) }.sortedBy { it.id }
                emit(RelayEvent.Welcome(o.optInt("id"), o.optInt("host"), peers)); emit(RelayEvent.State(Conn.Connected))
            }
            "join" -> peer(o.optJSONObject("peer"))?.let { emit(RelayEvent.Joined(it)) }
            "rename" -> emit(RelayEvent.Renamed(o.optInt("id"), o.optString("name", "Player").take(40)))
            "leave" -> emit(RelayEvent.Left(o.optInt("id"), if (o.isNull("host")) -1 else o.optInt("host", -1)))
            "msg" -> o.optJSONObject("data")?.let { emit(RelayEvent.Message(o.optInt("from"), it)) }
        }
    }

    fun setName(n: String) { name = n; socket?.send(JSONObject().put("t", "name").put("name", n).toString()) }

    /** [data] must be valid JSON text. Omit [to] to broadcast. */
    fun send(data: String, to: Int? = null): Boolean {
        val ws = socket ?: return false
        if (!open) return false
        return ws.send("{\"t\":\"msg\",\"data\":$data" + (to?.let { ",\"to\":$it" } ?: "") + "}")
    }

    fun close(emitIdle: Boolean = true) {
        code = null; open = false; generation++
        socket?.close(1000, null); socket = null
        main.removeCallbacksAndMessages(null)
        if (emitIdle) emit(RelayEvent.State(Conn.Idle))
    }
}
