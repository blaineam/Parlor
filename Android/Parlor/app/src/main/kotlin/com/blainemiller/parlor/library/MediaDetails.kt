// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.library

import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipPath
import kotlin.math.max
import kotlin.math.min

/** Moulded construction details (grip ribs, seams, vents, label bays, contacts) of each traced outline: a port of `MediaDetails` in `MediaArt.swift`. */
class Pen(private val s: DrawScope, val w: Float, val h: Float) {
    val u get() = min(w, h)
    private val hair get() = max(0.7f, u * 0.009f)
    fun r(x: Double, y: Double, ww: Double, hh: Double) = Rect(Offset((x * w).toFloat(), (y * h).toFloat()), Size((ww * w).toFloat(), (hh * h).toFloat()))
    private fun fill(r: Rect, rad: Float, c: Color) {
        val cr = min(rad, min(r.width, r.height) / 2); s.drawRoundRect(c, r.topLeft, r.size, CornerRadius(cr))
    }
    private fun Rect.dy(d: Float) = translate(0f, d)
    fun groove(r: Rect, rad: Float = 0f) { fill(r.dy(hair * 0.9f), rad, Color.White.copy(alpha = 0.16f)); fill(r, rad, Color.Black.copy(alpha = 0.55f)) }
    fun rib(r: Rect, rad: Float = 0f) {
        fill(r.dy(hair * 0.9f), rad, Color.Black.copy(alpha = 0.45f)); fill(r, rad, Color.White.copy(alpha = 0.22f))
        fill(Rect(r.left, r.top, r.right, r.top + hair * 0.8f), rad, Color.White.copy(alpha = 0.38f))
    }
    fun recess(r: Rect, rad: Float, depth: Float = hair * 1.6f) {
        fill(r.dy(depth * 0.8f), rad, Color.White.copy(alpha = 0.15f)); fill(r, rad, Color.Black.copy(alpha = 0.42f))
        val clip = Path().apply { addRoundRect(androidx.compose.ui.geometry.RoundRect(r, CornerRadius(min(rad, min(r.width, r.height) / 2)))) }
        s.clipPath(clip) {
            drawRect(Color.Black.copy(alpha = 0.35f), r.topLeft, Size(r.width, depth))
            drawRect(Color.Black.copy(alpha = 0.22f), r.topLeft, Size(depth * 0.8f, r.height))
        }
    }
    fun plate(r: Rect, rad: Float, tint: Float = 0.07f) {
        fill(r.dy(hair), rad, Color.Black.copy(alpha = 0.4f)); fill(r, rad, Color.White.copy(alpha = tint))
        s.drawRoundRect(Color.White.copy(alpha = 0.16f), r.topLeft, r.size, CornerRadius(min(rad, min(r.width, r.height) / 2)), style = Stroke(hair * 0.7f))
    }
    fun hline(x0: Double, x1: Double, y: Double, dark: Float = 0.5f) {
        val a = r(x0, y, x1 - x0, 0.0)
        s.drawRect(Color.White.copy(alpha = 0.15f), Offset(a.left, a.top + hair * 0.9f), Size(a.width, hair)); s.drawRect(Color.Black.copy(alpha = dark), a.topLeft, Size(a.width, hair))
    }
    fun vline(x: Double, y0: Double, y1: Double, dark: Float = 0.5f) {
        val a = r(x, y0, 0.0, y1 - y0)
        s.drawRect(Color.White.copy(alpha = 0.15f), Offset(a.left + hair * 0.9f, a.top), Size(hair, a.height)); s.drawRect(Color.Black.copy(alpha = dark), a.topLeft, Size(hair, a.height))
    }
    fun contacts(x0: Double, x1: Double, y0: Double, y1: Double, pins: Int, rows: Int = 1) {
        val a = r(x0, y0, x1 - x0, y1 - y0); fill(a, hair * 1.2f, Color.Black.copy(alpha = 0.62f))
        if (pins <= 0) return
        val pw = a.width / pins; val rh = a.height / rows
        for (row in 0 until rows) for (i in 0 until pins)
            s.drawRect(Color(0.78f, 0.82f, 0.86f, 0.55f), Offset(a.left + pw * (i + 0.22f), a.top + rh * row + rh * 0.2f), Size(max(0.7f, pw * 0.56f), rh * 0.6f))
    }
    fun tri(x0: Double, x1: Double, y0: Double, y1: Double) {
        val t = Path().apply { moveTo((x0 * w).toFloat(), (y0 * h).toFloat()); lineTo((x1 * w).toFloat(), (y0 * h).toFloat()); lineTo(((x0 + x1) / 2 * w).toFloat(), (y1 * h).toFloat()); close() }
        s.drawContext.canvas.save(); s.drawContext.canvas.translate(0f, hair * 0.9f); s.drawPath(t, Color.White.copy(alpha = 0.16f)); s.drawContext.canvas.restore()
        s.drawPath(t, Color.Black.copy(alpha = 0.42f))
    }
    fun hole(x: Double, y: Double, rad: Double) {
        val c = Offset((x * w).toFloat(), (y * h).toFloat()); val rr = (rad * u).toFloat()
        s.drawCircle(Color.White.copy(alpha = 0.18f), rr, c.copy(y = c.y + hair * 0.8f)); s.drawCircle(Color.Black.copy(alpha = 0.6f), rr, c)
    }
    fun capsule(r: Rect) = recess(r, min(r.width, r.height) / 2)
}

object MediaDetails {
    fun draw(o: String, p: Pen, label: FloatArray) {
        val lr = p.r(label[0].toDouble(), label[1].toDouble(), label[2].toDouble(), label[3].toDouble())
        fun bay(pad: Float, radius: Float? = null) =
            p.recess(Rect(lr.left - pad, lr.top - pad, lr.right + pad, lr.bottom + pad), radius ?: (p.w * MediaGeometry.labelRadius(o) + pad * 0.6f))
        val pad = p.u * 0.025f; val u = p.u
        when (o) {
            "nes" -> {
                p.vline(0.145, 0.02, 0.88, 0.35f); p.recess(p.r(0.162, 0.004, 0.211, 0.89), u * 0.004f)
                for (i in 0 until 5) p.rib(p.r(0.168, 0.012 + 0.021 * i, 0.199, 0.009))
                for (i in 0 until 19) p.rib(p.r(0.168, 0.162 + 0.0372 * i, 0.199, 0.014))
                p.plate(p.r(0.162, 0.915, 0.211, 0.07), u * 0.012f); bay(pad * 0.6f); p.tri(0.458, 0.548, 0.74, 0.808); p.vline(0.90, 0.02, 0.80, 0.3f)
            }
            "snes" -> {
                p.vline(0.174, 0.0, 1.0, 0.35f); p.vline(0.855, 0.0, 1.0, 0.35f)
                for (i in 0 until 5) { p.groove(p.r(0.006, 0.075 + 0.037 * i, 0.035, 0.016), u * 0.004f); p.groove(p.r(0.959, 0.075 + 0.037 * i, 0.035, 0.016), u * 0.004f) }
                bay(pad * 0.6f); p.recess(p.r(0.232, 0.62, 0.563, 0.068), u * 0.03f); p.vline(0.41, 0.625, 0.68, 0.35f); p.vline(0.61, 0.625, 0.68, 0.35f)
                p.hole(0.064, 0.926, 0.017); p.hole(0.953, 0.926, 0.017)
            }
            "n64" -> {
                p.vline(0.182, 0.06, 1.0, 0.4f); p.vline(0.80, 0.06, 1.0, 0.4f)
                p.hline(0.0, 0.06, 0.70, 0.45f); p.vline(0.06, 0.70, 1.0, 0.35f); p.hline(0.94, 1.0, 0.70, 0.45f); p.vline(0.94, 0.70, 1.0, 0.35f); bay(pad * 0.5f)
            }
            "gb" -> {
                p.capsule(p.r(0.118, 0.03, 0.782, 0.215))
                for (i in 0 until 4) { p.groove(p.r(0.004, 0.065 + 0.038 * i, 0.085, 0.013), u * 0.003f); p.groove(p.r(0.912, 0.065 + 0.038 * i, 0.085, 0.013), u * 0.003f) }
                p.hline(0.0, 0.05, 0.405, 0.4f); p.hline(0.95, 1.0, 0.405, 0.4f); bay(pad * 0.5f); p.tri(0.43, 0.53, 0.90, 0.96)
            }
            "gba" -> {
                p.hline(0.12, 0.88, 0.165, 0.35f); p.capsule(p.r(0.2, 0.045, 0.6, 0.085))
                p.groove(p.r(0.008, 0.22, 0.016, 0.30), u * 0.004f); p.groove(p.r(0.976, 0.22, 0.016, 0.30), u * 0.004f); bay(pad * 0.5f); p.tri(0.46, 0.54, 0.885, 0.95)
            }
            "genesis" -> { p.recess(p.r(0.11, 0.015, 0.78, 0.94), u * 0.07f); bay(pad * 0.5f) }
            "gg" -> {
                p.plate(p.r(0.04, 0.085, 0.92, 0.72), p.w * 0.12f, 0.09f)
                for (i in 0 until 9) p.groove(p.r(0.32 + 0.045 * i, 0.033, 0.014, 0.012), u * 0.002f)
                bay(pad * 0.4f); p.capsule(p.r(0.30, 0.845, 0.40, 0.095))
            }
            "atari5200" -> {
                for (i in 0 until 5) { p.groove(p.r(0.03 + 0.016 * i, 0.10, 0.007, 0.34), u * 0.002f); p.groove(p.r(0.91 + 0.016 * i, 0.10, 0.007, 0.34), u * 0.002f) }
                p.hline(0.0, 0.05, 0.77, 0.4f); p.hline(0.95, 1.0, 0.77, 0.4f); bay(pad * 0.5f); p.tri(0.46, 0.54, 0.76, 0.84)
            }
            "floppy" -> { bay(pad * 0.4f); p.hole(0.5, 0.56, 0.11); p.groove(p.r(0.435, 0.72, 0.13, 0.20), u * 0.06f); p.groove(p.r(0.965, 0.34, 0.035, 0.085)) }
            "ngp" -> {
                for (i in 0 until 2) { p.groove(p.r(0.02, 0.60 + 0.05 * i, 0.09, 0.014), u * 0.003f); p.groove(p.r(0.89, 0.60 + 0.05 * i, 0.09, 0.014), u * 0.003f) }
                bay(pad * 0.5f); p.hline(0.16, 0.84, 0.90, 0.4f)
            }
            "wswan" -> { for (i in 0 until 3) p.groove(p.r(0.18, 0.035 + 0.025 * i, 0.64, 0.01), u * 0.003f); bay(pad * 0.5f); p.groove(p.r(0.12, 0.88, 0.76, 0.02), u * 0.004f) }
            "vb" -> {
                for (i in 0 until 4) { p.groove(p.r(0.02 + 0.016 * i, 0.08, 0.007, 0.5), u * 0.002f); p.groove(p.r(0.90 + 0.016 * i, 0.08, 0.007, 0.5), u * 0.002f) }
                p.hline(0.0, 0.05, 0.75, 0.4f); p.hline(0.95, 1.0, 0.75, 0.4f); bay(pad * 0.5f)
            }
            "minicart" -> { bay(pad * 0.5f); p.groove(p.r(0.22, 0.78, 0.56, 0.05), u * 0.01f) }
            "jaguar" -> {
                for (i in 0 until 5) p.groove(p.r(0.30, 0.035 + 0.02 * i, 0.40, 0.008), u * 0.002f)
                p.hline(0.0, 0.06, 0.80, 0.4f); p.hline(0.94, 1.0, 0.80, 0.4f); bay(pad * 0.5f); p.tri(0.46, 0.54, 0.84, 0.93)
            }
            "webcard" -> {
                p.hline(0.0, 1.0, 0.16, 0.4f); for (i in 0 until 3) p.hole(0.065 + 0.06 * i, 0.08, 0.016)
                p.groove(p.r(0.28, 0.055, 0.64, 0.05), u * 0.02f); bay(pad * 0.5f); p.tri(0.46, 0.54, 0.84, 0.93)
            }
            "hexcard" -> { bay(pad * 0.5f); for (r in 0 until 2) for (c in 0 until 8) p.hole(0.12 + 0.108 * c, 0.66 + 0.16 * r, 0.022) }
            "sdcard" -> { bay(pad * 0.5f); for (i in 0 until 6) p.groove(p.r(0.10 + 0.13 * i, 0.80, 0.07, 0.15), u * 0.002f) }
            "sg1000" -> {
                for (i in 0 until 2) { p.groove(p.r(0.03, 0.12 + 0.05 * i, 0.07, 0.014), u * 0.003f); p.groove(p.r(0.90, 0.12 + 0.05 * i, 0.07, 0.014), u * 0.003f) }
                p.hline(0.0, 0.05, 0.80, 0.4f); p.hline(0.95, 1.0, 0.80, 0.4f); bay(pad * 0.5f); p.tri(0.45, 0.55, 0.74, 0.82)
            }
            "sms" -> p.hline(0.0, 1.0, 0.715, 0.35f)
            "atari2600" -> {
                bay(pad * 0.5f, p.w * 0.03f); p.groove(p.r(0.028, 0.39, 0.02, 0.44), u * 0.01f); p.groove(p.r(0.952, 0.39, 0.02, 0.44), u * 0.01f); p.hline(0.0, 1.0, 0.867, 0.45f)
                for (i in 0 until 5) { p.hline(0.0, 0.03, 0.885 + 0.022 * i, 0.55f); p.hline(0.97, 1.0, 0.885 + 0.022 * i, 0.55f) }
            }
            "atari7800" -> bay(pad * 0.7f, p.w * 0.025f)
            "lynx" -> p.recess(p.r(0.0, 0.70, 1.0, 0.10), 0f)
            "pce" -> { for (i in 0 until 4) p.groove(p.r(0.36, 0.012 + 0.012 * i, 0.28, 0.006)); bay(pad * 0.5f) }
            "ds" -> { bay(pad * 0.4f); p.tri(0.47, 0.56, 0.925, 0.975) }
        }
        MediaGeometry.contacts(o)?.let { c -> p.contacts(c[0], c[1], c[2], c[3], c[4].toInt(), if (o == "sms") 2 else 1) }
    }
}
