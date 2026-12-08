// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor

import android.content.Context
import org.json.JSONObject

/**
 * Parser for the Parlor skin format v1 (docs/SKINS.md): the same JSON the Apple app reads. The Classic skins in
 * assets/skins/classic/ are exported from the Apple app's own generator (scripts/export-classic-skins.sh), so the
 * Android touch controls are those skins, not look-alikes.
 */
data class SRect(val x: Float, val y: Float, val w: Float, val h: Float)
data class SInsets(val top: Float, val left: Float, val bottom: Float, val right: Float)
data class SScreen(val index: Int, val frame: SRect, val anchorH: String, val anchorV: String)
data class SControl(
    val id: String, val kind: String, val inputs: List<String>, val frame: SRect, val shape: String,
    val anchorH: String, val anchorV: String, val label: String, val fill: Long, val pressed: Long, val stroke: Long, val text: Long,
    val look: String?, val caption: String?, val captionColor: Long, val angle: Float, val hit: SInsets,
    val digital: Boolean, val rightStick: Boolean, val mapsToDpad: Boolean,
)
data class SDecor(val shape: String, val frame: SRect, val fill: Long, val fill2: Long?, val stroke: Long?, val angle: Float, val anchorH: String, val anchorV: String)
data class SLayout(
    val device: String, val orientation: String, val mapW: Float, val mapH: Float, val bg: Long, val bg2: Long?,
    val screens: List<SScreen>, val controls: List<SControl>, val decor: List<SDecor>,
    val overlay: Boolean, val pictureLimit: Float?, val pinned: Boolean,
) { val screen: SScreen get() = screens.first() }

data class Skin(val id: String, val name: String, val systems: List<String>, val layouts: List<SLayout>) {
    /** Layout for the window: exact device kind and orientation first, then any of that orientation. */
    fun layout(landscape: Boolean, pad: Boolean = false): SLayout {
        val o = if (landscape) "landscape" else "portrait"; val d = if (pad) "pad" else "phone"
        return layouts.firstOrNull { it.device == d && it.orientation == o } ?: layouts.firstOrNull { it.orientation == o } ?: layouts.first()
    }

    companion object {
        fun parseColor(s: String?, def: Long): Long {
            if (s == null || !s.startsWith("#")) return def
            val h = s.substring(1)
            return when (h.length) {
                6 -> 0xFF000000L or h.toLong(16)
                8 -> ((h.substring(6).toLong(16)) shl 24) or h.substring(0, 6).toLong(16) // #RRGGBBAA -> ARGB
                else -> def
            }
        }
        private fun rect(o: JSONObject) = SRect(o.getDouble("x").toFloat(), o.getDouble("y").toFloat(), o.getDouble("w").toFloat(), o.getDouble("h").toFloat())

        private fun control(c: JSONObject): SControl? {
            val st = c.optJSONObject("style") ?: JSONObject()
            if (st.optBoolean("hidden")) return null
            val a = c.optJSONObject("anchor"); val ins = c.getJSONArray("inputs"); val he = c.optJSONObject("hitExtend")
            fun hit(k: String) = he?.optDouble(k, 0.0)?.toFloat() ?: 0f
            return SControl(
                c.getString("id"), c.getString("kind"), (0 until ins.length()).map { ins.getString(it) }, rect(c.getJSONObject("frame")),
                c.optString("shape", "roundRect"), a?.optString("h", "center") ?: "center", a?.optString("v", "center") ?: "center",
                st.optString("label", ""), parseColor(st.optString("fill"), 0x992B2F3A), parseColor(st.optString("pressedFill"), 0xFF6C9BFF),
                parseColor(st.optString("stroke"), 0x22FFFFFF), parseColor(st.optString("text"), 0xFFFFF3EA),
                st.optString("look", "").ifEmpty { null }, st.optString("caption", "").ifEmpty { null },
                parseColor(st.optString("captionColor"), 0xFFFFF3EA), c.optDouble("angle", 0.0).toFloat(),
                SInsets(hit("top"), hit("left"), hit("bottom"), hit("right")),
                c.optBoolean("digital"), c.optBoolean("rightStick"), c.optBoolean("mapsToDpad"),
            )
        }

        fun parse(json: String): Skin {
            val o = JSONObject(json)
            val ls = o.getJSONArray("layouts")
            val layouts = (0 until ls.length()).map { i ->
                val l = ls.getJSONObject(i)
                val m = l.getJSONObject("mappingSize")
                val scs = l.getJSONArray("screens"); val cs = l.getJSONArray("controls"); val ds = l.optJSONArray("decor")
                val bg = l.optJSONObject("background")
                SLayout(
                    l.optString("device", "phone"), l.getString("orientation"), m.getDouble("w").toFloat(), m.getDouble("h").toFloat(),
                    parseColor(bg?.optString("color"), 0xFF0B0720), bg?.optString("color2", "")?.takeIf { it.startsWith("#") }?.let { parseColor(it, 0xFF000000) },
                    (0 until scs.length()).map { j ->
                        val s = scs.getJSONObject(j); val a = s.optJSONObject("anchor")
                        SScreen(s.optInt("index"), rect(s.getJSONObject("frame")), a?.optString("h", "center") ?: "center", a?.optString("v", "top") ?: "top")
                    },
                    (0 until cs.length()).mapNotNull { j -> control(cs.getJSONObject(j)) },
                    if (ds == null) emptyList() else (0 until ds.length()).map { j ->
                        val d = ds.getJSONObject(j); val a = d.optJSONObject("anchor")
                        SDecor(d.optString("shape", "roundRect"), rect(d.getJSONObject("frame")), parseColor(d.optString("fill"), 0xFF222228),
                            d.optString("fill2", "").takeIf { it.startsWith("#") }?.let { parseColor(it, 0) },
                            d.optString("stroke", "").takeIf { it.startsWith("#") }?.let { parseColor(it, 0) },
                            d.optDouble("angle", 0.0).toFloat(), a?.optString("h", "center") ?: "center", a?.optString("v", "bottom") ?: "bottom")
                    },
                    l.optBoolean("overlayControls"), if (l.has("pictureLimit")) l.getDouble("pictureLimit").toFloat() else null, l.optBoolean("pinnedPicture"),
                )
            }
            val sy = o.optJSONArray("systems")
            return Skin(o.getString("id"), o.optString("name", "Skin"), if (sy == null) emptyList() else (0 until sy.length()).map { sy.getString(it) }, layouts)
        }
    }
}

/** The skins in the APK: one Classic skin per system plus the plain Slate pad used when a system has none. */
object Skins {
    private var classic: Map<String, Skin> = emptyMap()
    private var fallback: Skin? = null

    fun load(ctx: Context) {
        if (fallback != null) return
        fallback = Skin.parse(ctx.assets.open("skins/slate-gb.json").bufferedReader().readText())
        val names = ctx.assets.list("skins/classic") ?: emptyArray()
        val m = LinkedHashMap<String, Skin>()
        // The 6-button Genesis pad is the default, as on Apple (the first skin that supports the system).
        for (n in names.sortedByDescending { it.startsWith("genesis6") }) {
            val s = Skin.parse(ctx.assets.open("skins/classic/$n").bufferedReader().readText())
            for (sys in s.systems) m.putIfAbsent(sys, s)
        }
        classic = m
    }

    fun forSystem(systemId: String?): Skin = classic[systemId] ?: fallback!!
    fun hasClassic(systemId: String) = classic.containsKey(systemId)
}

/**
 * Uniform fit of the mapping rect into a pane ([ox], [oy], [cw] x [ch] in pixels); leftover space goes where the anchor says
 * (docs/SKINS.md "Geometry"). A pane smaller than the window is how the foldable layouts put the pad on one page of a book
 * or below the hinge of a tabletop.
 */
class SkinGeometry(val l: SLayout, val cw: Float, val ch: Float, val ox: Float = 0f, val oy: Float = 0f) {
    val scale = minOf(cw / l.mapW, ch / l.mapH)
    fun rect(r: SRect, ah: String = "center", av: String = "center"): SRect {
        val extraX = cw - l.mapW * scale; val extraY = ch - l.mapH * scale
        val dx = when (ah) { "leading" -> 0f; "trailing" -> extraX; else -> extraX / 2f }
        val dy = when (av) { "top" -> 0f; "bottom" -> extraY; else -> extraY / 2f }
        return SRect(ox + dx + r.x * scale, oy + dy + r.y * scale, r.w * scale, r.h * scale)
    }
    fun control(c: SControl) = rect(c.frame, c.anchorH, c.anchorV)
    fun decor(d: SDecor) = rect(d.frame, d.anchorH, d.anchorV)
    fun screen(): SRect = l.screen.let { rect(it.frame, it.anchorH, it.anchorV) }
}
