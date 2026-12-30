// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.club

import android.content.Context
import android.content.Intent
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier

/** Google Play build: it has none of these features and nothing in it says that they exist. No licence code, no purchase path. */
object ClubAccess {
    fun init(@Suppress("UNUSED_PARAMETER") ctx: Context) {}
    fun recheck() {}
    fun debugIntent(@Suppress("UNUSED_PARAMETER") i: Intent) {}
    fun access(@Suppress("UNUSED_PARAMETER") feature: ClubFeature): Access = Access.ABSENT
    fun isMember(@Suppress("UNUSED_PARAMETER") feature: ClubFeature): Boolean = false
    fun showSheet() {}
    @Composable fun Sheet(@Suppress("UNUSED_PARAMETER") ctx: Context) {}
    @Composable fun LockedRow(@Suppress("UNUSED_PARAMETER") feature: ClubFeature, @Suppress("UNUSED_PARAMETER") modifier: Modifier) {}
}
