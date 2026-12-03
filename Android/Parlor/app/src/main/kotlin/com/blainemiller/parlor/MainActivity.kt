// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor

import android.annotation.SuppressLint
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
import com.blainemiller.parlor.library.*
import androidx.activity.compose.BackHandler
import java.io.File
import kotlin.concurrent.thread
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.hypot

class MainActivity : ComponentActivity() {
    private var emu: Emulator? = null
    private var controllers: Controllers? = null
    private var gl: GLSurfaceView? = null
    private var romName = ""
    private var error by mutableStateOf<String?>(null)
    private var started by mutableStateOf(false)
    private var hud by mutableStateOf("")
    private var padsConnected by mutableIntStateOf(0)
    private val onQuest by lazy { Quest.isQuest(this) }
    private enum class Screen { Library, Play, About, Credits }
    private var screen by mutableStateOf(Screen.Library)
    private val libState = LibraryState()
    private lateinit var store: LibraryStore
    private var importer: Importer? = null
    private var current: Game? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        WindowCompat.setDecorFitsSystemWindows(window, false)
        Systems.load(this)
        store = LibraryStore(this)
        libState.coreIds = Systems.list.filter { it.corePath(this) != null }.map { it.id }.toSet()
        libState.games = store.all()
        thread { store.seedStarter(); runOnUiThread { libState.games = store.all() } }
        val skin = Skin.parse(assets.open("skins/slate-gb.json").bufferedReader().readText())
        setContent { Root(skin) }
    }

    private fun startGame(g: Game) {
        val sys = Systems.byId(g.systemId)
        val core = sys?.corePath(this)
        if (core == null) { libState.message = "${sys?.name ?: "This system"} is not playable in this beta build yet."; return }
        libState.message = null
        emu?.stop()
        val e = Emulator(core, File(filesDir, "system").also { it.mkdirs() }, File(filesDir, "saves").also { it.mkdirs() })
        val path = store.path(g)
        val disc = g.discs.size > 1 || path.extension.lowercase() in setOf("cue", "m3u", "chd", "iso", "img", "pbp")
        error = if (disc) e.start(path.absolutePath, null, g.id) else e.start(path.name, path.readBytes(), g.id)
        if (error != null) Log.e("Parlor", error!!)
        emu = e; controllers = Controllers(e); romName = g.title; current = g; started = error == null
        store.touch(g.id); libState.games = store.all()
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        screen = Screen.Play
    }

    private fun leaveGame() {
        emu?.let { it.paused = true; it.autosave(); it.stop() }
        emu = null; controllers = null; started = false; gl = null; gameRenderer = null
        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        libState.games = store.all(); screen = Screen.Library
    }

    private fun runImport(make: (Importer) -> List<Source>) {
        if (libState.busy != null) return
        val imp = Importer(this, store).also { importer = it }
        libState.busy = "Looking for games"; libState.message = null
        thread {
            val rep = try { imp.run(make(imp)) { m -> runOnUiThread { libState.busy = m } } } catch (e: Exception) { ImportReport(emptyList(), emptyList(), listOf("Import" to (e.message ?: "failed"))) }
            runOnUiThread { libState.busy = null; libState.report = rep; libState.games = store.all() }
        }
    }

    // Storage Access Framework: no storage permission; the user hands us exactly what they pick.
    private val pickFiles = registerForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { uris: List<Uri> ->
        if (uris.isNotEmpty()) runImport { it.sourcesOfFiles(uris) }
    }
    private val pickFolder = registerForActivityResult(ActivityResultContracts.OpenDocumentTree()) { uri: Uri? ->
        if (uri != null) runImport { it.sourcesOfTree(uri) }
    }

    @Composable
    private fun Root(skin: Skin) {
        BackHandler(screen != Screen.Library) {
            when (screen) { Screen.Play -> leaveGame(); Screen.Credits -> screen = Screen.About; else -> screen = Screen.Library }
        }
        when (screen) {
            Screen.Library -> LibraryScreen(libState, ::startGame, { pickFiles.launch(arrayOf("*/*")) }, { pickFolder.launch(null) },
                { g -> store.remove(g.id); libState.games = store.all() }, { screen = Screen.About }, { importer?.cancelled = true })
            Screen.About -> AboutScreen(BuildConfig.VERSION_NAME, { screen = Screen.Credits }, { screen = Screen.Library })
            Screen.Credits -> CreditsScreen(remember { assets.open("credits.txt").bufferedReader().readText() }, { screen = Screen.About })
            Screen.Play -> ParlorUi(skin)
        }
    }

    @SuppressLint("RestrictedApi")   // lint false positive: ComponentActivity.dispatchKeyEvent is the public Activity override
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
                    padsConnected = controllers?.connected ?: 0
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
                // Quest: the pointer ray is a single "finger", so the touch skin only helps until a pad or controller shows up.
                if (!(onQuest && padsConnected > 0)) TouchOverlay(geo, layout, pressed)
                Column(Modifier.align(Alignment.TopEnd).padding(4.dp)) {
                    if (hud.isNotEmpty()) Text(hud, color = Color(0xFF9A8FC8), fontSize = (if (onQuest) 14 else 10).sp)
                    error?.let { Text(it, color = Color(0xFFFF5D6C), fontSize = 12.sp) }
                }
                Row(Modifier.align(Alignment.TopStart).padding(4.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    for ((t, f) in listOf<Pair<String, () -> Unit>>(
                        "Library" to { leaveGame() }, "Save" to { emu?.quickSave() }, "Load" to { emu?.quickLoad() }, "Reset" to { emu?.reset() })) {
                        Box(Modifier.clip(androidx.compose.foundation.shape.RoundedCornerShape(10.dp)).background(Color(0x552B2F3A))
                            .pointerInput(t) { awaitPointerEventScope { while (true) { val ev = awaitPointerEvent(); if (ev.changes.any { it.pressed.not() && it.previousPressed }) f() } } }
                            .padding(horizontal = if (onQuest) 16.dp else 10.dp, vertical = if (onQuest) 10.dp else 5.dp)) { Text(t, color = Color(0xFFFFF3EA), fontSize = (if (onQuest) 16 else 11).sp) }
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
