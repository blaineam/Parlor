// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.netplay

import android.annotation.SuppressLint
import android.graphics.Bitmap
import android.view.ViewGroup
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
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import com.blainemiller.parlor.R
import com.blainemiller.parlor.library.Palette
import com.blainemiller.parlor.library.Pill

/** Whether the seat page may load [url]: only the fixed relay's `/seat/` page over https. Everything else is refused. */
fun seatUrlAllowed(url: String?): Boolean {
    val u = try { java.net.URI(url ?: return false) } catch (_: Exception) { return false }
    return u.scheme == "https" && u.host.equals(InviteLink.RELAY_HOST, true) && (u.path ?: "").startsWith("/seat")
}

/**
 * A phone as a controller (docs/REMOTE-SEAT.md): the seat page the relay serves, opened inside the app instead of the browser. The picture and
 * sound stream from the host over WebRTC (peer to peer, encrypted); the page draws the system's own pad, reads a connected game controller
 * through the Gamepad API and sends button masks to the host, which approves every guest. The page is the same one a friend's browser gets, so
 * host and guest stay in step across platforms. The WebView can load only the relay's /seat/ page, has no camera, microphone, location, file
 * or content access, no JavaScript bridge into the app, and its cache and cookies are not used for anything of ours.
 */
@SuppressLint("SetJavaScriptEnabled")
@Composable
fun SeatScreen(invite: Invite, onBack: () -> Unit) {
    var loading by remember { mutableStateOf(true) }
    var failed by remember { mutableStateOf(false) }
    var web by remember { mutableStateOf<WebView?>(null) }
    val view = LocalView.current
    // The game is on the host: the phone must not sleep mid-game (a locked phone drops the seat).
    DisposableEffect(Unit) { view.keepScreenOn = true; onDispose { view.keepScreenOn = false } }
    DisposableEffect(Unit) { onDispose { web?.let { it.loadUrl("about:blank"); it.destroy() } } }   // destroying ends the peer connection at once
    BackHandler { onBack() }
    Column(Modifier.fillMaxSize().background(Palette.ink).windowInsetsPadding(WindowInsets.safeDrawing).testTag("seat-screen")) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
            Pill(stringResource(R.string.seat_leave), Palette.panel, Modifier.testTag("seat-leave")) { onBack() }
            Spacer(Modifier.width(12.dp))
            Text(stringResource(R.string.seat_code, invite.code), color = Palette.dim, fontSize = 13.sp, modifier = Modifier.weight(1f))
            if (loading) CircularProgressIndicator(Modifier.size(18.dp), color = Palette.pink, strokeWidth = 2.dp)
        }
        if (failed) Text(stringResource(R.string.seat_failed), color = Palette.pink, fontSize = 14.sp, modifier = Modifier.padding(16.dp).testTag("seat-failed"))
        AndroidView(factory = { ctx ->
            WebView(ctx).apply {
                layoutParams = ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
                setBackgroundColor(0xFF0B0A1A.toInt())
                settings.apply {
                    javaScriptEnabled = true; domStorageEnabled = true       // the page keeps only the friend's display name
                    allowFileAccess = false; allowContentAccess = false
                    @Suppress("DEPRECATION") run { allowFileAccessFromFileURLs = false; allowUniversalAccessFromFileURLs = false }
                    mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
                    mediaPlaybackRequiresUserGesture = false
                    setGeolocationEnabled(false); javaScriptCanOpenWindowsAutomatically = false; setSupportMultipleWindows(false)
                    cacheMode = WebSettings.LOAD_NO_CACHE
                }
                webViewClient = object : WebViewClient() {
                    override fun shouldOverrideUrlLoading(v: WebView, r: WebResourceRequest) = !seatUrlAllowed(r.url.toString())   // refuse anything but the seat page (also the page's own "Open in Parlor" link)
                    override fun onPageStarted(v: WebView, url: String?, f: Bitmap?) { loading = true; failed = false }
                    override fun onPageFinished(v: WebView, url: String?) { loading = false }
                    override fun onReceivedError(v: WebView, r: WebResourceRequest, e: android.webkit.WebResourceError) { if (r.isForMainFrame) { failed = true; loading = false } }
                }
                webChromeClient = object : WebChromeClient() {
                    override fun onPermissionRequest(request: PermissionRequest) { request.deny() }   // no camera, microphone or anything else
                }
                web = this
                loadUrl(InviteLink.guestPage(invite))
            }
        }, modifier = Modifier.fillMaxSize().testTag("seat-web"))
    }
}
