// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor

import java.io.File
import kotlin.test.*

/**
 * Google Play policy: the Play-distributed build has no licence code, no purchase link and no steering to an outside payment.
 * The licence module lives only in src/sideload, which the default (Play) build never compiles. These guards run in both variants.
 */
class PlayBuildPurityTest {
    private val module = File(System.getProperty("user.dir"))   // the :app directory during unit tests
    private val markers = listOf("parlor.licence", "NCL1", "licensed.wemiller.com", "wemiller.com/parlor/neon-club", "R.string.club_", "name=\"club_")

    @Test fun mainSourcesCarryNoLicenceCodeOrPurchaseLink() {
        val main = File(module, "src/main")
        assertTrue(main.isDirectory, "run from the app module: $module")
        val hits = main.walkTopDown().filter { it.isFile && it.extension in setOf("kt", "xml", "json", "txt") }
            .filter { f -> val t = f.readText(); markers.any { it in t } }.map { it.path }.toList()
        assertTrue(hits.isEmpty(), "licence or purchase code leaked into src/main: $hits")
    }

    /** The Google Play build has no cheats at all, so nothing shared with it may carry their code or their words (comments aside). */
    @Test fun sharedSourcesCarryNoCheats() {
        fun code(f: File) = if (f.extension == "kt") f.readText().replace(Regex("/\\*.*?\\*/", RegexOption.DOT_MATCHES_ALL), "").replace(Regex("(?m)//.*$"), "") else f.readText()
        val hits = listOf("src/main", "src/play").flatMap { d -> File(module, d).walkTopDown().filter { it.isFile && it.extension in setOf("kt", "xml", "json") } }
            .filter { "cheat" in code(it).lowercase() }.map { it.path }
        assertTrue(hits.isEmpty(), "cheats leaked into the Google Play build: $hits")
    }

    @Test fun playStubsAreEmpty() {
        val play = File(module, "src/play")
        assertTrue(play.isDirectory)
        val text = play.walkTopDown().filter { it.isFile }.joinToString("\n") { it.readText() }
        assertFalse(markers.any { it in text } || "http" in text, "src/play must hold only empty stubs")
    }

    @Test fun licenceClassesExistOnlyInTheSideloadVariant() {
        val present = runCatching { Class.forName("com.blainemiller.parlor.licence.ClubLicence") }.isSuccess
        assertEquals(BuildConfig.SIDELOAD, present)
    }

    @Test fun playVariantNeverReportsMembership() {
        if (BuildConfig.SIDELOAD) return
        for (f in com.blainemiller.parlor.club.ClubFeature.entries) assertFalse(com.blainemiller.parlor.club.ClubAccess.isMember(f))
    }
}
