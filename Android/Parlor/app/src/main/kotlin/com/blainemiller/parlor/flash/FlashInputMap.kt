// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.flash

import com.blainemiller.parlor.Pad
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min

/**
 * How a RetroPad (a controller, or the touch keys) becomes the keyboard and mouse a Flash movie expects. A port of Apple's
 * `FlashInputMap` (docs/FLASH.md section 5), so a pad plays a movie the same way on every platform.
 *
 * Key mode: the D-pad and left stick are the direction keys; A is Space, B is X, X is Z, Y is C, Start is Enter and Select is Escape.
 * The right stick always moves a mouse pointer and R (or R2) clicks. Pointer mode (L toggles it): the D-pad and left stick move the
 * pointer instead and A clicks too.
 */
object FlashInputMap {
    enum class Directions { Arrows, Wasd, Both }

    data class Output(
        /** `KeyboardEvent.code` values held right now. */
        val keys: Set<String> = emptySet(),
        /** Pointer velocity, in pictures per second (1 = the full width or height in a second). */
        val pointerX: Double = 0.0, val pointerY: Double = 0.0,
        val click: Boolean = false,
    )

    const val POINTER_SPEED = 0.9
    const val DPAD_POINTER_SPEED = 0.5
    const val DEADZONE = 0.18
    const val KEY_THRESHOLD = 0.5

    /** [mask]: RetroPad bits ([Pad]). Sticks are -1..1 with y positive downward. */
    fun map(mask: Int, lx: Double = 0.0, ly: Double = 0.0, rx: Double = 0.0, ry: Double = 0.0, pointerMode: Boolean, directions: Directions = Directions.Both): Output {
        fun down(bit: Int) = mask and bit != 0
        fun unit(v: Double) = max(-1.0, min(1.0, v))
        val keys = LinkedHashSet<String>()
        val sx = unit(lx); val sy = unit(ly)
        if (!pointerMode) {
            val left = down(Pad.LEFT) || sx < -KEY_THRESHOLD; val right = down(Pad.RIGHT) || sx > KEY_THRESHOLD
            val up = down(Pad.UP) || sy < -KEY_THRESHOLD; val bottom = down(Pad.DOWN) || sy > KEY_THRESHOLD
            if (left && !right) keys += codes("left", directions)
            if (right && !left) keys += codes("right", directions)
            if (up && !bottom) keys += codes("up", directions)
            if (bottom && !up) keys += codes("down", directions)
        }
        var vx = 0.0; var vy = 0.0
        fun addStick(x: Double, y: Double) {
            val m = hypot(x, y)
            if (m <= DEADZONE) return
            val scaled = min(1.0, (m - DEADZONE) / (1 - DEADZONE))
            val speed = scaled * scaled * POINTER_SPEED
            vx += x / m * speed; vy += y / m * speed
        }
        addStick(unit(rx), unit(ry))
        if (pointerMode) {
            addStick(sx, sy)
            if (down(Pad.LEFT)) vx -= DPAD_POINTER_SPEED
            if (down(Pad.RIGHT)) vx += DPAD_POINTER_SPEED
            if (down(Pad.UP)) vy -= DPAD_POINTER_SPEED
            if (down(Pad.DOWN)) vy += DPAD_POINTER_SPEED
        }
        val click: Boolean
        if (pointerMode) click = down(Pad.A) || down(Pad.R) || down(Pad.R2)
        else { click = down(Pad.R) || down(Pad.R2); if (down(Pad.A)) keys += "Space" }
        if (down(Pad.B)) keys += "KeyX"
        if (down(Pad.X)) keys += "KeyZ"
        if (down(Pad.Y)) keys += "KeyC"
        if (down(Pad.START)) keys += "Enter"
        if (down(Pad.SELECT)) keys += "Escape"
        if (down(Pad.L2)) keys += "ShiftLeft"
        return Output(keys, max(-POINTER_SPEED, min(POINTER_SPEED, vx)), max(-POINTER_SPEED, min(POINTER_SPEED, vy)), click)
    }

    /** True while a pad state needs the pointer tick loop: a button is held or a stick is outside the dead zone (resting-stick noise must not keep it running). */
    fun active(mask: Int, lx: Double, ly: Double, rx: Double, ry: Double): Boolean =
        mask != 0 || hypot(lx, ly) > DEADZONE || hypot(rx, ry) > DEADZONE

    private fun codes(dir: String, d: Directions): Set<String> {
        val (arrow, letter) = when (dir) { "left" -> "ArrowLeft" to "KeyA"; "right" -> "ArrowRight" to "KeyD"; "up" -> "ArrowUp" to "KeyW"; else -> "ArrowDown" to "KeyS" }
        return when (d) { Directions.Arrows -> setOf(arrow); Directions.Wasd -> setOf(letter); Directions.Both -> setOf(arrow, letter) }
    }

    /** Moves a pointer position (0..1 across the picture) by a velocity (pictures per second) for [dt] seconds, kept inside the picture. */
    fun advance(x: Double, y: Double, vx: Double, vy: Double, dt: Double): Pair<Double, Double> =
        max(0.0, min(1.0, x + vx * dt)) to max(0.0, min(1.0, y + vy * dt))
}
