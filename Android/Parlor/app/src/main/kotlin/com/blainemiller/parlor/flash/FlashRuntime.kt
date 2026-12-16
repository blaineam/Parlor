// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.flash

import android.content.Context

/** Whether this build carries the Ruffle web build and its page (the Gradle build copies them into the APK assets). */
object FlashRuntime {
    fun installed(ctx: Context): Boolean {
        val names = runCatching { ctx.assets.list("${FlashAssets.ASSET_DIR}/ruffle")?.toSet() }.getOrNull() ?: return false
        val page = runCatching { ctx.assets.list(FlashAssets.ASSET_DIR)?.contains("player.html") }.getOrNull() == true
        return page && FlashAssets.runtimeFiles.all { it in names }
    }
}
