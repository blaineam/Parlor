// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.netplay

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri

/**
 * The seat page address with the page's connection details (the badges under the picture: ping, fps, Mbps and the rest) switched on or off.
 * The address always states the choice (`debug=0` or `debug=1`, replacing any existing value), because the page lets an explicit `?debug=0` win over the value it stored itself (localStorage `seat.debug`); leaving it out would let a stored 1 keep the badges on.
 * The page reads it once, at load; the fragment (`#s=...`, the seat secret) is kept as is.
 */
fun seatPageUrl(base: String, debug: Boolean): String {
    val hashAt = base.indexOf('#')
    val frag = if (hashAt >= 0) base.substring(hashAt) else ""
    val head = if (hashAt >= 0) base.substring(0, hashAt) else base
    val qAt = head.indexOf('?')
    val path = if (qAt >= 0) head.substring(0, qAt) else head
    val params = (if (qAt >= 0) head.substring(qAt + 1) else "").split('&').filter { it.isNotEmpty() && it.substringBefore('=') != "debug" }.toMutableList()
    params.add(if (debug) "debug=1" else "debug=0")
    return path + (if (params.isEmpty()) "" else "?" + params.joinToString("&")) + frag
}

/** What "Open in browser" does. */
sealed interface BrowserPlan {
    /** Start this browser package directly (skips the App Link that would send the address back into Parlor). */
    data class Direct(val pkg: String) : BrowserPlan
    /** Several browsers and none chosen as default: let the system ask, with Parlor left out. */
    data object Chooser : BrowserPlan
    /** No browser on the device: show the address so it can be copied. */
    data object CopyLink : BrowserPlan
}

/**
 * Decides how to open the guest page. [browsers] are the packages that handle a plain https link, [defaultBrowser] is the user's default
 * (null when none is set), [own] is Parlor itself. Parlor handles the relay's /seat address as a verified App Link, so a chooser that leaves
 * Parlor out can end up with nothing to show ("no app can perform this action"): going straight to a browser package avoids that.
 */
fun planBrowserOpen(browsers: List<String>, defaultBrowser: String?, own: String): BrowserPlan {
    val others = browsers.filter { it != own }.distinct()
    if (others.isEmpty()) return BrowserPlan.CopyLink
    if (defaultBrowser != null && defaultBrowser in others) return BrowserPlan.Direct(defaultBrowser)
    return if (others.size == 1) BrowserPlan.Direct(others[0]) else BrowserPlan.Chooser
}

private fun probe() = Intent(Intent.ACTION_VIEW, Uri.parse("https://example.com/")).addCategory(Intent.CATEGORY_BROWSABLE)

/** Opens [url] in a browser. Returns false only when nothing could be started; the caller then shows the address to copy. */
fun openInBrowser(ctx: Context, url: String): Boolean {
    val pm = ctx.packageManager
    val browsers = runCatching { pm.queryIntentActivities(probe(), PackageManager.MATCH_ALL).map { it.activityInfo.packageName } }.getOrDefault(emptyList())
    val default = runCatching { pm.resolveActivity(probe(), PackageManager.MATCH_DEFAULT_ONLY)?.activityInfo?.packageName }.getOrNull()?.takeIf { it != "android" }
    val view = Intent(Intent.ACTION_VIEW, Uri.parse(url)).addCategory(Intent.CATEGORY_BROWSABLE).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    return when (val plan = planBrowserOpen(browsers, default, ctx.packageName)) {
        is BrowserPlan.Direct -> runCatching { ctx.startActivity(Intent(view).setPackage(plan.pkg)) }.isSuccess || openChooser(ctx, view)
        BrowserPlan.Chooser -> openChooser(ctx, view)
        BrowserPlan.CopyLink -> false
    }
}

private fun openChooser(ctx: Context, view: Intent): Boolean {
    val chooser = Intent.createChooser(view, null)
        .putExtra(Intent.EXTRA_EXCLUDE_COMPONENTS, arrayOf(android.content.ComponentName(ctx, "com.blainemiller.parlor.MainActivity")))
        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    return runCatching { ctx.startActivity(chooser) }.isSuccess
}

fun copyToClipboard(ctx: Context, text: String) {
    (ctx.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager)?.setPrimaryClip(ClipData.newPlainText("Parlor", text))
}
