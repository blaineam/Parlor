// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.netplay

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SeatUrlTest {
    @Test fun seatPageOnTheRelayLoads() {
        assertTrue(seatUrlAllowed("https://tether-relay.wemiller.workers.dev/seat/?c=ZX92#s=ABCD2345"))
        assertTrue(seatUrlAllowed("https://TETHER-RELAY.wemiller.workers.dev/seat/"))
    }
    @Test fun everythingElseIsRefused() {
        assertFalse(seatUrlAllowed("http://tether-relay.wemiller.workers.dev/seat/?c=ZX92"))
        assertFalse(seatUrlAllowed("https://evil.example/seat/?c=ZX92"))
        assertFalse(seatUrlAllowed("https://tether-relay.wemiller.workers.dev.evil.example/seat/"))
        assertFalse(seatUrlAllowed("https://tether-relay.wemiller.workers.dev/parlor/?c=ZX92"))
        assertFalse(seatUrlAllowed("neonparlor://seat?c=ZX92&s=ABCD2345"))
        assertFalse(seatUrlAllowed("file:///data/data/com.blainemiller.parlor/x"))
        assertFalse(seatUrlAllowed("javascript:alert(1)"))
        assertFalse(seatUrlAllowed(null))
    }
    @Test fun theLoadedAddressIsTheInviteOnTheRelay() {
        assertEquals("https://tether-relay.wemiller.workers.dev/seat/?c=ZX92#s=ABCD2345", InviteLink.guestPage(InviteLink.parse("neonparlor://seat?c=zx92&s=ABCD2345")!!))
        assertTrue(seatUrlAllowed(InviteLink.guestPage(Invite("ZX92", "ABCD2345", seat = true))))
    }
}
