// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.flash

import java.io.File
import java.security.MessageDigest
import kotlin.test.*

/** The Ruffle web build in the repo must be the pinned one, and the Android list of runtime files must be the pinned list. */
class FlashPinTest {
    private val repo = File(System.getProperty("user.dir"), "../../..").canonicalFile
    private val pins = File(repo, "scripts/ruffle-web-pin.txt").readLines().map { it.trim().split(Regex("\\s+")) }
    private val files = pins.filter { it[0] == "file" }.associate { it[1] to it[2] }

    @Test fun everyBundledFileMatchesItsPin() {
        for ((name, sum) in files) {
            val f = File(repo, "Apple/Parlor/Resources/Flash/ruffle/$name")
            assertTrue(f.isFile, "missing $name")
            assertEquals(sum, MessageDigest.getInstance("SHA-256").digest(f.readBytes()).joinToString("") { "%02x".format(it) }, name)
        }
    }

    @Test fun theAllowListIsThePinnedList() {
        assertEquals(files.keys, FlashAssets.runtimeFiles.toSet())
        assertEquals(FlashAssets.VERSION, pins.first { it[0] == "version" }[1])
    }

    @Test fun theVersionIsTheOneTheOtherPlatformsNameForTheWebBuild() {
        val systems = File(repo, "data/systems.json").readText()
        assertTrue("\"version\" : \"${FlashAssets.VERSION}\"" in systems)
    }

    @Test fun theSharedPageSpeaksToBothHosts() {
        val page = File(repo, "Apple/Parlor/Resources/Flash/player.html").readText()
        assertTrue("window.ParlorFlash.post(JSON.stringify(message))" in page)
        assertTrue("window.webkit.messageHandlers.parlor.postMessage(message)" in page)
        assertFalse("fetch(" in page || "XMLHttpRequest" in page, "the page itself never fetches anything")
    }
}
