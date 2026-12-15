// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.club

import android.content.Context
import com.blainemiller.parlor.licence.ClubRuntime

/** Sideload build: membership comes from the Neon Club licence (verified offline). Features ask `isMember`; nothing asks yet. */
object ClubAccess {
    @Volatile private var context: Context? = null
    fun init(ctx: Context) { context = ctx.applicationContext }
    fun isMember(feature: ClubFeature): Boolean = context?.let { ClubRuntime.get(it).isMember(feature) } ?: false
}
