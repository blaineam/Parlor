// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.settings

import android.content.Context
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.blainemiller.parlor.R
import com.blainemiller.parlor.RewindLevel
import com.blainemiller.parlor.RewindPolicy
import com.blainemiller.parlor.club.ClubAccess
import com.blainemiller.parlor.club.ClubFeature
import com.blainemiller.parlor.club.ClubPolicy
import com.blainemiller.parlor.library.NeonChip
import com.blainemiller.parlor.library.Palette
import com.blainemiller.parlor.library.Pill
import com.blainemiller.parlor.library.SystemInfo
import com.blainemiller.parlor.library.Systems
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File

private sealed interface Page {
    data object Hub : Page
    data object SystemList : Page
    data class System(val id: String) : Page
    data class Options(val id: String) : Page
    data object Romm : Page
}

/** Settings (docs/UX.md): the length of "go back", then each system's rewind history and its core's options. */
@Composable
fun SettingsScreen(ctx: Context, romm: com.blainemiller.parlor.romm.RommModel, onBack: () -> Unit) {
    var page by remember { mutableStateOf<Page>(Page.Hub) }
    val back: () -> Unit = {
        page = when (val p = page) {
            Page.Hub -> { onBack(); Page.Hub }
            Page.SystemList -> Page.Hub
            is Page.System -> Page.SystemList
            is Page.Options -> Page.System(p.id)
            Page.Romm -> Page.Hub
        }
    }
    BackHandler { back() }
    Column(Modifier.fillMaxSize().background(Palette.floor).windowInsetsPadding(WindowInsets.safeDrawing).padding(20.dp)) {
        Pill(stringResource(R.string.join_back), Palette.panel, Modifier.testTag("back")) { back() }
        Spacer(Modifier.height(14.dp))
        when (val p = page) {
            Page.Hub -> Hub(ctx, { page = Page.SystemList }, { page = Page.Romm })
            Page.Romm -> com.blainemiller.parlor.romm.RommSettings(romm)
            Page.SystemList -> SystemList(ctx) { page = Page.System(it) }
            is Page.System -> Systems.byId(p.id)?.let { SystemPage(ctx, it) { page = Page.Options(p.id) } }
            is Page.Options -> Systems.byId(p.id)?.let { CoreOptionsPanel(ctx, it, null, null, null) }
        }
    }
}

@Composable
internal fun Title(text: String, sub: String? = null) {
    Text(text, color = Palette.cream, fontSize = 26.sp, fontWeight = FontWeight.Bold, modifier = Modifier.testTag("settings-title"))
    if (sub != null) Text(sub, color = Palette.dim, fontSize = 13.sp, modifier = Modifier.padding(top = 4.dp))
    Spacer(Modifier.height(14.dp))
}

@Composable
internal fun Card(modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) {
    Column(modifier.fillMaxWidth().padding(bottom = 14.dp).clip(RoundedCornerShape(14.dp)).background(Palette.panel.copy(alpha = 0.6f)).padding(14.dp), content = content)
}

@Composable
private fun Hub(ctx: Context, onSystems: () -> Unit, onRomm: () -> Unit) {
    var jump by remember(AppSettings.longRewind) { mutableIntStateOf(AppSettings.jumpSeconds) }
    Column(Modifier.verticalScroll(rememberScrollState())) {
        Title(stringResource(R.string.set_title))
        Card {
            Text(stringResource(R.string.set_jump), color = Palette.cream, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
            Spacer(Modifier.height(8.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                for (s in ClubPolicy.jumpSteps(AppSettings.longRewind)) NeonChip(stringResource(R.string.set_jump_n, s), null, jump == s, Modifier.testTag("jump-$s")) { jump = s; AppSettings.jumpSeconds = s }
            }
            ClubAccess.LockedRow(ClubFeature.LONG_REWIND, Modifier.padding(top = 8.dp))
        }
        Pill(stringResource(R.string.set_systems), Palette.boothHi, Modifier.fillMaxWidth().testTag("settings-systems")) { onSystems() }
        Text(stringResource(R.string.set_systems_sub), color = Palette.dim, fontSize = 12.sp, modifier = Modifier.padding(top = 4.dp))
        Spacer(Modifier.height(10.dp))
        Pill(stringResource(R.string.romm_server), Palette.boothHi, Modifier.fillMaxWidth().testTag("settings-romm")) { onRomm() }
        Text(stringResource(R.string.romm_server_sub), color = Palette.dim, fontSize = 12.sp, modifier = Modifier.padding(top = 4.dp))
        ExtraSettings.Rows(ctx)
    }
}

/** Systems that have a core in this build, the way the library groups them. */
private fun playable(ctx: Context): List<SystemInfo> = Systems.list.filter { it.id != "parlor" && it.corePath(ctx) != null }

@Composable
private fun SystemList(ctx: Context, onPick: (String) -> Unit) {
    val list = remember { playable(ctx) }
    Title(stringResource(R.string.set_systems))
    Column(Modifier.verticalScroll(rememberScrollState())) {
        for (s in list) {
            Row(Modifier.fillMaxWidth().padding(vertical = 3.dp).clip(RoundedCornerShape(12.dp)).background(Palette.panel).clickable { onPick(s.id) }.padding(14.dp).testTag("sys-${s.id}"), verticalAlignment = Alignment.CenterVertically) {
                Text(s.name, color = Palette.cream, fontSize = 15.sp, modifier = Modifier.weight(1f))
                Text(stringResource(levelName(AppSettings.rewindLevel(s.id))), color = Palette.dim, fontSize = 13.sp)
            }
        }
    }
}

private fun levelName(l: RewindLevel) = when (l) { RewindLevel.OFF -> R.string.rew_off; RewindLevel.SHORT -> R.string.rew_short; RewindLevel.LONG -> R.string.rew_long }

@Composable
private fun SystemPage(ctx: Context, sys: SystemInfo, onOptions: () -> Unit) {
    var level by remember(AppSettings.longRewind) { mutableStateOf(AppSettings.rewindLevel(sys.id)) }
    val (kind, hold, mins) = RewindPolicy.summary(sys.id, level)
    val sum = when (kind) {
        "none" -> stringResource(R.string.rew_sum_none)
        "off" -> stringResource(R.string.rew_sum_off)
        "hold" -> stringResource(R.string.rew_sum_hold, hold, mins)
        else -> stringResource(R.string.rew_sum_jump, mins)
    }
    Column(Modifier.verticalScroll(rememberScrollState())) {
        Title(sys.name)
        Card {
            Text(stringResource(R.string.sys_rewind), color = Palette.cream, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
            Spacer(Modifier.height(8.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                for (l in ClubPolicy.rewindLevels(AppSettings.longRewind)) NeonChip(stringResource(levelName(l)), null, level == l, Modifier.testTag("rewind-${l.name.lowercase()}")) { level = l; AppSettings.setRewindLevel(sys.id, l) }
            }
            ClubAccess.LockedRow(ClubFeature.LONG_REWIND, Modifier.padding(top = 8.dp))
            Text(sum, color = Palette.dim, fontSize = 12.sp, modifier = Modifier.padding(top = 8.dp).testTag("rewind-summary"))
            Text(stringResource(R.string.rew_note), color = Palette.dim, fontSize = 12.sp, modifier = Modifier.padding(top = 4.dp))
        }
        Pill(stringResource(R.string.sys_core_options), Palette.boothHi, Modifier.fillMaxWidth().testTag("core-options")) { onOptions() }
        Text(stringResource(R.string.sys_core_options_sub, sys.core, sys.name), color = Palette.dim, fontSize = 12.sp, modifier = Modifier.padding(top = 4.dp))
        Text(stringResource(R.string.co_explain), color = Palette.dim, fontSize = 12.sp, modifier = Modifier.padding(top = 10.dp))
    }
}
