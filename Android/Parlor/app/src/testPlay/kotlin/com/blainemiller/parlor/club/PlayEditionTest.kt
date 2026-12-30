// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.club

import com.blainemiller.parlor.RewindPolicy
import com.blainemiller.parlor.settings.AppSettings
import kotlin.test.*

/** The Google Play edition: the features are not there, whatever is saved on the device. */
class PlayEditionTest {
    @Test fun everythingIsAbsent() {
        for (f in ClubFeature.entries) { assertEquals(Access.ABSENT, ClubAccess.access(f)); assertFalse(ClubAccess.isMember(f)) }
        assertFalse(AppSettings.longRewind)
    }
    @Test fun aSaved60SecondsGoesBack30() {
        val was = RewindPolicy.jumpSeconds
        try { RewindPolicy.jumpSeconds = 60; assertEquals(30, AppSettings.jumpSeconds) } finally { RewindPolicy.jumpSeconds = was }
    }
    @Test fun noCheatClassIsCompiledIn() {
        for (c in listOf("cheats.CheatStore", "cheats.CheatNative", "cheats.CheatsUiKt", "settings.ExtraSettingsKt"))
            assertTrue(runCatching { Class.forName("com.blainemiller.parlor.$c", false, javaClass.classLoader) }.isFailure, c)
    }
}
