// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.club

/** The Google Play build: no membership, no purchase, no link out. The sideload variant replaces this file with the licence check. */
object ClubAccess {
    @Suppress("UNUSED_PARAMETER")
    fun init(ctx: android.content.Context) {}

    @Suppress("UNUSED_PARAMETER")
    fun isMember(feature: ClubFeature): Boolean = false
}
