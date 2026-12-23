// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.netplay

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.graphics.Bitmap
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.webkit.PermissionRequest
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.sp
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.compose.ui.viewinterop.AndroidView
import com.blainemiller.parlor.R
import com.blainemiller.parlor.library.Palette
import com.blainemiller.parlor.library.Pill
import org.json.JSONObject

/** Whether the seat page may load [url]: only the fixed relay's `/seat/` page over https. Everything else is refused. */
fun seatUrlAllowed(url: String?): Boolean {
    val u = try { java.net.URI(url ?: return false) } catch (_: Exception) { return false }
    return u.scheme == "https" && u.host.equals(InviteLink.RELAY_HOST, true) && (u.path ?: "").startsWith("/seat")
}

/** Mutable holders the WebView callbacks write to. Plain objects, not Compose state: a write must never recompose the screen around the WebView. */
private class SeatHost { var web: WebView? = null; var customCallback: WebChromeClient.CustomViewCallback? = null }

private tailrec fun Context.activity(): Activity? = when (this) { is Activity -> this; is ContextWrapper -> baseContext.activity(); else -> null }

/** The spinner reads its own state, so the loading flag recomposes only these 18 dp, never the WebView's parent. */
@Composable
private fun SeatSpinner(loading: State<Boolean>) {
    Box(Modifier.size(18.dp)) { if (loading.value) CircularProgressIndicator(Modifier.fillMaxSize(), color = Palette.pink, strokeWidth = 2.dp) }
}

@Composable
private fun SeatFailed(failed: State<Boolean>) {
    if (failed.value) Box(Modifier.fillMaxSize().background(Palette.ink), contentAlignment = Alignment.Center) {
        Text(stringResource(R.string.seat_failed), color = Palette.pink, fontSize = 14.sp, modifier = Modifier.padding(16.dp).testTag("seat-failed"))
    }
}

/**
 * A phone as a controller (docs/REMOTE-SEAT.md): the seat page the relay serves, opened inside the app instead of the browser. The picture and
 * sound stream from the host over WebRTC (peer to peer, encrypted); the page draws the system's own pad, reads a connected game controller
 * through the Gamepad API and sends button masks to the host, which approves every guest. The page is the same one a friend's browser gets, so
 * host and guest stay in step across platforms. The WebView can load only the relay's /seat/ page, has no camera, microphone, location, file
 * or content access, no JavaScript bridge into the app, and its cache and cookies are not used for anything of ours.
 *
 * Shell rules that keep the picture still and the pad responsive: the WebView's size depends on nothing that changes during play (the top bar is
 * a fixed height, the spinner and the "failed" notice never take layout space), no Compose state is read in the part that wraps it, rotation does
 * not recreate the activity (the peer connection survives), the system bars are hidden, and the page's Full screen button works (custom view).
 *
 * [joinAs] is the player's name when a netplay room's streamed game brought them here: the room already let them in, so the page joins by itself.
 */
@SuppressLint("SetJavaScriptEnabled", "ClickableViewAccessibility")
@Composable
fun SeatScreen(invite: Invite, joinAs: String? = null, onBack: () -> Unit) {
    val ctx = LocalContext.current
    val view = LocalView.current
    val prefs = remember { ctx.getSharedPreferences("ui", Context.MODE_PRIVATE) }
    val loading = remember { mutableStateOf(true) }
    val failed = remember { mutableStateOf(false) }
    val host = remember { SeatHost() }
    var details by remember { mutableStateOf(prefs.getBoolean(PREF_DETAILS, false)) }   // connection details: off unless the player turns them on
    var fullView by remember { mutableStateOf<View?>(null) }
    val base = remember(invite) { InviteLink.guestPage(invite) }

    // The game is on the host: the phone must not sleep mid-game (a locked phone drops the seat).
    DisposableEffect(Unit) { view.keepScreenOn = true; onDispose { view.keepScreenOn = false } }
    // Immersive during play: bars hidden, a swipe from the edge shows them briefly.
    DisposableEffect(Unit) {
        val window = ctx.activity()?.window
        val ctl = window?.let { WindowCompat.getInsetsController(it, view) }
        ctl?.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        ctl?.hide(WindowInsetsCompat.Type.systemBars())
        onDispose { ctl?.show(WindowInsetsCompat.Type.systemBars()) }
    }
    DisposableEffect(Unit) { onDispose { host.customCallback?.onCustomViewHidden(); host.web?.let { it.loadUrl("about:blank"); it.destroy() } } }   // destroying ends the peer connection at once
    BackHandler {
        val cb = host.customCallback
        if (fullView != null && cb != null) cb.onCustomViewHidden()   // leaves page full screen first; onHideCustomView clears the state
        else onBack()
    }
    // Only the notch/cutout is avoided: the bars are hidden, and the keyboard is never needed.
    Box(Modifier.fillMaxSize().background(Palette.ink).windowInsetsPadding(WindowInsets.displayCutout).testTag("seat-screen")) {
        Column(Modifier.fillMaxSize()) {
            Row(Modifier.fillMaxWidth().height(52.dp).padding(horizontal = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                Pill(stringResource(R.string.seat_leave), Palette.panel, Modifier.testTag("seat-leave")) { onBack() }
                Spacer(Modifier.width(12.dp))
                Text(stringResource(R.string.seat_code, invite.code), color = Palette.dim, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                SeatSpinner(loading)
                Spacer(Modifier.width(10.dp))
                Column(horizontalAlignment = Alignment.End) {
                    Text(stringResource(R.string.seat_details), color = Palette.dim, fontSize = 12.sp, maxLines = 1)
                    Text(stringResource(R.string.seat_details_note), color = Palette.dim, fontSize = 9.sp, maxLines = 1)
                }
                Spacer(Modifier.width(6.dp))
                Switch(details, { on ->
                    details = on; prefs.edit().putBoolean(PREF_DETAILS, on).apply()
                    host.web?.let { w -> loading.value = true; failed.value = false; w.loadUrl(seatPageUrl(base, on)) }   // the page reads ?debug=1 once, at load
                }, Modifier.testTag("seat-details"), colors = SwitchDefaults.colors(checkedTrackColor = Palette.violet, checkedThumbColor = Palette.ink,
                    uncheckedTrackColor = Palette.panel, uncheckedThumbColor = Palette.dim, uncheckedBorderColor = Palette.line))
            }
            Box(Modifier.weight(1f).fillMaxWidth()) {
                AndroidView(factory = { c ->
                    WebView(c).apply {
                        layoutParams = ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
                        setBackgroundColor(0xFF0B0A1A.toInt())
                        // Hardware compositing: the window is hardware accelerated, so the default layer type (none) is what draws the page on the GPU.
                        // A software layer would copy every frame through the CPU; make sure nothing set one.
                        if (layerType == View.LAYER_TYPE_SOFTWARE) setLayerType(View.LAYER_TYPE_NONE, null)
                        overScrollMode = View.OVER_SCROLL_NEVER                    // no edge glow, no pull-to-refresh
                        isVerticalScrollBarEnabled = false; isHorizontalScrollBarEnabled = false
                        isLongClickable = false; setOnLongClickListener { true }   // no text selection or context menu on a held button
                        isHapticFeedbackEnabled = false                            // the page vibrates the phone itself when asked
                        setRendererPriorityPolicy(WebView.RENDERER_PRIORITY_IMPORTANT, false)   // the game's renderer is never the one the system trims
                        // Every finger goes to the page: the parent must not take a touch stream away mid-game.
                        setOnTouchListener { v, _ -> v.parent?.requestDisallowInterceptTouchEvent(true); false }
                        settings.apply {
                            javaScriptEnabled = true; domStorageEnabled = true       // the page keeps only the friend's display name
                            allowFileAccess = false; allowContentAccess = false
                            @Suppress("DEPRECATION") run { allowFileAccessFromFileURLs = false; allowUniversalAccessFromFileURLs = false }
                            mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
                            mediaPlaybackRequiresUserGesture = false
                            setGeolocationEnabled(false); javaScriptCanOpenWindowsAutomatically = false; setSupportMultipleWindows(false)
                            cacheMode = WebSettings.LOAD_NO_CACHE
                            // The page is laid out at the device's own pixel ratio: no wide viewport, no overview, no text zoom, and no pinch or
                            // double-tap zoom. With zoom on, Chromium runs a scale-gesture detector over every multi-finger touch (the "several
                            // fingers on the pad" case) and delays single taps while it waits to see whether a second tap follows.
                            useWideViewPort = false; loadWithOverviewMode = false; textZoom = 100
                            setSupportZoom(false); builtInZoomControls = false; displayZoomControls = false
                            @Suppress("DEPRECATION") run { if (android.os.Build.VERSION.SDK_INT >= 29) forceDark = WebSettings.FORCE_DARK_OFF }   // the page is dark already; no algorithmic recolour of the video
                        }
                        webViewClient = object : WebViewClient() {
                            override fun shouldOverrideUrlLoading(v: WebView, r: WebResourceRequest) = !seatUrlAllowed(r.url.toString())   // refuse anything but the seat page (also the page's own "Open in Parlor" link)
                            override fun onPageStarted(v: WebView, url: String?, f: Bitmap?) { loading.value = true; failed.value = false }
                            override fun onPageFinished(v: WebView, url: String?) {
                                loading.value = false
                                if (joinAs != null && seatUrlAllowed(url))
                                    v.evaluateJavascript("(function(){var n=document.getElementById('name');if(n&&!n.value)n.value=${JSONObject.quote(joinAs)};})();$JOIN_SCRIPT", null)
                            }
                            override fun onReceivedError(v: WebView, r: WebResourceRequest, e: android.webkit.WebResourceError) { if (r.isForMainFrame) { failed.value = true; loading.value = false } }
                        }
                        webChromeClient = object : WebChromeClient() {
                            override fun onPermissionRequest(request: PermissionRequest) { request.deny() }   // no camera, microphone or anything else
                            // The page's Full screen button (Fullscreen API): the page's own content is handed to us as a view to put on top of everything.
                            override fun onShowCustomView(v: View, callback: CustomViewCallback) {
                                host.customCallback?.onCustomViewHidden()
                                host.customCallback = callback; fullView = v
                            }
                            override fun onHideCustomView() { host.customCallback = null; fullView = null }
                        }
                        host.web = this
                        loadUrl(seatPageUrl(base, details))
                    }
                }, modifier = Modifier.fillMaxSize().testTag("seat-web"))
                SeatFailed(failed)
            }
        }
        // Page full screen: a layer over the whole screen (top bar included); the WebView underneath keeps its size, so nothing re-lays out.
        fullView?.let { v ->
            DisposableEffect(v) { onDispose { (v.parent as? ViewGroup)?.removeView(v) } }
            AndroidView(factory = { c -> FrameLayout(c).apply { setBackgroundColor(0xFF000000.toInt()); addView(v, FrameLayout.LayoutParams(-1, -1)) } },
                modifier = Modifier.fillMaxSize().testTag("seat-fullscreen"))
        }
    }
}

/** Presses the page's own Join button once the page has wired it up (also after its Try again, which reloads). */
private const val JOIN_SCRIPT = "(function t(n){var b=document.getElementById('go');if(document.body.classList.contains('joined'))return;if(b&&b.onclick)b.click();else if(n<50)setTimeout(function(){t(n+1)},100)})(0)"

private const val PREF_DETAILS = "seat_details"
