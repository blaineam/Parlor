// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.settings

import android.content.Context
import androidx.compose.runtime.Composable

/** Extra Settings rows a build variant may add. The Google Play build adds none. */
object ExtraSettings {
    @Suppress("UNUSED_PARAMETER")
    @Composable
    fun Rows(ctx: Context) {}
}
