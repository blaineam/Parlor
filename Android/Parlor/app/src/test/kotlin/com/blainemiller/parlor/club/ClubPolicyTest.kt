// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.club

import com.blainemiller.parlor.RewindLevel
import com.blainemiller.parlor.RewindPolicy
import java.io.File
import kotlin.test.*

/** The free limits, in both builds: the Apple app's, whatever was saved on the device. */
class ClubPolicyTest {
    @Test fun theLimitsAreTheAppleApps() {
        val swift = File(System.getProperty("user.dir"), "../../../Apple/Parlor/Sources/Store/Core/ClubPolicy.swift").readText()
        val lines = swift.lines().map { it.trim() }
        assertTrue("static let freeManualSlots = ${ClubPolicy.FREE_SLOTS}" in lines)
        assertTrue("static let memberManualSlots = ${ClubPolicy.MEMBER_SLOTS}" in lines)
        assertTrue("rewindJumpSeconds >= 60" in swift, "Apple's 60 s rule changed: check FREE_JUMP")
        assertTrue("open || existing.contains(n) || existing.count < freeManualSlots" in swift, "Apple's slot rule changed: check canSaveSlot")
    }
    @Test fun aBuildThatDoesNotSellTheClubHasNoneOfIt() {
        assertEquals(Access.ABSENT, ClubPolicy.access(onSale = false, member = false))
        assertEquals(Access.ABSENT, ClubPolicy.access(onSale = false, member = true))
        assertEquals(Access.LOCKED, ClubPolicy.access(onSale = true, member = false))
        assertEquals(Access.OPEN, ClubPolicy.access(onSale = true, member = true))
    }
    @Test fun aFourthSlotNeedsTheClubAndAnExistingOneNeverDoes() {
        assertTrue(ClubPolicy.canSaveSlot(4, setOf(1, 2), false))
        assertFalse(ClubPolicy.canSaveSlot(4, setOf(1, 2, 3), false))
        assertTrue(ClubPolicy.canSaveSlot(2, setOf(1, 2, 3), false))
        assertTrue(ClubPolicy.canSaveSlot(7, setOf(1, 2, 3, 4, 5, 6), true))
        assertTrue(ClubPolicy.canSaveSlot(5, setOf(1, 2, 3, 4, 5), false), "a lapsed member can still save over")
        assertEquals(listOf(1, 2, 3), ClubPolicy.slots(emptySet(), false))
        assertEquals(listOf(1, 2, 3, 7), ClubPolicy.slots(setOf(1, 7), false), "a lapsed member keeps every slot that holds a save")
        assertEquals((1..12).toList(), ClubPolicy.slots(emptySet(), true))
    }
    @Test fun freeRewindIsShortAndGoesBack30SecondsAtMost() {
        assertEquals(RewindLevel.SHORT, ClubPolicy.rewindLevel(RewindLevel.LONG, false))
        assertEquals(RewindLevel.OFF, ClubPolicy.rewindLevel(RewindLevel.OFF, false))
        assertEquals(RewindLevel.LONG, ClubPolicy.rewindLevel(RewindLevel.LONG, true))
        assertEquals(listOf(RewindLevel.OFF, RewindLevel.SHORT), ClubPolicy.rewindLevels(false))
        assertEquals(RewindLevel.entries.toList(), ClubPolicy.rewindLevels(true))
        assertEquals(30, ClubPolicy.jumpSeconds(60, false)); assertEquals(10, ClubPolicy.jumpSeconds(10, false)); assertEquals(60, ClubPolicy.jumpSeconds(60, true))
        assertEquals(listOf(10, 30), ClubPolicy.jumpSteps(false)); assertEquals(RewindPolicy.JUMP_STEPS, ClubPolicy.jumpSteps(true))
    }
}
