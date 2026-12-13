// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.identify

import java.io.File
import java.io.RandomAccessFile

/**
 * Reads a PlayStation disc's product code (SYSTEM.CNF "BOOT = cdrom:\SLUS_006.64;1") from a raw ISO 9660 image so the disc can be matched to
 * Redump by serial number. Works on 2048-byte (.iso) and 2352-byte (.bin) sectors. Port of the Apple app's `DiscSerial`.
 */
object DiscSerial {
    /** [read] returns bytes of the image at an offset (null past the end). */
    fun playStationSerial(read: (Long, Int) -> ByteArray?): String? {
        // (sector size, offset of user data inside a sector): cooked, raw mode 1, raw mode 2.
        for ((sector, skip) in listOf(2048 to 0, 2352 to 16, 2352 to 24)) {
            val pvd = readUser(read, 16, sector, skip, 1) ?: continue
            if (pvd.size < 2048 || String(pvd, 1, 5, Charsets.ISO_8859_1) != "CD001") continue
            val rootLba = le32(pvd, 156 + 2); val rootLen = le32(pvd, 156 + 10)
            if (rootLen <= 0 || rootLen >= 1 shl 20) continue
            val d = readUser(read, rootLba, sector, skip, (rootLen + 2047) / 2048) ?: continue
            var o = 0
            while (o < d.size) {
                val len = d[o].toInt() and 0xFF
                if (len == 0) { o = (o / 2048 + 1) * 2048; continue }
                if (o + 33 > d.size) break
                val nameLen = d[o + 32].toInt() and 0xFF
                if (o + 33 + nameLen <= d.size && String(d, o + 33, nameLen, Charsets.ISO_8859_1).uppercase().startsWith("SYSTEM.CNF")) {
                    val lba = le32(d, o + 2); val size = le32(d, o + 10)
                    if (size <= 0 || size >= 2048) return null
                    val f = readUser(read, lba, sector, skip, 1) ?: return null
                    return parseBoot(String(f, 0, minOf(size, f.size), Charsets.ISO_8859_1))
                }
                o += len
            }
        }
        return null
    }

    /** `BOOT = cdrom:\SLUS_006.64;1` (also `BOOT2` for PS2) -> "SLUS00664". */
    fun parseBoot(cnf: String): String? {
        for (line in cnf.lineSequence()) {
            val l = line.trim()
            if (!l.uppercase().startsWith("BOOT")) continue
            val eq = l.indexOf('='); if (eq < 0) continue
            var v = l.substring(eq + 1).trim()
            v = v.substringAfter(':', v).replace('\\', '/').substringAfterLast('/').substringBefore(';')
            val s = TitleKey.serial(v)
            if (s.length >= 6) return s
        }
        return null
    }

    private fun readUser(read: (Long, Int) -> ByteArray?, lba: Int, sector: Int, skip: Int, count: Int): ByteArray? {
        val out = java.io.ByteArrayOutputStream()
        for (i in 0 until maxOf(1, count)) {
            val d = read((lba + i).toLong() * sector + skip, 2048)
            if (d == null || d.size != 2048) return if (out.size() == 0) null else out.toByteArray()
            out.write(d)
        }
        return out.toByteArray()
    }

    private fun le32(b: ByteArray, o: Int): Int =
        if (o + 4 > b.size) 0 else (b[o].toInt() and 0xFF) or ((b[o + 1].toInt() and 0xFF) shl 8) or ((b[o + 2].toInt() and 0xFF) shl 16) or ((b[o + 3].toInt() and 0xFF) shl 24)

    fun playStationSerial(f: File): String? = runCatching {
        RandomAccessFile(f, "r").use { raf ->
            playStationSerial { off, n ->
                if (off >= raf.length()) null else { raf.seek(off); val b = ByteArray(n); val got = raf.read(b); if (got <= 0) null else b.copyOf(got) }
            }
        }
    }.getOrNull()
}
