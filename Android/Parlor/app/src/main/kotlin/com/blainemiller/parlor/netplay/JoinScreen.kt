// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.netplay

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.blainemiller.parlor.R
import com.blainemiller.parlor.library.Palette
import com.blainemiller.parlor.library.Pill

/** The join sheet an invite link opens, pre-filled with its code (the Apple app's "Join a booth" screen). */
@Composable
fun JoinScreen(initial: Invite?, onBack: () -> Unit, onPlayHere: () -> Unit = {}) {
    val ctx = LocalContext.current
    var code by remember(initial) { mutableStateOf(initial?.code ?: "") }
    val seat = initial?.seat == true
    Column(Modifier.fillMaxSize().background(Palette.ink).windowInsetsPadding(WindowInsets.safeDrawing).verticalScroll(rememberScrollState()).padding(20.dp).testTag("join-screen"),
        horizontalAlignment = androidx.compose.ui.Alignment.CenterHorizontally) {
        Column(Modifier.widthIn(max = 520.dp).fillMaxWidth()) {
            Pill(stringResource(R.string.join_back), Palette.panel) { onBack() }
            Spacer(Modifier.height(20.dp))
            Text(stringResource(R.string.join_title), color = Palette.cream, fontSize = 26.sp, fontWeight = FontWeight.Bold)
            Spacer(Modifier.height(16.dp))
            Column(Modifier.clip(RoundedCornerShape(18.dp)).background(Palette.panel).padding(18.dp)) {
                Text(stringResource(R.string.join_code), color = Palette.dim, fontSize = 11.sp, fontWeight = FontWeight.SemiBold)
                OutlinedTextField(code, { code = InviteLink.normalize(it).take(8) }, Modifier.fillMaxWidth().testTag("join-code"), singleLine = true,
                    textStyle = androidx.compose.ui.text.TextStyle(color = Palette.cream, fontSize = 28.sp, fontWeight = FontWeight.ExtraBold, fontFamily = FontFamily.Monospace),
                    keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Characters, autoCorrectEnabled = false),
                    colors = OutlinedTextFieldDefaults.colors(focusedBorderColor = Palette.violet, unfocusedBorderColor = Palette.line))
                Spacer(Modifier.height(12.dp))
                Text(stringResource(if (seat) R.string.seat_notice else R.string.join_notice), color = Palette.dim, fontSize = 13.sp, modifier = Modifier.testTag("join-notice"))
            }
            Spacer(Modifier.height(16.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Pill(stringResource(R.string.join_cancel), Palette.panel, Modifier.testTag("join-cancel")) { onBack() }
                if (seat && code.length >= 4) Pill(stringResource(R.string.seat_play_here), Palette.pink, Modifier.testTag("join-seat")) { onPlayHere() }
                if (code.length >= 4) Pill(stringResource(R.string.join_open_guest), Palette.violet, Modifier.testTag("join-guest")) {
                    openGuestPage(ctx, initial?.copy(code = code) ?: Invite(code))
                }
            }
        }
    }
}

/** Opens the browser guest page; our own App Link is excluded so the chooser never loops back into this screen. */
fun openGuestPage(ctx: Context, i: Invite) {
    val view = Intent(Intent.ACTION_VIEW, Uri.parse(InviteLink.guestPage(i))).addCategory(Intent.CATEGORY_BROWSABLE)
    val chooser = Intent.createChooser(view, null).putExtra(Intent.EXTRA_EXCLUDE_COMPONENTS, arrayOf(ComponentName(ctx, "com.blainemiller.parlor.MainActivity")))
    ctx.startActivity(chooser.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
}
