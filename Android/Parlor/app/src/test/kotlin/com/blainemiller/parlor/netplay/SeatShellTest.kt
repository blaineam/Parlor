// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.netplay

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class SeatShellTest {
    private val base = "https://tether-relay.wemiller.workers.dev/seat/?c=ZX92#s=ABCD2345"

    @Test fun detailsOffSaysDebugZeroSoAStoredOneCannotWin() = assertEquals("https://tether-relay.wemiller.workers.dev/seat/?c=ZX92&debug=0#s=ABCD2345", seatPageUrl(base, false))
    @Test fun detailsOnAddsDebugBeforeTheSecret() = assertEquals("https://tether-relay.wemiller.workers.dev/seat/?c=ZX92&debug=1#s=ABCD2345", seatPageUrl(base, true))
    @Test fun detailsOnIsIdempotentAndOffRemovesIt() {
        val on = seatPageUrl(base, true)
        assertEquals(on, seatPageUrl(on, true))
        val off = seatPageUrl(base, false)
        assertEquals(off, seatPageUrl(on, false))
        assertEquals(on, seatPageUrl(off, true))
    }
    @Test fun noQueryAndNoFragment() {
        assertEquals("https://x/seat/?debug=1", seatPageUrl("https://x/seat/", true))
        assertEquals("https://x/seat/?debug=0", seatPageUrl("https://x/seat/?debug=1", false))
        assertEquals("https://x/seat/?debug=0", seatPageUrl("https://x/seat/", false))
        assertEquals("https://x/seat/?a=1&debug=1#s=A", seatPageUrl("https://x/seat/?debug=0&a=1#s=A", true))
        assertEquals("https://x/seat/?debug=1#s=A", seatPageUrl("https://x/seat/#s=A", true))
    }
    @Test fun theDetailsAddressIsStillAllowedInTheSeatWebView() {
        assertTrue(seatUrlAllowed(seatPageUrl(base, true)))
    }

    private val own = "com.blainemiller.parlor"
    @Test fun noBrowserMeansCopyTheLink() {
        assertEquals(BrowserPlan.CopyLink, planBrowserOpen(emptyList(), null, own))
        assertEquals(BrowserPlan.CopyLink, planBrowserOpen(listOf(own), own, own))   // only Parlor itself handles https: still no dead end
    }
    @Test fun defaultBrowserGoesDirect() = assertEquals(BrowserPlan.Direct("org.mozilla.firefox"), planBrowserOpen(listOf("com.android.chrome", "org.mozilla.firefox", own), "org.mozilla.firefox", own))
    @Test fun aSingleBrowserGoesDirectEvenWithoutADefault() = assertEquals(BrowserPlan.Direct("com.android.chrome"), planBrowserOpen(listOf(own, "com.android.chrome", "com.android.chrome"), null, own))
    @Test fun severalBrowsersAndNoDefaultAsks() = assertEquals(BrowserPlan.Chooser, planBrowserOpen(listOf("com.android.chrome", "org.mozilla.firefox"), null, own))
    @Test fun aDefaultThatIsParlorIsIgnored() = assertEquals(BrowserPlan.Direct("com.android.chrome"), planBrowserOpen(listOf(own, "com.android.chrome"), own, own))
}
