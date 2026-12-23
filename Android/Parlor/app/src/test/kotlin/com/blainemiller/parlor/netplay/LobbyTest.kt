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
        val j = Control.lib("tok", listOf(g("fceumm", "aaaa", "T".repeat(90), "nes"))).single()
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
        assertEquals("common", Control.common(emptyList()).single().getString("t"))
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

    // ---- D1: addressing ----

    @Test fun libIsAddressedToTheHostPeerOnly() {
        val (to, msg) = assertNotNull(Lobby.libEnvelope("tok", 7, listOf(g("fceumm", "aaaa"))))
        assertEquals(7, to); assertEquals(listOf("lib"), msg.map { it.getString("t") })
        assertNull(Lobby.libEnvelope("tok", -1, emptyList()))
    }

    @Test fun libIsSentOnlyWhenPreSeatedNotSpectatorAndNotAlreadySent() {
        assertTrue(Lobby.shouldSendLib(false, true, true, false, false))
        assertFalse(Lobby.shouldSendLib(true, true, true, false, false))     // host
        assertFalse(Lobby.shouldSendLib(false, false, true, false, false))   // classic room or a game chosen
        assertFalse(Lobby.shouldSendLib(false, true, false, false, false))   // not seated yet
        assertFalse(Lobby.shouldSendLib(false, true, true, true, false))     // spectator
        assertFalse(Lobby.shouldSendLib(false, true, true, false, true))     // already sent on this connection
    }

    // ---- D2: no empty-list flicker ----

    @Test fun commonWaitsForALateLibThenGivesUp() {
        val own = listOf(g("fceumm", "aaaa", "A"), g("mgba", "cccc", "B"))
        val libs = mapOf("a" to listOf(g("fceumm", "aaaa")))
        assertEquals(listOf("b"), Lobby.missingLibs(listOf("a", "b"), libs))
        assertNull(Lobby.commonIfReady(own, listOf("a", "b"), libs, 0) { true })
        assertNull(Lobby.commonIfReady(own, listOf("a", "b"), libs, Lobby.COMMON_WAIT_MS - 1) { true })
        // gave up: computed with what it has (the missing player is left out), not an empty list
        assertEquals(listOf("A"), Lobby.commonIfReady(own, listOf("a", "b"), libs, Lobby.COMMON_WAIT_MS) { true }?.map { it.title })
        // late lib arrives: computed at once
        val all = libs + ("b" to listOf(g("fceumm", "aaaa"), g("mgba", "cccc")))
        // player a lacks "B", so only "A" is common even once b's library is in
        assertEquals(listOf("A"), Lobby.commonIfReady(own, listOf("a", "b"), all, 0) { true }?.map { it.title })
        assertEquals(2, Lobby.commonIfReady(own, emptyList(), emptyMap(), 0) { true }?.size)
    }

    // ---- D3: who may speak ----

    @Test fun aTokenIsOnlyTrustedFromItsOwnPeer() {
        val r = table()
        assertTrue(r.owns("a", 1)); assertFalse(r.owns("a", 2)); assertFalse(r.owns("zzz", 1)); assertFalse(r.owns("", 1))
        assertFalse(r.disconnected(1).owns("a", 1))
    }

    @Test fun spectatorsKeepTheirSuggestion() {
        val r = pre().hello("a", 1, 1, false).hello("w", 2, 1, true).suggest("w", g("fceumm", "1"))
        assertEquals(listOf("w"), r.picks.map { it.token })
    }

    // ---- D5: unknown crc ----

    @Test fun emptyCrcMatchesOnEitherSideAndExactWins() {
        data class G(val core: String, val crc: String)
        val items = listOf(G("fceumm", ""), G("fceumm", "AAAA"), G("mgba", "1"))
        assertEquals(G("fceumm", "AAAA"), Lobby.findMatch(items, "fceumm", "aaaa", { it.core }, { it.crc }))
        assertEquals(G("fceumm", ""), Lobby.findMatch(items, "fceumm", "ffff", { it.core }, { it.crc }))   // library entry has no crc: unknown
        assertEquals(G("fceumm", ""), Lobby.findMatch(items, "fceumm", "", { it.core }, { it.crc }))
        assertNull(Lobby.findMatch(items, "snes9x", "", { it.core }, { it.crc }))
        assertNull(Lobby.findMatch(listOf(G("mgba", "1")), "mgba", "2", { it.core }, { it.crc }))
        assertTrue(Lobby.crcMatches("", "x") && Lobby.crcMatches("AB", "ab") && !Lobby.crcMatches("a", "b"))
        // what the host offered (an entry with an empty crc) resolves for a guest whose copy has one
        val offered = g("fceumm", "", "A")
        assertEquals(1, Lobby.common(listOf(offered), listOf(listOf(g("fceumm", "dead")))) { true }.size)
    }

    // ---- D6: seat limits ----

    @Test fun demotedPlayersAreReseatedInJoinOrderWhenTheNextGameHasRoom() {
        var r = pre().hello("a", 1, 1, false).hello("b", 2, 2, false).hello("c", 3, 1, false).hello("w", 4, 1, true)   // a:0 b:1,2 c:3 w watches
        r = r.choose(g("two", "1"), 2)
        assertEquals(listOf(listOf(0), listOf(1), emptyList<Int>(), emptyList()), r.members.map { it.slots })
        assertEquals(mapOf("c" to 1), r.demoted)   // b keeps the seat it still has; c has none and is remembered
        assertTrue(r.members[2].spectator)
        val back = r.backToPicking()
        assertTrue(back.members[2].spectator); assertEquals(r.demoted, back.demoted)   // stays a watcher while picking
        val four = back.choose(g("four", "2"), 4)
        assertFalse(four.members[2].spectator); assertEquals(listOf(2), four.members[2].slots)   // c is back, in join order
        assertTrue(four.members[3].spectator); assertTrue(four.members[3].slots.isEmpty())      // the real watcher never gets a seat
        assertTrue(four.demoted.isEmpty())
    }

    @Test fun demotedKeepTheirCouchCountAndLeaversAreForgotten() {
        var r = pre().hello("a", 1, 1, false).hello("b", 2, 2, false)   // a:0 b:1,2
        r = r.choose(g("one", "1"), 1)
        assertEquals(mapOf("b" to 2), r.demoted)
        val again = r.backToPicking().choose(g("four", "2"), 4)
        assertEquals(listOf(1, 2), again.members[1].slots)
        assertTrue(r.disconnected(2).demoted.isEmpty())
    }
}
