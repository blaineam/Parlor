// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.netplay

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class InviteLinkTest {
    private val h = InviteLink.RELAY_HOST
    @Test fun roomLink() = assertEquals(Invite("K7QM"), InviteLink.parse("https://$h/parlor/?c=k7qm"))
    @Test fun roomLinkWithoutTrailingSlash() = assertEquals(Invite("K7QM"), InviteLink.parse("https://$h/parlor?c=K7QM"))
    @Test fun seatLinkSecretInFragment() = assertEquals(Invite("K7QM", "ABCD2345", true), InviteLink.parse("https://$h/seat/?c=K7QM#s=ABCD2345"))
    @Test fun appSchemeSeat() = assertEquals(Invite("K7QM", "ZZ99", true), InviteLink.parse("neonparlor://seat?c=K7QM&s=ZZ99"))
    @Test fun appSchemeJoin() = assertEquals(Invite("K7QM"), InviteLink.parse("neonparlor://join?c=K7QM"))
    @Test fun otherHostRefused() = assertNull(InviteLink.parse("https://evil.example/parlor/?c=K7QM"))
    @Test fun lookalikeHostRefused() = assertNull(InviteLink.parse("https://$h.evil.example/parlor/?c=K7QM"))
    @Test fun badCodes() { assertNull(InviteLink.parse("https://$h/parlor/?c=AB")); assertNull(InviteLink.parse("https://$h/parlor/?c=ABCDEFGHIJ")); assertNull(InviteLink.parse("https://$h/parlor/")) }
    @Test fun badSecretRefused() { assertNull(InviteLink.parse("neonparlor://seat?c=K7QM&s=a%20b")); assertNull(InviteLink.parse("neonparlor://seat?c=K7QM&s=" + "A".repeat(33))) }
    @Test fun unknownPathAndGarbage() { assertNull(InviteLink.parse("https://$h/other/?c=K7QM")); assertNull(InviteLink.parse("not a url")); assertNull(InviteLink.parse(null)) }
    @Test fun guestPage() {
        assertEquals("https://$h/parlor/?c=K7QM", InviteLink.guestPage(Invite("K7QM")))
        assertEquals("https://$h/seat/?c=K7QM#s=ABCD", InviteLink.guestPage(Invite("K7QM", "ABCD", true)))
    }
    @Test fun normalizeStripsPunctuation() = assertEquals("K7QM", InviteLink.normalize(" k7-qm "))
}
