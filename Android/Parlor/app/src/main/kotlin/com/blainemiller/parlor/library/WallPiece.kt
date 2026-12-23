// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.library

import org.json.JSONArray
import org.json.JSONObject

/**
 * WallPiece: which object the library wall draws for a game. A handheld for the handheld era, a console set (a television of its years, the
 * console and its controller) for every other system, and the arcade cabinet only for the Parlor Arcade shelf and ids the looks table does
 * not know. Mirrors the Apple app's Core/WallPiece.swift. Pure data so it is unit tested.
 */
sealed interface WallPiece {
    data object Cabinet : WallPiece
    /** A drawing from `data/console-art.json`, by the system it was made for. */
    data class Drawn(val artId: String) : WallPiece

    companion object {
        /** Every system with a drawing of its own. */
        val handhelds = setOf("gb", "gbc", "gba", "nds", "psp", "gg", "lynx", "wswan", "ngpc", "pokemini")
        val consoles = setOf("nes", "snes", "n64", "psx", "genesis", "sms", "sg1000", "atari2600", "atari5200", "atari800", "atari7800", "pce",
            "supergrafx", "jaguar", "vb", "chip8", "uzebox", "flash")

        fun of(systemId: String): WallPiece = of(Looks.of(systemId))
        fun of(look: SystemLook?): WallPiece = if (look == null) Cabinet else Drawn(artId(look))

        /**
         * Anything new borrows the nearest drawing: a handheld by its native screen (two screens, a wide one, a landscape one, else the upright
         * brick), a console by its media or era.
         */
        private fun artId(look: SystemLook): String = when {
            look.id in handhelds || look.id in consoles -> look.id
            look.era == "handheld" -> {
                val r = look.nativeW.toFloat() / maxOf(1, look.nativeH)
                if (look.screens > 1) "nds" else if (r >= 1.7f) "psp" else if (r >= 1.3f) "gba" else "gb"
            }
            look.era == "web" -> "flash"
            look.kind == "disc" -> "psx"
            look.era == "bit8" -> "nes"
            else -> "snes"
        }
    }
}

/** One step of an outline: `M`, `L`, `C`, `Z`, or `E` (an upright ellipse: centre, then radii), with its numbers in the 100 x 168 grid. */
class ArtStep(val op: Char, val n: FloatArray)

/** One drawn part: a flat fill, a top-to-bottom gradient when [bottom] is set, or a round-ended line [stroke] wide. Colours are ARGB. */
class ArtPart(val steps: List<ArtStep>, val top: Long, val bottom: Long?, val stroke: Float?)

/** One piece of the wall: two layers of plain paths with the cover between them, in the cabinet's 100 x 168 grid. */
class WallArt(val back: List<ArtPart>, val front: List<ArtPart>, val screen: FloatArray, val radius: Float) {
    /** The highest point drawn, in the grid. */
    val top: Float by lazy {
        (back + front).flatMap { it.steps }.minOfOrNull { s -> when (s.op) { 'E' -> s.n[1] - s.n[3]; 'Z' -> 168f; else -> s.n.last() } } ?: 0f
    }

    companion object {
        /** The empty space above the tallest piece among these systems, in grid units: 0 as soon as one is a cabinet. */
        fun headroom(systemIds: Collection<String>): Float = systemIds.toSet().minOfOrNull { id ->
            (WallPiece.of(id) as? WallPiece.Drawn)?.let { all[it.artId] }?.let { maxOf(0f, it.top - 1f) } ?: 0f
        } ?: 0f

        private var source: (() -> String)? = null
        /** Where the drawings are read from; they are parsed the first time the wall is shown. */
        fun from(json: () -> String) { source = json }
        val all: Map<String, WallArt> by lazy { source?.let { parse(it()) } ?: emptyMap() }

        fun parse(json: String): Map<String, WallArt> {
            val doc = JSONObject(json)
            return doc.keys().asSequence().associateWith { id ->
                val o = doc.getJSONObject(id); val s = o.getJSONArray("screen")
                WallArt(layer(o.getJSONArray("back")), layer(o.getJSONArray("front")), FloatArray(4) { s.getDouble(it).toFloat() }, o.getDouble("radius").toFloat())
            }
        }

        private fun layer(a: JSONArray): List<ArtPart> = (0 until a.length()).map { i ->
            // [path, colour], [path, top, bottom] or, with a number last, [path, colour, line width]
            val p = a.getJSONArray(i); val last = p.opt(2)
            ArtPart(steps(p.getString(0)), color(p.getString(1)), (last as? String)?.let(::color), (last as? Number)?.toFloat())
        }

        /** `#RRGGBB` or `#RRGGBBAA` as ARGB. */
        fun color(s: String): Long {
            val v = s.drop(1).toLong(16)
            return if (s.length > 7) ((v and 0xFF) shl 24) or (v shr 8) else 0xFF000000L or v
        }

        fun steps(d: String): List<ArtStep> {
            val out = ArrayList<ArtStep>()
            var i = 0
            while (i < d.length) {
                var j = i + 1
                while (j < d.length && !d[j].isLetter()) j++
                val n = d.substring(i + 1, j).split(' ').filter { it.isNotEmpty() }
                out += ArtStep(d[i], FloatArray(n.size) { n[it].toFloat() })
                i = j
            }
            return out
        }
    }
}
