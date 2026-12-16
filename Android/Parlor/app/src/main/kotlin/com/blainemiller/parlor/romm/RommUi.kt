// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.romm

import android.content.Context
import android.graphics.BitmapFactory
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.blainemiller.parlor.R
import com.blainemiller.parlor.library.Game
import com.blainemiller.parlor.library.NeonChip
import com.blainemiller.parlor.library.Palette
import com.blainemiller.parlor.library.Pill
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** The translated sentence for a failure. */
fun RommProblem.text(ctx: Context): String = when (this) {
    is RommProblem.Address -> when (error) {
        AddressError.EMPTY -> ctx.getString(R.string.romm_a_empty)
        AddressError.INVALID -> ctx.getString(R.string.romm_a_invalid)
        AddressError.UNSUPPORTED_SCHEME -> ctx.getString(R.string.romm_a_scheme)
        AddressError.CREDENTIALS_IN_URL -> ctx.getString(R.string.romm_a_creds)
        AddressError.PLAIN_HTTP -> ctx.getString(R.string.romm_e_http)
        AddressError.TAILSCALE_IP -> ctx.getString(R.string.romm_e_tailscale, host)
    }
    is RommProblem.Server -> when (error.kind) {
        RommError.Kind.NOT_ROMM -> ctx.getString(R.string.romm_e_not_romm)
        RommError.Kind.UNREACHABLE -> ctx.getString(R.string.romm_e_unreachable, error.detail)
        RommError.Kind.CLEARTEXT_BLOCKED -> ctx.getString(R.string.romm_e_http)
        RommError.Kind.BAD_CREDENTIALS -> ctx.getString(R.string.romm_e_creds)
        RommError.Kind.ACCOUNT_DISABLED -> ctx.getString(R.string.romm_e_disabled)
        RommError.Kind.FORBIDDEN -> ctx.getString(R.string.romm_e_forbidden)
        RommError.Kind.NO_FILE -> ctx.getString(R.string.romm_e_nofile)
        RommError.Kind.SERVER -> ctx.getString(R.string.romm_e_server, error.detail.toIntOrNull() ?: 0)
        RommError.Kind.BAD_RESPONSE -> ctx.getString(R.string.romm_e_badresp)
        RommError.Kind.CANCELLED -> ctx.getString(R.string.romm_e_cancel)
    }
    RommProblem.Fields -> ctx.getString(R.string.romm_f_fields)
    RommProblem.NoSpace -> ctx.getString(R.string.romm_f_nospace)
    is RommProblem.NotPlayable -> why
    RommProblem.Unreadable -> ctx.getString(R.string.romm_f_unreadable)
}

/** The RomM page in the library: the server's platforms and games with RomM's own covers. A game not on this device is cloud-only; a tap downloads it, then it plays. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun RommScreen(model: RommModel, games: List<Game>, onPlay: (Game) -> Unit, onBack: () -> Unit) {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    var message by remember { mutableStateOf<String?>(null) }
    var detail by remember { mutableStateOf<RommRom?>(null) }
    BackHandler { onBack() }

    LaunchedEffect(model.selectedPlatform, model.search) {
        if (model.platforms.isEmpty()) model.refreshPlatforms()
        if (model.search.isNotEmpty()) delay(350)   // let the typing settle
        if (model.phase != RommModel.Phase.NotConfigured) model.loadItems()
    }
    LaunchedEffect(message) { if (message != null) { delay(4000); message = null } }

    fun open(rom: RommRom) {
        if (model.progress.containsKey(rom.id)) return
        model.localGame(rom)?.let { onPlay(it); return }
        message = ctx.getString(R.string.romm_downloading_n, rom.title)
        scope.launch {
            try { onPlay(model.bringToDevice(rom)) }
            catch (e: RommProblemException) { if ((e.problem as? RommProblem.Server)?.error?.kind != RommError.Kind.CANCELLED) message = "${rom.title}: ${e.problem.text(ctx)}" }
        }
    }

    Column(Modifier.fillMaxSize().background(Palette.floor).windowInsetsPadding(WindowInsets.safeDrawing).padding(horizontal = 16.dp, vertical = 12.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text("RomM", color = Palette.cream, fontSize = 26.sp, fontWeight = FontWeight.Bold, modifier = Modifier.testTag("romm-title"))
                Text(model.address, color = Palette.dim, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            Pill(stringResource(R.string.romm_done), Palette.panel, Modifier.testTag("back")) { onBack() }
        }
        Spacer(Modifier.height(10.dp))
        Field(model.search, { model.search = it }, stringResource(R.string.romm_search), Modifier.testTag("romm-search"), ime = ImeAction.Search)
        Spacer(Modifier.height(10.dp))
        if (model.platforms.isNotEmpty()) LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            item { NeonChip(stringResource(R.string.chip_all), null, model.selectedPlatform == null) { model.selectedPlatform = null } }
            items(model.platforms, key = { it.id }) { p -> NeonChip(p.displayName, null, model.selectedPlatform == p.id) { model.selectedPlatform = p.id } }
        }
        Spacer(Modifier.height(8.dp))
        message?.let { Text(it, color = Palette.pink, fontSize = 13.sp, modifier = Modifier.padding(vertical = 4.dp).testTag("romm-message")) }
        when {
            model.phase == RommModel.Phase.NotConfigured -> Empty(stringResource(R.string.romm_none), stringResource(R.string.romm_none_msg), null) {}
            model.phase == RommModel.Phase.Failed -> Empty(stringResource(R.string.romm_cant), model.failure?.text(ctx) ?: "", stringResource(R.string.romm_retry)) {
                scope.launch { model.refreshPlatforms(); model.loadItems() } }
            model.phase == RommModel.Phase.Loading && model.items.isEmpty() -> Box(Modifier.fillMaxWidth().padding(40.dp), contentAlignment = Alignment.Center) { CircularProgressIndicator(color = Palette.pink) }
            model.items.isEmpty() -> Empty(stringResource(R.string.romm_nothing), stringResource(if (model.search.isEmpty()) R.string.romm_nothing_msg else R.string.romm_no_match), null) {}
            else -> LazyVerticalGrid(GridCells.Adaptive(120.dp), Modifier.fillMaxSize().testTag("romm-grid"), contentPadding = PaddingValues(vertical = 8.dp),
                horizontalArrangement = Arrangement.spacedBy(12.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
                items(model.items, key = { it.id }) { rom ->
                    val onDevice = model.localGame(rom) != null || games.any { it.source == rom.libraryKey(model.tag) }
                    Tile(model, rom, onDevice, Modifier.combinedClickable(onClick = { open(rom) }, onLongClick = { detail = rom }))
                    if (rom.id == model.items.lastOrNull()?.id) LaunchedEffect(rom.id, model.items.size) { model.loadMore() }
                }
                item(span = { androidx.compose.foundation.lazy.grid.GridItemSpan(maxLineSpan) }) {
                    Text(stringResource(R.string.romm_footer), color = Palette.dim, fontSize = 12.sp, modifier = Modifier.padding(vertical = 12.dp))
                }
            }
        }
    }
    detail?.let { rom ->
        val onDevice = model.localGame(rom) != null
        AlertDialog(onDismissRequest = { detail = null }, containerColor = Palette.panel,
            title = { Text(rom.title, color = Palette.cream) },
            text = {
                Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(listOfNotNull(rom.platformDisplayName, rom.releaseYear?.toString()).joinToString(" · "), color = Palette.dim, fontSize = 13.sp)
                    if (rom.summary.isNotEmpty()) Text(rom.summary, color = Palette.cream, fontSize = 14.sp)
                    listOf(rom.genres.joinToString(", "), rom.companies.firstOrNull().orEmpty(), rom.regions.joinToString(", ")).filter { it.isNotEmpty() }.forEach { Text(it, color = Palette.dim, fontSize = 13.sp) }
                    if (rom.sizeBytes > 0) Text(android.text.format.Formatter.formatShortFileSize(ctx, rom.sizeBytes), color = Palette.dim, fontSize = 13.sp)
                }
            },
            confirmButton = { TextButton({ detail = null; open(rom) }) { Text(stringResource(if (onDevice) R.string.romm_play else R.string.romm_dl_play), color = Palette.pink) } },
            dismissButton = { TextButton({ detail = null }) { Text(stringResource(R.string.romm_done), color = Palette.cream) } })
    }
}

@Composable
private fun Empty(title: String, msg: String, action: String?, onAction: () -> Unit) {
    Column(Modifier.fillMaxWidth().padding(28.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text(title, color = Palette.cream, fontSize = 20.sp, fontWeight = FontWeight.SemiBold)
        Text(msg, color = Palette.dim, fontSize = 14.sp)
        if (action != null) Pill(action, Palette.pink, Modifier.testTag("romm-retry")) { onAction() }
    }
}

/** One game from the server: its RomM cover, the title, and whether it is on this device or still on the server (cloud-only). */
@Composable
private fun Tile(model: RommModel, rom: RommRom, onDevice: Boolean, modifier: Modifier) {
    val progress = model.progress[rom.id]
    val failed = model.failures.containsKey(rom.id)
    val cover by produceState<androidx.compose.ui.graphics.ImageBitmap?>(null, rom.id) {
        value = model.cover(rom)?.let { b -> withContext(Dispatchers.Default) { runCatching { BitmapFactory.decodeByteArray(b, 0, b.size)?.asImageBitmap() }.getOrNull() } }
    }
    val where = stringResource(if (onDevice) R.string.romm_on_device else R.string.romm_on_server)
    Column(modifier.testTag("romm-tile-${rom.id}")) {
        Box(Modifier.fillMaxWidth().aspectRatio(0.78f).clip(RoundedCornerShape(12.dp)).background(Palette.panel), contentAlignment = Alignment.Center) {
            cover?.let { Image(it, rom.title, Modifier.fillMaxSize(), contentScale = ContentScale.Crop) }
                ?: Text(rom.title, color = Palette.cream, fontSize = 14.sp, maxLines = 4, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(8.dp))
            if (progress != null) Column(Modifier.fillMaxSize().background(Palette.ink.copy(alpha = 0.6f)), verticalArrangement = Arrangement.Center, horizontalAlignment = Alignment.CenterHorizontally) {
                if (progress >= 0) LinearProgressIndicator({ progress }, Modifier.width(80.dp), color = Palette.mint) else CircularProgressIndicator(Modifier.size(22.dp), color = Palette.mint, strokeWidth = 2.dp)
                Text(stringResource(R.string.romm_downloading), color = Palette.cream, fontSize = 12.sp, modifier = Modifier.padding(top = 6.dp))
            }
        }
        Text(rom.title, color = Palette.cream, fontSize = 14.sp, maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 6.dp))
        Text(if (failed) "⚠ " + where else where, color = if (onDevice) Palette.mint else if (failed) Palette.pink else Palette.dim, fontSize = 12.sp, maxLines = 1)
    }
}

@Composable
private fun Field(value: String, onChange: (String) -> Unit, hint: String, modifier: Modifier = Modifier, secret: Boolean = false, ime: ImeAction = ImeAction.Next, type: KeyboardType = KeyboardType.Text) {
    Box(modifier.fillMaxWidth().heightIn(min = 48.dp).clip(RoundedCornerShape(24.dp)).background(Palette.panel).padding(horizontal = 16.dp), contentAlignment = Alignment.CenterStart) {
        if (value.isEmpty()) Text(hint, color = Palette.faint, fontSize = 16.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        BasicTextField(value, onChange, singleLine = true, textStyle = TextStyle(color = Palette.cream, fontSize = 16.sp), cursorBrush = SolidColor(Palette.pink),
            visualTransformation = if (secret) PasswordVisualTransformation() else androidx.compose.ui.text.input.VisualTransformation.None,
            keyboardOptions = KeyboardOptions(imeAction = ime, keyboardType = if (secret) KeyboardType.Password else type, autoCorrectEnabled = false), modifier = Modifier.fillMaxWidth())
    }
}

/** Settings > RomM server: address, user name, password. The password goes in the Keystore-sealed vault; the only server contacted is the one typed. */
@Composable
fun RommSettings(model: RommModel) {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    var address by remember { mutableStateOf(model.address) }
    var user by remember { mutableStateOf(model.username) }
    var password by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var problem by remember { mutableStateOf<String?>(null) }
    var connected by remember { mutableStateOf(model.configured) }
    var confirm by remember { mutableStateOf(false) }
    Column(Modifier.verticalScroll(rememberScrollState())) {
        Text(stringResource(R.string.romm_server), color = Palette.cream, fontSize = 26.sp, fontWeight = FontWeight.Bold, modifier = Modifier.testTag("settings-title"))
        Spacer(Modifier.height(14.dp))
        if (connected) {
            Text(model.address, color = Palette.cream, fontSize = 16.sp, modifier = Modifier.testTag("romm-connected"))
            Text(listOfNotNull(model.username, model.version?.let { "RomM $it" }).joinToString(" · "), color = Palette.dim, fontSize = 13.sp)
            Spacer(Modifier.height(12.dp))
            Pill(stringResource(R.string.romm_disconnect_btn), Palette.panel, Modifier.fillMaxWidth().testTag("romm-disconnect")) { confirm = true }
        } else {
            Field(address, { address = it }, stringResource(R.string.romm_addr_hint), Modifier.testTag("romm-address"), type = KeyboardType.Uri)
            Spacer(Modifier.height(8.dp))
            RommHostPolicy.tailscaleIpTyped(address)?.let { h -> Text(stringResource(R.string.romm_e_tailscale, h), color = Palette.pink, fontSize = 13.sp, modifier = Modifier.padding(top = 6.dp).testTag("romm-tailscale-hint")) }
            Spacer(Modifier.height(8.dp))
            Field(user, { user = it }, stringResource(R.string.romm_user), Modifier.testTag("romm-user"))
            Spacer(Modifier.height(8.dp))
            Field(password, { password = it }, stringResource(R.string.romm_pass), Modifier.testTag("romm-pass"), secret = true, ime = ImeAction.Done)
            Spacer(Modifier.height(12.dp))
            Pill(stringResource(if (busy) R.string.romm_connecting else R.string.romm_connect), Palette.pink, Modifier.fillMaxWidth().testTag("romm-connect")) {
                if (busy) return@Pill
                busy = true; problem = null
                scope.launch {
                    val p = model.connect(address, user, password)
                    busy = false
                    if (p != null) problem = p.text(ctx) else { connected = true; password = "" }
                }
            }
            problem?.let { Text(it, color = Palette.pink, fontSize = 13.sp, modifier = Modifier.padding(top = 8.dp).testTag("romm-problem")) }
        }
        Spacer(Modifier.height(14.dp))
        Text(stringResource(R.string.romm_privacy), color = Palette.dim, fontSize = 12.sp)
    }
    if (confirm) AlertDialog(onDismissRequest = { confirm = false }, containerColor = Palette.panel,
        title = { Text(stringResource(R.string.romm_disconnect_q), color = Palette.cream) },
        text = { Text(stringResource(R.string.romm_disconnect_note), color = Palette.dim) },
        confirmButton = { TextButton({ model.disconnect(); connected = false; confirm = false }) { Text(stringResource(R.string.romm_disconnect), color = Palette.red) } },
        dismissButton = { TextButton({ confirm = false }) { Text(stringResource(R.string.romm_done), color = Palette.cream) } })
}
