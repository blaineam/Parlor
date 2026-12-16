// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.flash

import java.io.File
import kotlin.test.*

class FlashSavesTest {
    @Test fun plainIdsKeepTheirName() {
        assertEquals("3f9c1a2b4d5e.json", FlashSaves.fileName("3f9c1a2b4d5e"))
        assertEquals("starter-burrow-pop.json", FlashSaves.fileName("starter-burrow-pop"))
    }

    @Test fun oddIdsCannotEscapeTheFolderOrCollide() {
        val a = FlashSaves.fileName("../../etc/passwd"); val b = FlashSaves.fileName("..__etc_passwd")
        for (n in listOf(a, b, FlashSaves.fileName(""), FlashSaves.fileName("a/b"), FlashSaves.fileName(".."), FlashSaves.fileName("é"))) {
            assertTrue(Regex("^[A-Za-z0-9][A-Za-z0-9._-]*\\.json$").matches(n), n)
            assertFalse("/" in n || ".." in n)
        }
        assertNotEquals(a, b)
        assertNotEquals(FlashSaves.fileName("a/b"), FlashSaves.fileName("a_b"))
        assertEquals(FlashSaves.fileName("a/b"), FlashSaves.fileName("a/b"))
        assertTrue(FlashSaves.fileName("x".repeat(500)).length < 70)
    }

    @Test fun onlyAnObjectOfStringsIsKept() {
        assertEquals("""{"k":"v"}""", FlashSaves.validate("""{"k":"v"}"""))
        assertEquals("{}", FlashSaves.validate("{}"))
        assertNull(FlashSaves.validate(null))
        assertNull(FlashSaves.validate("[1]"))
        assertNull(FlashSaves.validate("not json"))
        assertNull(FlashSaves.validate("""{"k":1}"""))
        assertNull(FlashSaves.validate("""{"k":{"n":"v"}}"""))
        assertNull(FlashSaves.validate("""{"k":"${"x".repeat(FlashSaves.MAX_BYTES)}"}"""))
    }

    @Test fun roundTripsPerGame() {
        val dir = File.createTempFile("saves", "").let { it.delete(); it.mkdirs(); it }
        try {
            assertEquals(0, FlashSaves.read(dir, "g1").length())
            assertTrue(FlashSaves.write(dir, "g1", """{"/Burrow/best":"42"}"""))
            assertTrue(FlashSaves.write(dir, "g2", """{"/Burrow/best":"7"}"""))
            assertEquals("42", FlashSaves.read(dir, "g1").getString("/Burrow/best"))
            assertEquals("7", FlashSaves.read(dir, "g2").getString("/Burrow/best"))
            assertFalse(FlashSaves.write(dir, "g1", "[]"))
            assertEquals("42", FlashSaves.read(dir, "g1").getString("/Burrow/best"))
            FlashSaves.delete(dir, "g1")
            assertEquals(0, FlashSaves.read(dir, "g1").length())
            assertEquals("7", FlashSaves.read(dir, "g2").getString("/Burrow/best"))
        } finally { dir.deleteRecursively() }
    }

    @Test fun aMessageMayBeNearlyTwiceTheSavesSize() {
        // Saves full of quotes escape to twice their size inside the message; they must still fit while the saves themselves are within MAX_BYTES.
        val inner = "\"".repeat(FlashSaves.MAX_BYTES / 2)
        val message = org.json.JSONObject().put("type", "saves").put("entries", inner).toString()
        assertTrue(message.length > FlashSaves.MAX_BYTES / 2 * 2)
        assertTrue(FlashSaves.messageFits(message))
        assertFalse(FlashSaves.messageFits("x".repeat(FlashSaves.MAX_MESSAGE_CHARS + 1)))
        assertFalse(FlashSaves.messageFits(null))
        assertTrue(FlashSaves.MAX_MESSAGE_CHARS >= 2 * FlashSaves.MAX_BYTES)
    }

    @Test fun theInnerSavesStillHaveTheRealLimit() {
        val big = org.json.JSONObject().put("k", "v".repeat(FlashSaves.MAX_BYTES)).toString()
        assertNull(FlashSaves.validate(big))
    }

    @Test fun reportsAreIgnoredFromTheEraseUntilTheNewPageSpeaks() {
        val gate = SaveGate()
        assertTrue(gate.accepting)
        gate.beginErase()
        assertFalse(gate.accepting)     // the old page's pagehide flush arrives here and is dropped
        gate.pageSpoke()
        assertTrue(gate.accepting)
    }
}
