// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.flash

import java.util.zip.Inflater

/**
 * What a `.swf` file is, read from its header alone (port of Apple's `FlashFormat` and the desktop `parlor_import::flash`).
 * Extensions lie and zips hold renamed files; the three letter signature does not.
 */
object FlashSwf {
    enum class Packing { None, Zlib, Lzma }
    data class Header(val packing: Packing, val version: Int, val declaredLength: Long)

    /** The header, or null when these bytes are not a Flash movie: "FWS", "CWS" or "ZWS", version 1 to 50, declared length at least 12. */
    fun sniff(head: ByteArray): Header? {
        if (head.size < 8) return null
        val packing = when {
            head[0] == 0x46.toByte() && head[1] == 0x57.toByte() && head[2] == 0x53.toByte() -> Packing.None
            head[0] == 0x43.toByte() && head[1] == 0x57.toByte() && head[2] == 0x53.toByte() -> Packing.Zlib
            head[0] == 0x5A.toByte() && head[1] == 0x57.toByte() && head[2] == 0x53.toByte() -> Packing.Lzma
            else -> return null
        }
        val version = head[3].toInt() and 0xFF
        if (version !in 1..50) return null
        val length = (head[4].toLong() and 0xFF) or ((head[5].toLong() and 0xFF) shl 8) or ((head[6].toLong() and 0xFF) shl 16) or ((head[7].toLong() and 0xFF) shl 24)
        if (length < 12) return null
        return Header(packing, version, length)
    }

    fun isMovie(head: ByteArray) = sniff(head) != null

    /** The stage size in pixels for plain and zlib movies (LZMA ones report none), or null. */
    fun stageSize(data: ByteArray): Pair<Int, Int>? {
        val h = sniff(data) ?: return null
        val body: ByteArray = when (h.packing) {
            Packing.None -> data.copyOfRange(8, minOf(data.size, 8 + 32))
            Packing.Lzma -> return null
            Packing.Zlib -> {
                val inf = Inflater()
                try {
                    inf.setInput(data, 8, minOf(data.size - 8, 4096))
                    val out = ByteArray(32)
                    val n = try { inf.inflate(out) } catch (_: Exception) { 0 }
                    if (n <= 0) return null
                    out.copyOf(n)
                } finally { inf.end() }
            }
        }
        return rect(body)
    }

    /** The width and height of a leading SWF RECT (twips, 20 to the pixel). */
    fun rect(b: ByteArray): Pair<Int, Int>? {
        if (b.isEmpty()) return null
        val bits = (b[0].toInt() and 0xFF) shr 3
        if (bits < 1 || bits > 31) return null
        if (b.size < (5 + 4 * bits + 7) / 8) return null
        var pos = 5
        fun read(): Int {
            var v = 0
            repeat(bits) {
                val byte = b[pos shr 3].toInt() and 0xFF
                v = (v shl 1) or ((byte shr (7 - (pos and 7))) and 1); pos++
            }
            if (v and (1 shl (bits - 1)) != 0) v -= 1 shl bits
            return v
        }
        val xmin = read(); val xmax = read(); val ymin = read(); val ymax = read()
        val w = (xmax - xmin) / 20; val h = (ymax - ymin) / 20
        if (w <= 0 || h <= 0 || w > 8192 || h > 8192) return null
        return w to h
    }
}
