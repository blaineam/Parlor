// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.club

import com.blainemiller.parlor.licence.ClubConfig
import com.blainemiller.parlor.licence.ClubRuntime
import java.io.File
import kotlin.test.*

/** The direct edition: every club feature asks, a player without a licence is locked out, and the words are the owner's. */
class DirectEditionTest {
    private val module = File(System.getProperty("user.dir"))
    private fun strings(dir: String) = Regex("<string name=\"(\\w+)\">(.*?)</string>").findAll(File(module, "src/sideload/res/$dir/strings.xml").readText()).associate { it.groupValues[1] to it.groupValues[2] }
    private val dirs = listOf("values", "values-de", "values-es", "values-fr", "values-it", "values-ja", "values-ko", "values-pt-rBR", "values-b+zh+Hans")

    @Test fun theFeaturesAreTheAppleApps() {
        assertEquals(listOf("CUSTOMIZATION", "CHEATS", "CAPTURE", "LONG_REWIND", "PICTURE_CONTROLS", "SAVE_SLOTS"), ClubFeature.entries.map { it.name })
    }
    @Test fun withoutALicenceNothingIsOpen() {
        val expected = if (ClubRuntime.isVisible) Access.LOCKED else Access.ABSENT
        for (f in ClubFeature.entries) { assertEquals(expected, ClubAccess.access(f)); assertFalse(ClubAccess.isMember(f)) }
    }
    @Test fun theBuyPageNamesTheEditionAndNothingElse() {
        assertEquals("https://wemiller.com/apps/parlor/neon-club/#parlor-android", ClubConfig.buyUrl())
    }
    @Test fun theSupportNoteIsTheOwnersAndPromisesNothingElse() {
        assertEquals("Paid features are completely optional. Parlor is one of more than 24 apps that one person makes as a hobby project, not as a full-time job. Your support funds new features and the fixes each new device and software update requires. If you find Parlor useful, it is appreciated, and the app keeps working either way.",
            strings("values")["club_support_note"])
        for ((k, v) in strings("values")) for (bad in listOf("stays free", "stay free", "always free", "forever")) assertFalse(bad in v.lowercase(), "$k: $v")
    }
    @Test fun everyClubSentenceIsInAllNineLanguages() {
        val en = strings("values")
        for (d in dirs.drop(1)) {
            val t = strings(d)
            assertEquals(en.keys, t.keys, d)
            for (k in listOf("club_support_note", "club_free_line", "club_get_sub", "club_slots_club", "club_more_rewind")) assertNotEquals(en[k], t[k], "$d $k")
        }
    }
}
