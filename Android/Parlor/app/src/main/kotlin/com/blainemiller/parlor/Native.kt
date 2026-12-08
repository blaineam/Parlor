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
    external fun sramRead(h: Long): ByteArray?
    external fun sramWrite(h: Long, data: ByteArray)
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
