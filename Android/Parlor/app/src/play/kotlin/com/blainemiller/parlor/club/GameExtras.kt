// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.club

import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import com.blainemiller.parlor.Emulator
import com.blainemiller.parlor.library.Game
import java.io.File

/** Google Play build: a game has no extra tools here. */
object GameExtras {
    fun start(@Suppress("UNUSED_PARAMETER") e: Emulator, @Suppress("UNUSED_PARAMETER") g: Game, @Suppress("UNUSED_PARAMETER") filesDir: File) {}
    @Composable fun MenuRow(@Suppress("UNUSED_PARAMETER") modifier: Modifier, @Suppress("UNUSED_PARAMETER") toast: (String) -> Unit, @Suppress("UNUSED_PARAMETER") open: () -> Unit) {}
    @Composable fun Screen(@Suppress("UNUSED_PARAMETER") g: Game, @Suppress("UNUSED_PARAMETER") e: Emulator?, @Suppress("UNUSED_PARAMETER") filesDir: File, @Suppress("UNUSED_PARAMETER") onBack: () -> Unit) {}
}
