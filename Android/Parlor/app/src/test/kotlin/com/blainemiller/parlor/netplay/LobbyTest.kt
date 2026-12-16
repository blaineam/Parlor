// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.netplay

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class LobbyTest {
    private fun g(core: String, crc: String, title: String = core, sys: String = "nes") = LibEntry(core, crc, title, sys)
    private fun pre() = Roster(pre = true)
    private fun table() = pre().hello("a", 1, 1, false, PLATFORM).hello("b", 2, 1, false, PLATFORM)

    @Test fun commonIsWhatEveryoneHasSortedByTitle() {
        val own = listOf(g("snes9x", "bbbb", "Zed"), g("fceumm", "aaaa", "alpha"), g("mgba", "cccc", "Mid"))
        val theirs = listOf(g("fceumm", "AAAA", "Alpha (copy)"), g("snes9x", "bbbb", "Zed"))
        val third = listOf(g("fceumm", "aaaa"), g("snes9x", "bbbb"), g("mgba", "cccc"))
        val c = Lobby.common(own, listOf(theirs, third)) { true }
        assertEquals(listOf("alpha", "Zed"), c.map { it.title })     // sorted ignoring case, the host's own entry wins, mgba is missing for one player
    }

    @Test fun differentCrcOnTheSameCoreIsNotInCommonButAnUnknownCrcIs() {
        val own = listOf(g("fceumm", "aaaa", "One"), g("mgba", "", "Two"))
        val theirs = listOf(g("fceumm", "ffff"), g("mgba", "1234"))
        val c = Lobby.common(own, listOf(theirs)) { true }
        assertEquals(listOf("Two"), c.map { it.title })
    }

    @Test fun aPlayerWhoseLibraryHasNotArrivedEmptiesTheSet() {
        assertTrue(Lobby.common(listOf(g("fceumm", "aaaa")), listOf(emptyList())) { true }.isEmpty())
        assertEquals(1, Lobby.common(listOf(g("fceumm", "aaaa")), emptyList()) { true }.size)   // alone at the table: the host's own games
    }

    @Test fun theAllowListFiltersCommon() {
        val own = listOf(g("fceumm", "aaaa"), g("mgba", "cccc"))
        val c = Lobby.common(own, listOf(own)) { it.core != "mgba" }
        assertEquals(listOf("fceumm"), c.map { it.core })
    }

    @Test fun commonIsCappedAndDeduplicated() {
        val own = (0 until 400).map { g("fceumm", "%08x".format(it), "Game %03d".format(it)) } + g("fceumm", "00000000", "dup")
        val c = Lobby.common(own, emptyList()) { true }
        assertEquals(Lobby.MAX_LIB, c.size)
    }

    @Test fun suggestIsOnlyAcceptedFromCommon() {
        val common = listOf(g("fceumm", "aaaa", "Alpha"), g("mgba", "cccc", "Mid"))
        assertEquals("Alpha", Lobby.validateSuggest(common, "fceumm", "AAAA")?.title)
        assertNull(Lobby.validateSuggest(common, "fceumm", "dead"))
        assertNull(Lobby.validateSuggest(common, "snes9x", "aaaa"))
        assertNull(Lobby.validateSuggest(emptyList(), "fceumm", "aaaa"))
    }

    @Test fun libMessageCarriesOnlyCoreCrcTitleAndSystem() {
        val j = Control.lib("tok", listOf(g("fceumm", "aaaa", "T".repeat(90), "nes")))
        assertEquals("pl", j.getString("k")); assertEquals("lib", j.getString("t")); assertEquals("tok", j.getString("tok"))
        val e = j.getJSONArray("games").getJSONObject(0)
        assertEquals(setOf("core", "crc", "title", "sys"), e.keys().asSequence().toSet())
        assertEquals(Lobby.MAX_TITLE, e.getString("title").length)
    }

    @Test fun decodeGamesIsBounded() {
        val a = org.json.JSONArray()
        repeat(500) { a.put(org.json.JSONObject().put("core", "c$it").put("title", "x".repeat(200)).put("sys", "nes")) }
        a.put(org.json.JSONObject().put("title", "no core"))
        val d = Lobby.decodeGames(a)
        assertEquals(Lobby.MAX_LIB, d.size); assertEquals(Lobby.MAX_TITLE, d[0].title.length)
        assertTrue(Lobby.decodeGames(null).isEmpty())
    }

    @Test fun commonAndSuggestMessagesNameThemselves() {
        assertEquals("common", Control.common(emptyList()).getString("t"))
        val s = Control.suggest("tok", "fceumm", "aaaa")
        assertEquals("suggest", s.getString("t")); assertEquals("fceumm", s.getString("core")); assertEquals("aaaa", s.getString("crc"))
        assertEquals("unsuggest", Control.unsuggest("tok").getString("t"))
    }

    @Test fun preRosterSurvivesTheWireWithPicks() {
        val r = table().suggest("a", g("fceumm", "aaaa", "Alpha", "nes"))
        assertTrue(r.pre); assertEquals("", r.core); assertEquals(4, r.maxPlayers)
        val back = assertNotNull(Roster.decode(org.json.JSONObject(r.toJson().toString())))
        assertEquals(r, back)
        assertEquals(1, back.picks.size); assertEquals("nes", back.picks[0].sys)
    }

    @Test fun oldRosterWithoutPreDecodesAsNotPre() {
        val j = org.json.JSONObject().put("game", org.json.JSONObject().put("core", "fceumm")).put("members", org.json.JSONArray())
        val r = assertNotNull(Roster.decode(j))
        assertFalse(r.pre); assertTrue(r.picks.isEmpty())
    }

    @Test fun picksAreBoundedOnDecode() {
        val j = pre().toJson()
        val a = org.json.JSONArray()
        repeat(20) { a.put(org.json.JSONObject().put("tok", "t$it").put("core", "c").put("title", "y".repeat(100))) }
        a.put(org.json.JSONObject().put("tok", "x".repeat(65)).put("core", "c"))
        j.put("picks", a)
        val r = assertNotNull(Roster.decode(j))
        assertEquals(Lobby.MAX_PICKS, r.picks.size); assertEquals(Lobby.MAX_TITLE, r.picks[0].title.length)
    }

    @Test fun oneSuggestionPerMemberNewestLastAndAtMostEight() {
        var r = table().suggest("a", g("fceumm", "1")).suggest("b", g("mgba", "2")).suggest("a", g("snes9x", "3"))
        assertEquals(listOf("b", "a"), r.picks.map { it.token }); assertEquals("snes9x", r.picks.last().core)
        r = r.unsuggest("b")
        assertEquals(listOf("a"), r.picks.map { it.token })
        var many = pre()
        repeat(12) { many = many.hello("m$it", it, 1, true, PLATFORM).suggest("m$it", g("c$it", "x")) }
        assertEquals(Lobby.MAX_PICKS, many.picks.size); assertEquals("c11", many.picks.last().core)
    }

    @Test fun strangersCannotSuggest() {
        assertTrue(table().suggest("nobody", g("fceumm", "1")).picks.isEmpty())
        assertTrue(table().choose(g("fceumm", "1"), 4).suggest("a", g("mgba", "2")).picks.isEmpty())   // a game is already chosen
    }

    @Test fun leavingDropsTheSuggestion() {
        val r = table().suggest("b", g("fceumm", "1")).disconnected(2)
        assertTrue(r.picks.isEmpty()); assertEquals(1, r.members.size)
    }

    @Test fun choosingSetsTheGameAndClearsPreAndPicksAndReady() {
        var r = table().suggest("a", g("fceumm", "1")).setReady("a", true).setReady("b", true)
        r = r.choose(g("fceumm", "aaaa", "Alpha"), 4)
        assertFalse(r.pre); assertTrue(r.picks.isEmpty())
        assertEquals("fceumm", r.core); assertEquals("Alpha", r.title); assertEquals("aaaa", r.crc)
        assertFalse(r.members.any { it.ready }); assertFalse(r.allReady)
    }

    @Test fun choosingAGameWithFewerSeatsReseatsPlayers() {
        var r = pre().hello("a", 1, 2, false).hello("b", 2, 2, false)     // a: 0,1  b: 2,3
        r = r.choose(g("fceumm", "1"), 2)
        assertEquals(2, r.maxPlayers)
        assertEquals(listOf(0, 1), r.members[0].slots)
        assertTrue(r.members[1].spectator); assertTrue(r.members[1].slots.isEmpty())    // no seat left: watches
        var s = pre().hello("a", 1, 1, false).hello("b", 2, 1, false).hello("c", 3, 1, false).hello("d", 4, 1, false)
        s = s.choose(g("fceumm", "1"), 2)
        assertEquals(listOf(listOf(0), listOf(1), emptyList<Int>(), emptyList<Int>()), s.members.map { it.slots })
    }

    @Test fun backToPickingClearsTheGameAndReadyButNotOnceStarted() {
        val chosen = table().choose(g("fceumm", "aaaa", "Alpha"), 4).setReady("a", true)
        val back = chosen.backToPicking()
        assertTrue(back.pre); assertEquals("", back.core); assertEquals("", back.title); assertEquals("", back.crc); assertEquals(4, back.maxPlayers)
        assertFalse(back.started); assertFalse(back.members.any { it.ready })
        val running = chosen.started()
        assertEquals(running, running.backToPicking()); assertEquals(running, running.choose(g("mgba", "2"), 4))
    }

    @Test fun startedMatchIsNeverPre() {
        val r = table().choose(g("fceumm", "1"), 4).started()
        assertFalse(r.pre); assertTrue(r.started)
    }
}
