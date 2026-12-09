// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.library

import kotlin.test.Test
import kotlin.test.assertEquals

class LibraryTest {
    @Test fun cleanTitleStripsTagsAndMovesArticle() {
        assertEquals("The Legend of Foo", cleanTitle("Legend of Foo, The (USA) (Rev 1).gba"))
        assertEquals("Tobu Tobu Girl", cleanTitle("Tobu_Tobu_Girl [!].gb"))
    }
}

class VisibleGamesTest {
    private fun g(id: String, t: String, s: String, played: Long = 0) = Game(id, t, s, "$id.rom", "", 0L, played)
    private val all = listOf(g("1", "Zorchen Runner", "nes", 5), g("2", "Tobu Tobu Girl", "gb", 9), g("3", "Croom", "nes"), g("4", "Bumper Bash", "parlor", 2))
    private val era = { s: String -> if (s == "gb") "handheld" else "bit8" }
    @Test fun noFilterKeepsAll() = assertEquals(4, visibleGames(all, "", null, false, null, era).size)
    @Test fun searchIsCaseInsensitive() = assertEquals(listOf("Tobu Tobu Girl"), visibleGames(all, " tobu ", null, false, null, era).map { it.title })
    @Test fun systemChip() = assertEquals(listOf("1", "3"), visibleGames(all, "", "nes", false, null, era).map { it.id })
    @Test fun recentIsNewestFirstAndPlayedOnly() = assertEquals(listOf("2", "1", "4"), visibleGames(all, "", null, true, null, era).map { it.id })
    @Test fun eraAndSearchCombine() = assertEquals(listOf("3"), visibleGames(all, "croom", null, false, "bit8", era).map { it.id })
}

class MediaGeometryTest {
    @Test fun everyOutlineHasSizeAndVertices() {
        for (o in MediaGeometry.sizeMM.keys) { val v = MediaGeometry.vertices(o); kotlin.test.assertNotNull(v, o); kotlin.test.assertTrue(v.size >= 4, o) }
    }
    @Test fun verticesStayInsideTheirObject() {
        for ((o, mm) in MediaGeometry.sizeMM) for (v in MediaGeometry.vertices(o)!!) {
            kotlin.test.assertTrue(v.first in -0.01..mm.first + 0.01 && v.second in -0.01..mm.second + 0.01, "$o ${v.first},${v.second}")
        }
    }
}
