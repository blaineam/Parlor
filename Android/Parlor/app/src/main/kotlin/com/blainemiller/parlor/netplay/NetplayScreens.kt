// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.netplay

import android.content.Context
import android.content.Intent
import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.geometry.Offset
import com.blainemiller.parlor.R
import com.blainemiller.parlor.library.Palette
import com.blainemiller.parlor.library.Pill
import com.google.mlkit.vision.codescanner.GmsBarcodeScannerOptions
import com.google.mlkit.vision.codescanner.GmsBarcodeScanning
import com.google.mlkit.vision.barcode.common.Barcode

@Composable
private fun UiMsg.text(): String = raw ?: stringResource(res, *args.toTypedArray())

private val seatColors = listOf(Palette.pink, Palette.cyan, Palette.mint, Palette.violet)

/** "Play with friends": join by code or link, then the room. The game itself runs in the player; the activity swaps to it at Playing. */
@Composable
fun NetplayFlow(model: NetplayModel, initial: Invite?, onClose: () -> Unit) {
    Box(Modifier.fillMaxSize().background(Palette.floor).windowInsetsPadding(WindowInsets.safeDrawing).testTag("netplay-flow")) {
        when (model.phase) {
            NetplayModel.Phase.Menu -> JoinMenu(model, initial, onClose)
            NetplayModel.Phase.Connecting -> Column(Modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
                Neon(stringResource(R.string.np_sign_open), Palette.red, 54)
                Spacer(Modifier.height(18.dp))
                androidx.compose.material3.CircularProgressIndicator(color = Palette.cyan)
                Spacer(Modifier.height(12.dp))
                Text(stringResource(R.string.np_finding), color = Palette.dim, fontSize = 15.sp, modifier = Modifier.testTag("np-connecting"))
                Spacer(Modifier.height(18.dp))
                Pill(stringResource(R.string.join_cancel), Palette.panel, Modifier.testTag("np-cancel")) { onClose() }
            }
            NetplayModel.Phase.Lobby, NetplayModel.Phase.Playing -> if (model.phase == NetplayModel.Phase.Playing && model.roster.streaming) StreamScreen(model, onClose) else RoomScreen(model, onClose)
            NetplayModel.Phase.Ended -> Column(Modifier.fillMaxSize().padding(28.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
                Text(stringResource(R.string.np_closed_title), color = Palette.cream, fontSize = 26.sp, fontWeight = FontWeight.Bold, modifier = Modifier.semantics { heading() })
                Spacer(Modifier.height(10.dp))
                Text(model.endedWhy?.text() ?: "", color = Palette.pink, fontSize = 15.sp, textAlign = TextAlign.Center, modifier = Modifier.testTag("np-ended-why"))
                Spacer(Modifier.height(20.dp))
                Pill(stringResource(R.string.np_close), Palette.violet, Modifier.testTag("np-close")) { onClose() }
            }
        }
    }
}

/** The room is playing a game that runs on one player's device: this phone is a controller with a picture, on the relay's seat page. */
@Composable
private fun StreamScreen(model: NetplayModel, onLeave: () -> Unit) {
    var asking by remember { mutableStateOf(false) }
    val seat = model.seat
    BackHandler(seat == null) { asking = true }
    if (seat != null) key(seat) { SeatScreen(seat, joinAs = model.playerName) { asking = true } }
    else Column(Modifier.fillMaxSize().padding(28.dp).testTag("np-stream-wait"), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
        androidx.compose.material3.CircularProgressIndicator(color = Palette.cyan)
        Spacer(Modifier.height(14.dp))
        Text(stringResource(R.string.np_stream_setup, model.nameOfToken(model.roster.own) ?: stringResource(R.string.np_player)), color = Palette.dim, fontSize = 15.sp, textAlign = TextAlign.Center)
        Spacer(Modifier.height(18.dp))
        Pill(stringResource(R.string.np_leave), Palette.panel, Modifier.testTag("np-stream-leave")) { asking = true }
    }
    if (asking) AlertDialog(onDismissRequest = { asking = false }, containerColor = Palette.panel, modifier = Modifier.testTag("np-stream-ask"),
        title = { Text(stringResource(R.string.np_stream_leave_title), color = Palette.cream) },
        text = { Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            if (model.isHost) Pill(stringResource(R.string.np_stream_another), Palette.violet, Modifier.fillMaxWidth().testTag("np-stream-another")) { asking = false; model.endStream() }
            Pill(stringResource(R.string.np_stream_leave_room), Palette.boothHi, Modifier.fillMaxWidth().testTag("np-stream-out")) { asking = false; onLeave() }
            Pill(stringResource(R.string.np_stream_keep), Palette.boothHi, Modifier.fillMaxWidth().testTag("np-stream-keep")) { asking = false }
        } }, confirmButton = {})
}

@Composable
private fun Neon(word: String, color: Color, size: Int) {
    Text(word, color = color, fontSize = size.sp, fontFamily = FontFamily.Monospace, fontWeight = FontWeight.Black, letterSpacing = 6.sp,
        style = TextStyle(shadow = Shadow(color, Offset.Zero, 28f)))
}

@Composable
private fun Card(modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) {
    Column(modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(Palette.panel).border(1.dp, Palette.line, RoundedCornerShape(18.dp)).padding(16.dp), content = content)
}

private fun scanCode(ctx: Context, onCode: (String) -> Unit) {
    val opts = GmsBarcodeScannerOptions.Builder().setBarcodeFormats(Barcode.FORMAT_QR_CODE).build()
    GmsBarcodeScanning.getClient(ctx, opts).startScan()
        .addOnSuccessListener { b -> InviteLink.parse(b.rawValue)?.let { onCode(it.code) } ?: b.rawValue?.let { raw -> InviteLink.normalize(raw).takeIf { it.length in 4..8 }?.let(onCode) } }
        .addOnFailureListener { Toast.makeText(ctx, R.string.np_scan_fail, Toast.LENGTH_SHORT).show() }
}

@Composable
private fun JoinMenu(model: NetplayModel, initial: Invite?, onClose: () -> Unit) {
    val ctx = LocalContext.current
    var code by remember(initial) { mutableStateOf(initial?.code ?: "") }
    var name by remember { mutableStateOf(model.playerName) }
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(20.dp).testTag("join-screen"), horizontalAlignment = Alignment.CenterHorizontally) {
        Column(Modifier.widthIn(max = 520.dp).fillMaxWidth()) {
            Spacer(Modifier.height(16.dp))
            Text(stringResource(R.string.np_join_title), color = Palette.cream, fontSize = 28.sp, fontWeight = FontWeight.Bold, modifier = Modifier.semantics { heading() })
            Spacer(Modifier.height(6.dp))
            Text(stringResource(R.string.np_join_sub), color = Palette.dim, fontSize = 14.sp, modifier = Modifier.testTag("join-notice"))
            Spacer(Modifier.height(16.dp))
            Card {
                Text(stringResource(R.string.join_code), color = Palette.dim, fontSize = 11.sp, fontWeight = FontWeight.SemiBold)
                OutlinedTextField(code, { code = InviteLink.normalize(it).take(8) }, Modifier.fillMaxWidth().testTag("join-code"), singleLine = true,
                    placeholder = { Text("ABCD", color = Palette.faint, fontSize = 28.sp, fontFamily = FontFamily.Monospace) },
                    textStyle = TextStyle(color = Palette.cream, fontSize = 28.sp, fontWeight = FontWeight.ExtraBold, fontFamily = FontFamily.Monospace),
                    keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Characters, autoCorrectEnabled = false),
                    colors = OutlinedTextFieldDefaults.colors(focusedBorderColor = Palette.cyan, unfocusedBorderColor = Palette.line))
                Spacer(Modifier.height(12.dp))
                Text(stringResource(R.string.join_name), color = Palette.dim, fontSize = 11.sp, fontWeight = FontWeight.SemiBold)
                OutlinedTextField(name, { name = it.take(20) }, Modifier.fillMaxWidth().testTag("join-name"), singleLine = true,
                    textStyle = TextStyle(color = Palette.cream, fontSize = 18.sp),
                    colors = OutlinedTextFieldDefaults.colors(focusedBorderColor = Palette.pink, unfocusedBorderColor = Palette.line))
                Spacer(Modifier.height(8.dp))
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(stringResource(R.string.np_watch), color = Palette.cream, fontSize = 15.sp, modifier = Modifier.weight(1f))
                    Switch(model.spectate, { model.spectate = it }, Modifier.testTag("join-watch"),
                        colors = SwitchDefaults.colors(checkedTrackColor = Palette.cyan, checkedThumbColor = Palette.ink))
                }
                model.error?.let { Text(it.text(), color = Palette.pink, fontSize = 13.sp, modifier = Modifier.padding(top = 8.dp).testTag("np-error")) }
            }
            Spacer(Modifier.height(16.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                Pill(stringResource(R.string.join_cancel), Palette.panel, Modifier.testTag("join-cancel")) { onClose() }
                Pill(stringResource(R.string.np_scan), Palette.boothHi, Modifier.testTag("join-scan")) { scanCode(ctx) { code = it } }
                Pill(stringResource(R.string.join_go), if (code.length >= 4) Palette.pink else Palette.boothHi, Modifier.testTag("join-go")) {
                    if (code.length >= 4) { model.rename(name); model.join(code) }
                }
            }
            Spacer(Modifier.height(10.dp))
            Pill(stringResource(R.string.np_lobby_start), Palette.violet, Modifier.testTag("np-lobby-start")) { model.rename(name); model.hostLobby() }
            Text(stringResource(R.string.np_lobby_start_sub), color = Palette.dim, fontSize = 12.sp, modifier = Modifier.padding(top = 4.dp))
            Spacer(Modifier.height(6.dp))
            Text(stringResource(R.string.join_open_guest), color = Palette.violetText, fontSize = 13.sp, fontWeight = FontWeight.SemiBold,
                modifier = Modifier.clip(RoundedCornerShape(8.dp)).clickable { if (code.length >= 4 && !openGuestPage(ctx, Invite(code))) { copyToClipboard(ctx, InviteLink.guestPage(Invite(code))); Toast.makeText(ctx, R.string.seat_no_browser_copied, Toast.LENGTH_LONG).show() } }.padding(vertical = 8.dp).testTag("join-guest"))
        }
    }
}

@Composable
private fun RoomScreen(model: NetplayModel, onLeave: () -> Unit) {
    val ctx = LocalContext.current
    val r = model.roster
    val me = model.myMember
    var name by remember { mutableStateOf(model.playerName) }
    val spectating = me?.spectator == true
    val signRes = if (!model.connected) R.string.np_sign_brb else if (r.started) R.string.np_sign_live else R.string.np_sign_open
    val signColor = if (!model.connected) Palette.violet else if (r.started) Palette.mint else Palette.red
    val title = if (r.pre) stringResource(R.string.np_pick_title) else r.title.ifEmpty { stringResource(R.string.np_room) }
    val signA11y = if (r.pre) stringResource(if (model.connected) R.string.np_a11y_open_pre else R.string.np_a11y_brb_pre)
    else stringResource(if (!model.connected) R.string.np_a11y_brb else if (r.started) R.string.np_a11y_live else R.string.np_a11y_open, title)
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val wide = maxWidth > 760.dp
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp, vertical = 16.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Column(Modifier.widthIn(max = if (wide) 1100.dp else 560.dp).fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(stringResource(if (model.isHost) R.string.np_hosting else R.string.np_waiting_host), color = Palette.dim, fontSize = 13.sp, modifier = Modifier.weight(1f))
                    Pill(stringResource(R.string.np_leave), Palette.panel, Modifier.testTag("np-leave")) { onLeave() }
                }
                @Composable fun sign() = Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(24.dp)).background(Palette.ink).border(2.dp, Palette.cyan, RoundedCornerShape(24.dp)).padding(vertical = 24.dp, horizontal = 16.dp)
                    .clearAndSetSemantics { contentDescription = signA11y; heading() }, horizontalAlignment = Alignment.CenterHorizontally) {
                    Neon(stringResource(signRes), signColor, 64)
                    Spacer(Modifier.height(10.dp))
                    if (!r.pre) Text(stringResource(R.string.np_now_playing), color = Palette.dim, fontSize = 12.sp)
                    Text(title, color = Palette.cream, fontSize = 20.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center, maxLines = 2)
                    if (r.streaming) Text(stringResource(R.string.np_shelf_runs, model.nameOfToken(r.own) ?: stringResource(R.string.np_player)), color = Palette.cyan, fontSize = 13.sp, textAlign = TextAlign.Center, modifier = Modifier.padding(top = 6.dp).testTag("np-stream-from"))
                }
                @Composable fun ticket() { model.code?.let { code ->
                    Card(Modifier.testTag("np-ticket")) {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                            model.inviteUrl?.let { url ->
                                val qrLabel = stringResource(R.string.np_qr)
                                QrCode(url, 112.dp, Modifier.clip(RoundedCornerShape(10.dp)).semantics { contentDescription = qrLabel }.testTag("np-qr"))
                            }
                            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                Text(stringResource(R.string.join_code), color = Palette.dim, fontSize = 12.sp)
                                val spoken = stringResource(R.string.np_code_a11y, code.toList().joinToString(" "))
                                Text(code, color = Palette.cream, fontSize = 34.sp, fontWeight = FontWeight.Bold, fontFamily = FontFamily.Monospace, letterSpacing = 4.sp, maxLines = 1,
                                    modifier = Modifier.semantics { contentDescription = spoken }.testTag("np-code"))
                                model.inviteUrl?.let { url ->
                                    val msg = if (r.pre) stringResource(R.string.np_share_msg_lobby, url) else stringResource(R.string.np_share_msg, r.title, url)
                                    Pill(stringResource(R.string.np_share), Palette.boothHi, Modifier.testTag("np-share")) { share(ctx, msg) }
                                }
                            }
                        }
                    }
                } }
                @Composable fun booth() = Card {
                    Row(Modifier.semantics(mergeDescendants = true) { heading() }) {
                        Text(stringResource(R.string.np_booth), color = Palette.cream, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
                        val taken = (0 until r.maxPlayers).count { s -> r.members.any { s in it.slots } }
                        Text(stringResource(R.string.np_seats, taken, r.maxPlayers), color = Palette.dim, fontSize = 12.sp)
                    }
                    Spacer(Modifier.height(10.dp))
                    for (row in (0 until r.maxPlayers).chunked(2)) {
                        Row(horizontalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.padding(bottom = 10.dp)) {
                            for (slot in row) SeatCard(model, slot, Modifier.weight(1f))
                            if (row.size == 1) Spacer(Modifier.weight(1f))
                        }
                    }
                    val watchers = r.members.filter { it.spectator }.map { (model.nameOf(it) ?: stringResource(R.string.np_player)) + if (it.token == me?.token) " " + stringResource(R.string.np_you) else "" }
                    if (watchers.isNotEmpty()) Row {
                        Text(stringResource(R.string.np_watching), color = Palette.dim, fontSize = 12.sp); Spacer(Modifier.width(8.dp))
                        Text(watchers.joinToString(", "), color = Palette.cream, fontSize = 12.sp)
                    }
                }
                @Composable fun yourSeat() = Card {
                    Text(stringResource(R.string.np_your_seat), color = Palette.cream, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.semantics { heading() })
                    OutlinedTextField(name, { name = it.take(20); model.rename(it) }, Modifier.fillMaxWidth().padding(top = 8.dp).testTag("np-name"), singleLine = true,
                        label = { Text(stringResource(R.string.join_name), color = Palette.dim) }, textStyle = TextStyle(color = Palette.cream, fontSize = 16.sp),
                        colors = OutlinedTextFieldDefaults.colors(focusedBorderColor = Palette.cyan, unfocusedBorderColor = Palette.line))
                    if (!spectating && !r.streaming) {   // a streamed seat is one controller per device
                        Spacer(Modifier.height(10.dp))
                        Text(stringResource(R.string.np_players_here), color = Palette.dim, fontSize = 12.sp)
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.padding(top = 6.dp)) {
                            for (n in 1..r.maxPlayers) {
                                val sel = model.couch == n
                                val d = stringResource(R.string.np_couch_a11y, n)
                                Box(Modifier.size(44.dp).clip(CircleShape).background(if (sel) Palette.cyan else Palette.boothHi).border(1.dp, if (sel) Palette.cyan else Palette.line, CircleShape)
                                    .clickable { model.setCouchCount(n) }.semantics { contentDescription = d }.testTag("np-couch-$n"), contentAlignment = Alignment.Center) {
                                    Text("$n", color = if (sel) Palette.ink else Palette.cream, fontWeight = FontWeight.Bold, fontSize = 16.sp)
                                }
                            }
                        }
                    }
                }
                @Composable fun actions() = Column(verticalArrangement = Arrangement.spacedBy(12.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    model.error?.let { Text(it.text(), color = Palette.pink, fontSize = 13.sp, modifier = Modifier.testTag("np-error")) }
                    if (model.isHost && model.lobbyRoom && !r.pre && !r.started)
                        Pill(stringResource(R.string.np_lobby_back), Palette.panel, Modifier.fillMaxWidth().testTag("np-lobby-back")) { model.backToPicking() }
                    if (r.pre) {
                        if (model.isHost) Pill(stringResource(R.string.np_lobby_pick_first), Palette.boothHi, Modifier.fillMaxWidth().testTag("np-start")) {}
                        else Text(stringResource(R.string.np_lobby_host_picks), color = Palette.dim, fontSize = 12.sp, textAlign = TextAlign.Center)
                    } else {
                    if (!spectating) Pill(stringResource(if (model.ready) R.string.np_not_ready else R.string.np_ready), if (model.ready) Palette.boothHi else Palette.pink,
                        Modifier.fillMaxWidth().testTag("np-ready")) { if (model.error == null || model.isHost) model.setMyReady(!model.ready) }
                    if (model.isHost) Pill(stringResource(if (model.canStart) R.string.np_start else R.string.np_wait_all), if (model.canStart) Palette.violet else Palette.boothHi,
                        Modifier.fillMaxWidth().testTag("np-start")) { model.start() }
                    else Text(stringResource(if (r.started) R.string.np_joining else R.string.np_host_starts), color = Palette.dim, fontSize = 12.sp, textAlign = TextAlign.Center)
                    }
                }
                @Composable fun picker() {
                    model.notice?.let { Text(it.text(), color = Palette.cyan, fontSize = 14.sp, modifier = Modifier.fillMaxWidth().semantics { liveRegion = androidx.compose.ui.semantics.LiveRegionMode.Polite }.testTag("np-notice")) }
                    if (r.pre) LobbyPicker(model)
                }
                if (wide) Row(horizontalArrangement = Arrangement.spacedBy(28.dp)) {
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(16.dp)) { sign(); ticket() }
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(16.dp)) { picker(); booth(); yourSeat(); actions() }
                } else { sign(); ticket(); picker(); booth(); yourSeat(); actions() }
            }
        }
    }
}

/** Pre-game lobby: suggestions, then the games every seated player has. Everyone can Suggest or Withdraw; the host also chooses (Play this). */
@Composable
private fun LobbyPicker(model: NetplayModel) {
    val r = model.roster
    val myTok = model.myMember?.token
    val mine = r.picks.firstOrNull { it.token == myTok }
    @Composable fun row(e: LibEntry, by: String?, tag: String, own: String = "") {
        val suggested = mine != null && mine.own == own && if (own.isEmpty()) Lobby.same(mine.entry, e) else Lobby.sameEntry(mine.entry, e)
        Row(Modifier.fillMaxWidth().padding(vertical = 4.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Column(Modifier.weight(1f)) {
                Text(e.title.ifEmpty { e.core }, color = Palette.cream, fontSize = 15.sp, maxLines = 2)
                if (own.isNotEmpty()) {
                    Text(stringResource(R.string.np_shelf_from, model.nameOfToken(own) ?: stringResource(R.string.np_player)), color = Palette.cyan, fontSize = 12.sp, maxLines = 1)
                    val sys = com.blainemiller.parlor.library.Systems.byId(e.sys)?.name
                    val solo = if (Lobby.ports(e.sys) == 1) stringResource(R.string.np_shelf_solo) else null
                    listOfNotNull(sys, solo).joinToString(" · ").let { if (it.isNotEmpty()) Text(it, color = Palette.dim, fontSize = 11.sp) }
                }
                if (by != null) Text(stringResource(R.string.np_lobby_by, by), color = Palette.dim, fontSize = 11.sp)
            }
            if (model.isHost) Pill(stringResource(R.string.np_lobby_play), Palette.violet, Modifier.testTag("np-play-$tag")) { if (own.isEmpty()) model.choose(e) else model.chooseFrom(ShelfRow(e, own)) }
            if (suggested) Pill(stringResource(R.string.np_lobby_withdraw), Palette.boothHi, Modifier.testTag("np-withdraw-$tag")) { model.withdraw() }
            else Pill(stringResource(R.string.np_lobby_suggest), Palette.boothHi, Modifier.testTag("np-suggest-$tag")) { if (own.isEmpty()) model.suggest(e) else model.suggestFrom(ShelfRow(e, own)) }
        }
    }
    Card(Modifier.testTag("np-picker")) {
        Text(stringResource(R.string.np_lobby_title), color = Palette.cream, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.semantics { heading() })
        model.error?.let { Text(it.text(), color = Palette.pink, fontSize = 13.sp, modifier = Modifier.padding(top = 6.dp).testTag("np-error")) }
        if (r.picks.isNotEmpty()) {
            Spacer(Modifier.height(10.dp))
            Text(stringResource(R.string.np_lobby_suggestions), color = Palette.dim, fontSize = 12.sp)
            for ((i, p) in r.picks.reversed().withIndex()) {
                val who = r.members.firstOrNull { it.token == p.token }?.let { m -> if (m.token == myTok) model.playerName else (model.nameOf(m) ?: stringResource(R.string.np_player)) } ?: stringResource(R.string.np_player)
                row(p.entry, who, "pick-$i", p.own)
            }
        }
        Spacer(Modifier.height(10.dp))
        Text(stringResource(R.string.np_lobby_common), color = Palette.dim, fontSize = 12.sp)
        if (model.common.isEmpty()) Text(stringResource(R.string.np_lobby_none), color = Palette.faint, fontSize = 13.sp, modifier = Modifier.padding(vertical = 6.dp).testTag("np-common-none"))
        else for ((i, e) in model.common.withIndex()) row(e, null, "common-$i")
        if (r.shelf != Shelf.Closed) {
            var query by remember { mutableStateOf("") }
            var shown by remember(query) { mutableIntStateOf(10) }
            Spacer(Modifier.height(14.dp))
            Text(stringResource(R.string.np_shelf_title), color = Palette.cream, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.semantics { heading() }.testTag("np-shelf"))
            Text(stringResource(when (r.shelf) { Shelf.Old -> R.string.np_shelf_old; Shelf.Tv -> R.string.np_shelf_tv; Shelf.Off -> R.string.np_shelf_off; else -> R.string.np_shelf_note }),
                color = Palette.dim, fontSize = 12.sp, modifier = Modifier.padding(top = 4.dp).testTag("np-shelf-note"))
            if (r.shelf == Shelf.Open) {
                if (model.shelfGames.size > 10) OutlinedTextField(query, { query = it.take(40) }, Modifier.fillMaxWidth().padding(top = 8.dp).testTag("np-shelf-search"), singleLine = true,
                    label = { Text(stringResource(R.string.np_shelf_search), color = Palette.dim) }, textStyle = TextStyle(color = Palette.cream, fontSize = 16.sp),
                    colors = OutlinedTextFieldDefaults.colors(focusedBorderColor = Palette.cyan, unfocusedBorderColor = Palette.line))
                val found = remember(model.shelfGames, query) { Lobby.search(model.shelfGames, query) }
                if (found.isEmpty()) Text(stringResource(if (model.shelfGames.isEmpty()) R.string.np_shelf_loading else R.string.np_shelf_nomatch), color = Palette.faint, fontSize = 13.sp, modifier = Modifier.padding(vertical = 6.dp))
                for ((i, s) in found.take(shown).withIndex()) row(s.game, null, "shelf-$i", s.own)
                if (found.size > shown) Pill(stringResource(R.string.np_shelf_more), Palette.boothHi, Modifier.padding(top = 6.dp).testTag("np-shelf-more")) { shown += 30 }
            }
        }
    }
}

@Composable
private fun SeatCard(model: NetplayModel, slot: Int, modifier: Modifier) {
    val r = model.roster
    val m = r.members.firstOrNull { slot in it.slots }
    val you = m != null && m.token == model.myMember?.token
    val tint = seatColors[slot % 4]
    val base = m?.let { model.nameOf(it) ?: stringResource(if (it.peerId < 0) R.string.np_away_name else R.string.np_player) }
    val first = m?.slots?.firstOrNull() == slot
    val shown = base?.let { if (first) it else it + " · " + stringResource(R.string.np_guest) }
    val state = when { m == null -> ""; m.peerId < 0 -> stringResource(R.string.np_state_away); m.ready -> stringResource(R.string.np_state_ready); else -> stringResource(R.string.np_state_notready) }
    val label = if (m == null) stringResource(R.string.np_seat_open_a11y, slot + 1)
    else stringResource(R.string.np_seat_a11y, slot + 1, shown + if (you) ", " + stringResource(R.string.np_you) else "", state)
    Column(modifier.clip(RoundedCornerShape(16.dp)).background(Palette.ink.copy(alpha = if (m == null) 0.4f else 0.8f))
        .border(if (you) 2.dp else 1.dp, if (you) Palette.cyan else Palette.line.copy(alpha = 0.6f), RoundedCornerShape(16.dp)).padding(vertical = 14.dp, horizontal = 8.dp)
        .clearAndSetSemantics { contentDescription = label }.testTag("np-seat-$slot"), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (m == null) {
            Box(Modifier.size(52.dp).border(BorderStroke(1.5.dp, Palette.line), CircleShape))
            Text(stringResource(R.string.np_open_seat), color = Palette.dim, fontSize = 14.sp)
            Text("P${slot + 1}", color = Palette.faint, fontSize = 12.sp)
        } else {
            Box(Modifier.size(52.dp).clip(CircleShape).background(tint), contentAlignment = Alignment.Center) {
                Text((base ?: "?").trim().take(1).uppercase(), color = Palette.ink, fontSize = 22.sp, fontWeight = FontWeight.Bold)
            }
            Text((shown ?: "") + if (you) " " + stringResource(R.string.np_you) else "", color = Palette.cream, fontSize = 14.sp, maxLines = 1)
            val (txt, col) = when { m.peerId < 0 -> stringResource(R.string.np_away) to Palette.faint; m.ready -> stringResource(R.string.np_ready_badge) to Palette.mint; else -> stringResource(R.string.np_waiting_badge) to Palette.faint }
            Text(txt, color = col, fontSize = 10.sp, fontWeight = FontWeight.Bold, modifier = Modifier.clip(RoundedCornerShape(6.dp)).border(1.dp, col, RoundedCornerShape(6.dp)).padding(horizontal = 6.dp, vertical = 2.dp))
        }
    }
}

private fun share(ctx: Context, text: String) {
    val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text)
    ctx.startActivity(Intent.createChooser(send, null).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
}

/** In-game overlay: connection quality and graceful "someone is away" handling. Never takes touches. */
@Composable
fun NetplayHud(model: NetplayModel) {
    Column(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing).padding(top = 8.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            if (model.rttMs > 0) HudBadge(stringResource(R.string.np_ms, model.rttMs), if (model.rttMs > 150) Palette.pink else Palette.mint)
            if (!model.connected) HudBadge(stringResource(R.string.np_reconnecting), Palette.pink)
        }
        if (model.waiting) HudToast(stringResource(R.string.np_waiting_others), Palette.violet)
        model.notice?.let { HudToast(it.text(), Palette.cyan) }
    }
}

@Composable
private fun HudBadge(text: String, color: Color) {
    Text(text, color = color, fontSize = 11.sp, fontWeight = FontWeight.Bold, modifier = Modifier.clip(RoundedCornerShape(8.dp)).background(Color(0xCC0B0A1A)).border(1.dp, color, RoundedCornerShape(8.dp)).padding(horizontal = 8.dp, vertical = 3.dp)
        .semantics { contentDescription = text })
}

@Composable
private fun HudToast(text: String, color: Color) {
    Text(text, color = Palette.cream, fontSize = 13.sp, modifier = Modifier.clip(RoundedCornerShape(12.dp)).background(Color(0xE60B0A1A)).border(1.dp, color, RoundedCornerShape(12.dp)).padding(horizontal = 12.dp, vertical = 6.dp)
        .semantics { liveRegion = androidx.compose.ui.semantics.LiveRegionMode.Polite })
}
