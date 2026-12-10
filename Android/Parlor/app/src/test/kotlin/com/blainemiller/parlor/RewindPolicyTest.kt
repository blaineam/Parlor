// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor

import kotlin.test.*

class RewindPolicyTest {
    @Test fun eightBitHasBothTiers() {
        val p = RewindPolicy.plan("nes", RewindLevel.SHORT, 60.0, 30_000)!!
        assertEquals(1, p.fineInterval); assertEquals(120, p.coarseInterval)
        assertEquals(1800L, p.fineMaxFrames); assertEquals(18000L, p.coarseMaxFrames)
        assertTrue(p.holdAvailable && p.jumpAvailable)
    }
    @Test fun heavySystemsAreOffByDefaultAndJumpOnly() {
        assertEquals(RewindLevel.OFF, RewindPolicy.profile("n64").defaultLevel)
        val p = RewindPolicy.plan("n64", RewindLevel.SHORT, 60.0, 1_000_000)!!
        assertFalse(p.holdAvailable); assertTrue(p.jumpAvailable); assertEquals(0L, p.fineMaxFrames)
    }
    @Test fun offAndHugeStatesGiveNoPlan() {
        assertNull(RewindPolicy.plan("nes", RewindLevel.OFF, 60.0, 30_000))
        assertNull(RewindPolicy.plan("nes", RewindLevel.SHORT, 60.0, 0))
        assertNull(RewindPolicy.plan("psp", RewindLevel.LONG, 60.0, 40_000_000))
        assertNull(RewindPolicy.plan("flash", RewindLevel.SHORT, 60.0, 30_000))
    }
    @Test fun budgetGrowsToHoldSeveralStates() {
        val p = RewindPolicy.plan("psx", RewindLevel.SHORT, 60.0, 4_000_000)!!
        assertEquals(32L shl 20, p.budgetBytes)
        assertEquals(2, RewindPolicy.stepsPerTick(1)); assertEquals(1, RewindPolicy.stepsPerTick(6))
    }
    @Test fun parse() { assertEquals(RewindLevel.LONG, RewindLevel.parse("long")); assertNull(RewindLevel.parse("x")) }
}
