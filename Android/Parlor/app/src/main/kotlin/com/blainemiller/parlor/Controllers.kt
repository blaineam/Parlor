// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor

import android.view.InputDevice
import android.view.KeyEvent
import android.view.MotionEvent
import kotlin.math.abs

/** Maps physical gamepads (InputDevice) onto libretro ports 0..7 in connection order, with the RetroPad layout. */
class Controllers(private val emu: Emulator) {
    private val ports = ArrayList<Int>() // device ids, index = port
    private val keyBits = HashMap<Int, Int>()
    private val axisBits = HashMap<Int, Int>()

    private fun isPad(d: InputDevice?) = d != null && (d.sources and InputDevice.SOURCE_GAMEPAD == InputDevice.SOURCE_GAMEPAD || d.sources and InputDevice.SOURCE_JOYSTICK == InputDevice.SOURCE_JOYSTICK)
    private fun portOf(id: Int): Int { if (!ports.contains(id)) { if (ports.size >= 8) return -1; ports.add(id) }; return ports.indexOf(id) }
    val connected get() = ports.size

    private fun bit(code: Int) = when (code) {
        // Android names buttons by position of an Xbox pad; RetroPad B is the bottom button.
        KeyEvent.KEYCODE_BUTTON_A -> Pad.B; KeyEvent.KEYCODE_BUTTON_B -> Pad.A
        KeyEvent.KEYCODE_BUTTON_X -> Pad.Y; KeyEvent.KEYCODE_BUTTON_Y -> Pad.X
        KeyEvent.KEYCODE_BUTTON_L1 -> Pad.L; KeyEvent.KEYCODE_BUTTON_R1 -> Pad.R
        KeyEvent.KEYCODE_BUTTON_L2 -> Pad.L2; KeyEvent.KEYCODE_BUTTON_R2 -> Pad.R2
        KeyEvent.KEYCODE_BUTTON_THUMBL -> Pad.L3; KeyEvent.KEYCODE_BUTTON_THUMBR -> Pad.R3
        KeyEvent.KEYCODE_BUTTON_START -> Pad.START; KeyEvent.KEYCODE_BUTTON_SELECT, KeyEvent.KEYCODE_BACK -> Pad.SELECT
        KeyEvent.KEYCODE_DPAD_UP -> Pad.UP; KeyEvent.KEYCODE_DPAD_DOWN -> Pad.DOWN
        KeyEvent.KEYCODE_DPAD_LEFT -> Pad.LEFT; KeyEvent.KEYCODE_DPAD_RIGHT -> Pad.RIGHT
        else -> 0
    }

    fun onKey(e: KeyEvent): Boolean {
        val kb = e.device?.keyboardType == InputDevice.KEYBOARD_TYPE_ALPHABETIC
        val pad = isPad(e.device)
        if (!pad && !kb) return false
        if (e.keyCode == KeyEvent.KEYCODE_BACK && !pad) return false
        // Keyboard (and emulator host keys) drive port 0 with fixed bindings: arrows, Z/X = B/A, Enter/Shift = Start/Select.
        val b = if (pad) bit(e.keyCode) else when (e.keyCode) {
            KeyEvent.KEYCODE_DPAD_UP, KeyEvent.KEYCODE_W -> Pad.UP; KeyEvent.KEYCODE_DPAD_DOWN, KeyEvent.KEYCODE_S -> Pad.DOWN
            KeyEvent.KEYCODE_DPAD_LEFT -> Pad.LEFT; KeyEvent.KEYCODE_DPAD_RIGHT -> Pad.RIGHT
            KeyEvent.KEYCODE_Z -> Pad.B; KeyEvent.KEYCODE_X -> Pad.A; KeyEvent.KEYCODE_ENTER -> Pad.START; KeyEvent.KEYCODE_SHIFT_RIGHT -> Pad.SELECT
            else -> 0
        }
        if (b == 0) return false
        val port = if (pad) portOf(e.deviceId) else 0
        if (port < 0) return false
        val cur = keyBits[e.deviceId] ?: 0
        keyBits[e.deviceId] = if (e.action == KeyEvent.ACTION_DOWN) cur or b else if (e.action == KeyEvent.ACTION_UP) cur and b.inv() else cur
        publish(e.deviceId, port)
        return true
    }

    fun onMotion(e: MotionEvent): Boolean {
        if (e.source and InputDevice.SOURCE_JOYSTICK != InputDevice.SOURCE_JOYSTICK || e.action != MotionEvent.ACTION_MOVE) return false
        val port = portOf(e.deviceId); if (port < 0) return false
        val x = e.getAxisValue(MotionEvent.AXIS_HAT_X).let { if (it != 0f) it else e.getAxisValue(MotionEvent.AXIS_X) }
        val y = e.getAxisValue(MotionEvent.AXIS_HAT_Y).let { if (it != 0f) it else e.getAxisValue(MotionEvent.AXIS_Y) }
        var m = 0
        if (x < -0.5f) m = m or Pad.LEFT else if (x > 0.5f) m = m or Pad.RIGHT
        if (y < -0.5f) m = m or Pad.UP else if (y > 0.5f) m = m or Pad.DOWN
        if (e.getAxisValue(MotionEvent.AXIS_LTRIGGER) > 0.5f) m = m or Pad.L2
        if (e.getAxisValue(MotionEvent.AXIS_RTRIGGER) > 0.5f) m = m or Pad.R2
        axisBits[e.deviceId] = m
        publish(e.deviceId, port)
        return true
    }

    private fun publish(dev: Int, port: Int) {
        emu.padMasks[port.coerceIn(0, 7)].set((keyBits[dev] ?: 0) or (axisBits[dev] ?: 0))
    }
}
