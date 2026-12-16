// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.flash

import kotlin.test.*

class FlashLaunchTest {
    @Test fun aDifferentMovieReplacesTheOpenOne() =
        assertEquals(FlashLaunch.Action.Replace, FlashLaunch.onNewIntent("a", "/g/a/a.swf", "b", "/g/b/b.swf"))

    @Test fun theSameMovieIsKept() =
        assertEquals(FlashLaunch.Action.Keep, FlashLaunch.onNewIntent("a", "/g/a/a.swf", "a", "/g/a/a.swf"))

    @Test fun theSameGameWithAnotherFileIsReplaced() =
        assertEquals(FlashLaunch.Action.Replace, FlashLaunch.onNewIntent("a", "/g/a/a.swf", "a", "/g/a/a2.swf"))

    @Test fun anIntentWithoutAMovieChangesNothing() {
        assertEquals(FlashLaunch.Action.Ignore, FlashLaunch.onNewIntent("a", "/g/a/a.swf", null, "/x.swf"))
        assertEquals(FlashLaunch.Action.Ignore, FlashLaunch.onNewIntent("a", "/g/a/a.swf", "b", null))
        assertEquals(FlashLaunch.Action.Ignore, FlashLaunch.onNewIntent("a", "/g/a/a.swf", "", "/x.swf"))
    }
}
