// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.netplay

import com.blainemiller.parlor.R
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class UiMsgTest {
    @Test fun theAllowListSentencesBecomeTranslatedResources() {
        val u = UiMsg.fromAllow("Remote play hasn't been tested with the foo core yet, so it isn't available.")
        assertEquals(R.string.np_allow_unknown, u.res); assertEquals(listOf<Any>("foo"), u.args); assertNull(u.raw)
        assertEquals(R.string.np_allow_blocked_gba, UiMsg.fromAllow("Remote play is off for the mgba core: the GBA emulation does not replay a frame identically after a state is loaded").res)
        assertEquals(R.string.np_allow_blocked, UiMsg.fromAllow("Remote play is off for the handy core: re-running a frame gives a different result").res)
        assertEquals(R.string.np_allow_platform, UiMsg.fromAllow("The fceumm core has not been proven to play identically on these different kinds of device (for example a Mac and an iPhone), so everyone needs to be on the same kind of device for this game.").res)
        assertEquals(R.string.np_allow_native, UiMsg.fromAllow("The fceumm core works for remote play between devices running the same version of Parlor, but not yet with browser guests.").res)
    }
    @Test fun anythingElseIsShownAsGiven() {
        val u = UiMsg.fromAllow("something a newer host said"); assertEquals(0, u.res); assertEquals("something a newer host said", u.raw)
    }
}
