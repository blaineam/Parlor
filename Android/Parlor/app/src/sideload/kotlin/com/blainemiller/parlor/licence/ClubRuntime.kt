// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.licence

import android.content.Context
import com.blainemiller.parlor.BuildConfig

/** SharedPreferences-backed licence storage (app-private, never backed up: the manifest sets allowBackup=false). */
class PrefsLicenceStore(ctx: Context) : LicenceStore {
    private val prefs = ctx.applicationContext.getSharedPreferences("club-licence", Context.MODE_PRIVATE)
    override fun get(key: String): String? = prefs.getString(key, null)
    override fun put(key: String, value: String?) { prefs.edit().apply { if (value == null) remove(key) else putString(key, value) }.apply() }
}

/** The one licence object the app uses. */
object ClubRuntime {
    /**
     * The single release flag: is the club on sale. While false a release build has no Neon Club row, honours no licence and does not have the
     * club's features at all (nothing gives them away); debug builds always show the club (testing). docs/NEON-CLUB.md lists what must exist first.
     */
    const val OPEN = false
    val isVisible: Boolean get() = OPEN || BuildConfig.DEBUG

    @Volatile private var instance: ClubLicence? = null

    fun get(ctx: Context): ClubLicence = instance ?: synchronized(this) {
        instance ?: run {
            val keys = ClubConfig.PUBLIC_KEYS + if (BuildConfig.DEBUG) listOf(ClubConfig.TEST_PUBLIC_KEY) else emptyList()
            val raw = ClubLicence.decodeKeys(keys)
            val base = if (BuildConfig.DEBUG) ClubConfig.TEST_BASE_URL else ClubConfig.BASE_URL
            ClubLicence(PrefsLicenceStore(ctx), LicenceVerifier(raw, ClubConfig.PREFIX, ClubConfig.APP_ID, ClubConfig.GRACE_SECONDS), raw, LicenceHttp(base)) { System.currentTimeMillis() / 1000 }
                .also { instance = it }
        }
    }
}
