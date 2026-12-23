// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.netplay

import org.json.JSONArray
import org.json.JSONObject
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

/** Nothing in common: one player's game for the whole room (docs/NETPLAY.md, "Anyone's library"). The same rules, case for case, as `roster.rs` and `RoomShelfTests.swift`. */
class RoomShelfTest {
    private val both = listOf(CAP_SEAT, CAP_STREAM)
    private val seat = listOf(CAP_SEAT)
    private fun g(core: String, title: String, crc: String = "", sys: String = "n64") = LibEntry(core, crc, title, sys)
    private fun room(vararg caps: List<String>?, couch: List<Int> = emptyList()): Roster {
        var r = Roster(pre = true)
        caps.forEachIndexed { i, c -> r = r.hello("p$i", i, couch.getOrElse(i) { 1 }, false).setCaps("p$i", c) }
        return r
    }
    private fun wire(r: Roster) = assertNotNull(Roster.decode(JSONObject(r.toJson().toString())))

    @Test fun theShelvesOpenOnlyWhenNothingIsInCommonAndSayWhyWhenTheyCannot() {
        assertEquals(Shelf.Open, Lobby.shelf(room(both, seat).members, 0))
        assertEquals(Shelf.Closed, Lobby.shelf(room(both, seat).members, 1))      // games in common: pick from those, as before
        assertEquals(Shelf.Closed, Lobby.shelf(room(both).members, 0))            // alone in the room
        assertEquals(Shelf.Old, Lobby.shelf(room(both, null).members, 0))
        assertEquals(Shelf.Tv, Lobby.shelf(room(both, emptyList()).members, 0))
        assertEquals(Shelf.Off, Lobby.shelf(room(seat, seat).members, 0))         // two Android phones
        assertEquals(Shelf.Open, Lobby.shelf(room(both, both).hello("w", 9, 1, true).members, 0))   // a watcher does not decide
    }

    @Test fun rowsSayWhoseLibraryAGameIsFrom() {
        val shelves = mapOf("p0" to listOf(g("a", "Zed")), "p1" to listOf(g("a", "alpha"), g("b", "Zed")), "p2" to listOf(g("c", "Cannot stream")), "gone" to listOf(g("d", "Left")))
        assertTrue(Lobby.shelfRows(room(both, both, seat), shelves).isEmpty())
        val rows = Lobby.shelfRows(room(both, both, seat).copy(shelf = Shelf.Open), shelves)
        assertEquals(listOf("alpha p1", "Zed p0", "Zed p1"), rows.map { "${it.game.title} ${it.own}" })
        val open = room(both, both, seat).copy(shelf = Shelf.Open)
        assertEquals(listOf("alpha p1", "Zed p1"), Lobby.shelfRows(open, shelves, listOf(g("a", "Zed"))).map { "${it.game.title} ${it.own}" })   // the free games everyone has are listed once
        assertEquals(2, Lobby.search(rows, " ZE ").size); assertEquals(3, Lobby.search(rows, "").size)
    }

    @Test fun onlyAListedGameOfSomeoneWhoCanStreamItIsPicked() {
        val closed = room(both, both, seat)
        val shelf = listOf(g("pcsx_rearmed", "Disc one", sys = "psx"), g("pcsx_rearmed", "Disc two", sys = "psx"))
        assertTrue(closed.suggestFrom("p0", "p1", shelf[1], shelf).picks.isEmpty())
        val r = closed.copy(shelf = Shelf.Open)
        assertTrue(r.suggestFrom("p0", "p1", g("x", "Nope"), shelf).picks.isEmpty())
        assertTrue(r.suggestFrom("p0", "p2", shelf[1], shelf).picks.isEmpty())
        val s = r.suggestFrom("p2", "p1", shelf[1], shelf)
        assertEquals(Pick("p2", "pcsx_rearmed", "", "Disc two", "psx", "p1"), s.picks.single())   // no crc: the title decides, and the owner rides along
        assertEquals(s.picks, wire(s).picks); assertEquals(Shelf.Open, wire(s).shelf)
        assertTrue(s.disconnected(1).picks.isEmpty())                               // their game leaves with them
        assertEquals(r, r.chooseStream("p2", shelf[1], 2, shelf))
        val c = s.chooseStream("p1", shelf[1], 2, shelf)
        assertEquals("Disc two" to "p1", c.title to c.own)
        assertTrue(c.picks.isEmpty()); assertFalse(c.pre); assertEquals(Shelf.Closed, c.shelf)
        assertEquals(listOf(listOf(1), listOf(0), emptyList()), c.members.map { it.slots })   // the owner first; the third watches a two-player game
        assertEquals(mapOf("p2" to 1), c.demoted)
    }

    @Test fun aStreamedGameGivesOneControllerPerOtherDeviceAndTheCouchesBack() {
        val four = g("n64", "Four player", "1")
        var r = room(both, both, both, couch = listOf(2, 1, 1)).copy(shelf = Shelf.Open).chooseStream("p2", four, 4, listOf(four))
        assertEquals(listOf(listOf(1), listOf(2), listOf(0)), r.members.map { it.slots })
        r = r.setCouch("p2", 2).setCouch("p0", 2)
        assertEquals(1, r.members[0].slots.size)                                    // a streamed seat is one controller
        r = r.started()
        assertEquals(listOf(listOf(2), listOf(3), listOf(0, 1)), r.members.map { it.slots })
        assertEquals("p2", wire(r).own); assertEquals(r.members, wire(r).members)
        r = r.disconnected(1).hello("late", 7, 1, false).hello("fan", 8, 1, true).endStream()
        assertTrue(r.pre); assertFalse(r.started); assertFalse(r.streaming)
        assertEquals(listOf("p0", "p2", "late", "fan"), r.members.map { it.token }) // someone who dropped out is not held a seat
        assertEquals(listOf(2, 1, 1, 0), r.members.map { it.slots.size })           // p0's couch is back, the latecomer plays now, the watcher still watches
        assertEquals(r, r.endStream())
    }

    @Test fun afterAOnePlayerGameEveryoneIsAPlayerAgain() {
        val solo = g("mgba", "Solo", "2", "gba")
        var r = room(both, both, couch = listOf(2, 1)).copy(shelf = Shelf.Open).chooseStream("p1", solo, Lobby.ports("gba"), listOf(solo))
        assertEquals(listOf(true, false), r.members.map { it.spectator })
        r = r.setReady("p1", true)
        assertTrue(r.allReady)
        r = r.started().endStream()
        assertEquals(listOf(2, 1), r.members.map { it.slots.size })
        assertTrue(r.players.none { it.ready }); assertEquals(2, r.players.size)
        assertEquals(Shelf.Open, Lobby.shelf(r.members, 0))                         // a lone player left seated would close it
    }

    /** The relay drops a message over 16 KB without a word: a big library used to vanish and leave the room with nothing in common. */
    @Test fun aLongListGoesOutInPagesUnderTheRelaysLimitAndComesBackWhole() {
        val games = (0 until 900).map { g("mednafen_supergrafx", "%04d ".format(it) + "ゲ".repeat(50), "%08x".format(it)) }
        val pages = Control.pages("shelf", "tok", games)
        assertTrue(pages.size > 5)
        for (p in pages) assertTrue(JSONObject().put("t", "msg").put("to", 3).put("data", p).toString().toByteArray().size < 16 * 1024)
        val rx = GamePages()
        pages.forEachIndexed { i, p -> val whole = rx.add(JSONObject(p.toString()), Lobby.MAX_SHELF); if (i < pages.size - 1) assertNull(whole) else assertEquals(games, whole) }
        assertNull(rx.add(pages[0], Lobby.MAX_SHELF)); assertNull(rx.add(pages[1], Lobby.MAX_SHELF))
        val short = Control.pages("shelf", "tok", games.take(2)).single()
        assertFalse(short.has("n"))                                                 // one page is the message older builds know
        assertEquals(2, rx.add(short, Lobby.MAX_SHELF)?.size)                       // a new list replaces one that was cut short
        assertNull(rx.add(pages.last(), Lobby.MAX_SHELF))                           // a tail without its head is not a list
        assertEquals(1, Control.pages("lib", "tok", emptyList()).size)              // an empty list is still told
    }

    @Test fun theWayInIsAlwaysTheRelaysOwnPage() {
        assertEquals("https://${InviteLink.RELAY_HOST}/seat/?c=ABCD#s=SECRET123", Lobby.seatInvite("ABCD", "SECRET123")?.let(InviteLink::guestPage))
        for ((c, s) in listOf("" to "X", "ABCD" to "", "AB&x=1" to "X", "ABCD" to "a#b", "https://evil" to "X", "ABCDEFGHIJK" to "X")) assertNull(Lobby.seatInvite(c, s))
    }

    @Test fun anOlderRosterHasNoneOfIt() {
        val r = assertNotNull(Roster.decode(JSONObject("""{"k":"pl","t":"roster","game":{"core":"fceumm"},"members":[{"tok":"a","peer":1}]}""")))
        assertFalse(r.streaming); assertEquals(Shelf.Closed, r.shelf); assertNull(r.members[0].caps)
        assertFalse(r.toJson().has("shelf")); assertFalse(r.toJson().getJSONObject("game").has("own")); assertFalse(r.toJson().getJSONArray("members").getJSONObject(0).has("cap"))
        assertEquals(listOf(CAP_SEAT), Roster.decodeCaps(Control.hello("t", 1, false, "", "").getJSONArray("cap")))
        assertEquals(8, Roster.decodeCaps(JSONArray(List(50) { "x" }))?.size)
    }
}
