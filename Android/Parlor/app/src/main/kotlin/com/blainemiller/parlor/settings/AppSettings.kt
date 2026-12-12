// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.settings

import android.content.Context
import android.content.SharedPreferences
import com.blainemiller.parlor.RewindLevel
import com.blainemiller.parlor.RewindPolicy
import java.io.File

/** The player's settings that are not per game: rewind level per system, the length of "go back", and the core option values. */
object AppSettings {
    private lateinit var prefs: SharedPreferences
    lateinit var options: CoreOptionStore; private set
    lateinit var probe: CoreOptionProbe; private set

    fun init(ctx: Context) {
        if (::prefs.isInitialized) return
        prefs = ctx.getSharedPreferences("settings", Context.MODE_PRIVATE)
        options = CoreOptionStore(File(ctx.filesDir, "coreopts"))
        probe = CoreOptionProbe(File(ctx.filesDir, "coreopts-cache"))
        jumpSeconds = prefs.getInt("rewind.jumpSeconds", RewindPolicy.JUMP_SECONDS)
    }

    var jumpSeconds: Int
        get() = RewindPolicy.jumpSeconds
        set(v) { val s = if (v in RewindPolicy.JUMP_STEPS) v else RewindPolicy.JUMP_SECONDS; RewindPolicy.jumpSeconds = s; if (::prefs.isInitialized) prefs.edit().putInt("rewind.jumpSeconds", s).apply() }

    fun rewindLevel(system: String): RewindLevel = RewindLevel.parse(prefs.getString("rewind.level.$system", null)) ?: RewindPolicy.profile(system).defaultLevel
    fun setRewindLevel(system: String, l: RewindLevel) { prefs.edit().putString("rewind.level.$system", l.name.lowercase()).apply() }
}
