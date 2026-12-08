// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.library

import android.content.Context
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.nativeCanvas
import org.json.JSONObject

/** One system's look from the shared `data/system-looks.json` (the Apple app draws the same media; docs/SYSTEMS-UX.md). */
data class SystemLook(
    val id: String, val era: String, val years: String, val kind: String, val aspect: Float, val notch: String, val grip: String,
    val label: FloatArray, val body: Long, val ink: Long, val shade: Long, val plate: Long, val size: Float,
)

object Looks {
    private var byId: Map<String, SystemLook> = emptyMap()
    /** Eras in shelf order with their headings. */
    val eras = listOf("bit8" to "8-bit era", "bit16" to "16-bit era", "bit3d" to "3D era", "handheld" to "Handhelds")

    fun load(ctx: Context) {
        if (byId.isNotEmpty()) return
        val arr = JSONObject(ctx.assets.open("system-looks.json").bufferedReader().readText()).getJSONArray("looks")
        fun c(s: String) = 0xFF000000L or s.removePrefix("#").toLong(16)
        byId = (0 until arr.length()).map { arr.getJSONObject(it) }.associate { o ->
            val m = o.getJSONObject("media"); val sh = o.getJSONObject("shell"); val lb = m.getJSONArray("label")
            o.getString("id") to SystemLook(o.getString("id"), o.getString("era"), o.optString("years"), m.getString("kind"), m.getDouble("aspect").toFloat(),
                m.optString("notch", "none"), m.optString("grip", "none"), FloatArray(4) { lb.getDouble(it).toFloat() },
                c(sh.getString("body")), c(sh.getString("ink")), c(sh.getString("shade")), c(sh.getString("plate")), m.optDouble("size", 1.0).toFloat())
        }
    }
    fun of(systemId: String): SystemLook? = byId[systemId]
}

/**
 * A game's media drawn as the system's own object (cartridge, card, disc, disc in caddy) in its shell colours, with the title
 * printed on the label. Plain shapes only (no console marks); an approximation of the Apple app's traced outlines, which stay
 * Swift-only (`MediaArt.swift`).
 */
@Composable
fun MediaTile(look: SystemLook?, accent: Color, title: String, modifier: Modifier = Modifier) {
    val l = look
    val aspect = (l?.aspect ?: 1f).coerceIn(0.55f, 1.6f)
    Box(modifier.fillMaxWidth().aspectRatio(1.15f)) {
        Canvas(Modifier.fillMaxWidth().aspectRatio(1.15f)) {
            val maxH = size.height * 0.92f * (l?.size ?: 1f).coerceAtMost(1f)
            val h = minOf(maxH, size.width * 0.92f / aspect); val w = h * aspect
            val o = Offset((size.width - w) / 2, size.height - h - size.height * 0.02f)
            drawMedia(l, accent, title, o, Size(w, h))
        }
    }
}

private fun DrawScope.drawMedia(l: SystemLook?, accent: Color, title: String, o: Offset, s: Size) {
    val body = Color(l?.body ?: 0xFF8A8D98); val shade = Color(l?.shade ?: 0xFF4A4C55); val plate = Color(l?.plate ?: 0xFF2A2C33); val ink = Color(l?.ink ?: 0xFFF2F2F2)
    val kind = l?.kind ?: "cart"
    if (kind == "disc") {
        val d = minOf(s.width, s.height); val c = Offset(o.x + s.width / 2, o.y + s.height / 2)
        drawCircle(Brush.sweepGradient(listOf(body, ink, body, shade, body), c), d / 2, c)
        drawCircle(accent.copy(alpha = 0.85f), d * 0.34f, c)
        drawCircle(Color(0xFF0B0720), d * 0.08f, c)
        drawCircle(shade, d / 2, c, style = Stroke(2f))
        labelText(title, c.x, c.y + d * 0.22f, d * 0.55f, ink, d * 0.07f)
        return
    }
    val r = CornerRadius(minOf(s.width, s.height) * (if (kind == "card") 0.07f else 0.10f))
    val path = Path().apply {
        addRoundRect(androidx.compose.ui.geometry.RoundRect(o.x, o.y, o.x + s.width, o.y + s.height, r))
    }
    // Clipped top-right corner where the real object has a notch.
    drawPath(path, Brush.verticalGradient(listOf(body.lighten(), body, shade), o.y, o.y + s.height))
    drawPath(path, shade, style = Stroke(2f))
    // Grip: ridges, lip or grooves along the top.
    when (l?.grip) {
        "ridges" -> for (i in 0 until 5) drawLine(shade, Offset(o.x + s.width * 0.1f, o.y + s.height * (0.05f + i * 0.018f)), Offset(o.x + s.width * 0.9f, o.y + s.height * (0.05f + i * 0.018f)), 2f)
        "grooves" -> for (i in 0 until 3) drawLine(shade, Offset(o.x + s.width * 0.06f, o.y + s.height * (0.10f + i * 0.03f)), Offset(o.x + s.width * 0.94f, o.y + s.height * (0.10f + i * 0.03f)), 2.5f)
        "lip" -> drawLine(shade, Offset(o.x + s.width * 0.05f, o.y + s.height * 0.045f), Offset(o.x + s.width * 0.95f, o.y + s.height * 0.045f), 4f)
    }
    val lb = l?.label ?: floatArrayOf(0.1f, 0.12f, 0.8f, 0.5f)
    val lo = Offset(o.x + lb[0] * s.width, o.y + lb[1] * s.height); val ls = Size(lb[2] * s.width, lb[3] * s.height)
    if (kind == "caddy") {   // disc window of a caddy
        val dc = Offset(o.x + s.width / 2, o.y + s.height * 0.42f); val dr = minOf(ls.width, ls.height) / 2
        drawCircle(plate, dr * 1.04f, dc); drawCircle(accent.copy(alpha = 0.85f), dr * 0.8f, dc); drawCircle(Color(0xFF0B0720), dr * 0.14f, dc)
        labelText(title, o.x + s.width / 2, o.y + s.height * 0.9f, s.width * 0.86f, ink, s.height * 0.075f)
        return
    }
    drawRoundRect(Brush.verticalGradient(listOf(accent, plate), lo.y, lo.y + ls.height), lo, ls, CornerRadius(ls.height * 0.08f))
    drawRoundRect(ink.copy(alpha = 0.35f), lo, ls, CornerRadius(ls.height * 0.08f), style = Stroke(1.5f))
    labelText(title, lo.x + ls.width / 2, lo.y + ls.height * 0.56f, ls.width * 0.92f, Color.White, minOf(ls.height * 0.26f, s.width * 0.1f))
    // Contacts on the foot of a cart or card.
    drawRoundRect(Color(0x66FFFFFF), Offset(o.x + s.width * 0.22f, o.y + s.height * 0.93f), Size(s.width * 0.56f, s.height * 0.035f), CornerRadius(2f))
}

private fun Color.lighten() = Color(red + (1 - red) * 0.18f, green + (1 - green) * 0.18f, blue + (1 - blue) * 0.18f, alpha)

private fun DrawScope.labelText(text: String, cx: Float, baseline: Float, maxW: Float, color: Color, size: Float) {
    val p = android.graphics.Paint().apply { this.color = color.toArgb(); textSize = size.coerceAtLeast(8f); textAlign = android.graphics.Paint.Align.CENTER; isAntiAlias = true; isFakeBoldText = true }
    var t = text
    while (t.length > 3 && p.measureText(t) > maxW) t = t.dropLast(2).trimEnd().let { if (it.endsWith("…")) it else "$it…" }
    drawContext.canvas.nativeCanvas.drawText(t, cx, baseline, p)
}

private fun Color.toArgb(): Int = android.graphics.Color.argb((alpha * 255).toInt(), (red * 255).toInt(), (green * 255).toInt(), (blue * 255).toInt())
