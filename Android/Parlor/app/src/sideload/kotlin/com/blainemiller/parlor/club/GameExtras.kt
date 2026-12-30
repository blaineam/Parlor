// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.club

import android.util.Log
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import com.blainemiller.parlor.Emulator
import com.blainemiller.parlor.R
import com.blainemiller.parlor.cheats.*
import com.blainemiller.parlor.library.Game
import com.blainemiller.parlor.library.Palette
import com.blainemiller.parlor.library.Pill
import com.blainemiller.parlor.ra.RaService
import java.io.File

/** Cheats, the direct build's extra tool for a running game (a Neon Club feature). The Google Play build has the empty twin in src/play. */
object GameExtras {
    private fun store(g: Game, filesDir: File) = CheatStore(File(filesDir, "cheats"), g.id)

    /** A game has started: put the player's saved codes in. The list is kept for a player who is not a member, and not used. */
    fun start(e: Emulator, g: Game, filesDir: File) {
        if (CheatSystems.hostId(g.systemId) != null) apply(e, g.systemId, store(g, filesDir).cheats)
    }

    /** Pushes a cheat list to the running core (not during remote play, not in hardcore, members only). Returns how each enabled code was applied. */
    fun apply(e: Emulator, systemId: String, list: List<Cheat>): Map<String, CheatMode> = e.locked {
        val h = e.coreHandle()
        if (h == 0L || e.netplay != null) emptyMap()
        else if (RaService.locked || !ClubAccess.isMember(ClubFeature.CHEATS)) { CheatNative.clear(h); emptyMap() }
        else CheatCodec.apply(h, systemId, list)
    }

    /** The Cheats row of the pause menu. */
    @Composable
    fun MenuRow(modifier: Modifier, toast: (String) -> Unit, open: () -> Unit) {
        if (ClubAccess.access(ClubFeature.CHEATS) != Access.OPEN) { ClubAccess.LockedRow(ClubFeature.CHEATS, modifier); return }
        val off = stringResource(R.string.ra_hc_cheats)
        Pill(stringResource(R.string.cheats), Palette.boothHi, modifier.testTag("cheats")) {
            if (RaService.locked) { Log.i("Parlor", "hardcore: cheats locked"); toast(off) } else open()
        }
    }

    @Composable
    fun Screen(g: Game, e: Emulator?, filesDir: File, onBack: () -> Unit) {
        val st = remember(g.id) { store(g, filesDir) }
        CheatsScreen(g.title, g.systemId, st, { l -> e?.let { apply(it, g.systemId, l) } ?: emptyMap() }, onBack)
    }
}
