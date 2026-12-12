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
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.blainemiller.parlor.Emulator
import com.blainemiller.parlor.R
import com.blainemiller.parlor.library.Game
import com.blainemiller.parlor.library.Palette
import com.blainemiller.parlor.library.Pill
import com.blainemiller.parlor.library.SystemInfo
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import java.io.File

/** Where an option's shown value comes from, as on the Apple app: the core's own default, the player's value for the core, or for this one game. */
enum class OptionSource { DEFAULT, CORE, GAME }

/** The layered choice (Parlor defaults < the player's values for the core < this game's), pure so it can be tested. */
fun effectiveOption(core: Map<String, String>, game: Map<String, String>, key: String, coreValue: String): Pair<String, OptionSource> =
    game[key]?.let { it to OptionSource.GAME } ?: core[key]?.let { it to OptionSource.CORE } ?: (coreValue to OptionSource.DEFAULT)

/** Options changed while the screen was open that the core only reads when a game starts. */
fun restartNeeded(catalog: CoreCatalog?, changed: Collection<String>): List<CoreOption> = catalog?.options?.filter { it.key in changed && it.restart } ?: emptyList()

/**
 * A core's options, in the two places the Apple app has them. From Settings ([game] null): the catalog comes from opening the core, edits are for every
 * game of the core. From the pause menu ([game] and [emu] set): the running core's catalog, edits reach the core at once where it allows (the rest are
 * listed as needing a restart), and "Use for this game only" keeps them for that game over the core-wide values.
 */
@Composable
fun CoreOptionsPanel(ctx: Context, sys: SystemInfo, game: Game?, emu: Emulator?, onRestart: (() -> Unit)?) {
    val store = AppSettings.options
    val gameId = game?.id
    var gameOnly by remember { mutableStateOf(gameId != null && store.game(sys.core, gameId).isNotEmpty() && store.user(sys.core).isEmpty()) }
    var catalog by remember { mutableStateOf<CoreCatalog?>(null) }
    var fromCache by remember { mutableStateOf(false) }
    var loading by remember { mutableStateOf(true) }
    var revision by remember { mutableIntStateOf(0) }
    var query by remember { mutableStateOf("") }
    var open by remember { mutableStateOf<String?>(null) }
    var confirmReset by remember { mutableStateOf(false) }
    val changedHere = remember { mutableStateListOf<String>() }
    // Settings: opens the core without a game just to read what it declares. In a game: the running core's own list, and it is read again whenever the core says it changed.
    LaunchedEffect(sys.id, revision) {
        loading = catalog == null
        if (emu != null) {
            val c = CoreCatalog.parse(withContext(Dispatchers.IO) { emu.optionsJson() })
            if (c != null && c.options.isNotEmpty()) { catalog = c; fromCache = false } else { catalog = AppSettings.probe.cached(sys.core); fromCache = catalog != null }
        } else {
            val path = sys.corePath(ctx)
            val c = withContext(Dispatchers.IO) {
                if (path == null) AppSettings.probe.cached(sys.core)
                else AppSettings.probe.probe(sys.core, path, File(ctx.filesDir, "system").also { it.mkdirs() }, File(ctx.filesDir, "saves").also { it.mkdirs() }, store.resolved(sys.core, null))
            }
            if (c != null) { catalog = c; fromCache = path == null }
        }
        loading = false
    }
    if (emu != null) LaunchedEffect(sys.id) { while (true) { delay(600); if (emu.optionsChanged()) revision++ } }
    val target: String? = if (gameOnly) gameId else null
    fun push(key: String) {   // the running core takes the layered value now, or goes back to its own default
        if (emu == null) return
        val v = store.resolved(sys.core, gameId)[key]
        if (v != null) emu.setCoreOption(key, v) else emu.clearCoreOption(key)
        changedHere.add(key); emu.optionChanges.add(key)
    }
    val cat = catalog
    val denied = cat?.options?.filter { CoreOptionPolicy.denied(sys.core, it.key) } ?: emptyList()
    val shown = cat?.options?.filter { it.visible && it !in denied && (query.isBlank() || it.desc.contains(query, true) || it.key.contains(query, true)) } ?: emptyList()
    val needsRestart = restartNeeded(cat, (emu?.optionChanges?.toList() ?: changedHere.toList()))
    val hasOwn = gameId != null && store.game(sys.core, gameId).isNotEmpty()
    val canReset = if (gameOnly) hasOwn else store.user(sys.core).isNotEmpty()
    Column(Modifier.verticalScroll(rememberScrollState())) {
        Title(sys.core, stringResource(R.string.sys_core_options_sub, sys.core, sys.name))
        if (game != null) {
            Card {
                Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable { gameOnly = !gameOnly }.testTag("co-game-only"), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(stringResource(R.string.co_game_only), color = Palette.cream, fontSize = 15.sp)
                        Text(if (gameOnly) stringResource(R.string.co_game_only_on, game.title) else stringResource(R.string.co_game_only_off, sys.core), color = Palette.dim, fontSize = 12.sp, modifier = Modifier.testTag("co-game-note"))
                    }
                    Switch(gameOnly, null, colors = SwitchDefaults.colors(checkedTrackColor = Palette.violet, checkedThumbColor = Color.White, uncheckedTrackColor = Palette.boothHi, uncheckedThumbColor = Palette.dim))
                }
            }
            Text(stringResource(R.string.co_live_note), color = Palette.dim, fontSize = 12.sp, modifier = Modifier.padding(vertical = 8.dp))
        } else Text(stringResource(R.string.co_settings_note), color = Palette.dim, fontSize = 12.sp, modifier = Modifier.padding(bottom = 8.dp))
        if (needsRestart.isNotEmpty() && onRestart != null) Card {
            Text(stringResource(R.string.co_restart_title), color = Palette.pink, fontSize = 13.sp, fontWeight = FontWeight.Bold, modifier = Modifier.testTag("co-restart-title"))
            Text(stringResource(R.string.co_restart_body, needsRestart.take(3).joinToString(", ") { it.desc }), color = Palette.dim, fontSize = 12.sp)
            Pill(stringResource(R.string.co_restart_btn), Palette.pink, Modifier.fillMaxWidth().testTag("co-restart")) { onRestart() }
            Text(stringResource(R.string.co_restart_sub), color = Palette.dim, fontSize = 11.sp)
        }
        if (fromCache) Text(stringResource(R.string.co_from_cache), color = Palette.dim, fontSize = 12.sp, modifier = Modifier.padding(bottom = 8.dp))
        Row(Modifier.fillMaxWidth().padding(bottom = 12.dp).clip(RoundedCornerShape(12.dp)).background(Palette.panel).padding(horizontal = 14.dp, vertical = 12.dp)) {
            Box(Modifier.weight(1f)) {
                if (query.isEmpty()) Text(stringResource(R.string.co_search), color = Palette.dim, fontSize = 14.sp)
                BasicTextField(query, { query = it }, singleLine = true, textStyle = TextStyle(color = Palette.cream, fontSize = 14.sp), cursorBrush = SolidColor(Palette.pink), modifier = Modifier.fillMaxWidth().testTag("co-search"))
            }
        }
        if (loading) Text(stringResource(R.string.co_loading), color = Palette.dim, fontSize = 14.sp, modifier = Modifier.testTag("co-loading"))
        else if (cat == null || cat.options.isEmpty()) Text(stringResource(R.string.co_none), color = Palette.dim, fontSize = 14.sp, modifier = Modifier.testTag("co-none"))
        for (o in shown) {
            val (current, source) = remember(revision, gameOnly, o.value) { effectiveOption(store.user(sys.core), if (gameId != null) store.game(sys.core, gameId) else emptyMap(), o.key, o.value) }
            val isOpen = open == o.key
            val resettable = source == OptionSource.GAME || (source == OptionSource.CORE && target == null)
            Column(Modifier.fillMaxWidth().padding(vertical = 3.dp).clip(RoundedCornerShape(12.dp)).background(Palette.panel).border(if (isOpen) 1.dp else 0.dp, Palette.pink, RoundedCornerShape(12.dp))
                .clickable { open = if (isOpen) null else o.key }.padding(14.dp).testTag("opt-${o.key}")) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(o.desc, color = Palette.cream, fontSize = 14.sp, modifier = Modifier.weight(1f).padding(end = 10.dp))
                    Text(o.label(current), color = if (source != OptionSource.DEFAULT) Palette.pink else Palette.dim, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                }
                if (source == OptionSource.GAME) Text(stringResource(R.string.co_this_game), color = Palette.violetText, fontSize = 11.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(top = 2.dp).testTag("this-game-${o.key}"))
                if (o.restart) Text(stringResource(R.string.co_restart), color = Palette.dim, fontSize = 11.sp, modifier = Modifier.padding(top = 2.dp))
                if (isOpen) {
                    if (o.info.isNotBlank()) Text(o.info, color = Palette.dim, fontSize = 12.sp, modifier = Modifier.padding(top = 6.dp))
                    Spacer(Modifier.height(8.dp))
                    for ((v, label) in o.values) {
                        Row(Modifier.fillMaxWidth().padding(vertical = 2.dp).clip(RoundedCornerShape(10.dp)).background(if (v == current) Palette.boothHi else Palette.ink)
                            .clickable { store.set(sys.core, target, o.key, v); push(o.key); revision++ }.padding(horizontal = 12.dp, vertical = 10.dp).testTag("val-${o.key}-$v"), verticalAlignment = Alignment.CenterVertically) {
                            Text(label, color = Palette.cream, fontSize = 14.sp, modifier = Modifier.weight(1f))
                            if (v == o.default) Text(stringResource(R.string.co_default), color = Palette.dim, fontSize = 11.sp)
                        }
                    }
                    if (resettable) Pill(stringResource(R.string.co_reset), Palette.panel, Modifier.padding(top = 6.dp).testTag("reset-${o.key}")) {
                        store.clear(sys.core, if (source == OptionSource.GAME) gameId else null, o.key); push(o.key); revision++
                    }
                }
            }
        }
        if (denied.isNotEmpty()) Text(stringResource(R.string.co_hidden, denied.size), color = Palette.dim, fontSize = 12.sp, modifier = Modifier.padding(top = 10.dp))
        if (canReset) Pill(stringResource(if (gameOnly) R.string.co_reset_game else R.string.co_reset_all), Palette.panel, Modifier.fillMaxWidth().padding(top = 12.dp).testTag("co-reset-all")) { confirmReset = true }
    }
    if (confirmReset) AlertDialog(onDismissRequest = { confirmReset = false }, containerColor = Palette.panel,
        title = { Text(if (gameOnly) stringResource(R.string.co_reset_game_q) else stringResource(R.string.co_reset_all_q, sys.core), color = Palette.cream) },
        text = { Text(if (gameOnly) stringResource(R.string.co_reset_game_msg, sys.core) else stringResource(R.string.co_reset_all_msg, sys.core), color = Palette.dim) },
        confirmButton = { TextButton({
            val keys = if (gameOnly && gameId != null) store.game(sys.core, gameId).keys.toList() else store.user(sys.core).keys.toList()
            for (k in keys) { store.clear(sys.core, target, k); push(k) }
            confirmReset = false; revision++
        }, modifier = Modifier.testTag("co-reset-confirm")) { Text(stringResource(R.string.co_reset_do), color = Palette.pink) } },
        dismissButton = { TextButton({ confirmReset = false }) { Text(stringResource(R.string.join_cancel), color = Palette.cream) } })
}

/** The pause menu's options screen for the running game. */
@Composable
fun GameOptionsScreen(ctx: Context, sys: SystemInfo, game: Game, emu: Emulator, onRestart: () -> Unit, onBack: () -> Unit) {
    BackHandler { onBack() }
    Column(Modifier.fillMaxSize().background(Palette.floor).windowInsetsPadding(WindowInsets.safeDrawing).padding(20.dp).testTag("game-options")) {
        Pill(stringResource(R.string.join_back), Palette.panel, Modifier.testTag("back")) { onBack() }
        Spacer(Modifier.height(14.dp))
        CoreOptionsPanel(ctx, sys, game, emu, onRestart)
    }
}
