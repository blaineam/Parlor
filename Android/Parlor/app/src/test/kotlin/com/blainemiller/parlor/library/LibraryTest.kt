// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.library

import kotlin.test.Test
import kotlin.test.assertEquals

class LibraryTest {
    @Test fun cleanTitleStripsTagsAndMovesArticle() {
        assertEquals("The Legend of Foo", cleanTitle("Legend of Foo, The (USA) (Rev 1).gba"))
        assertEquals("Tobu Tobu Girl", cleanTitle("Tobu_Tobu_Girl [!].gb"))
    }
}
