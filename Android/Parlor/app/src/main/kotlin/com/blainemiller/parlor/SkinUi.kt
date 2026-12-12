// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor

import android.view.HapticFeedbackConstants
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.size
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import com.blainemiller.parlor.R
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.runtime.Composable
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.snapshots.SnapshotStateMap
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.unit.dp
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.min
import kotlin.math.sin

/** What the touch skin is doing right now, one entry per control id: the D-pad and sticks keep their deflection. */
class TouchState {
    val down = HashSet<String>()
    var dpadMask = 0
    val sticks = HashMap<String, Offset>() // control id -> deflection in -1..1
}

private fun colorOf(v: Long) = Color(v.toInt())

/** Draws the shell decor (face plates, grooves) that sits behind the picture and controls. */
fun DrawScope.drawSkinDecor(geo: SkinGeometry) {
    for (d in geo.l.decor) {
        val r = geo.decor(d)
        rotate(d.angle, Offset(r.x + r.w / 2, r.y + r.h / 2)) {
            val brush = d.fill2?.let { Brush.verticalGradient(listOf(colorOf(d.fill), colorOf(it)), startY = r.y, endY = r.y + r.h) }
            fillShape(d.shape, r, brush, colorOf(d.fill))
            d.stroke?.let { strokeShape(d.shape, r, colorOf(it), 1.5f) }
        }
    }
}

private fun cornerFor(shape: String, r: SRect) = when (shape) {
    "capsule" -> min(r.w, r.h) / 2; "roundRect" -> min(r.w, r.h) * 0.22f; else -> 0f
}

private fun DrawScope.fillShape(shape: String, r: SRect, brush: Brush?, color: Color, alpha: Float = 1f) {
    if (shape == "circle") { if (brush != null) drawOval(brush, Offset(r.x, r.y), Size(r.w, r.h), alpha) else drawOval(color.copy(alpha = color.alpha * alpha), Offset(r.x, r.y), Size(r.w, r.h)) }
    else { val cr = CornerRadius(cornerFor(shape, r)); if (brush != null) drawRoundRect(brush, Offset(r.x, r.y), Size(r.w, r.h), cr, alpha) else drawRoundRect(color.copy(alpha = color.alpha * alpha), Offset(r.x, r.y), Size(r.w, r.h), cr) }
}

private fun DrawScope.strokeShape(shape: String, r: SRect, color: Color, w: Float) {
    if (shape == "circle") drawOval(color, Offset(r.x, r.y), Size(r.w, r.h), style = Stroke(w))
    else drawRoundRect(color, Offset(r.x, r.y), Size(r.w, r.h), CornerRadius(cornerFor(shape, r)), style = Stroke(w))
}

private fun crossPath(r: SRect, arm: Float, radius: Float): Path = Path().apply {
    val cx = r.x + r.w / 2; val cy = r.y + r.h / 2; val h = arm / 2
    addRoundRect(androidx.compose.ui.geometry.RoundRect(Rect(cx - h, r.y, cx + h, r.y + r.h), CornerRadius(radius)))
    addRoundRect(androidx.compose.ui.geometry.RoundRect(Rect(r.x, cy - h, r.x + r.w, cy + h), CornerRadius(radius)))
}

private fun DrawScope.drawLabel(text: String, cx: Float, cy: Float, size: Float, color: Long) {
    drawContext.canvas.nativeCanvas.drawText(text, cx, cy + size * 0.35f,
        android.graphics.Paint().apply { this.color = color.toInt(); textSize = size; textAlign = android.graphics.Paint.Align.CENTER; isAntiAlias = true; isFakeBoldText = true })
}

/** Draws every control of the layout; [t] says what is pressed. Looks follow docs/SKINS.md: dome and rubber buttons, cross, split, square and joystick pads, thumb/nub/octagon/C-button sticks. */
fun DrawScope.drawSkinControls(geo: SkinGeometry, t: TouchState, alpha: Float) {
    for (c in geo.l.controls) {
        val r = geo.control(c); val cx = r.x + r.w / 2; val cy = r.y + r.h / 2
        rotate(c.angle, Offset(cx, cy)) {
            val on = c.id in t.down
            when (c.kind) {
                "dpad" -> drawPad(c, r, t.dpadMask, alpha)
                "stick" -> drawStick(c, r, t.sticks[c.id] ?: Offset.Zero, alpha)
                else -> drawButton(c, r, on, alpha)
            }
        }
        c.caption?.let { cap ->
            val size = (r.h * 0.26f).coerceIn(9f, 30f)
            drawContext.canvas.nativeCanvas.drawText(cap, cx, r.y + r.h + size * 1.05f,
                android.graphics.Paint().apply { color = c.captionColor.toInt(); textSize = size; textAlign = android.graphics.Paint.Align.CENTER; isAntiAlias = true; isFakeBoldText = true })
        }
    }
}

private fun DrawScope.drawButton(c: SControl, r: SRect, on: Boolean, alpha: Float) {
    val base = colorOf(if (on) c.pressed else c.fill)
    when (c.look) {
        "dome" -> {
            fillShape(c.shape, r, null, Color.Black, 0.35f * alpha)   // drop shadow
            val inset = if (on) r.w * 0.04f else 0f
            val rr = SRect(r.x + inset, r.y + inset, r.w - 2 * inset, r.h - 2 * inset)
            fillShape(c.shape, rr, Brush.radialGradient(listOf(base.copy(alpha = 1f).lighten(0.28f), base, base.darken(0.28f)),
                Offset(rr.x + rr.w * 0.38f, rr.y + rr.h * 0.3f), rr.w * 0.75f), base, alpha)
            strokeShape(c.shape, rr, colorOf(c.stroke), 1.5f)
        }
        else -> {   // rubber or flat
            fillShape(c.shape, r, null, base, if (on) 1f else alpha)
            strokeShape(c.shape, r, colorOf(c.stroke), 1.5f)
        }
    }
    if (c.caption == null && c.label.isNotEmpty()) {
        val size = r.h * (if (c.label.length > 3) 0.30f else if (c.label.length > 1) 0.38f else 0.46f)
        val lab = SkinText.label(c)
        drawLabel(lab, r.x + r.w / 2, r.y + r.h / 2, size.coerceAtMost(r.w / (lab.length * 0.62f)), c.text)
    }
}

private fun Color.lighten(f: Float) = Color(red + (1 - red) * f, green + (1 - green) * f, blue + (1 - blue) * f, this.alpha)
private fun Color.darken(f: Float) = Color(red * (1 - f), green * (1 - f), blue * (1 - f), this.alpha)

private fun DrawScope.drawPad(c: SControl, r: SRect, mask: Int, alpha: Float) {
    val body = colorOf(c.fill); val lit = colorOf(c.pressed); val cx = r.x + r.w / 2; val cy = r.y + r.h / 2
    fun on(bit: Int) = mask and bit != 0
    when (c.look) {
        "split" -> {   // four separate keys pointing in
            val k = r.w * 0.33f
            val keys = listOf(
                Rect(cx - k / 2, r.y, cx + k / 2, r.y + k * 1.05f) to Pad.UP,
                Rect(cx - k / 2, r.y + r.h - k * 1.05f, cx + k / 2, r.y + r.h) to Pad.DOWN,
                Rect(r.x, cy - k / 2, r.x + k * 1.05f, cy + k / 2) to Pad.LEFT,
                Rect(r.x + r.w - k * 1.05f, cy - k / 2, r.x + r.w, cy + k / 2) to Pad.RIGHT)
            for ((kr, bit) in keys) drawRoundRect(if (on(bit)) lit else body, kr.topLeft, kr.size, CornerRadius(k * 0.22f))
        }
        "square" -> {
            drawRoundRect(body.copy(alpha = body.alpha * alpha), Offset(r.x, r.y), Size(r.w, r.h), CornerRadius(r.w * 0.2f))
            drawPath(crossPath(r.inset(r.w * 0.14f), r.w * 0.30f, r.w * 0.05f), colorOf(c.stroke).copy(alpha = 0.55f))
            highlightArms(r, mask, lit)
        }
        "joystick" -> {   // a stick in a square boot; it leans the way it is pushed
            drawRoundRect(body.copy(alpha = body.alpha * alpha), Offset(r.x, r.y), Size(r.w, r.h), CornerRadius(r.w * 0.2f))
            val dx = (if (on(Pad.RIGHT)) 1f else 0f) - (if (on(Pad.LEFT)) 1f else 0f); val dy = (if (on(Pad.DOWN)) 1f else 0f) - (if (on(Pad.UP)) 1f else 0f)
            val k = r.w * 0.30f; val kc = Offset(cx + dx * r.w * 0.10f, cy + dy * r.w * 0.10f)
            drawCircle(Brush.radialGradient(listOf(lit.lighten(0.3f), lit.darken(0.2f)), kc - Offset(k * 0.3f, k * 0.3f), k * 1.4f), k, kc)
        }
        else -> {   // cross
            val arm = r.w * 0.36f
            drawPath(crossPath(r, arm, arm * 0.2f), body.copy(alpha = body.alpha * alpha))
            drawPath(crossPath(r, arm, arm * 0.2f), colorOf(c.stroke), style = Stroke(1.5f))
            highlightArms(r, mask, lit)
            val k = r.w * 0.07f; val col = colorOf(c.text).copy(alpha = 0.6f)
            for ((dx, dy) in listOf(0f to -1f, 0f to 1f, -1f to 0f, 1f to 0f)) {
                val p = Offset(cx + dx * r.w * 0.34f, cy + dy * r.w * 0.34f)
                val path = Path().apply {
                    if (dx == 0f) { moveTo(p.x - k, p.y - dy * k * 0.6f); lineTo(p.x, p.y + dy * k * 0.8f); lineTo(p.x + k, p.y - dy * k * 0.6f) }
                    else { moveTo(p.x - dx * k * 0.6f, p.y - k); lineTo(p.x + dx * k * 0.8f, p.y); lineTo(p.x - dx * k * 0.6f, p.y + k) }
                }
                drawPath(path, col, style = Stroke(r.w * 0.025f))
            }
        }
    }
}

private fun SRect.inset(d: Float) = SRect(x + d, y + d, w - 2 * d, h - 2 * d)

private fun DrawScope.highlightArms(r: SRect, mask: Int, lit: Color) {
    val cx = r.x + r.w / 2; val cy = r.y + r.h / 2; val t = r.w * 0.30f
    if (mask and Pad.UP != 0) drawRoundRect(lit, Offset(cx - t / 2, r.y), Size(t, r.h * 0.36f), CornerRadius(t * 0.2f))
    if (mask and Pad.DOWN != 0) drawRoundRect(lit, Offset(cx - t / 2, r.y + r.h * 0.64f), Size(t, r.h * 0.36f), CornerRadius(t * 0.2f))
    if (mask and Pad.LEFT != 0) drawRoundRect(lit, Offset(r.x, cy - t / 2), Size(r.w * 0.36f, t), CornerRadius(t * 0.2f))
    if (mask and Pad.RIGHT != 0) drawRoundRect(lit, Offset(r.x + r.w * 0.64f, cy - t / 2), Size(r.w * 0.36f, t), CornerRadius(t * 0.2f))
}

private fun DrawScope.drawStick(c: SControl, r: SRect, off: Offset, alpha: Float) {
    val cx = r.x + r.w / 2; val cy = r.y + r.h / 2; val body = colorOf(c.fill); val lit = colorOf(c.pressed)
    val rad = r.w / 2
    when (c.look) {
        "octagon" -> {
            val p = Path(); for (i in 0 until 8) { val a = Math.toRadians(22.5 + i * 45.0); val x = cx + rad * cos(a).toFloat(); val y = cy + rad * sin(a).toFloat(); if (i == 0) p.moveTo(x, y) else p.lineTo(x, y) }
            p.close(); drawPath(p, body.copy(alpha = body.alpha * alpha)); drawPath(p, colorOf(c.stroke), style = Stroke(1.5f))
        }
        "cButtons" -> {
            drawCircle(body.copy(alpha = body.alpha * 0.5f * alpha), rad, Offset(cx, cy))
            for ((dx, dy) in listOf(0f to -1f, 0f to 1f, -1f to 0f, 1f to 0f))
                drawCircle(if (abs(off.x * dx + off.y * dy) > 0.5f) lit else colorOf(c.text).copy(alpha = 0.55f), rad * 0.2f, Offset(cx + dx * rad * 0.62f, cy + dy * rad * 0.62f))
            return
        }
        else -> { drawCircle(body.copy(alpha = body.alpha * alpha), rad, Offset(cx, cy)); drawCircle(colorOf(c.stroke), rad, Offset(cx, cy), style = Stroke(1.5f)) }
    }
    val k = if (c.look == "nub") rad * 0.34f else rad * 0.5f
    val tc = Offset(cx + off.x * (rad - k) , cy + off.y * (rad - k))
    drawCircle(Brush.radialGradient(listOf(lit.lighten(0.25f), lit.darken(0.2f)), tc - Offset(k * 0.3f, k * 0.3f), k * 1.5f), k, tc)
}

/**
 * The invisible layer that turns fingers into pad state. Each finger picks the control whose centre is nearest among those whose
 * (extended, rotated) rect holds it; the D-pad reads direction from the angle; sticks read deflection. Press edges tick the haptic
 * motor, `menu` opens the pause menu on release and `fastForwardToggle` flips fast forward.
 */
@Composable
fun SkinTouchLayer(
    geo: SkinGeometry, emu: () -> Emulator?, state: TouchState, tick: MutableState<Int>, haptics: Boolean,
    onMenu: () -> Unit, onFastToggle: () -> Unit,
) {
    val view = LocalView.current
    val density = LocalDensity.current
    SkinText.set(androidx.compose.ui.platform.LocalContext.current)
    // Each control is also a labelled, bounds-carrying accessibility node (TalkBack, UI tests); it does not take touches.
    for (c in geo.l.controls) {
        val r = geo.control(c)
        val name = when (c.kind) { "dpad" -> stringResource(R.string.ctl_dpad); "stick" -> stringResource(if (c.rightStick) R.string.ctl_stick_r else R.string.ctl_stick_l); else -> SkinText.label(c).ifEmpty { c.id } }
        val a11y = stringResource(R.string.ctl_a11y, c.id, name)
        androidx.compose.foundation.layout.Box(Modifier
            .offset(with(density) { r.x.toDp() }, with(density) { r.y.toDp() }).size(with(density) { r.w.toDp() }, with(density) { r.h.toDp() })
            .semantics { contentDescription = a11y })
    }
    Canvas(Modifier.fillMaxSize().pointerInput(geo, haptics) {
        val ext = 10.dp.toPx()
        var prevDown = emptySet<String>()
        awaitPointerEventScope {
            while (true) {
                val ev = awaitPointerEvent(PointerEventPass.Initial)
                var mask = 0; var lx = 0; var ly = 0; var rx = 0; var ry = 0
                val hit = HashSet<String>(); var dpad = 0
                val sticks = HashMap<String, Offset>()
                for (p in ev.changes) {
                    if (!p.pressed) continue
                    var best: SControl? = null; var bd = Float.MAX_VALUE
                    for (c in geo.l.controls) {
                        val r = geo.control(c); val cx = r.x + r.w / 2; val cy = r.y + r.h / 2
                        var px = p.position.x - cx; var py = p.position.y - cy
                        if (c.angle != 0f) { val a = Math.toRadians(-c.angle.toDouble()); val ca = cos(a).toFloat(); val sa = sin(a).toFloat(); val nx = px * ca - py * sa; py = px * sa + py * ca; px = nx }
                        val s = geo.scale
                        if (px in (-r.w / 2 - c.hit.left * s - ext)..(r.w / 2 + c.hit.right * s + ext) && py in (-r.h / 2 - c.hit.top * s - ext)..(r.h / 2 + c.hit.bottom * s + ext)) {
                            val d = hypot(px, py)
                            if (d < bd) { bd = d; best = c }
                        }
                    }
                    val c = best ?: continue
                    val r = geo.control(c); var dx = p.position.x - (r.x + r.w / 2); var dy = p.position.y - (r.y + r.h / 2)
                    if (c.angle != 0f) { val a = Math.toRadians(-c.angle.toDouble()); val ca = cos(a).toFloat(); val sa = sin(a).toFloat(); val nx = dx * ca - dy * sa; dy = dx * sa + dy * ca; dx = nx }
                    when (c.kind) {
                        "dpad" -> if (hypot(dx, dy) > r.w * 0.12f) {
                            val ang = Math.toDegrees(atan2(dy.toDouble(), dx.toDouble()))
                            if (abs(ang) < 67.5) dpad = dpad or Pad.RIGHT
                            if (abs(ang) > 112.5) dpad = dpad or Pad.LEFT
                            if (ang in 22.5..157.5) dpad = dpad or Pad.DOWN
                            if (ang in -157.5..-22.5) dpad = dpad or Pad.UP
                            hit += c.id
                        }
                        "stick" -> {
                            val rad = r.w / 2; var nx = (dx / rad).coerceIn(-1f, 1f); var ny = (dy / rad).coerceIn(-1f, 1f)
                            val mag = hypot(nx, ny)
                            if (mag > 1f) { nx /= mag; ny /= mag }
                            if (c.digital) { if (mag > 0.35f) { val a = Math.round(atan2(ny.toDouble(), nx.toDouble()) / (Math.PI / 4)) * (Math.PI / 4); nx = cos(a).toFloat(); ny = sin(a).toFloat() } else { nx = 0f; ny = 0f } }
                            else if (mag < 0.12f) { nx = 0f; ny = 0f }
                            sticks[c.id] = Offset(nx, ny)
                            val ix = (nx * 32767).toInt(); val iy = (ny * 32767).toInt()
                            if (c.rightStick) { rx = ix; ry = iy } else { lx = ix; ly = iy }
                            if (c.mapsToDpad && mag > 0.5f) {
                                if (nx < -0.5f) dpad = dpad or Pad.LEFT else if (nx > 0.5f) dpad = dpad or Pad.RIGHT
                                if (ny < -0.5f) dpad = dpad or Pad.UP else if (ny > 0.5f) dpad = dpad or Pad.DOWN
                            }
                            hit += c.id
                        }
                        else -> { for (i in c.inputs) mask = mask or Pad.byName(i); hit += c.id }
                    }
                }
                mask = mask or dpad
                val newly = hit - prevDown
                if (haptics && newly.isNotEmpty()) view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
                for (c in geo.l.controls) {
                    if (c.id in newly && c.inputs.contains("fastForwardToggle")) onFastToggle()
                    if (c.id in prevDown && c.id !in hit && c.inputs.contains("menu")) onMenu()
                }
                prevDown = hit
                state.down.clear(); state.down.addAll(hit); state.dpadMask = dpad; state.sticks.clear(); state.sticks.putAll(sticks)
                tick.value++
                emu()?.setTouch(mask, lx, ly, rx, ry)
            }
        }
    }) {
        @Suppress("UNUSED_EXPRESSION") tick.value
        drawSkinControls(geo, state, 1f)
    }
}

/** The two button labels Parlor prints itself (Menu and Fast) in the app's language; the console's own print marks (A, B, Start, Select) stay as printed. */
object SkinText {
    @Volatile private var menu = "Menu"
    @Volatile private var fast = "Fast"
    fun set(ctx: android.content.Context) { menu = ctx.getString(R.string.menu); fast = ctx.getString(R.string.skin_fast) }
    fun label(c: SControl): String = when {
        "menu" in c.inputs -> menu
        "fastForwardToggle" in c.inputs -> fast
        else -> c.label
    }
}
