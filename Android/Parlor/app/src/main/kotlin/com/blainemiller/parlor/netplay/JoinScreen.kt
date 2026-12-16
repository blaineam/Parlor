// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.netplay

import android.content.Context
import android.widget.Toast
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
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
    var noBrowserLink by remember { mutableStateOf<String?>(null) }   // set when the device has no browser: the address, to copy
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
                    val inv = initial?.copy(code = code) ?: Invite(code)
                    if (!openGuestPage(ctx, inv)) noBrowserLink = InviteLink.guestPage(inv)
                }
            }
            noBrowserLink?.let { link ->
                Spacer(Modifier.height(14.dp))
                Column(Modifier.clip(RoundedCornerShape(18.dp)).background(Palette.panel).padding(16.dp).testTag("join-nobrowser")) {
                    Text(stringResource(R.string.seat_no_browser), color = Palette.dim, fontSize = 13.sp)
                    Spacer(Modifier.height(8.dp))
                    SelectionContainer { Text(link, color = Palette.cream, fontSize = 13.sp, fontFamily = FontFamily.Monospace) }
                    Spacer(Modifier.height(10.dp))
                    Pill(stringResource(R.string.seat_copy_link), Palette.violet, Modifier.testTag("join-copy")) {
                        copyToClipboard(ctx, link); Toast.makeText(ctx, R.string.seat_link_copied, Toast.LENGTH_SHORT).show()
                    }
                }
            }
        }
    }
}

/** Opens the browser guest page straight in a browser (docs: see [planBrowserOpen]). False when the device has none: the caller shows the address to copy. */
fun openGuestPage(ctx: Context, i: Invite): Boolean = openInBrowser(ctx, InviteLink.guestPage(i))
