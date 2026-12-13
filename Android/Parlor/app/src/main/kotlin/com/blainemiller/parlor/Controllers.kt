// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor

import android.content.Context
import android.hardware.input.InputManager
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.view.InputDevice
import android.view.KeyEvent
import android.view.MotionEvent
import kotlin.math.hypot
import kotlin.math.max

/** Which family a pad belongs to; decides what its buttons are called. */
enum class PadFamily(val label: String) { XBOX("Xbox"), PLAYSTATION("PlayStation"), NINTENDO("Nintendo"), GENERIC("Controller") }

/** Per-pad-model settings, saved by vendor and product id (so two of the same model share them, as on Apple). */
data class PadConfig(val deadZone: Float = 0.15f, val triggerPoint: Float = 0.5f, val rumble: Boolean = true, val strength: Float = 1f)

/** Names a RetroPad button the way the player's pad prints it (docs/UX.md "Controllers"). */
object ButtonNames {
    private val xbox = mapOf(Pad.B to "A", Pad.A to "B", Pad.Y to "X", Pad.X to "Y", Pad.L to "LB", Pad.R to "RB", Pad.L2 to "LT", Pad.R2 to "RT", Pad.L3 to "Left stick click", Pad.R3 to "Right stick click", Pad.START to "Menu", Pad.SELECT to "View")
    private val ps = mapOf(Pad.B to "Cross", Pad.A to "Circle", Pad.Y to "Square", Pad.X to "Triangle", Pad.L to "L1", Pad.R to "R1", Pad.L2 to "L2", Pad.R2 to "R2", Pad.L3 to "L3", Pad.R3 to "R3", Pad.START to "Options", Pad.SELECT to "Create")
    private val nin = mapOf(Pad.B to "B", Pad.A to "A", Pad.Y to "Y", Pad.X to "X", Pad.L to "L", Pad.R to "R", Pad.L2 to "ZL", Pad.R2 to "ZR", Pad.L3 to "Left stick click", Pad.R3 to "Right stick click", Pad.START to "+", Pad.SELECT to "-")
    private val dirs = mapOf(Pad.UP to "D-pad up", Pad.DOWN to "D-pad down", Pad.LEFT to "D-pad left", Pad.RIGHT to "D-pad right")
    fun of(family: PadFamily, bit: Int): String =
        dirs[bit] ?: (when (family) { PadFamily.PLAYSTATION -> ps; PadFamily.NINTENDO -> nin; else -> xbox })[bit] ?: "Button"
    /** The buttons the remap screen offers, in reading order. */
    val remappable = listOf(Pad.B, Pad.A, Pad.Y, Pad.X, Pad.L, Pad.R, Pad.L2, Pad.R2, Pad.L3, Pad.R3, Pad.START, Pad.SELECT)
}

/**
 * Maps physical gamepads (InputDevice) onto libretro ports 0..7 in connection order, with the RetroPad layout.
 * A port stays with its pad when another pad is unplugged (the second player does not slide into seat one); sticks and
 * triggers honour a per-model dead zone and press point; buttons can be remapped by pressing; cores' rumble drives the pad's
 * motors (or the phone itself when playing by touch).
 */
class Controllers(private val ctx: Context, private val emu: Emulator) : InputManager.InputDeviceListener {
    private val prefs = ctx.getSharedPreferences("controllers", Context.MODE_PRIVATE)
    private val seats = arrayOfNulls<Int>(8)   // device id per port, null = empty seat
    private val keyBits = HashMap<Int, Int>()
    private val axisBits = HashMap<Int, Int>()
    private val im = ctx.getSystemService(Context.INPUT_SERVICE) as InputManager
    /** Called on the main thread when a seated pad disappears while a game runs (the game pauses). */
    var onDisconnect: ((port: Int, name: String) -> Unit)? = null
    /** When non-zero, the next pad button press is stored as the binding for this RetroPad bit instead of playing. */
    var remapTarget: Int = 0
    var onRemapped: ((InputDevice, Int, Int) -> Unit)? = null
    private val names = HashMap<Int, String>()

    init {
        im.registerInputDeviceListener(this, null)
        for (id in InputDevice.getDeviceIds()) InputDevice.getDevice(id)?.let { if (isPad(it)) seat(id, it) }
        emu.onRumble = ::rumble
    }

    fun close() { im.unregisterInputDeviceListener(this); emu.onRumble = null; stopVibration() }

    companion object {
        fun isPad(d: InputDevice?) = d != null && !d.isVirtual && (d.sources and InputDevice.SOURCE_GAMEPAD == InputDevice.SOURCE_GAMEPAD || d.sources and InputDevice.SOURCE_JOYSTICK == InputDevice.SOURCE_JOYSTICK)
        fun family(d: InputDevice): PadFamily {
            val n = d.name.lowercase()
            return when {
                d.vendorId == 0x054c || "dualsense" in n || "dualshock" in n || "playstation" in n -> PadFamily.PLAYSTATION
                d.vendorId == 0x057e || "nintendo" in n || "pro controller" in n || "joy-con" in n -> PadFamily.NINTENDO
                d.vendorId == 0x045e || "xbox" in n || "x-box" in n -> PadFamily.XBOX
                else -> PadFamily.GENERIC
            }
        }
        /** The RetroPad bit a key code stands for (Android names buttons by an Xbox pad's positions). */
        fun defaultBit(code: Int) = when (code) {
            KeyEvent.KEYCODE_BUTTON_A -> Pad.B; KeyEvent.KEYCODE_BUTTON_B -> Pad.A
            KeyEvent.KEYCODE_BUTTON_X -> Pad.Y; KeyEvent.KEYCODE_BUTTON_Y -> Pad.X
            KeyEvent.KEYCODE_BUTTON_L1 -> Pad.L; KeyEvent.KEYCODE_BUTTON_R1 -> Pad.R
            KeyEvent.KEYCODE_BUTTON_L2 -> Pad.L2; KeyEvent.KEYCODE_BUTTON_R2 -> Pad.R2
            KeyEvent.KEYCODE_BUTTON_THUMBL -> Pad.L3; KeyEvent.KEYCODE_BUTTON_THUMBR -> Pad.R3
            KeyEvent.KEYCODE_BUTTON_START -> Pad.START; KeyEvent.KEYCODE_BUTTON_SELECT -> Pad.SELECT
            KeyEvent.KEYCODE_DPAD_UP -> Pad.UP; KeyEvent.KEYCODE_DPAD_DOWN -> Pad.DOWN
            KeyEvent.KEYCODE_DPAD_LEFT -> Pad.LEFT; KeyEvent.KEYCODE_DPAD_RIGHT -> Pad.RIGHT
            else -> 0
        }
        fun modelKey(d: InputDevice) = "%04x:%04x".format(d.vendorId, d.productId)
    }

    // ---- per-model config ----
    fun config(d: InputDevice): PadConfig {
        val k = modelKey(d)
        return PadConfig(prefs.getFloat("$k.dz", 0.15f), prefs.getFloat("$k.tp", 0.5f), prefs.getBoolean("$k.rumble", true), prefs.getFloat("$k.str", 1f))
    }
    fun save(d: InputDevice, c: PadConfig) {
        val k = modelKey(d)
        prefs.edit().putFloat("$k.dz", c.deadZone).putFloat("$k.tp", c.triggerPoint).putBoolean("$k.rumble", c.rumble).putFloat("$k.str", c.strength).apply()
    }
    private fun binding(d: InputDevice, code: Int): Int {
        val k = "${modelKey(d)}.map.$code"
        return if (prefs.contains(k)) prefs.getInt(k, 0) else defaultBit(code)
    }
    fun bind(d: InputDevice, code: Int, bit: Int) {
        // One physical button per RetroPad bit: whatever held the bit gives it up.
        val e = prefs.edit()
        for (c in KeyEvent.KEYCODE_BUTTON_A..KeyEvent.KEYCODE_BUTTON_MODE) if (c != code && binding(d, c) == bit) e.putInt("${modelKey(d)}.map.$c", 0)
        e.putInt("${modelKey(d)}.map.$code", bit).apply()
    }
    fun resetBindings(d: InputDevice) { val p = "${modelKey(d)}.map."; prefs.edit().apply { prefs.all.keys.filter { it.startsWith(p) }.forEach { remove(it) } }.apply() }
    fun keyFor(d: InputDevice, bit: Int): Int? = (KeyEvent.KEYCODE_BUTTON_A..KeyEvent.KEYCODE_BUTTON_MODE).firstOrNull { binding(d, it) == bit }

    // ---- seats ----
    private fun seat(id: Int, d: InputDevice? = InputDevice.getDevice(id)): Int {
        val have = seats.indexOf(id); if (have >= 0) return have
        val free = seats.indexOfFirst { it == null }; if (free < 0) return -1
        seats[free] = id; names[id] = d?.name ?: ctx.getString(R.string.pad_generic); return free
    }
    val connected get() = seats.count { it != null }
    fun pads(): List<InputDevice> = seats.filterNotNull().mapNotNull { InputDevice.getDevice(it) }

    override fun onInputDeviceAdded(id: Int) { InputDevice.getDevice(id)?.takeIf { isPad(it) }?.let { seat(id, it) } }
    override fun onInputDeviceChanged(id: Int) {}
    override fun onInputDeviceRemoved(id: Int) {
        val port = seats.indexOf(id); if (port < 0) return
        seats[port] = null; keyBits.remove(id); axisBits.remove(id)
        emu.padMasks[port].set(0); for (i in 0 until 4) emu.padSticks[port].set(i, 0)
        onDisconnect?.invoke(port, names[id] ?: ctx.getString(R.string.pad_generic))
    }

    // ---- input ----
    fun onKey(e: KeyEvent): Boolean {
        val d = e.device ?: return false
        val kb = d.keyboardType == InputDevice.KEYBOARD_TYPE_ALPHABETIC
        val pad = isPad(d)
        if (!pad && !kb) return false
        if (e.keyCode == KeyEvent.KEYCODE_BACK && !pad) return false
        if (pad && remapTarget != 0 && e.action == KeyEvent.ACTION_DOWN && (e.keyCode in KeyEvent.KEYCODE_BUTTON_A..KeyEvent.KEYCODE_BUTTON_MODE)) {
            val bit = remapTarget; remapTarget = 0
            bind(d, e.keyCode, bit); onRemapped?.invoke(d, e.keyCode, bit); return true
        }
        // Keyboard (and emulator host keys) drive port 0 with fixed bindings: arrows, Z/X = B/A, Enter/Shift = Start/Select.
        val b = if (pad) (binding(d, e.keyCode).takeIf { it != 0 } ?: if (e.keyCode == KeyEvent.KEYCODE_BACK) Pad.SELECT else 0) else when (e.keyCode) {
            KeyEvent.KEYCODE_DPAD_UP, KeyEvent.KEYCODE_W -> Pad.UP; KeyEvent.KEYCODE_DPAD_DOWN, KeyEvent.KEYCODE_S -> Pad.DOWN
            KeyEvent.KEYCODE_DPAD_LEFT -> Pad.LEFT; KeyEvent.KEYCODE_DPAD_RIGHT -> Pad.RIGHT
            KeyEvent.KEYCODE_Z -> Pad.B; KeyEvent.KEYCODE_X -> Pad.A; KeyEvent.KEYCODE_ENTER -> Pad.START; KeyEvent.KEYCODE_SHIFT_RIGHT -> Pad.SELECT
            else -> 0
        }
        if (b == 0) return false
        val port = if (pad) seat(e.deviceId, d) else 0
        if (port < 0) return false
        val cur = keyBits[e.deviceId] ?: 0
        keyBits[e.deviceId] = if (e.action == KeyEvent.ACTION_DOWN) cur or b else if (e.action == KeyEvent.ACTION_UP) cur and b.inv() else cur
        publish(e.deviceId, port)
        return true
    }

    /** Radial dead zone, rescaled so the edge of the zone is zero and full push is full. */
    private fun dead(x: Float, y: Float, dz: Float): Pair<Float, Float> {
        val m = hypot(x, y); if (m <= dz) return 0f to 0f
        val s = ((m - dz) / (1f - dz)).coerceAtMost(1f) / m
        return x * s to y * s
    }

    fun onMotion(e: MotionEvent): Boolean {
        if (e.source and InputDevice.SOURCE_JOYSTICK != InputDevice.SOURCE_JOYSTICK || e.action != MotionEvent.ACTION_MOVE) return false
        val d = e.device ?: return false
        val port = seat(e.deviceId, d); if (port < 0) return false
        val cfg = config(d)
        var m = 0
        val hx = e.getAxisValue(MotionEvent.AXIS_HAT_X); val hy = e.getAxisValue(MotionEvent.AXIS_HAT_Y)
        val (lx, ly) = dead(e.getAxisValue(MotionEvent.AXIS_X), e.getAxisValue(MotionEvent.AXIS_Y), cfg.deadZone)
        val (rx, ry) = dead(e.getAxisValue(MotionEvent.AXIS_Z), e.getAxisValue(MotionEvent.AXIS_RZ), cfg.deadZone)
        if (hx < -0.5f) m = m or Pad.LEFT else if (hx > 0.5f) m = m or Pad.RIGHT
        if (hy < -0.5f) m = m or Pad.UP else if (hy > 0.5f) m = m or Pad.DOWN
        val lt = max(e.getAxisValue(MotionEvent.AXIS_LTRIGGER), e.getAxisValue(MotionEvent.AXIS_BRAKE))
        val rt = max(e.getAxisValue(MotionEvent.AXIS_RTRIGGER), e.getAxisValue(MotionEvent.AXIS_GAS))
        if (lt > cfg.triggerPoint) m = m or Pad.L2
        if (rt > cfg.triggerPoint) m = m or Pad.R2
        // Without a hat the left stick also walks the D-pad (cores that have no analog input).
        if (hx == 0f && hy == 0f) {
            if (lx < -0.5f) m = m or Pad.LEFT else if (lx > 0.5f) m = m or Pad.RIGHT
            if (ly < -0.5f) m = m or Pad.UP else if (ly > 0.5f) m = m or Pad.DOWN
        }
        axisBits[e.deviceId] = m
        val s = emu.padSticks[port]
        s.set(0, (lx * 32767).toInt()); s.set(1, (ly * 32767).toInt()); s.set(2, (rx * 32767).toInt()); s.set(3, (ry * 32767).toInt())
        publish(e.deviceId, port)
        return true
    }

    private fun publish(dev: Int, port: Int) {
        emu.padMasks[port.coerceIn(0, 7)].set((keyBits[dev] ?: 0) or (axisBits[dev] ?: 0))
    }

    // ---- rumble ----
    private var phoneBuzzAt = 0L
    /** Cores ask in 0..65535 per motor; the pad's own settings scale and can switch it off. Runs on the emulation thread. */
    private fun rumble(port: Int, strong: Int, weak: Int) {
        val dev = seats.getOrNull(port)?.let { InputDevice.getDevice(it) }
        val level = max(strong, weak) / 65535f
        if (dev == null) { if (port == 0 && connected == 0) phoneBuzz(level); return }
        val cfg = config(dev); if (!cfg.rumble) return
        val amp = (level * cfg.strength * 255).toInt().coerceIn(0, 255)
        try {
            val vib: Vibrator = if (Build.VERSION.SDK_INT >= 31) dev.vibratorManager.defaultVibrator else @Suppress("DEPRECATION") dev.vibrator
            if (amp == 0 || !vib.hasVibrator()) { vib.cancel(); return }
            vib.vibrate(if (vib.hasAmplitudeControl()) VibrationEffect.createOneShot(2000, amp) else VibrationEffect.createOneShot(2000, VibrationEffect.DEFAULT_AMPLITUDE))
        } catch (_: Exception) { /* a pad that cannot rumble is not an error */ }
    }

    /** Playing by touch: a core's rumble tickles the phone instead. Rate limited so a continuous rumble does not queue. */
    private fun phoneBuzz(level: Float) {
        if (!phoneRumble) return
        val v = phoneVibrator() ?: return
        if (level <= 0f) { try { v.cancel() } catch (_: Exception) {}; return }
        val now = System.nanoTime(); if (now - phoneBuzzAt < 30_000_000) return; phoneBuzzAt = now
        val amp = (level * phoneStrength * 255).toInt().coerceIn(1, 255)
        try { v.vibrate(if (v.hasAmplitudeControl()) VibrationEffect.createOneShot(40, amp) else VibrationEffect.createOneShot(40, VibrationEffect.DEFAULT_AMPLITUDE)) } catch (_: Exception) {}
    }
    private fun phoneVibrator(): Vibrator? =
        if (Build.VERSION.SDK_INT >= 31) (ctx.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as VibratorManager).defaultVibrator
        else @Suppress("DEPRECATION") ctx.getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
    var phoneRumble: Boolean get() = prefs.getBoolean("phone.rumble", true); set(v) { prefs.edit().putBoolean("phone.rumble", v).apply() }
    var phoneStrength: Float get() = prefs.getFloat("phone.strength", 0.7f); set(v) { prefs.edit().putFloat("phone.strength", v).apply() }

    private fun stopVibration() {
        for (id in seats.filterNotNull()) try { InputDevice.getDevice(id)?.let { if (Build.VERSION.SDK_INT >= 31) it.vibratorManager.cancel() else @Suppress("DEPRECATION") it.vibrator.cancel() } } catch (_: Exception) {}
        try { phoneVibrator()?.cancel() } catch (_: Exception) {}
    }
}
