// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.cheats

import java.io.File
import kotlin.test.*

class CheatStoreTest {
    private fun dir() = File.createTempFile("cheats", "").let { it.delete(); it.mkdirs(); it }

    @Test fun roundTripsThroughDisk() {
        val d = dir()
        val s = CheatStore(d, "game-1")
        assertTrue(s.cheats.isEmpty())
        val c = Cheat(desc = "Infinite lives", code = "SXIOPO")
        s.upsert(c); s.setEnabled(c.id, true)
        val again = CheatStore(d, "game-1")
        assertEquals(1, again.cheats.size); assertTrue(again.cheats[0].enabled); assertEquals("SXIOPO", again.cheats[0].code)
        again.remove(c.id)
        assertTrue(CheatStore(d, "game-1").cheats.isEmpty())
    }
    @Test fun upsertEditsInPlace() {
        val s = CheatStore(dir(), "g")
        val c = Cheat(desc = "a", code = "AAAA"); s.upsert(c); s.upsert(c.copy(desc = "b"))
        assertEquals(1, s.cheats.size); assertEquals("b", s.cheats[0].desc)
    }
    @Test fun downloadedCodesSkipDuplicatesAndStartOff() {
        val s = CheatStore(dir(), "g")
        s.upsert(Cheat(desc = "mine", code = "abcd"))
        val n = s.addDownloaded(listOf(Cheat(desc = "dup", code = "ABCD", source = "database"), Cheat(desc = "new", code = "EFGH", source = "database")), "x")
        assertEquals(1, n); assertEquals(2, s.cheats.size); assertFalse(s.cheats[1].enabled); assertEquals("x", s.attribution)
    }
    @Test fun systemsAndTokens() {
        assertEquals("nes", CheatSystems.hostId("nes")); assertNull(CheatSystems.hostId("lynx"))
        assertEquals("Sega - Mega Drive - Genesis", CheatSystems.folder("genesis"))
        assertEquals(listOf("super", "mario", "land"), CheatDatabase.tokens("Super Mario Land (World) (Rev 1)"))
    }
    @Test fun corruptFileIsIgnored() {
        val d = dir(); File(d, "g.json").writeText("{not json")
        assertTrue(CheatStore(d, "g").cheats.isEmpty())
    }
}
