// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.library

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Path
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * Media silhouettes traced for the Apple app (`Design/Systems/MediaArt.swift`: from reference photos, in millimetres of the real object,
 * contact end at the bottom), ported vertex for vertex so both apps draw the same cartridge, card and disc shapes. Each outline is a list
 * of (x, y, cornerRadius) triples. Original vector drawing: no logos, lettering or maker marks.
 */
object MediaGeometry {
    val sizeMM: Map<String, Pair<Float, Float>> = mapOf("nes" to (120f to 134f), "snes" to (130f to 91f), "n64" to (116f to 79f), "gb" to (57f to 64.5f), "gba" to (58.5f to 35f), "genesis" to (108f to 75f), "sms" to (54f to 85.5f), "sg1000" to (63f to 70f), "atari5200" to (110f to 73f), "floppy" to (133f to 133f), "hexcard" to (88f to 56f), "ngp" to (49f to 56f), "wswan" to (36f to 56f), "vb" to (90f to 54f), "minicart" to (26f to 30f), "jaguar" to (106f to 76f), "webcard" to (84f to 58f), "sdcard" to (24f to 32f), "gg" to (70f to 71f), "atari2600" to (82f to 98f), "atari7800" to (81f to 96f), "lynx" to (60f to 62.5f), "pce" to (53.5f to 84f), "ds" to (33f to 35f), "umd" to (64f to 64f))

    private val fixed: Map<String, DoubleArray> = mapOf(
        "nes" to doubleArrayOf(0.0,1.0,0.8,10.6,1.0,0.4,12.1,0.0,0.8,108.0,0.0,0.8,109.4,1.0,0.4,120.0,1.0,0.8,120.0,107.4,0.8,118.9,108.5,0.4,113.4,108.5,0.4,113.4,134.0,2.2,6.6,134.0,2.2,6.6,108.5,0.4,1.1,108.5,0.4,0.0,107.4,0.8),
        "snes" to doubleArrayOf(0.0,0.0,2.2,130.0,0.0,2.2,130.0,91.0,3.2,0.0,91.0,3.2),
        "gb" to doubleArrayOf(1.2,0.0,1.2,52.3,0.0,0.8,56.4,3.4,1.0,57.0,4.5,0.6,57.0,26.3,0.5,55.8,27.5,0.5,55.8,62.8,1.2,54.6,64.5,1.5,1.2,64.5,1.5,1.2,27.5,0.5,0.0,26.3,0.5,0.0,4.5,0.8),
        "gba" to doubleArrayOf(0.0,1.6,1.4,1.6,0.0,1.4,56.9,0.0,1.4,58.5,1.6,1.4,58.5,6.8,0.5,57.3,7.8,0.5,57.3,29.5,0.5,56.4,30.6,0.5,56.4,35.0,1.5,2.1,35.0,1.5,2.1,30.6,0.5,1.2,29.5,0.5,1.2,7.8,0.5,0.0,6.8,0.5),
        "genesis" to doubleArrayOf(0.0,0.0,8.0,108.0,0.0,8.0,108.0,75.0,5.0,0.0,75.0,5.0),
        "gg" to doubleArrayOf(0.0,0.0,1.8,70.0,0.0,1.8,70.0,71.0,1.2,0.0,71.0,1.2),
        "sms" to doubleArrayOf(0.0,0.0,3.2,54.0,0.0,3.2,54.0,85.5,3.2,0.0,85.5,3.2),
        "atari5200" to doubleArrayOf(0.0,1.5,2.0,110.0,1.5,2.0,110.0,56.0,0.8,105.0,58.0,0.5,105.0,73.0,1.5,5.0,73.0,1.5,5.0,58.0,0.5,0.0,56.0,0.8),
        "floppy" to doubleArrayOf(0.0,6.0,1.0,6.0,0.0,1.0,133.0,0.0,3.0,133.0,133.0,3.0,0.0,133.0,3.0),
        "ngp" to doubleArrayOf(0.0,5.0,1.2,5.0,0.0,1.2,44.0,0.0,1.2,49.0,5.0,1.2,49.0,56.0,1.5,0.0,56.0,1.5),
        "wswan" to doubleArrayOf(0.0,0.0,3.0,36.0,0.0,3.0,36.0,56.0,1.5,0.0,56.0,1.5),
        "vb" to doubleArrayOf(0.0,0.0,3.0,90.0,0.0,3.0,90.0,40.0,1.0,86.0,42.0,0.6,86.0,54.0,2.0,4.0,54.0,2.0,4.0,42.0,0.6,0.0,40.0,1.0),
        "minicart" to doubleArrayOf(0.0,3.0,1.2,3.0,0.0,1.2,23.0,0.0,1.2,26.0,3.0,1.2,26.0,30.0,1.2,0.0,30.0,1.2),
        "jaguar" to doubleArrayOf(0.0,0.0,4.0,106.0,0.0,4.0,106.0,62.0,1.0,100.0,64.0,0.8,100.0,76.0,2.0,6.0,76.0,2.0,6.0,64.0,0.8,0.0,62.0,1.0),
        "webcard" to doubleArrayOf(0.0,3.0,2.5,3.0,0.0,2.5,81.0,0.0,2.5,84.0,3.0,2.5,84.0,58.0,2.5,0.0,58.0,2.5),
        "hexcard" to doubleArrayOf(0.0,0.0,1.5,80.0,0.0,1.5,88.0,8.0,1.0,88.0,56.0,2.0,0.0,56.0,2.0),
        "sdcard" to doubleArrayOf(0.0,0.0,0.8,18.0,0.0,0.8,24.0,6.0,0.8,24.0,32.0,1.0,0.0,32.0,1.0),
        "sg1000" to doubleArrayOf(0.0,4.0,0.8,4.0,0.0,0.8,59.0,0.0,0.8,63.0,4.0,0.8,63.0,56.0,0.6,60.0,57.0,0.4,60.0,70.0,1.2,3.0,70.0,1.2,3.0,57.0,0.4,0.0,56.0,0.6),
        "atari2600" to doubleArrayOf(1.8,0.0,5.0,80.2,0.0,5.0,80.2,84.5,0.5,82.0,85.5,0.5,82.0,98.0,1.5,0.0,98.0,1.5,0.0,85.5,0.5,1.8,84.5,0.5),
        "atari7800" to doubleArrayOf(0.0,0.0,3.5,81.0,0.0,3.5,81.0,96.0,2.2,0.0,96.0,2.2),
        "lynx" to doubleArrayOf(0.0,0.0,1.2,60.0,0.0,1.2,60.0,62.5,3.2,0.0,62.5,3.2),
        "pce" to doubleArrayOf(0.0,0.0,2.4,53.5,0.0,2.4,53.5,84.0,2.0,0.0,84.0,2.0),
        "ds" to doubleArrayOf(0.0,0.0,1.8,33.0,0.0,1.8,33.0,35.0,0.6,2.4,35.0,0.4,2.4,30.8,0.4,0.0,30.8,0.4),
    )

    private fun arch(x0: Double, x1: Double, edge: Double, rise: Double): List<Triple<Double, Double, Double>> {
        val c = (x0 + x1) / 2; val half = (x1 - x0) / 2; val rad = (half * half + rise * rise) / (2 * rise)
        return (1 until 16).map { i -> val x = x0 + (x1 - x0) * i / 16; Triple(x, edge - rise + (rad - sqrt(rad * rad - (x - c) * (x - c))), 0.0) }
    }
    private fun dome(cx: Double, cy: Double, r: Double) = (0..24).map { i -> val t = PI * i / 24; Triple(cx - r * cos(t), cy - r * sin(t), 0.0) }

    fun vertices(o: String): List<Triple<Double, Double, Double>>? = when (o) {
        "n64" -> listOf(Triple(0.0, 13.9, 3.0)) + arch(0.0, 116.0, 13.9, 13.9) + listOf(Triple(116.0, 13.9, 3.0), Triple(116.0, 79.0, 2.0), Triple(0.0, 79.0, 2.0))
        "umd" -> dome(32.0, 32.0, 32.0) + listOf(Triple(63.2, 54.0, 0.0), Triple(62.2, 64.0, 7.0), Triple(1.8, 64.0, 7.0), Triple(0.8, 54.0, 0.0))
        else -> fixed[o]?.let { a -> (0 until a.size / 3).map { Triple(a[it * 3], a[it * 3 + 1], a[it * 3 + 2]) } }
    }

    /** The outline fitted to a box of w x h pixels (rounded corners are quadratic curves through each vertex). */
    fun path(o: String, w: Float, h: Float): Path? {
        val mm = sizeMM[o] ?: return null; val vs = vertices(o) ?: return null
        val sx = w / mm.first; val sy = h / mm.second
        val p = vs.map { Offset(it.first.toFloat() * sx, it.second.toFloat() * sy) }
        val n = p.size
        fun toward(a: Offset, b: Offset, d: Float): Offset { val l = hypot(b.x - a.x, b.y - a.y); return if (l == 0f) a else Offset(a.x + (b.x - a.x) / l * d, a.y + (b.y - a.y) / l * d) }
        val path = Path()
        for (i in 0 until n) {
            val prev = p[(i + n - 1) % n]; val cur = p[i]; val next = p[(i + 1) % n]
            val r = (vs[i].third * min(sx, sy)).toFloat()
            val d = min(r, min(hypot(prev.x - cur.x, prev.y - cur.y), hypot(next.x - cur.x, next.y - cur.y)) / 2f)
            val a = toward(cur, prev, d); val b = toward(cur, next, d)
            if (i == 0) path.moveTo(a.x, a.y) else path.lineTo(a.x, a.y)
            if (d > 0f) path.quadraticBezierTo(cur.x, cur.y, b.x, b.y) else path.lineTo(cur.x, cur.y)
        }
        path.close(); return path
    }

    /** Edge-connector strips visible on the FRONT of the real object: x0, x1, y0, y1, pins. */
    fun contacts(o: String): DoubleArray? = when (o) { "lynx" -> doubleArrayOf(0.04, 0.96, 0.82, 0.94, 50.0); "sms" -> doubleArrayOf(0.09, 0.91, 0.78, 0.93, 30.0); else -> null }

    fun labelRadius(o: String): Float = when (o) { "snes", "n64" -> 0.03f; "sms", "pce", "lynx", "ds" -> 0.025f; "gg" -> 0.05f; else -> 0.015f }
}
