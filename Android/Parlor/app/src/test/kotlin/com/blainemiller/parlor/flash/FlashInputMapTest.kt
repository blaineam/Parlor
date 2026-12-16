// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.flash

import com.blainemiller.parlor.Pad
import kotlin.test.*

class FlashInputMapTest {
    private fun keys(mask: Int, pointer: Boolean = false, d: FlashInputMap.Directions = FlashInputMap.Directions.Both, lx: Double = 0.0, ly: Double = 0.0) =
        FlashInputMap.map(mask, lx, ly, pointerMode = pointer, directions = d)

    @Test fun buttonsBecomeTheKeysAMovieReads() {
        assertEquals(setOf("Space"), keys(Pad.A).keys)
        assertEquals(setOf("KeyX"), keys(Pad.B).keys)
        assertEquals(setOf("KeyZ"), keys(Pad.X).keys)
        assertEquals(setOf("KeyC"), keys(Pad.Y).keys)
        assertEquals(setOf("Enter"), keys(Pad.START).keys)
        assertEquals(setOf("Escape"), keys(Pad.SELECT).keys)
        assertEquals(setOf("ShiftLeft"), keys(Pad.L2).keys)
    }

    @Test fun directionsFollowTheChosenPair() {
        assertEquals(setOf("ArrowLeft", "KeyA"), keys(Pad.LEFT).keys)
        assertEquals(setOf("ArrowLeft"), keys(Pad.LEFT, d = FlashInputMap.Directions.Arrows).keys)
        assertEquals(setOf("KeyW"), keys(Pad.UP, d = FlashInputMap.Directions.Wasd).keys)
        assertEquals(setOf("ArrowRight", "KeyD", "ArrowDown", "KeyS"), keys(Pad.RIGHT or Pad.DOWN).keys)
    }

    @Test fun oppositeDirectionsCancel() = assertTrue(keys(Pad.LEFT or Pad.RIGHT).keys.isEmpty())

    @Test fun theLeftStickIsADirectionKeyPastHalfway() {
        assertTrue(keys(0, lx = -0.4).keys.isEmpty())
        assertEquals(setOf("ArrowLeft", "KeyA"), keys(0, lx = -0.6).keys)
        assertEquals(setOf("ArrowDown", "KeyS"), keys(0, ly = 0.9).keys)
    }

    @Test fun pointerModeMovesThePointerInsteadAndAClicks() {
        val o = keys(Pad.LEFT or Pad.A, pointer = true)
        assertTrue(o.keys.isEmpty())
        assertEquals(-FlashInputMap.DPAD_POINTER_SPEED, o.pointerX)
        assertTrue(o.click)
        assertFalse(keys(Pad.A).click)
        assertTrue(keys(Pad.R).click && keys(Pad.R2).click)
    }

    @Test fun theRightStickAlwaysMovesThePointerWithADeadZone() {
        assertEquals(0.0, FlashInputMap.map(0, rx = 0.1, pointerMode = false).pointerX)
        val o = FlashInputMap.map(0, rx = 1.0, pointerMode = false)
        assertEquals(FlashInputMap.POINTER_SPEED, o.pointerX, 1e-9)
        assertEquals(0.0, o.pointerY, 1e-9)
        assertTrue(o.keys.isEmpty())
    }

    @Test fun thePointerStaysInsideThePicture() {
        assertEquals(1.0 to 0.0, FlashInputMap.advance(0.95, 0.05, 0.9, -0.9, 1.0))
        assertEquals(0.5 + 0.09 to 0.5, FlashInputMap.advance(0.5, 0.5, 0.9, 0.0, 0.1).let { (x, y) -> Math.round(x * 1e6) / 1e6 to y })
    }

    @Test fun theTickLoopStopsForARestingStick() {
        assertFalse(FlashInputMap.active(0, 0.05, -0.1, 0.02, 0.0))   // noise inside the dead zone
        assertTrue(FlashInputMap.active(0, 0.0, 0.0, 0.5, 0.0))
        assertTrue(FlashInputMap.active(0, 0.9, 0.0, 0.0, 0.0))
        assertTrue(FlashInputMap.active(Pad.A, 0.0, 0.0, 0.0, 0.0))
    }
}
