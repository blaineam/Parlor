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
    @Test fun favoritesOnly() = assertEquals(emptyList<String>(), visibleGames(all, "", null, false, null, era, favoritesOnly = true).map { it.id })
    @Test fun favoritesKeepOnlyMarked() = assertEquals(listOf("3"), visibleGames(all.map { if (it.id == "3") it.copy(favorite = true) else it }, "", null, false, null, era, favoritesOnly = true).map { it.id })
    @Test fun sortByTitleIgnoresCase() = assertEquals(listOf("Bumper Bash", "Croom", "Tobu Tobu Girl", "Zorchen Runner"), visibleGames(all, "", null, false, null, era, sort = LibSort.Title).map { it.title })
    @Test fun sortByRecentPutsPlayedFirst() = assertEquals(listOf("2", "1"), visibleGames(all, "", null, false, null, era, sort = LibSort.Recent).map { it.id }.take(2))
    @Test fun sortBySystemGroupsThenTitle() = assertEquals(listOf("Croom", "Zorchen Runner", "Tobu Tobu Girl"), visibleGames(all.filter { it.systemId != "parlor" }, "", null, false, null, era, sort = LibSort.System, systemName = { if (it == "nes") "A NES" else "B GB" }).map { it.title })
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

class CoversTest {
    @Test fun thumbnailNamesReplaceReservedCharacters() = assertEquals("Q_bert_ 1_2", Covers.fileName("Q*bert: 1/2"))
    @Test fun urlsTryTheServerThenTheRepository() {
        val u = Covers.urls("Nintendo - Game Boy", "Tetris (World)", "Named_Boxarts")
        assertEquals("https://thumbnails.libretro.com/Nintendo%20-%20Game%20Boy/Named_Boxarts/Tetris%20%28World%29.png", u[0])
        assertEquals("https://raw.githubusercontent.com/libretro-thumbnails/Nintendo_-_Game_Boy/master/Named_Boxarts/Tetris%20%28World%29.png", u[1])
    }
    @Test fun noSystemMeansNoUrls() = assertEquals(0, Covers.urls("", "x", "Named_Boxarts").size)
}

class CoverLookupTest {
    private fun sys(id: String, db: String, web: Boolean = false) = SystemInfo(id, id, id, 0L, emptyList(), "core", "ready", hashDatabase = db, isWeb = web)
    @Test fun aFlashSystemNeverLooksUpCovers() = assertEquals("", Covers.lookupSystem(sys("flash", "Adobe Flash", web = true)))
    @Test fun noDatabaseMeansNoLookup() {
        assertEquals("", Covers.lookupSystem(sys("x", "(no database)")))
        assertEquals("", Covers.lookupSystem(sys("x", "No Database")))
        assertEquals("", Covers.lookupSystem(sys("x", "")))
        assertEquals("", Covers.lookupSystem(null))
    }
    @Test fun aRealDatabaseIsLookedUp() = assertEquals("Nintendo - Game Boy", Covers.lookupSystem(sys("gb", "Nintendo - Game Boy")))
}
