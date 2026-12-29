// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.flash

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.Gravity
import android.view.InputDevice
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.webkit.JavascriptInterface
import android.webkit.PermissionRequest
import android.webkit.RenderProcessGoneDetail
import android.webkit.ValueCallback
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebStorage
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import androidx.activity.OnBackPressedCallback
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import com.blainemiller.parlor.Controllers
import com.blainemiller.parlor.Pad
import com.blainemiller.parlor.R
import org.json.JSONObject
import java.io.ByteArrayInputStream
import java.io.File
import java.io.FileInputStream
import java.util.concurrent.Executors
import kotlin.math.hypot

/**
 * Plays one `.swf` with Ruffle (the pinned web build, MIT OR Apache-2.0) inside a sealed web view (docs/FLASH-ANDROID.md).
 *
 * The room is sealed in layers: this activity runs in its own process (`:flash`, its own web view data folder); the web view loads
 * one internal https origin whose every request is answered here from the app's assets and the one movie ([FlashAssets.route]),
 * everything else is refused; network loads are blocked; the page carries a CSP that connects nowhere; file and content access,
 * permissions, new windows and every navigation are refused; Ruffle itself is told `allowNetworking: none`. The one bridge object
 * takes plain strings, accepts four message types and writes only the game's own save file.
 */
class FlashActivity : Activity() {
    private lateinit var web: WebView
    private lateinit var root: FrameLayout
    private lateinit var touchLayer: FrameLayout
    private lateinit var menu: LinearLayout
    private lateinit var menuButton: TextView
    private lateinit var gameId: String
    private lateinit var movie: File
    private val ui = Handler(Looper.getMainLooper())
    private val disk = Executors.newSingleThreadExecutor()
    private val prefs by lazy { getSharedPreferences("flash", MODE_PRIVATE) }
    private var started = false
    private var ready = false
    private var menuOpen = false
    private var muted = false
    private var scale = 0                    // index into SCALES
    private var touchControls = true
    private var errorShown = false

    // Pad state
    private var keyMask = 0               // buttons and D-pad keys
    private var axisMask = 0              // hat and triggers
    private val padMask get() = keyMask or axisMask
    private var lx = 0.0; private var ly = 0.0; private var rx = 0.0; private var ry = 0.0
    private var pointerMode = false
    private var px = 0.5; private var py = 0.5
    private val heldKeys = HashSet<String>()
    private var padClick = false
    private var tickAt = 0L
    private var tickRunning = false
    private var pointerShown: Boolean? = null    // what the page was last told, so it is told only when it changes
    private val gate = SaveGate()                // reports are ignored while the saves are being erased
    private var resetNext = false                // the next movie starts from empty storage (after Erase saves)
    private var relaunch: Intent? = null         // a different movie asked for while this one was open
    private val tick = object : Runnable {
        override fun run() {
            val out = FlashInputMap.map(padMask, lx, ly, rx, ry, pointerMode)
            // The time since the last tick, however many axis events arrived in between, so the pointer's speed does not depend on the event rate.
            val now = SystemClock.uptimeMillis(); val dt = ((now - tickAt).coerceIn(1, 100)) / 1000.0; tickAt = now
            if (out.pointerX != 0.0 || out.pointerY != 0.0) {
                val p = FlashInputMap.advance(px, py, out.pointerX, out.pointerY, dt); px = p.first; py = p.second
                js("parlorPlayer.pointerMove(%.4f,%.4f,true)".format(java.util.Locale.ROOT, px, py))
            }
            if (FlashInputMap.active(padMask, lx, ly, rx, ry)) ui.postDelayed(this, 16) else tickRunning = false
        }
    }

    @SuppressLint("SetJavaScriptEnabled", "ClickableViewAccessibility")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val path = intent.getStringExtra(EXTRA_PATH).orEmpty()
        gameId = intent.getStringExtra(EXTRA_GAME_ID).orEmpty()
        movie = File(path)
        // The movie must be a Flash movie inside the app's own games folder; anything else never reaches the web view.
        val head = runCatching { FileInputStream(movie).use { s -> ByteArray(16).let { it.copyOf(maxOf(s.read(it), 0)) } } }.getOrDefault(ByteArray(0))
        if (gameId.isEmpty() || !FlashAssets.isInside(File(filesDir, "games"), movie) || !FlashSwf.isMovie(head)) { finish(); return }
        if (Build.VERSION.SDK_INT >= 28) try { WebView.setDataDirectorySuffix("flash") } catch (_: Exception) { /* already set in this process */ }
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        if (Build.VERSION.SDK_INT >= 28) window.attributes = window.attributes.also { it.layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES }
        WindowCompat.setDecorFitsSystemWindows(window, false)
        muted = prefs.getBoolean("muted", false)
        scale = prefs.getInt("scale", 0).coerceIn(0, SCALES.size - 1)
        touchControls = prefs.getBoolean("touch", !hasPad())

        root = FrameLayout(this).apply { setBackgroundColor(Color.BLACK) }
        web = WebView(this).apply { setBackgroundColor(Color.BLACK) }
        root.addView(web, ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
        configure(web)
        touchLayer = buildTouchLayer()
        root.addView(touchLayer, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
        menuButton = label(getString(R.string.menu)).apply { setOnClickListener { openMenu() }; contentDescription = getString(R.string.menu) }
        root.addView(menuButton, FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.TOP or Gravity.END).apply { setMargins(dp(8), dp(8), dp(8), 0) })
        menu = buildMenu()
        root.addView(menu, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
        menu.visibility = View.GONE
        setContentView(root)
        hideBars()
        touchLayer.visibility = if (touchControls) View.VISIBLE else View.GONE

        onBackInvokedDispatcherCompat()
        // A clean slate: the web view's storage is shared by everything run in this process, so it is emptied before and after every game.
        WebStorage.getInstance().deleteAllData()
        web.loadUrl(FlashAssets.PAGE_URL)
    }

    // ---- the sealed web view ----

    @SuppressLint("SetJavaScriptEnabled")
    private fun configure(w: WebView) {
        val s = w.settings
        s.javaScriptEnabled = true            // Ruffle is a script and a WebAssembly module
        s.domStorageEnabled = true            // Ruffle keeps shared objects in localStorage; the app copies them out and clears the store
        s.allowFileAccess = false
        s.allowContentAccess = false
        @Suppress("DEPRECATION") run {
            s.allowFileAccessFromFileURLs = false
            s.allowUniversalAccessFromFileURLs = false
            s.databaseEnabled = false
            s.setGeolocationEnabled(false)
        }
        s.blockNetworkLoads = true
        s.mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
        s.setSupportMultipleWindows(false)
        s.javaScriptCanOpenWindowsAutomatically = false
        s.mediaPlaybackRequiresUserGesture = false
        s.cacheMode = WebSettings.LOAD_NO_CACHE
        s.setSupportZoom(false)
        s.builtInZoomControls = false
        w.isVerticalScrollBarEnabled = false; w.isHorizontalScrollBarEnabled = false
        w.overScrollMode = View.OVER_SCROLL_NEVER
        w.isLongClickable = false; w.setOnLongClickListener { true }
        w.isHapticFeedbackEnabled = false
        w.addJavascriptInterface(Bridge(), "ParlorFlash")
        w.webViewClient = object : WebViewClient() {
            override fun onPageFinished(view: WebView, url: String?) { if (url == "about:blank") blankLoaded?.invoke() }
            override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse = answer(request)
            // The page never navigates: a movie that tries (getURL, a link, a redirect) goes nowhere. It may load itself again, which is how it tries another way to draw.
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean = request.url.toString() != FlashAssets.PAGE_URL
            override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean { fail(getString(R.string.flash_stopped)); return true }
        }
        w.webChromeClient = object : WebChromeClient() {
            override fun onPermissionRequest(request: PermissionRequest) { request.deny() }
            override fun onCreateWindow(view: WebView, isDialog: Boolean, isUserGesture: Boolean, resultMsg: android.os.Message?): Boolean = false
            override fun onShowFileChooser(webView: WebView, filePathCallback: ValueCallback<Array<android.net.Uri>>, fileChooserParams: WebChromeClient.FileChooserParams): Boolean { filePathCallback.onReceiveValue(null); return true }
        }
    }

    private fun refusal(): WebResourceResponse =
        WebResourceResponse("text/plain", "utf-8", 403, "Forbidden", mapOf("Cache-Control" to "no-store"), ByteArrayInputStream(ByteArray(0)))

    private fun answer(r: WebResourceRequest): WebResourceResponse {
        val u = r.url
        val route = FlashAssets.route(r.method, u.scheme, u.host, u.port, u.encodedPath)
        val headers = mutableMapOf("Cache-Control" to "no-store", "X-Content-Type-Options" to "nosniff")
        return try {
            when (route) {
                FlashAssets.Route.Denied -> refusal()
                FlashAssets.Route.Page -> {
                    headers["Content-Security-Policy"] = FlashAssets.contentSecurityPolicy()
                    WebResourceResponse("text/html", "utf-8", 200, "OK", headers, assets.open(FlashAssets.ASSET_PAGE))
                }
                is FlashAssets.Route.Runtime -> WebResourceResponse(FlashAssets.mime(route.name), "utf-8", 200, "OK", headers, assets.open(FlashAssets.assetOf(route.name)))
                FlashAssets.Route.Movie -> WebResourceResponse(FlashAssets.mime("movie.swf"), null, 200, "OK", headers, FileInputStream(movie))
            }
        } catch (_: Exception) { refusal() }
    }

    // ---- the one bridge ----

    /** Plain strings in, four message types out of the page; nothing it says can reach anything but this activity and the game's save file. */
    private inner class Bridge {
        @JavascriptInterface fun post(json: String?) {
            if (!FlashSaves.messageFits(json)) return   // the saves inside are held to FlashSaves.MAX_BYTES by FlashSaves.validate
            val o = try { JSONObject(json) } catch (_: Exception) { return }
            when (o.optString("type")) {
                "page" -> { gate.pageSpoke(); ui.post { startMovie() } }
                "ready" -> ui.post { ready = true }
                "error" -> { val m = o.optString("message").take(300); ui.post { fail(m) } }
                "saves" -> if (gate.accepting) { val e = o.optString("entries"); io { FlashSaves.write(filesDir, gameId, e) } }
                // Screenshots and recordings are not offered on Android; the page's other messages are ignored.
            }
        }
    }

    private fun startMovie() {
        if (started) return
        started = true
        val reset = resetNext; resetNext = false
        // Read on the save executor, so it runs after any delete or write queued before it.
        io {
            val config = JSONObject()
                .put("saves", FlashSaves.read(filesDir, gameId))
                .put("reset", reset)   // the page empties its storage first, whatever an earlier page left behind
                .put("muted", muted).put("forceCanvas", false)
                .put("settings", JSONObject().put("scale", SCALES[scale]).put("network", false).put("quality", "high"))
            ui.post { js("parlorPlayer.load($config)") }
        }
    }

    /** Queues work on the save executor; after the activity is gone it is dropped, not thrown. */
    private fun io(r: () -> Unit) { try { disk.execute { r() } } catch (_: java.util.concurrent.RejectedExecutionException) { /* closing */ } }

    private fun js(script: String) { if (::web.isInitialized) web.evaluateJavascript(script, null) }

    private fun fail(message: String) {
        if (errorShown) return
        errorShown = true
        menuOpen = true; menu.removeAllViews()
        menu.addView(title(getString(R.string.flash_error, message.ifBlank { getString(R.string.flash_stopped) })))
        menu.addView(item(getString(R.string.flash_quit)) { finish() })
        menu.visibility = View.VISIBLE
    }

    // ---- menu ----

    private fun openMenu() {
        if (errorShown) return
        menuOpen = true; releaseAll(); js("parlorPlayer.pause()")
        rebuildMenu(); menu.visibility = View.VISIBLE; menu.getChildAt(1)?.requestFocus()
    }
    private fun closeMenu() { menuOpen = false; menu.visibility = View.GONE; js("parlorPlayer.resume()") }

    private fun buildMenu() = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER
        setBackgroundColor(Color.argb(224, 16, 14, 38)); isClickable = true
    }

    private fun rebuildMenu() {
        menu.removeAllViews()
        menu.addView(title(intent.getStringExtra(EXTRA_TITLE).orEmpty()))
        menu.addView(item(getString(R.string.resume)) { closeMenu() })
        menu.addView(item(getString(R.string.flash_restart)) { closeMenu(); js("parlorPlayer.restart()") })
        menu.addView(item(opt(R.string.flash_touch_controls, onOff(touchControls))) { setTouch(!touchControls); rebuildMenu() })
        menu.addView(item(opt(R.string.flash_sound, onOff(!muted))) { muted = !muted; prefs.edit().putBoolean("muted", muted).apply(); js("parlorPlayer.setMuted($muted)"); rebuildMenu() })
        menu.addView(item(opt(R.string.flash_scale, getString(SCALE_NAMES[scale]))) { scale = (scale + 1) % SCALES.size; prefs.edit().putInt("scale", scale).apply(); js("parlorPlayer.setScale('${SCALES[scale]}')"); rebuildMenu() })
        menu.addView(item(getString(R.string.flash_erase_saves)) { eraseSaves() })
        menu.addView(item(getString(R.string.flash_quit)) { js("parlorPlayer.flush()"); finish() })
        (menu.getChildAt(1) as? View)?.requestFocus()
    }

    private fun onOff(on: Boolean) = getString(if (on) R.string.flash_on else R.string.flash_off)
    private fun opt(name: Int, value: String) = getString(R.string.flash_option_fmt, getString(name), value)

    private fun setTouch(on: Boolean) { touchControls = on; prefs.edit().putBoolean("touch", on).apply(); touchLayer.visibility = if (on) View.VISIBLE else View.GONE }

    /** Deletes this game's saved data and starts the movie again with none. */
    private fun eraseSaves() {
        // The old page's pagehide / visibilitychange flush would write its data back after the delete, so reports are ignored until the
        // new page speaks. The page is left for about:blank first (its storage is then idle and cleared), the delete is queued on the
        // save executor ahead of the new movie's read, and the new page empties its storage again before loading anything.
        gate.beginErase(); resetNext = true
        started = false; ready = false; menuOpen = false; menu.visibility = View.GONE
        releaseAll()
        var done = false
        val next = Runnable {
            if (done) return@Runnable
            done = true; blankLoaded = null
            WebStorage.getInstance().deleteAllData()
            io { FlashSaves.delete(filesDir, gameId) }
            web.loadUrl(FlashAssets.PAGE_URL)
        }
        blankLoaded = { ui.post(next) }
        ui.postDelayed(next, 3000)   // if the blank page never reports, go on anyway
        web.loadUrl("about:blank")
    }
    private var blankLoaded: (() -> Unit)? = null

    // ---- views ----

    private fun dp(v: Int) = (v * resources.displayMetrics.density).toInt()

    private fun pill(color: Int) = GradientDrawable().apply { cornerRadius = dp(14).toFloat(); setColor(color); setStroke(dp(1), Color.argb(90, 255, 255, 255)) }

    private fun label(text: String) = TextView(this).apply {
        this.text = text; setTextColor(Color.WHITE); textSize = 14f; gravity = Gravity.CENTER
        setPadding(dp(12), dp(8), dp(12), dp(8)); background = pill(Color.argb(150, 24, 22, 60))
    }

    private fun title(text: String) = TextView(this).apply {
        this.text = text; setTextColor(Color.WHITE); textSize = 18f; gravity = Gravity.CENTER; setPadding(dp(24), dp(8), dp(24), dp(16))
    }

    private fun item(text: String, click: () -> Unit) = label(text).apply {
        textSize = 16f; isFocusable = true; isClickable = true; setOnClickListener { click() }
        layoutParams = LinearLayout.LayoutParams(dp(280), ViewGroup.LayoutParams.WRAP_CONTENT).apply { setMargins(0, dp(4), 0, dp(4)) }
        setOnFocusChangeListener { v, f -> v.background = pill(if (f) Color.argb(220, 110, 90, 230) else Color.argb(150, 24, 22, 60)) }
    }

    /** A key on the touch layer: down on touch, up on lift. Several can be held at once (separate views get separate fingers). */
    @SuppressLint("ClickableViewAccessibility")
    private fun keyButton(text: String, code: String, w: Int = 56) = label(text).apply {
        textSize = 15f; contentDescription = text
        minWidth = dp(w); minHeight = dp(w); setPadding(dp(4), dp(4), dp(4), dp(4))
        setOnTouchListener { v, e ->
            when (e.actionMasked) {
                MotionEvent.ACTION_DOWN -> { v.background = pill(Color.argb(210, 110, 90, 230)); sendKey(code, true) }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> { v.background = pill(Color.argb(150, 24, 22, 60)); sendKey(code, false) }
            }
            true
        }
    }

    @SuppressLint("ClickableViewAccessibility")
    private fun buildTouchLayer(): FrameLayout {
        val layer = FrameLayout(this)
        fun place(v: View, gravity: Int, l: Int, t: Int, r: Int, b: Int) =
            layer.addView(v, FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, gravity).apply { setMargins(dp(l), dp(t), dp(r), dp(b)) })
        // D-pad on the left (arrows), the four action keys on the right, Esc and Enter at the bottom centre.
        val pad = FrameLayout(this)
        fun at(v: View, x: Int, y: Int) = pad.addView(v, FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { setMargins(dp(x), dp(y), 0, 0) })
        at(keyButton("▲", "ArrowUp", 52), 58, 0); at(keyButton("◀", "ArrowLeft", 52), 0, 58)
        at(keyButton("▶", "ArrowRight", 52), 116, 58); at(keyButton("▼", "ArrowDown", 52), 58, 116)
        layer.addView(pad, FrameLayout.LayoutParams(dp(176), dp(176), Gravity.BOTTOM or Gravity.START).apply { setMargins(dp(16), 0, 0, dp(16)) })
        val keys = FrameLayout(this)
        fun atk(v: View, x: Int, y: Int) = keys.addView(v, FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { setMargins(dp(x), dp(y), 0, 0) })
        atk(keyButton("Z", "KeyZ"), 0, 62); atk(keyButton("X", "KeyX"), 62, 0); atk(keyButton("C", "KeyC"), 124, 62)
        atk(keyButton("Space", "Space", 70), 40, 124)
        layer.addView(keys, FrameLayout.LayoutParams(dp(190), dp(190), Gravity.BOTTOM or Gravity.END).apply { setMargins(0, 0, dp(16), dp(16)) })
        val mid = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
        mid.addView(keyButton("Esc", "Escape", 48)); mid.addView(keyButton("Enter", "Enter", 48))
        place(mid, Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL, 0, 0, 0, 12)
        return layer
    }

    // ---- keys and pointer ----

    private fun sendKey(code: String, down: Boolean) {
        if (menuOpen) return
        if (down) heldKeys += code else heldKeys -= code
        js("parlorPlayer.key('$code',$down)")
    }

    private fun releaseAll() {
        keyMask = 0; axisMask = 0; lx = 0.0; ly = 0.0; rx = 0.0; ry = 0.0; padClick = false
        js("parlorPlayer.releaseKeys()"); js("parlorPlayer.pointerButton(false)"); heldKeys.clear(); padKeys.clear(); pointerShown = null
    }

    /** Applies the pad state: key presses that changed, the pointer and the click. */
    private fun applyPad() {
        val out = FlashInputMap.map(padMask, lx, ly, rx, ry, pointerMode)
        // Keys held by touch buttons are not pad keys; only pad-owned codes are diffed here.
        for (k in padKeys - out.keys) { padKeys.remove(k); js("parlorPlayer.key('$k',false)") }
        for (k in out.keys - padKeys) { padKeys.add(k); js("parlorPlayer.key('$k',true)") }
        if (out.click != padClick) { padClick = out.click; js("parlorPlayer.pointerMove(%.4f,%.4f,true)".format(java.util.Locale.ROOT, px, py)); js("parlorPlayer.pointerButton(${out.click})") }
        val show = pointerMode || hypot(rx, ry) > FlashInputMap.DEADZONE || padClick
        if (pointerShown != show) { pointerShown = show; js("parlorPlayer.showPointer($show)") }
        // The loop is started once and keeps its own clock; an axis event must not restart it (that would reset the elapsed time).
        if (!tickRunning && FlashInputMap.active(padMask, lx, ly, rx, ry)) { tickRunning = true; tickAt = SystemClock.uptimeMillis(); ui.post(tick) }
    }
    private val padKeys = HashSet<String>()

    private fun hasPad() = InputDevice.getDeviceIds().any { Controllers.isPad(InputDevice.getDevice(it)) }

    override fun dispatchKeyEvent(e: KeyEvent): Boolean {
        val d = e.device
        if (e.keyCode == KeyEvent.KEYCODE_BUTTON_MODE && e.action == KeyEvent.ACTION_DOWN && e.repeatCount == 0) { if (menuOpen) closeMenu() else openMenu(); return true }
        if (!menuOpen && Controllers.isPad(d)) {
            val bit = Controllers.defaultBit(e.keyCode)
            if (bit != 0) {
                if (e.action == KeyEvent.ACTION_DOWN) {
                    if (e.repeatCount == 0 && bit == Pad.L) { pointerMode = !pointerMode }
                    keyMask = keyMask or bit
                } else if (e.action == KeyEvent.ACTION_UP) keyMask = keyMask and bit.inv()
                applyPad(); return true
            }
        }
        return super.dispatchKeyEvent(e)   // a hardware keyboard goes to the movie natively
    }

    override fun dispatchGenericMotionEvent(e: MotionEvent): Boolean {
        if (!menuOpen && e.source and InputDevice.SOURCE_JOYSTICK == InputDevice.SOURCE_JOYSTICK && e.action == MotionEvent.ACTION_MOVE) {
            lx = e.getAxisValue(MotionEvent.AXIS_X).toDouble(); ly = e.getAxisValue(MotionEvent.AXIS_Y).toDouble()
            rx = e.getAxisValue(MotionEvent.AXIS_Z).toDouble(); ry = e.getAxisValue(MotionEvent.AXIS_RZ).toDouble()
            val hx = e.getAxisValue(MotionEvent.AXIS_HAT_X); val hy = e.getAxisValue(MotionEvent.AXIS_HAT_Y)
            var m = 0
            if (hx < -0.5f) m = m or Pad.LEFT else if (hx > 0.5f) m = m or Pad.RIGHT
            if (hy < -0.5f) m = m or Pad.UP else if (hy > 0.5f) m = m or Pad.DOWN
            if (maxOf(e.getAxisValue(MotionEvent.AXIS_LTRIGGER), e.getAxisValue(MotionEvent.AXIS_BRAKE)) > 0.5f) m = m or Pad.L2
            if (maxOf(e.getAxisValue(MotionEvent.AXIS_RTRIGGER), e.getAxisValue(MotionEvent.AXIS_GAS)) > 0.5f) m = m or Pad.R2
            axisMask = m; applyPad(); return true
        }
        return super.dispatchGenericMotionEvent(e)
    }

    private fun onBackInvokedDispatcherCompat() {
        // Back opens and closes the pause menu; leaving is the menu's Quit.
        if (Build.VERSION.SDK_INT >= 33) onBackInvokedDispatcher.registerOnBackInvokedCallback(android.window.OnBackInvokedDispatcher.PRIORITY_DEFAULT) { if (menuOpen && !errorShown) closeMenu() else openMenu() }
    }
    @Deprecated("Back on API 32 and older") override fun onBackPressed() { if (Build.VERSION.SDK_INT >= 33) return; if (menuOpen && !errorShown) closeMenu() else openMenu() }

    // ---- lifecycle ----

    /** Started again while open (singleTask): the same movie stays; a different one is opened cleanly after this one's saves are flushed. */
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        val id = intent.getStringExtra(EXTRA_GAME_ID); val path = intent.getStringExtra(EXTRA_PATH)
        when (FlashLaunch.onNewIntent(gameId, movie.path, id, path)) {
            FlashLaunch.Action.Keep, FlashLaunch.Action.Ignore -> return
            FlashLaunch.Action.Replace -> {
                if (relaunch != null) return
                relaunch = intent
                // Flush, then wait for the save executor to drain, then close; onDestroy starts the new movie.
                val close = Runnable { ui.postDelayed({ io { ui.post { finish() } } }, 150) }   // a beat for the bridge to deliver the flush
                if (::web.isInitialized && ready) web.evaluateJavascript("parlorPlayer.flush()") { close.run() } else close.run()
            }
        }
    }

    private fun hideBars() {
        val c = WindowInsetsControllerCompat(window, window.decorView)
        c.hide(WindowInsetsCompat.Type.systemBars()); c.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
    }
    override fun onWindowFocusChanged(hasFocus: Boolean) { super.onWindowFocusChanged(hasFocus); if (hasFocus) hideBars() }

    /** Leaving the app pauses the movie, keeps its saves and opens the menu, as on the Apple apps. */
    override fun onPause() {
        super.onPause()
        if (::web.isInitialized) { if (!menuOpen && !errorShown) openMenu() else js("parlorPlayer.flush()"); web.onPause() }
    }
    override fun onResume() { super.onResume(); if (::web.isInitialized) web.onResume() }

    override fun onDestroy() {
        ui.removeCallbacksAndMessages(null)
        if (::web.isInitialized) {
            web.stopLoading(); (web.parent as? ViewGroup)?.removeView(web); web.removeJavascriptInterface("ParlorFlash"); web.destroy()
            WebStorage.getInstance().deleteAllData()
        }
        disk.shutdown()
        super.onDestroy()
        relaunch?.let { relaunch = null; startActivity(Intent(it).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
    }

    companion object {
        const val EXTRA_PATH = "path"; const val EXTRA_GAME_ID = "gameId"; const val EXTRA_TITLE = "title"
        private val SCALES = listOf("showAll", "noBorder", "exactFit")
        private val SCALE_NAMES = listOf(R.string.flash_scale_fit, R.string.flash_scale_fill, R.string.flash_scale_stretch)

        fun intent(ctx: Context, gameId: String, movie: File, title: String): Intent =
            Intent(ctx, FlashActivity::class.java).putExtra(EXTRA_GAME_ID, gameId).putExtra(EXTRA_PATH, movie.absolutePath).putExtra(EXTRA_TITLE, title)
    }
}
