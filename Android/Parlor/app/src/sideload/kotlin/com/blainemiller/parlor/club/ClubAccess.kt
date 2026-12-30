// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.club

import android.content.Context
import android.content.Intent
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.blainemiller.parlor.BuildConfig
import com.blainemiller.parlor.R
import com.blainemiller.parlor.library.Palette
import com.blainemiller.parlor.licence.ClubRuntime
import com.blainemiller.parlor.settings.ClubDialog

/**
 * Sideload build: membership comes from the Neon Club licence (verified offline). Every use of a club feature asks [access]; a locked one is
 * shown with a lock that opens the club screen. While the club is not on sale ([ClubRuntime.OPEN] off, release build) its features are absent.
 */
object ClubAccess {
    @Volatile private var context: Context? = null
    /** The last answer, so the screens and the game loop never verify a signature themselves. Re-checked when the app comes back and after every change. */
    private var member by mutableStateOf(false)
    private var sheet by mutableStateOf(false)
    /** Debug builds only: the emulator lanes try the club's features without a licence. A release build never reads it. */
    private var debugMember = false

    fun init(ctx: Context) { context = ctx.applicationContext; recheck() }

    fun recheck() {
        val c = context
        member = ClubRuntime.isVisible && c != null && ((BuildConfig.DEBUG && debugMember) || ClubRuntime.get(c).status().isMember)
    }

    /** `--ez club_member true|false` (debug builds). */
    fun debugIntent(i: Intent) {
        if (BuildConfig.DEBUG && i.hasExtra("club_member")) { debugMember = i.getBooleanExtra("club_member", false); recheck() }
    }

    fun access(@Suppress("UNUSED_PARAMETER") feature: ClubFeature): Access = ClubPolicy.access(ClubRuntime.isVisible, member)
    fun isMember(feature: ClubFeature): Boolean = access(feature) == Access.OPEN

    fun showSheet() { if (ClubRuntime.isVisible) sheet = true }

    /** The club screen, over whatever is showing. */
    @Composable
    fun Sheet(ctx: Context) {
        if (sheet) ClubDialog(ctx, ClubRuntime.get(ctx)) { sheet = false; recheck() }
    }

    /** What a free player sees where a club feature would be: its name, dimmed, and the club's chip. Draws nothing for a member. */
    @Composable
    fun LockedRow(feature: ClubFeature, modifier: Modifier) {
        if (access(feature) != Access.LOCKED) return
        val title = stringResource(when (feature) {
            ClubFeature.SAVE_SLOTS -> R.string.club_more_slots
            ClubFeature.LONG_REWIND -> R.string.club_more_rewind
            else -> R.string.cheats
        })
        val a11y = title + ", " + stringResource(R.string.club_locked)
        Row(modifier.fillMaxWidth().heightIn(min = 44.dp).clip(RoundedCornerShape(12.dp)).clickable { showSheet() }.testTag("locked-${feature.name.lowercase()}")
            .semantics(mergeDescendants = true) { contentDescription = a11y }.padding(horizontal = 4.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(title, color = Palette.cream.copy(alpha = 0.6f), fontSize = 14.sp, modifier = Modifier.weight(1f))
            Spacer(Modifier.width(8.dp))
            ClubChip()
        }
    }

    @Composable
    private fun ClubChip() {
        Row(Modifier.clip(RoundedCornerShape(50)).background(Palette.pink.copy(alpha = 0.14f)).border(1.dp, Palette.pink.copy(alpha = 0.6f), RoundedCornerShape(50)).padding(horizontal = 9.dp, vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(9.dp).drawBehind {
                drawRoundRect(Palette.pink, Offset(0f, size.height * 0.42f), Size(size.width, size.height * 0.58f), CornerRadius(size.width * 0.12f))
                drawArc(Palette.pink, 180f, 180f, false, Offset(size.width * 0.22f, size.height * 0.02f), Size(size.width * 0.56f, size.height * 0.84f), style = Stroke(size.width * 0.14f))
            })
            Spacer(Modifier.width(5.dp))
            Text("NEON CLUB", color = Palette.pink, fontSize = 10.sp, fontWeight = FontWeight.Bold)
        }
    }
}
