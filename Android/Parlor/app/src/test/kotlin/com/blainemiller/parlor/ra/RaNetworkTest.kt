// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.ra

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.util.concurrent.CountDownLatch

class RaNetworkTest {
    @get:Rule val tmp = TemporaryFolder()

    @Test fun formFieldsDecode() {
        assertEquals("a b", RaNetwork.field("u", "r=x&u=a%20b&t=SECRET"))
        assertNull(RaNetwork.field("zz", "r=x"))
        assertEquals("r=x&u=me", RaNetwork.without("t", "r=x&t=SECRET&u=me"))
    }

    /** No network: a submission is queued (without its token) and survives a restart of the app. */
    @Test fun offlineSubmissionIsQueuedWithoutTheToken() {
        val net = RaNetwork(tmp.newFolder("ra")) { null }
        val done = CountDownLatch(1); var status = -1
        net.perform("http://127.0.0.1:1/dorequest.php", "r=awardachievement&u=me&t=SECRETTOKEN&a=7&h=1&m=abc") { s, _ -> status = s; done.countDown() }
        done.await()
        assertEquals(0, status)
        val q = net.outbox()
        assertEquals(1, q.size)
        assertEquals("me", q[0].user)
        assertFalse(q[0].body.contains("SECRETTOKEN"))
        assertTrue(q[0].body.contains("a=7"))
        // the same unlock is never queued twice
        val again = CountDownLatch(1)
        net.perform("http://127.0.0.1:1/dorequest.php", "r=awardachievement&u=me&t=OTHER&a=7&h=1&m=abc") { _, _ -> again.countDown() }
        again.await()
        assertEquals(1, net.outbox().size)
        // a fresh instance reads the same file
        assertEquals(1, RaNetwork(tmp.root.resolve("ra")) { null }.outbox().size)
    }

    /** An offline session must not re-announce what was already earned offline. */
    @Test fun offlineStartSessionMergesLocalUnlocks() {
        val dir = tmp.newFolder("ra2")
        val net = RaNetwork(dir) { null }
        java.io.File(dir, "cache/startsession-1").writeText("""{"Success":true,"Unlocks":[],"HardcoreUnlocks":[]}""")
        val d1 = CountDownLatch(1)
        net.perform("http://127.0.0.1:1/dorequest.php", "r=awardachievement&u=me&t=T&a=5&h=0&m=x") { _, _ -> d1.countDown() }; d1.await()
        var body = ""; val d2 = CountDownLatch(1)
        net.perform("http://127.0.0.1:1/dorequest.php", "r=startsession&g=1&u=me&t=T") { s, b -> assertEquals(200, s); body = String(b!!); d2.countDown() }; d2.await()
        assertTrue(body, body.contains("\"ID\":5"))
    }
}
