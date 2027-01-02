package com.blainemiller.parlor.library

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class LibraryHeaderTest {
    @Test fun menuFollowsTheIPhoneOrder() {
        assertEquals(listOf(HeaderItem.LayoutAndSort, HeaderItem.Romm, HeaderItem.StartLobby, HeaderItem.Join, HeaderItem.Settings), headerMenu(true))
    }

    @Test fun rommRowOnlyWhenAServerIsConnected() {
        assertEquals(listOf(HeaderItem.LayoutAndSort, HeaderItem.StartLobby, HeaderItem.Join, HeaderItem.Settings), headerMenu(false))
    }

    @Test fun buttonsShareTheLineOnlyWhenTheWholeTitleFits() {
        assertFalse(headerStacks(available = 320, title = 216, gap = 8, buttons = 96))
        assertTrue(headerStacks(available = 320, title = 217, gap = 8, buttons = 96))
    }
}
