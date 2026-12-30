// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.settings

import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.border
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.blainemiller.parlor.R
import com.blainemiller.parlor.library.Palette
import com.blainemiller.parlor.library.Pill
import com.blainemiller.parlor.club.ClubAccess
import com.blainemiller.parlor.licence.*
import java.text.DateFormat
import java.util.Date
import kotlin.concurrent.thread

/** Sideload build: the Neon Club row in Settings. Hidden until [ClubRuntime.OPEN] is switched on (debug builds always show it). */
object ExtraSettings {
    @Composable
    fun Rows(@Suppress("UNUSED_PARAMETER") ctx: Context) {
        if (!ClubRuntime.isVisible) return
        Spacer(Modifier.height(14.dp))
        Pill(stringResource(R.string.club_title), Palette.boothHi, Modifier.fillMaxWidth().testTag("settings-club")) { ClubAccess.showSheet() }
        Text(stringResource(R.string.club_row_sub), color = Palette.dim, fontSize = 12.sp, modifier = Modifier.padding(top = 4.dp))
    }
}

@Composable
private fun statusText(s: ClubStatus): String = when (s) {
    ClubStatus.None -> stringResource(R.string.club_status_none)
    is ClubStatus.Member ->
        if (s.until == 0L) stringResource(R.string.club_status_open)
        else {
            val d = DateFormat.getDateInstance(DateFormat.MEDIUM).format(Date(s.until * 1000))
            stringResource(if (s.grace) R.string.club_status_grace else R.string.club_status_until, d)
        }
    ClubStatus.Ended -> stringResource(R.string.club_status_ended)
    ClubStatus.Revoked -> stringResource(R.string.club_status_revoked)
    is ClubStatus.Rejected -> stringResource(R.string.club_status_rejected)
}

/** One thing the club adds: what a member has, and what everyone has. Only what this app really has is listed. */
@Composable
private fun Benefit(title: Int, club: Int, free: Int) {
    Card {
        Text(stringResource(title), color = Palette.cream, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
        Text(stringResource(club), color = Palette.mint, fontSize = 13.sp, modifier = Modifier.padding(top = 2.dp))
        Text(stringResource(R.string.club_free) + ": " + stringResource(free), color = Palette.dim, fontSize = 12.sp, modifier = Modifier.padding(top = 2.dp))
    }
}

/** The club screen: what it adds, where to get it (a web page), the licence key, refresh, remove and the support note. */
@Composable
internal fun ClubDialog(ctx: Context, club: ClubLicence, onClose: () -> Unit) {
    var status by remember { mutableStateOf(club.status()) }
    var entering by remember { mutableStateOf(false) }
    var text by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var message by remember { mutableStateOf<Int?>(null) }
    Dialog(onClose, DialogProperties(usePlatformDefaultWidth = false)) {
        Column(Modifier.fillMaxSize().background(Palette.floor).windowInsetsPadding(WindowInsets.safeDrawing).padding(20.dp).verticalScroll(rememberScrollState())) {
            Pill(stringResource(R.string.join_back), Palette.panel, Modifier.testTag("club-back")) { onClose() }
            Spacer(Modifier.height(14.dp))
            Text(stringResource(R.string.club_title), color = Palette.pink, fontSize = 26.sp, fontWeight = FontWeight.Bold, modifier = Modifier.testTag("club-title"))
            Text(stringResource(if (status.isMember) R.string.club_thanks else R.string.club_intro), color = if (status.isMember) Palette.mint else Palette.dim, fontSize = 14.sp, modifier = Modifier.padding(top = 4.dp))
            Spacer(Modifier.height(12.dp))
            Benefit(R.string.club_slots_title, R.string.club_slots_club, R.string.club_slots_free)
            Benefit(R.string.club_rewind_title, R.string.club_rewind_club, R.string.club_rewind_free)
            Benefit(R.string.club_cheats_title, R.string.club_cheats_club, R.string.club_cheats_free)
            Text(stringResource(R.string.club_free_head).uppercase(), color = Palette.mint, fontSize = 12.sp, fontWeight = FontWeight.Bold)
            Text(stringResource(R.string.club_free_line), color = Palette.dim, fontSize = 13.sp, modifier = Modifier.padding(top = 2.dp, bottom = 14.dp).testTag("club-free"))
            if (!status.isMember) {
                Pill(stringResource(R.string.club_get), Palette.pink, Modifier.fillMaxWidth().testTag("club-get")) {
                    runCatching { ctx.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(ClubConfig.buyUrl())).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
                }
                Text(stringResource(R.string.club_get_sub), color = Palette.dim, fontSize = 12.sp, modifier = Modifier.padding(top = 4.dp, bottom = 12.dp))
            }
            Card {
                Text(statusText(status), color = if (status.isMember) Palette.mint else Palette.cream, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.testTag("club-status"))
                message?.let { Text(stringResource(it), color = Palette.dim, fontSize = 13.sp, modifier = Modifier.padding(top = 6.dp).testTag("club-message")) }
            }
            if (entering) {
                Card {
                    Text(stringResource(R.string.club_key_label), color = Palette.cream, fontSize = 14.sp)
                    Spacer(Modifier.height(6.dp))
                    BasicTextField(text, { text = it }, textStyle = TextStyle(color = Palette.cream, fontSize = 13.sp), cursorBrush = SolidColor(Palette.pink),
                        modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(10.dp)).border(1.dp, Palette.line, RoundedCornerShape(10.dp)).padding(10.dp).testTag("club-key"))
                    Spacer(Modifier.height(8.dp))
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Pill(stringResource(R.string.club_save), Palette.boothHi, Modifier.testTag("club-save")) {
                            val r = club.enter(text)
                            status = club.status()
                            message = if (r.isMember) R.string.club_saved else R.string.club_key_bad
                            if (r.isMember) { entering = false; text = "" }
                        }
                        Pill(stringResource(R.string.club_cancel), Palette.panel) { entering = false; text = "" }
                    }
                }
            } else {
                Pill(stringResource(R.string.club_enter), Palette.boothHi, Modifier.fillMaxWidth().testTag("club-enter")) { entering = true; message = null }
            }
            Spacer(Modifier.height(8.dp))
            Pill(stringResource(if (busy) R.string.club_refreshing else R.string.club_refresh), Palette.panel, Modifier.fillMaxWidth().testTag("club-refresh")) {
                if (!busy) {
                    busy = true; message = null
                    thread {
                        val r = club.refresh()
                        status = club.status()
                        message = when (r) {
                            RefreshResult.Updated -> R.string.club_refresh_ok
                            RefreshResult.Offline -> R.string.club_refresh_offline
                            RefreshResult.NotEntitled -> R.string.club_refresh_none
                            RefreshResult.NoLicence -> R.string.club_refresh_nokey
                        }
                        busy = false
                    }
                }
            }
            Spacer(Modifier.height(8.dp))
            Pill(stringResource(R.string.club_remove), Palette.panel, Modifier.fillMaxWidth().testTag("club-remove")) { club.remove(); status = club.status(); message = R.string.club_removed }
            Spacer(Modifier.height(16.dp))
            Text(stringResource(R.string.club_support_note), color = Palette.dim, fontSize = 13.sp, modifier = Modifier.padding(bottom = 6.dp).testTag("club-note"))
            Text(stringResource(R.string.club_privacy), color = Palette.dim, fontSize = 12.sp, modifier = Modifier.padding(bottom = 14.dp))
        }
    }
}
