// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.club

import com.blainemiller.parlor.RewindLevel
import com.blainemiller.parlor.RewindPolicy

/** ABSENT: not in this build, and nothing says so. LOCKED: shown with a lock that opens the club screen. OPEN: a member uses it. */
enum class Access { ABSENT, LOCKED, OPEN }

/**
 * The free limits, the same as the Apple app's (a unit test reads ClubPolicy.swift). They hold in every build: a build that does not sell the
 * club (the Google Play edition, or a direct build with the switch off) simply does not have the club's features, so no build gives one away.
 * A saved choice (long rewind, 60 seconds, slot 7) is never deleted, only not used until there is a membership.
 */
object ClubPolicy {
    const val FREE_SLOTS = 3
    const val MEMBER_SLOTS = 12
    const val FREE_JUMP = 30

    fun access(onSale: Boolean, member: Boolean): Access = if (!onSale) Access.ABSENT else if (member) Access.OPEN else Access.LOCKED

    /** Creating slot [n] is refused only past the free count; overwriting (and loading) a slot that exists always works. */
    fun canSaveSlot(n: Int, existing: Set<Int>, open: Boolean): Boolean = open || n in existing || existing.size < FREE_SLOTS
    /** The slots shown: a member's twelve, or the free three and any slot that already holds a save. */
    fun slots(existing: Set<Int>, open: Boolean): List<Int> = (1..MEMBER_SLOTS).filter { open || it <= FREE_SLOTS || it in existing }

    fun rewindLevel(saved: RewindLevel, open: Boolean): RewindLevel = if (saved == RewindLevel.LONG && !open) RewindLevel.SHORT else saved
    fun rewindLevels(open: Boolean): List<RewindLevel> = RewindLevel.entries.filter { rewindLevel(it, open) == it }
    fun jumpSeconds(saved: Int, open: Boolean): Int = if (open) saved else minOf(saved, FREE_JUMP)
    fun jumpSteps(open: Boolean): List<Int> = RewindPolicy.JUMP_STEPS.filter { jumpSeconds(it, open) == it }
}
