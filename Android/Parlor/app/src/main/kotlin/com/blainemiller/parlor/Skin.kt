// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor

import org.json.JSONObject

/** Parser for the Parlor skin format v1 (docs/SKINS.md): same JSON the Apple app reads. Spike subset: button/dpad. */
data class SRect(val x: Float, val y: Float, val w: Float, val h: Float)
data class SControl(
    val id: String, val kind: String, val inputs: List<String>, val frame: SRect, val shape: String,
    val anchorH: String, val anchorV: String, val label: String, val fill: Long, val pressed: Long, val stroke: Long, val text: Long,
)
data class SLayout(val orientation: String, val mapW: Float, val mapH: Float, val bg: Long, val screen: SRect, val screenAnchorV: String, val controls: List<SControl>)
data class Skin(val id: String, val name: String, val layouts: List<SLayout>) {
    fun layout(landscape: Boolean) = layouts.firstOrNull { (it.orientation == "landscape") == landscape } ?: layouts.first()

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

        fun parse(json: String): Skin {
            val o = JSONObject(json)
            val ls = o.getJSONArray("layouts")
            val layouts = (0 until ls.length()).map { i ->
                val l = ls.getJSONObject(i)
                val m = l.getJSONObject("mappingSize")
                val scr = l.getJSONArray("screens").getJSONObject(0)
                val cs = l.getJSONArray("controls")
                SLayout(
                    l.getString("orientation"), m.getDouble("w").toFloat(), m.getDouble("h").toFloat(),
                    parseColor(l.optJSONObject("background")?.optString("color"), 0xFF0B0720),
                    rect(scr.getJSONObject("frame")), scr.optJSONObject("anchor")?.optString("v", "top") ?: "top",
                    (0 until cs.length()).map { j ->
                        val c = cs.getJSONObject(j); val st = c.optJSONObject("style") ?: JSONObject(); val a = c.optJSONObject("anchor")
                        val ins = c.getJSONArray("inputs")
                        SControl(
                            c.getString("id"), c.getString("kind"), (0 until ins.length()).map { ins.getString(it) }, rect(c.getJSONObject("frame")),
                            c.optString("shape", "circle"), a?.optString("h", "center") ?: "center", a?.optString("v", "bottom") ?: "bottom",
                            st.optString("label", ""), parseColor(st.optString("fill"), 0x992B2F3A), parseColor(st.optString("pressedFill"), 0xFF6C9BFF),
                            parseColor(st.optString("stroke"), 0x22FFFFFF), parseColor(st.optString("text"), 0xFFFFF3EA),
                        )
                    },
                )
            }
            return Skin(o.getString("id"), o.getString("name"), layouts)
        }
    }
}

/** Uniform fit of the mapping rect into a container; leftover space goes where the anchor says (docs/SKINS.md "Geometry"). */
class SkinGeometry(val l: SLayout, val cw: Float, val ch: Float) {
    val scale = minOf(cw / l.mapW, ch / l.mapH)
    private val ox = (cw - l.mapW * scale) / 2f
    private val oy = (ch - l.mapH * scale) / 2f
    fun rect(r: SRect, ah: String = "center", av: String = "center"): SRect {
        val extraX = cw - l.mapW * scale; val extraY = ch - l.mapH * scale
        val dx = when (ah) { "leading" -> 0f; "trailing" -> extraX; else -> extraX / 2f }
        val dy = when (av) { "top" -> 0f; "bottom" -> extraY; else -> extraY / 2f }
        return SRect(dx + r.x * scale, dy + r.y * scale, r.w * scale, r.h * scale)
    }
    fun control(c: SControl) = rect(c.frame, c.anchorH, c.anchorV)
    fun screen() = rect(l.screen, "center", l.screenAnchorV)
}
