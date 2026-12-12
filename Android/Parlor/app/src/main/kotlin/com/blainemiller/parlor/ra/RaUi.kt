// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.ra

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.toggleable
import androidx.compose.ui.semantics.Role
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.blainemiller.parlor.R
import com.blainemiller.parlor.library.Palette
import com.blainemiller.parlor.library.Pill
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.net.URL
import java.text.DateFormat
import java.util.Date

private val badgeCache = object : android.util.LruCache<String, Bitmap>(64) {}

/** A game or achievement badge from RetroAchievements; a plain tile while it loads (or offline). */
@Composable
fun RaBadge(url: String, size: Dp, modifier: Modifier = Modifier) {
    var bmp by remember(url) { mutableStateOf(badgeCache.get(url)) }
    LaunchedEffect(url) {
        if (url.isEmpty() || bmp != null) return@LaunchedEffect
        bmp = withContext(Dispatchers.IO) {
            runCatching { URL(url).openStream().use { BitmapFactory.decodeStream(it) } }.getOrNull()?.also { badgeCache.put(url, it) }
        }
    }
    val m = modifier.size(size).clip(RoundedCornerShape(8.dp))
    val b = bmp
    if (b != null) Image(b.asImageBitmap(), null, m) else Box(m.background(Palette.boothHi))
}

private fun tint(k: RaToast.Kind) = when (k) {
    RaToast.Kind.Achievement, RaToast.Kind.Completed -> Palette.mint
    RaToast.Kind.Leaderboard -> Palette.cyan
    RaToast.Kind.Warning -> Palette.pink
    RaToast.Kind.Info -> Palette.violetText
}

/** Unlock and status notifications, stacked at the top of the game. Float over the picture; never reserve layout space. */
@Composable
fun RaToastHost(modifier: Modifier = Modifier) {
    Column(modifier, horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
        for (t in RaService.toasts) {
            val label = "${t.title}. ${t.subtitle}"
            Row(Modifier.widthIn(max = 340.dp).clip(RoundedCornerShape(14.dp)).background(Color(0xEB0B0A1A)).border(1.dp, tint(t.kind), RoundedCornerShape(14.dp))
                .padding(horizontal = 10.dp, vertical = 8.dp).testTag("ra-toast").semantics { contentDescription = label },
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                if (t.badge.isNotEmpty()) RaBadge(t.badge, 40.dp)
                Column(Modifier.weight(1f, fill = false)) {
                    if (t.title.isNotEmpty()) Text(t.title, color = Palette.cream, fontSize = 14.sp, fontWeight = FontWeight.Bold, maxLines = 1)
                    Text(t.subtitle, color = Palette.dim, fontSize = 12.sp, maxLines = 2)
                }
                if (t.points > 0) Text("+${t.points}", color = tint(t.kind), fontSize = 14.sp, fontWeight = FontWeight.ExtraBold)
            }
        }
    }
}

@Composable
private fun SwitchRow(label: String, on: Boolean, tag: String, onChange: (Boolean) -> Unit) {
    // The whole row is the control (a big target, and TalkBack reads it as one switch).
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).toggleable(on, role = Role.Switch, onValueChange = onChange).testTag(tag), verticalAlignment = Alignment.CenterVertically) {
        Text(label, color = Palette.cream, fontSize = 15.sp, modifier = Modifier.weight(1f))
        Switch(on, null, colors = SwitchDefaults.colors(checkedTrackColor = Palette.violet, checkedThumbColor = Color.White, uncheckedTrackColor = Palette.boothHi, uncheckedThumbColor = Palette.dim))
    }
}

@Composable
private fun Card(content: @Composable ColumnScope.() -> Unit) {
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(Palette.panel).border(1.dp, Palette.line, RoundedCornerShape(18.dp)).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp), content = content)
}

/** Account, preferences and (while a game with a set is running) its achievements. [gameTitle] is non-null when opened from a game. */
@Composable
fun RaScreen(gameTitle: String?, onBack: () -> Unit) {
    var user by remember { mutableStateOf("") }
    var pass by remember { mutableStateOf("") }
    val login = RaService.login
    // The list refreshes with the game: an unlock while this page is open shows at once.
    var list by remember { mutableStateOf(emptyList<RaAchievement>()) }
    LaunchedEffect(RaService.gameState, RaService.summary) { list = RaService.achievements() }
    Column(Modifier.fillMaxSize().background(Palette.ink).windowInsetsPadding(WindowInsets.safeDrawing).verticalScroll(rememberScrollState()).padding(20.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Pill(stringResource(R.string.join_back), Palette.panel, Modifier.testTag("back")) { onBack() }
        Text(stringResource(R.string.ra_title), color = Palette.cream, fontSize = 26.sp, fontWeight = FontWeight.Bold)
        Card {
            when {
                login is RaLogin.SignedIn -> {
                    Text(stringResource(R.string.ra_signed_in, login.name), color = Palette.mint, fontSize = 16.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.testTag("ra-signed-in"))
                    Text(stringResource(R.string.ra_score, login.score), color = Palette.dim, fontSize = 13.sp)
                    Pill(stringResource(R.string.ra_sign_out), Palette.boothHi, Modifier.testTag("ra-sign-out")) { RaService.signOut() }
                }
                login == RaLogin.SigningIn -> Text(stringResource(R.string.ra_signing_in), color = Palette.dim, fontSize = 15.sp)
                else -> {
                    if (RaService.hasSavedAccount && login == RaLogin.SignedOut) Text(stringResource(R.string.ra_saved_account), color = Palette.dim, fontSize = 13.sp)
                    if (login is RaLogin.Failed) Text(stringResource(R.string.ra_failed), color = Palette.pink, fontSize = 14.sp, modifier = Modifier.testTag("ra-failed"))
                    val colors = OutlinedTextFieldDefaults.colors(focusedTextColor = Palette.cream, unfocusedTextColor = Palette.cream, focusedBorderColor = Palette.violet,
                        unfocusedBorderColor = Palette.line, cursorColor = Palette.cream, focusedLabelColor = Palette.violetText, unfocusedLabelColor = Palette.dim)
                    OutlinedTextField(user, { user = it }, Modifier.fillMaxWidth().testTag("ra-user"), singleLine = true, label = { Text(stringResource(R.string.ra_username)) }, colors = colors,
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Ascii))
                    OutlinedTextField(pass, { pass = it }, Modifier.fillMaxWidth().testTag("ra-pass"), singleLine = true, label = { Text(stringResource(R.string.ra_password)) }, colors = colors,
                        visualTransformation = PasswordVisualTransformation(), keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password))
                    Pill(stringResource(R.string.ra_sign_in), if (user.isNotBlank() && pass.isNotEmpty()) Palette.pink else Palette.boothHi, Modifier.testTag("ra-sign-in")) {
                        if (user.isNotBlank() && pass.isNotEmpty()) { val p = pass; pass = ""; RaService.signIn(user.trim(), p) }   // the password is forgotten at once
                    }
                    Text(stringResource(R.string.ra_signup), color = Palette.dim, fontSize = 12.sp)
                }
            }
        }
        Card {
            SwitchRow(stringResource(R.string.ra_track), RaService.enabled, "ra-track") { RaService.changeEnabled(it) }
            SwitchRow(stringResource(R.string.ra_hardcore), RaService.hardcoreWanted, "ra-hardcore") { RaService.changeHardcore(it) }
            SwitchRow(stringResource(R.string.ra_notifications), RaService.showNotifications, "ra-toasts") { RaService.changeNotifications(it) }
            if (RaService.pending > 0) Text(stringResource(R.string.ra_pending, RaService.pending), color = Palette.cyan, fontSize = 13.sp)
            Text(stringResource(R.string.ra_hc_explain), color = Palette.dim, fontSize = 12.sp)
        }
        if (gameTitle != null) {
            val s = RaService.summary
            when (val st = RaService.gameState) {
                RaGameState.Ready -> if (s != null) {
                    Card {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            RaBadge(s.badge, 56.dp)
                            Column {
                                Text(s.title, color = Palette.cream, fontSize = 17.sp, fontWeight = FontWeight.Bold)
                                Text(stringResource(R.string.ra_progress, s.unlocked, s.total, s.pointsUnlocked, s.pointsTotal), color = Palette.dim, fontSize = 13.sp, modifier = Modifier.testTag("ra-progress"))
                            }
                        }
                        val rp = remember(s) { RaService.richPresence() }
                        if (rp.isNotEmpty()) Text(stringResource(R.string.ra_rich, rp), color = Palette.violetText, fontSize = 13.sp)
                    }
                    for (a in list) AchievementRow(a)
                    Text(stringResource(R.string.ra_credit), color = Palette.dim, fontSize = 11.sp)
                }
                RaGameState.Loading -> Text(stringResource(R.string.ra_loading), color = Palette.dim, fontSize = 14.sp)
                is RaGameState.Unavailable -> Text(stringResource(when (st.reason) {
                    RaGameState.Reason.NoSet -> R.string.ra_un_noset; RaGameState.Reason.CoreNotAllowed -> R.string.ra_un_core
                    RaGameState.Reason.NotSignedIn -> R.string.ra_un_signin; RaGameState.Reason.Server -> R.string.ra_un_server }), color = Palette.violetText, fontSize = 14.sp, modifier = Modifier.testTag("ra-unavailable"))
                RaGameState.None -> Text(stringResource(if (RaService.enabled) R.string.ra_un_signin else R.string.ra_un_off), color = Palette.violetText, fontSize = 14.sp)
            }
        }
    }
}

@Composable
private fun AchievementRow(a: RaAchievement) {
    val state = stringResource(if (a.unlocked) R.string.ra_state_unlocked else R.string.ra_state_locked)
    val label = stringResource(R.string.ra_a11y_ach, a.title, a.points, state, a.detail)
    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(if (a.unlocked) Palette.boothHi else Palette.panel).padding(10.dp).semantics(mergeDescendants = true) { contentDescription = label }.testTag("ra-ach"),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        RaBadge(a.badge, 48.dp, Modifier.alpha(if (a.unlocked) 1f else 0.45f))
        Column(Modifier.weight(1f)) {
            Text(a.title, color = if (a.unlocked) Palette.cream else Palette.dim, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
            Text(a.detail, color = Palette.dim, fontSize = 12.sp)
            if (a.unlocked && a.unlockTime > 0) {
                val t = DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT).format(Date(a.unlockTime * 1000))
                Text(stringResource(if (a.unlockedHard) R.string.ra_unlocked_hc else R.string.ra_unlocked_at, t), color = Palette.mint, fontSize = 11.sp)
            } else if (a.progress.isNotEmpty()) Text(a.progress, color = Palette.cyan, fontSize = 11.sp)
        }
        Text("${a.points}", color = if (a.unlocked) Palette.mint else Palette.dim, fontSize = 15.sp, fontWeight = FontWeight.ExtraBold)
    }
}
