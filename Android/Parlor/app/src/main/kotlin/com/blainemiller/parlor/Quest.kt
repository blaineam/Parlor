// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor

import android.content.Context
import android.os.Build

/** Meta Quest (Horizon OS) detection. The Quest runs the normal Android build as a 2D panel; see docs/QUEST.md. */
object Quest {
    fun isQuest(ctx: Context): Boolean =
        Build.MANUFACTURER.equals("Oculus", true) || Build.MANUFACTURER.startsWith("Meta", true) ||
            ctx.packageManager.hasSystemFeature("oculus.hardware.standalone_vr")
}
