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
}

/** Settings (docs/UX.md): the length of "go back", then each system's rewind history and its core's options. */
@Composable
fun SettingsScreen(ctx: Context, onBack: () -> Unit) {
    var page by remember { mutableStateOf<Page>(Page.Hub) }
    val back: () -> Unit = {
        page = when (val p = page) {
            Page.Hub -> { onBack(); Page.Hub }
            Page.SystemList -> Page.Hub
            is Page.System -> Page.SystemList
            is Page.Options -> Page.System(p.id)
        }
    }
    BackHandler { back() }
    Column(Modifier.fillMaxSize().background(Palette.floor).windowInsetsPadding(WindowInsets.safeDrawing).padding(20.dp)) {
        Pill(stringResource(R.string.join_back), Palette.panel, Modifier.testTag("back")) { back() }
        Spacer(Modifier.height(14.dp))
        when (val p = page) {
            Page.Hub -> Hub { page = Page.SystemList }
            Page.SystemList -> SystemList(ctx) { page = Page.System(it) }
            is Page.System -> Systems.byId(p.id)?.let { SystemPage(ctx, it) { page = Page.Options(p.id) } }
            is Page.Options -> Systems.byId(p.id)?.let { OptionsPage(ctx, it) }
        }
    }
}

@Composable
private fun Title(text: String, sub: String? = null) {
    Text(text, color = Palette.cream, fontSize = 26.sp, fontWeight = FontWeight.Bold, modifier = Modifier.testTag("settings-title"))
    if (sub != null) Text(sub, color = Palette.dim, fontSize = 13.sp, modifier = Modifier.padding(top = 4.dp))
    Spacer(Modifier.height(14.dp))
}

@Composable
private fun Card(modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) {
    Column(modifier.fillMaxWidth().padding(bottom = 14.dp).clip(RoundedCornerShape(14.dp)).background(Palette.panel.copy(alpha = 0.6f)).padding(14.dp), content = content)
}

@Composable
private fun Hub(onSystems: () -> Unit) {
    var jump by remember { mutableIntStateOf(AppSettings.jumpSeconds) }
    Column(Modifier.verticalScroll(rememberScrollState())) {
        Title(stringResource(R.string.set_title))
        Card {
            Text(stringResource(R.string.set_jump), color = Palette.cream, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
            Spacer(Modifier.height(8.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                for (s in RewindPolicy.JUMP_STEPS) NeonChip(stringResource(R.string.set_jump_n, s), null, jump == s, Modifier.testTag("jump-$s")) { jump = s; AppSettings.jumpSeconds = s }
            }
        }
        Pill(stringResource(R.string.set_systems), Palette.boothHi, Modifier.fillMaxWidth().testTag("settings-systems")) { onSystems() }
        Text(stringResource(R.string.set_systems_sub), color = Palette.dim, fontSize = 12.sp, modifier = Modifier.padding(top = 4.dp))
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
    var level by remember { mutableStateOf(AppSettings.rewindLevel(sys.id)) }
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
                for (l in RewindLevel.entries) NeonChip(stringResource(levelName(l)), null, level == l, Modifier.testTag("rewind-${l.name.lowercase()}")) { level = l; AppSettings.setRewindLevel(sys.id, l) }
            }
            Text(sum, color = Palette.dim, fontSize = 12.sp, modifier = Modifier.padding(top = 8.dp).testTag("rewind-summary"))
            Text(stringResource(R.string.rew_note), color = Palette.dim, fontSize = 12.sp, modifier = Modifier.padding(top = 4.dp))
        }
        Pill(stringResource(R.string.sys_core_options), Palette.boothHi, Modifier.fillMaxWidth().testTag("core-options")) { onOptions() }
        Text(stringResource(R.string.sys_core_options_sub, sys.core, sys.name), color = Palette.dim, fontSize = 12.sp, modifier = Modifier.padding(top = 4.dp))
        Text(stringResource(R.string.co_explain), color = Palette.dim, fontSize = 12.sp, modifier = Modifier.padding(top = 10.dp))
    }
}

@Composable
private fun OptionsPage(ctx: Context, sys: SystemInfo) {
    val store = AppSettings.options
    var catalog by remember { mutableStateOf<CoreCatalog?>(null) }
    var loading by remember { mutableStateOf(true) }
    var revision by remember { mutableIntStateOf(0) }
    var query by remember { mutableStateOf("") }
    var open by remember { mutableStateOf<String?>(null) }
    // Opens the core without a game just to read what it declares; the library screen has no game running.
    LaunchedEffect(sys.id, revision) {
        loading = catalog == null
        val path = sys.corePath(ctx)
        val c = withContext(Dispatchers.IO) {
            if (path == null) AppSettings.probe.cached(sys.core)
            else AppSettings.probe.probe(sys.core, path, File(ctx.filesDir, "system").also { it.mkdirs() }, File(ctx.filesDir, "saves").also { it.mkdirs() }, store.resolved(sys.core, null))
        }
        if (c != null) catalog = c
        loading = false
    }
    val cat = catalog
    val denied = cat?.options?.filter { CoreOptionPolicy.denied(sys.core, it.key) } ?: emptyList()
    val shown = cat?.options?.filter { it.visible && it !in denied && (query.isBlank() || it.desc.contains(query, true) || it.key.contains(query, true)) } ?: emptyList()
    Column(Modifier.verticalScroll(rememberScrollState())) {
        Title(sys.core, stringResource(R.string.sys_core_options_sub, sys.core, sys.name))
        Row(Modifier.fillMaxWidth().padding(bottom = 12.dp).clip(RoundedCornerShape(12.dp)).background(Palette.panel).padding(horizontal = 14.dp, vertical = 12.dp)) {
            Box(Modifier.weight(1f)) {
                if (query.isEmpty()) Text(stringResource(R.string.co_search), color = Palette.dim, fontSize = 14.sp)
                BasicTextField(query, { query = it }, singleLine = true, textStyle = TextStyle(color = Palette.cream, fontSize = 14.sp), cursorBrush = SolidColor(Palette.pink), modifier = Modifier.fillMaxWidth().testTag("co-search"))
            }
        }
        if (loading) Text(stringResource(R.string.co_loading), color = Palette.dim, fontSize = 14.sp, modifier = Modifier.testTag("co-loading"))
        else if (cat == null || cat.options.isEmpty()) Text(stringResource(R.string.co_none), color = Palette.dim, fontSize = 14.sp, modifier = Modifier.testTag("co-none"))
        for (o in shown) {
            val mine = remember(revision) { store.user(sys.core)[o.key] }
            val current = mine ?: o.value
            val isOpen = open == o.key
            Column(Modifier.fillMaxWidth().padding(vertical = 3.dp).clip(RoundedCornerShape(12.dp)).background(Palette.panel).border(if (isOpen) 1.dp else 0.dp, Palette.pink, RoundedCornerShape(12.dp))
                .clickable { open = if (isOpen) null else o.key }.padding(14.dp).testTag("opt-${o.key}")) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(o.desc, color = Palette.cream, fontSize = 14.sp, modifier = Modifier.weight(1f).padding(end = 10.dp))
                    Text(o.label(current), color = if (mine != null) Palette.pink else Palette.dim, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                }
                if (o.restart) Text(stringResource(R.string.co_restart), color = Palette.dim, fontSize = 11.sp, modifier = Modifier.padding(top = 2.dp))
                if (isOpen) {
                    if (o.info.isNotBlank()) Text(o.info, color = Palette.dim, fontSize = 12.sp, modifier = Modifier.padding(top = 6.dp))
                    Spacer(Modifier.height(8.dp))
                    for ((v, label) in o.values) {
                        Row(Modifier.fillMaxWidth().padding(vertical = 2.dp).clip(RoundedCornerShape(10.dp)).background(if (v == current) Palette.boothHi else Palette.ink)
                            .clickable { store.set(sys.core, null, o.key, v); revision++ }.padding(horizontal = 12.dp, vertical = 10.dp).testTag("val-${o.key}-$v"), verticalAlignment = Alignment.CenterVertically) {
                            Text(label, color = Palette.cream, fontSize = 14.sp, modifier = Modifier.weight(1f))
                            if (v == o.default) Text(stringResource(R.string.co_default), color = Palette.dim, fontSize = 11.sp)
                        }
                    }
                    if (mine != null) Pill(stringResource(R.string.co_reset), Palette.panel, Modifier.padding(top = 6.dp).testTag("reset-${o.key}")) {
                        store.clear(sys.core, null, o.key); revision++
                    }
                }
            }
        }
        if (denied.isNotEmpty()) Text(stringResource(R.string.co_hidden, denied.size), color = Palette.dim, fontSize = 12.sp, modifier = Modifier.padding(top = 10.dp))
    }
}
