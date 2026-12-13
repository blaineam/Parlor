// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor

import java.nio.ByteBuffer

/** JNI surface of parlor-host (see cpp/parlor_jni.c). Handles are opaque `PHCore*` values. */
object Native {
    init { System.loadLibrary("parlor_jni") }

    external fun open(corePath: String, systemDir: String, saveDir: String): Long
    external fun lastError(): String
    external fun load(h: Long, name: String, data: ByteArray?): Int
    external fun close(h: Long)
    /** baseW, baseH, maxW, maxH, aspect, fps, sampleRate */
    external fun avInfo(h: Long, out: DoubleArray)
    external fun run(h: Long)
    external fun reset(h: Long)
    external fun frame(h: Long, lastSeq: Long, dst: ByteBuffer, dims: IntArray): Long
    external fun audio(h: Long, out: ShortArray, frames: Int): Int
    external fun input(h: Long, port: Int, mask: Int, lx: Int, ly: Int, rx: Int, ry: Int)
    /** What the core wants the port's motors to do now: strong << 16 | weak (0 = off). */
    external fun rumble(h: Long, port: Int): Int
    external fun saveState(h: Long): ByteArray?
    external fun loadState(h: Long, data: ByteArray): Int
    external fun serializeSize(h: Long): Int
    external fun chtParse(text: String): String?
    external fun cheatAnalyze(h: Long, system: String, code: String): String?
    external fun cheatSet(h: Long, index: Int, on: Int, system: String, code: String): Int
    external fun cheatClear(h: Long)
    external fun rewindConfigure(h: Long, fine: Int, coarse: Int, budget: Long, finePct: Int, fineMax: Long, coarseMax: Long)
    external fun rewindClear(h: Long)
    external fun rewindAvailable(h: Long): Int
    external fun rewindStep(h: Long, steps: Int): Int
    external fun rewindEnd(h: Long): Int
    external fun rewindJump(h: Long, frames: Long): Long
    external fun rewindReach(h: Long, fine: Int): Double
    external fun sramRead(h: Long): ByteArray?
    external fun sramWrite(h: Long, data: ByteArray)

    /** The core's option catalog as JSON (see parlor_host.h), or null. */
    external fun optionsJson(h: Long): String?
    external fun optionsChanged(h: Long): Int
    external fun setOption(h: Long, key: String, value: String)
    external fun optionReset(h: Long, key: String): Int

    // ---- RetroAchievements (rcheevos via the host shim): the shim never networks, the app answers raHttpPoll requests ----
    external fun raStart(): String
    external fun raSetHost(host: String?)
    /** Next pending request as [id, url, post-or-null], or null. */
    external fun raHttpPoll(): Array<String?>?
    external fun raHttpComplete(id: Long, status: Int, body: ByteArray?)
    /** [type, id, points, a, b, result, title, text, url] or null. */
    external fun raPoll(): Array<String>?
    external fun raLoginPassword(user: String, password: String)
    external fun raLoginToken(user: String, token: String)
    external fun raLogout()
    external fun raLoadGame(core: Long, console: Int, path: String, data: ByteArray?)
    external fun raUnload()
    /** [id, numCore, numUnlocked, pointsCore, pointsUnlocked, richPresence, leaderboards, title, badge] or null. */
    external fun raGame(): Array<String>?
    external fun raSetHardcore(on: Int)
    external fun raHardcore(): Int
    external fun raFrame()
    external fun raIdle()
    external fun raReset()
    external fun raFramesUntilPause(): Int
    /** 12 strings per achievement (see parlor_jni.c). */
    external fun raAchievements(): Array<String>
    external fun raRichPresence(): String
    external fun raLeaderboards(): Array<String>
    external fun raFetchLeaderboard(id: Int, count: Int)
    external fun raLeaderboardEntries(): Array<String>
    external fun raProgress(): ByteArray?
    external fun raRestoreProgress(data: ByteArray?)
    external fun raSystemAllowed(core: String, console: Int): Int
    external fun raSettingAllowed(core: String, key: String, value: String): Int
    external fun coreName(h: Long): String
    external fun rewindBlocked(h: Long, blocked: Int)

    // ---- remote play (parlor-netplay): sans-IO, the app owns the relay socket ----
    /** Switch the core to its deterministic configuration; call after [open], before [load]. */
    external fun enterNetplayMode(h: Long)
    external fun pnNew(configJson: String): Long
    external fun pnFree(s: Long)
    /** 1 advanced a frame, 0 stalled, 2 waiting for the host's state, -1 failed. */
    external fun pnTick(s: Long, core: Long, masks: IntArray, nowMs: Long): Int
    external fun pnHandle(s: Long, from: Long, text: ByteArray, nowMs: Long)
    /** Next message for the relay as UTF-8 (null when none); to[0] = peer id or -1 for everyone. */
    external fun pnNextOut(s: Long, nowMs: Long, to: LongArray): ByteArray?
    external fun pnStatus(s: Long): ByteArray?
    external fun pnTimeScale(s: Long): Double
    /** Plain-language reason this game cannot be played remotely, or null when it can. */
    external fun pnCheckContent(core: String, system: String): String?
    external fun pnCheckPeers(core: String, system: String, platformsCsv: String): String?
    external fun pnMaxPlayers(core: String): Int
}

/** libretro RETRO_DEVICE_ID_JOYPAD_* bit positions (same wire format as Apple and netplay). */
object Pad {
    const val B = 1 shl 0; const val Y = 1 shl 1; const val SELECT = 1 shl 2; const val START = 1 shl 3
    const val UP = 1 shl 4; const val DOWN = 1 shl 5; const val LEFT = 1 shl 6; const val RIGHT = 1 shl 7
    const val A = 1 shl 8; const val X = 1 shl 9; const val L = 1 shl 10; const val R = 1 shl 11
    const val L2 = 1 shl 12; const val R2 = 1 shl 13; const val L3 = 1 shl 14; const val R3 = 1 shl 15

    fun byName(n: String): Int = when (n) {
        "a" -> A; "b" -> B; "x" -> X; "y" -> Y; "l" -> L; "r" -> R; "l2" -> L2; "r2" -> R2; "l3" -> L3; "r3" -> R3
        "start" -> START; "select" -> SELECT; "up" -> UP; "down" -> DOWN; "left" -> LEFT; "right" -> RIGHT
        else -> 0
    }
}
