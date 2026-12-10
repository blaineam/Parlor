// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.netplay

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertTrue

class RosterTest {
    private fun room() = Roster(core = "fceumm", title = "Game", crc = "abcd1234", maxPlayers = 4)

    @Test fun seatsAreHandedOutInJoinOrder() {
        val r = room().hello("a", 1, 1, false, PLATFORM).hello("b", 2, 2, false, PLATFORM).hello("c", 3, 1, false, PLATFORM)
        assertEquals(listOf(0), r.members[0].slots)
        assertEquals(listOf(1, 2), r.members[1].slots)
        assertEquals(listOf(3), r.members[2].slots)
        assertTrue(r.freeSlots.isEmpty())
    }

    @Test fun aFullTableWatches() {
        val r = room().hello("a", 1, 4, false).hello("b", 2, 1, false)
        assertTrue(r.members[1].spectator); assertTrue(r.members[1].ready); assertTrue(r.members[1].slots.isEmpty())
    }

    @Test fun rejoinKeepsTheSeat() {
        val r = room().hello("a", 1, 1, false).hello("b", 2, 1, false).hello("b", 9, 1, false)
        assertEquals(2, r.members.size)
        assertEquals(9, r.members[1].peerId); assertEquals(listOf(1), r.members[1].slots)
    }

    @Test fun couchChangeReseats() {
        var r = room().hello("a", 1, 1, false).hello("b", 2, 1, false)
        r = r.setCouch("a", 2)
        assertEquals(listOf(0, 2), r.members[0].slots)      // a's own seat is released first, then the first two free slots (b keeps slot 1)
    }

    @Test fun readyAndStartCompactSeats() {
        var r = room().hello("a", 1, 1, false).hello("b", 2, 1, false).hello("w", 3, 1, true)
        assertFalse(r.allReady)
        r = r.setReady("a", true).setReady("b", true)
        assertTrue(r.allReady)                               // the watcher never blocks the start
        r = r.copy(members = r.members.map { if (it.token == "a") it.copy(slots = listOf(2)) else it }).started()
        assertTrue(r.started)
        assertEquals(listOf(0), r.members[0].slots); assertEquals(listOf(1), r.members[1].slots)
    }

    @Test fun leavingBeforeTheMatchFreesTheSeatButDuringItKeepsIt() {
        val r = room().hello("a", 1, 1, false).hello("b", 2, 1, false)
        assertEquals(1, r.disconnected(2).members.size)
        val running = r.started().disconnected(2)
        assertEquals(2, running.members.size); assertEquals(-1, running.members[1].peerId)
        assertEquals(listOf(1), running.members[1].slots)
    }

    @Test fun latecomersToARunningMatchOnlyWatch() {
        val r = room().hello("a", 1, 1, false).started().hello("late", 5, 1, false)
        assertTrue(r.members[1].spectator)
    }

    @Test fun rosterSurvivesTheWire() {
        val r = room().hello("a", 1, 2, false, PLATFORM).hello("b", 2, 1, true, "ios-arm64").copy(started = true)
        val back = assertNotNull(Roster.decode(org.json.JSONObject(r.toJson().toString())))
        assertEquals(r, back)
    }

    @Test fun strangersCannotInflateTheRoster() {
        val j = org.json.JSONObject().put("game", org.json.JSONObject().put("core", "x").put("max", 99)).put("members", org.json.JSONArray().also { a ->
            repeat(40) { a.put(org.json.JSONObject().put("tok", "t$it").put("slots", org.json.JSONArray(listOf(7, 0)))) }
            a.put(org.json.JSONObject().put("tok", "x".repeat(65)))
        })
        val r = assertNotNull(Roster.decode(j))
        assertEquals(4, r.maxPlayers); assertEquals(16, r.members.size)
        assertEquals(listOf(0), r.members[0].slots)          // slot 7 is out of range and dropped
    }

    @Test fun controlMessagesCarryTheTokenAndPlatform() {
        val h = Control.hello("tok", 2, false, "fceumm", "abcd")
        assertEquals("pl", h.getString("k")); assertEquals("hello", h.getString("t")); assertEquals(PLATFORM, h.getString("plat")); assertEquals(2, h.getInt("couch"))
        assertEquals("refuse", Control.refuse("tok", "why").getString("t"))
    }
}
