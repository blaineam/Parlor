// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.identify

import java.io.File
import java.io.InputStream
import java.security.MessageDigest
import java.util.zip.CRC32

/**
 * Hashes a game the way the No-Intro / Redump databases do: the database holds the CRC-32 / SHA-1 of the clean dump, so copier headers (iNES, SNES,
 * PC Engine, Lynx, A7800), interleaved Mega Drive dumps (.smd) and byte-swapped N64 dumps (.v64, .n64) are normalised first. Streams in 1 MiB
 * chunks and never holds a whole file in memory. Port of the Apple app's `ROMHasher`.
 */
object RomHasher {
    data class Digest(val crc32: String, val sha1: String)

    sealed interface Transform {
        data object None : Transform
        data class Skip(val n: Int) : Transform
        /** v64: 16-bit pairs swapped. */
        data object N64ByteSwapped : Transform
        /** n64: 32-bit words reversed. */
        data object N64Little : Transform
        /** 512-byte header, then 16 KiB blocks (odd bytes first half, even bytes second half). */
        data object Smd : Transform
    }

    const val SMD_BLOCK = 16384

    /** The ways this file may be hashed, the raw file first. [head] is at least the first 0x200 bytes (or the whole file if smaller). */
    fun transforms(system: String, head: ByteArray, size: Long): List<Transform> {
        val out = arrayListOf<Transform>(Transform.None)
        val h = head.copyOf(minOf(16, head.size))
        fun starts(s: String) = h.size >= s.length && s.indices.all { h[it] == s[it].code.toByte() }
        when (system) {
            "nes" -> if ((starts("NES\u001A") || starts("FDS\u001A")) && size > 16) out += Transform.Skip(16)
            "snes" -> if (size % 1024 == 512L && size > 512) out += Transform.Skip(512)
            "pce" -> if (size % 8192 == 512L && size > 512) out += Transform.Skip(512)
            "lynx" -> if (starts("LYNX") && size > 64) out += Transform.Skip(64)
            "atari7800" -> if (h.size > 1 && h[1] == 0x41.toByte() && size > 128) out += Transform.Skip(128)
            "genesis" -> if (isSmd(head, size)) out += Transform.Smd
            "n64" -> if (h.size >= 4) {
                val b = h.map { it.toInt() and 0xFF }
                if (b[0] == 0x37 && b[1] == 0x80 && b[2] == 0x40 && b[3] == 0x12) out += Transform.N64ByteSwapped
                else if (b[0] == 0x40 && b[1] == 0x12 && b[2] == 0x37 && b[3] == 0x80) out += Transform.N64Little
            }
        }
        return out
    }

    /** Super Magic Drive dump: 512-byte header with 0xAA 0xBB at offsets 8 and 9, then whole 16 KiB blocks. */
    fun isSmd(head: ByteArray, size: Long): Boolean {
        if (head.size < 10 || head[8] != 0xAA.toByte() || head[9] != 0xBB.toByte()) return false
        return size > 512 && (size - 512) % SMD_BLOCK == 0L
    }

    private fun deinterleave(block: ByteArray, out: java.io.ByteArrayOutputStream) {
        val half = block.size / 2; val o = ByteArray(half * 2)
        for (i in 0 until half) { o[2 * i + 1] = block[i]; o[2 * i] = block[half + i] }
        out.write(o)
    }

    private class Acc(val wantSha1: Boolean) {
        val crc = CRC32(); val sha: MessageDigest? = if (wantSha1) MessageDigest.getInstance("SHA-1") else null
        fun feed(b: ByteArray, off: Int = 0, len: Int = b.size - off) { crc.update(b, off, len); sha?.update(b, off, len) }
        fun result() = Digest("%08X".format(crc.value), sha?.digest()?.joinToString("") { "%02x".format(it) } ?: "")
    }

    /** Digest of the data produced by [t], read from [input] in chunks. Null when [cancelled] says so. */
    fun digest(input: InputStream, t: Transform, wantSha1: Boolean = true, cancelled: () -> Boolean = { false }): Digest? {
        val acc = Acc(wantSha1); val chunk = ByteArray(1 shl 20)
        var offset = 0L; var pending = ByteArray(0)
        while (true) {
            if (cancelled()) return null
            val n = input.read(chunk); if (n <= 0) break
            when (t) {
                Transform.None -> acc.feed(chunk, 0, n)
                is Transform.Skip -> { if (offset + n > t.n) { val drop = maxOf(0L, t.n - offset).toInt(); acc.feed(chunk, drop, n - drop) }; offset += n }
                Transform.N64ByteSwapped, Transform.N64Little -> {
                    pending += chunk.copyOf(n)
                    val usable = pending.size - pending.size % 4
                    if (usable > 0) { acc.feed(swapN64(pending.copyOf(usable), t == Transform.N64Little)); pending = pending.copyOfRange(usable, pending.size) }
                }
                Transform.Smd -> {
                    var data = chunk.copyOf(n)
                    if (offset < 512) { val drop = minOf(512 - offset, data.size.toLong()).toInt(); data = data.copyOfRange(drop, data.size); offset += drop }
                    pending += data
                    val blocks = java.io.ByteArrayOutputStream()
                    while (pending.size >= SMD_BLOCK) { deinterleave(pending.copyOf(SMD_BLOCK), blocks); pending = pending.copyOfRange(SMD_BLOCK, pending.size) }
                    if (blocks.size() > 0) acc.feed(blocks.toByteArray())
                }
            }
        }
        if (pending.isNotEmpty()) acc.feed(pending)
        return acc.result()
    }

    private fun swapN64(d: ByteArray, little: Boolean): ByteArray {
        var i = 0
        while (i + 3 < d.size) {
            if (little) { d[i] = d[i + 3].also { d[i + 3] = d[i] }; d[i + 1] = d[i + 2].also { d[i + 2] = d[i + 1] } }
            else { d[i] = d[i + 1].also { d[i + 1] = d[i] }; d[i + 2] = d[i + 3].also { d[i + 3] = d[i + 2] } }
            i += 4
        }
        return d
    }

    fun digestOf(data: ByteArray, t: Transform = Transform.None, wantSha1: Boolean = true): Digest = digest(data.inputStream(), t, wantSha1) ?: Digest("", "")

    /** Every digest worth looking up for an in-memory ROM (tests, small files). */
    fun digests(system: String, data: ByteArray): List<Digest> = transforms(system, data.copyOf(minOf(0x200, data.size)), data.size.toLong()).map { digestOf(data, it) }.distinct()

    /** Every digest worth looking up for a file on disk; null if unreadable or cancelled. */
    fun digests(system: String, f: File, wantSha1: Boolean = true, cancelled: () -> Boolean = { false }): List<Digest>? {
        val size = f.length(); if (size <= 0) return null
        val head = f.inputStream().use { i -> val b = ByteArray(0x200); b.copyOf(maxOf(i.read(b), 0)) }
        val out = ArrayList<Digest>()
        for (t in transforms(system, head, size)) {
            val d = f.inputStream().use { digest(it, t, wantSha1, cancelled) } ?: return null
            if (d !in out) out += d
        }
        return out
    }
}
