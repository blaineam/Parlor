// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.ra

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class RaSnapshotsTest {
    private fun snap(id: Int, at: Long) = RaSnapshot(
        RaSummary(id, "Fixture Quest $id", "http://x/Badge/1.png", 2, 1, 10, 5, true),
        listOf(RaAchievement(1, "Always on", "Two seconds in", 5, 0, true, false, 1700000000, "", "http://x/Badge/00001.png"),
               RaAchievement(2, "Hidden", "Find it", 5, 1, false, false, 0, "3/10", "http://x/Badge/00002.png")), at)

    private fun tmp() = File.createTempFile("rasnap", "d").let { it.delete(); it.mkdirs(); it }

    @Test fun roundTripsEverythingTheListShows() {
        val s = snap(4242, 100)
        assertEquals(s, RaSnapshots.decode(RaSnapshots.encode(s)))
    }
    @Test fun savesLoadsAndOrdersMostRecentFirst() {
        val d = tmp(); val store = RaSnapshots(d)
        store.save(snap(1, 10)); store.save(snap(2, 30)); store.save(snap(3, 20))
        assertEquals(listOf(2, 3, 1), store.all().map { it.summary.gameId })
        assertEquals("Fixture Quest 3", store.load(3)?.summary?.title)
        assertNull(store.load(99))
    }
    @Test fun aDamagedFileIsSkippedNotFatal() {
        val d = tmp(); val store = RaSnapshots(d)
        store.save(snap(1, 10)); File(d, "snapshots/2.json").writeText("{not json")
        assertEquals(listOf(1), store.all().map { it.summary.gameId })
    }
    @Test fun clearingRemovesWhatHoldsUnlockTimes() {
        val d = tmp(); val store = RaSnapshots(d)
        store.save(snap(1, 10)); store.clear()
        assertTrue(store.all().isEmpty())
    }
    @Test fun noAccountDetailIsStored() {
        val d = tmp(); RaSnapshots(d).save(snap(1, 10))
        val text = File(d, "snapshots/1.json").readText()
        assertFalse(text.contains("token", true)); assertFalse(text.contains("user", true))
    }
    @Test fun badgeNamesAreHashesOfTheAddress() {
        val a = RaSnapshots.badgeName("https://media.retroachievements.org/Badge/00001.png")
        assertEquals(a, RaSnapshots.badgeName("https://media.retroachievements.org/Badge/00001.png"))
        assertFalse(a == RaSnapshots.badgeName("https://media.retroachievements.org/Badge/00002.png"))
        assertFalse(a.contains("retroachievements"))
    }
}
