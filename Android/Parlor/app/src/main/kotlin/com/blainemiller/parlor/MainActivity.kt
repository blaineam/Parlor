// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor

import android.net.Uri
import android.opengl.GLSurfaceView
import android.os.Bundle
import android.provider.OpenableColumns
import android.util.Log
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.text.BasicText
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import java.io.File
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.hypot

class MainActivity : ComponentActivity() {
    private var emu: Emulator? = null
    private var controllers: Controllers? = null
    private var gl: GLSurfaceView? = null
    private var romName = "tobutobugirl.gb"
    private var error by mutableStateOf<String?>(null)
    private var started by mutableStateOf(false)
    private var hud by mutableStateOf("")

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        WindowCompat.setDecorFitsSystemWindows(window, false)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        startGame(assets.open("homebrew/tobutobugirl.gb").readBytes(), "tobutobugirl.gb")
        val skin = Skin.parse(assets.open("skins/slate-gb.json").bufferedReader().readText())
        setContent { ParlorUi(skin) }
    }

    private fun startGame(rom: ByteArray, name: String) {
        emu?.stop()
        val e = Emulator(File(applicationInfo.nativeLibraryDir, "libmgba_libretro.so").absolutePath,
            File(filesDir, "system").also { it.mkdirs() }, File(filesDir, "saves").also { it.mkdirs() })
        error = e.start(name, rom)
        if (error != null) Log.e("Parlor", error!!)
        emu = e; controllers = Controllers(e); romName = name; started = error == null
    }

    private val openRom = registerForActivityResult(ActivityResultContracts.OpenDocument()) { uri: Uri? ->
        // Storage Access Framework: no storage permission; the user hands us exactly one file.
        uri ?: return@registerForActivityResult
        val name = contentResolver.query(uri, null, null, null, null)?.use { c -> if (c.moveToFirst()) c.getString(c.getColumnIndexOrThrow(OpenableColumns.DISPLAY_NAME)) else null } ?: "game.gb"
        startGame(contentResolver.openInputStream(uri)!!.use { it.readBytes() }, name)
    }

    override fun dispatchKeyEvent(e: KeyEvent): Boolean {
        val em = emu
        if (em != null && e.action == KeyEvent.ACTION_DOWN && e.repeatCount == 0) when (e.keyCode) {
            KeyEvent.KEYCODE_F5 -> { em.quickSave(); return true }
            KeyEvent.KEYCODE_F7 -> { em.quickLoad(); return true }
        }
        if (e.keyCode == KeyEvent.KEYCODE_TAB) { em?.fastForward = e.action == KeyEvent.ACTION_DOWN; return true }
        if (controllers?.onKey(e) == true) return true
        return super.dispatchKeyEvent(e)
    }

    override fun dispatchGenericMotionEvent(e: MotionEvent): Boolean = controllers?.onMotion(e) == true || super.dispatchGenericMotionEvent(e)

    override fun onPause() { super.onPause(); gl?.onPause(); emu?.let { it.paused = true; it.autosave() } }
    override fun onResume() { super.onResume(); gl?.onResume(); emu?.paused = false }
    override fun onDestroy() { emu?.stop(); super.onDestroy() }

    @Composable
    private fun ParlorUi(skin: Skin) {
        val cfg = LocalConfiguration.current
        val landscape = cfg.screenWidthDp > cfg.screenHeightDp
        val layout = remember(landscape) { skin.layout(landscape) }
        val density = LocalDensity.current
        val pressed = remember { mutableStateMapOf<String, Boolean>() }
        LaunchedEffect(started) {
            while (true) {
                val e = emu; val r = gameRenderer
                if (e != null && r != null) hud = "frames ${e.framesRun}  shown ${r.presented}  underruns ${e.underruns}  pads ${controllers?.connected ?: 0}"
                kotlinx.coroutines.delay(500)
            }
        }
        Box(Modifier.fillMaxSize().background(Color(layout.bg)).windowInsetsPadding(WindowInsets.safeDrawing)) {
            BoxWithConstraints(Modifier.fillMaxSize()) {
                val cw = with(density) { maxWidth.toPx() }; val ch = with(density) { maxHeight.toPx() }
                val geo = remember(layout, cw, ch) { SkinGeometry(layout, cw, ch) }
                val sr = geo.screen()
                if (started) {
                    // The core's own aspect wins inside the skin's screen frame (letterboxed, centred).
                    val a = emu!!.aspect
                    val fw = minOf(sr.w, sr.h * a); val fh = fw / a
                    AndroidView(
                        factory = { ctx ->
                            GLSurfaceView(ctx).apply {
                                setEGLContextClientVersion(3); preserveEGLContextOnPause = true
                                val r = GameRenderer(emu!!); gameRenderer = r; setRenderer(r); renderMode = GLSurfaceView.RENDERMODE_CONTINUOUSLY
                                gl = this
                            }
                        },
                        modifier = Modifier
                            .offset(with(density) { (sr.x + (sr.w - fw) / 2).toDp() }, with(density) { (sr.y + (sr.h - fh) / 2).toDp() })
                            .size(with(density) { fw.toDp() }, with(density) { fh.toDp() }),
                    )
                }
                TouchOverlay(geo, layout, pressed)
                Column(Modifier.align(Alignment.TopEnd).padding(4.dp)) {
                    if (hud.isNotEmpty()) Text(hud, color = Color(0xFF9A8FC8), fontSize = 10.sp)
                    error?.let { Text(it, color = Color(0xFFFF5D6C), fontSize = 12.sp) }
                }
                Row(Modifier.align(Alignment.TopStart).padding(4.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    for ((t, f) in listOf<Pair<String, () -> Unit>>(
                        "Open" to { openRom.launch(arrayOf("*/*")) }, "Save" to { emu?.quickSave() }, "Load" to { emu?.quickLoad() }, "Reset" to { emu?.reset() })) {
                        Box(Modifier.clip(androidx.compose.foundation.shape.RoundedCornerShape(10.dp)).background(Color(0x552B2F3A))
                            .pointerInput(t) { awaitPointerEventScope { while (true) { val ev = awaitPointerEvent(); if (ev.changes.any { it.pressed.not() && it.previousPressed }) f() } } }
                            .padding(horizontal = 10.dp, vertical = 5.dp)) { Text(t, color = Color(0xFFFFF3EA), fontSize = 11.sp) }
                    }
                }
            }
        }
    }

    private var gameRenderer: GameRenderer? = null

    @Composable
    private fun TouchOverlay(geo: SkinGeometry, layout: SLayout, pressed: MutableMap<String, Boolean>) {
        val density = LocalDensity.current
        val ext = with(density) { 10.dp.toPx() }
        Canvas(
            Modifier.fillMaxSize().pointerInput(geo) {
                awaitPointerEventScope {
                    while (true) {
                        val ev = awaitPointerEvent(PointerEventPass.Initial)
                        var mask = 0
                        val hit = HashSet<String>()
                        for (p in ev.changes) {
                            if (!p.pressed) continue
                            // Each finger picks the control whose centre is nearest among those whose (extended) rect contains it.
                            var best: SControl? = null; var bd = Float.MAX_VALUE
                            for (c in layout.controls) {
                                val r = geo.control(c)
                                if (p.position.x in (r.x - ext)..(r.x + r.w + ext) && p.position.y in (r.y - ext)..(r.y + r.h + ext)) {
                                    val d = hypot(p.position.x - (r.x + r.w / 2), p.position.y - (r.y + r.h / 2))
                                    if (d < bd) { bd = d; best = c }
                                }
                            }
                            val c = best ?: continue
                            val r = geo.control(c)
                            if (c.kind == "dpad") {
                                val dx = p.position.x - (r.x + r.w / 2); val dy = p.position.y - (r.y + r.h / 2)
                                if (hypot(dx, dy) > r.w * 0.12f) {
                                    val ang = Math.toDegrees(atan2(dy.toDouble(), dx.toDouble()))
                                    if (abs(ang) < 67.5) mask = mask or Pad.RIGHT
                                    if (abs(ang) > 112.5) mask = mask or Pad.LEFT
                                    if (ang in 22.5..157.5) mask = mask or Pad.DOWN
                                    if (ang in -157.5..-22.5) mask = mask or Pad.UP
                                    hit += c.id
                                }
                            } else { for (i in c.inputs) mask = mask or Pad.byName(i); hit += c.id }
                        }
                        for (c in layout.controls) pressed[c.id] = c.id in hit
                        emu?.touchMask?.set(mask)
                    }
                }
            },
        ) {
            for (c in layout.controls) {
                val r = geo.control(c); val down = pressed[c.id] == true
                val fill = Color(if (down) c.pressed else c.fill).let { if (down) it.copy(alpha = 0.85f) else it }
                val tl = Offset(r.x, r.y); val sz = Size(r.w, r.h)
                when (c.shape) {
                    "circle" -> { drawCircle(fill, r.w / 2, Offset(r.x + r.w / 2, r.y + r.h / 2)); drawCircle(Color(c.stroke), r.w / 2, Offset(r.x + r.w / 2, r.y + r.h / 2), style = Stroke(2f)) }
                    else -> { val cr = CornerRadius(if (c.shape == "capsule") r.h / 2 else r.h / 4); drawRoundRect(fill, tl, sz, cr); drawRoundRect(Color(c.stroke), tl, sz, cr, style = Stroke(2f)) }
                }
                if (c.kind == "dpad") {
                    val t = r.w / 3; val col = Color(0x55FFFFFF)
                    drawRoundRect(col, Offset(r.x + t, r.y + r.h * 0.12f), Size(t, r.h * 0.76f), CornerRadius(8f))
                    drawRoundRect(col, Offset(r.x + r.w * 0.12f, r.y + t), Size(r.w * 0.76f, t), CornerRadius(8f))
                }
                if (c.label.isNotEmpty()) drawContext.canvas.nativeCanvas.drawText(c.label, r.x + r.w / 2, r.y + r.h / 2 + r.h * 0.12f,
                    android.graphics.Paint().apply { color = c.text.toInt(); textSize = r.h * (if (c.label.length > 1) 0.34f else 0.42f); textAlign = android.graphics.Paint.Align.CENTER; isAntiAlias = true; isFakeBoldText = true })
            }
        }
    }
}
