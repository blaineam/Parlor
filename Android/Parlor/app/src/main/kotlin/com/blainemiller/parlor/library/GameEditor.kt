// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.library

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.background
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.blainemiller.parlor.R
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * Edit a game: its title and its cover (a picture from the device, a lookup in libretro-thumbnails when asked, or none). Cover changes
 * apply at once; the title is saved with Save.
 */
@Composable
fun GameEditor(game: Game, ops: LibraryOps, onClose: () -> Unit) {
    var g by remember { mutableStateOf(game) }
    var title by remember { mutableStateOf(game.title) }
    var status by remember { mutableStateOf<Int?>(null) }
    var busy by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri ->
        if (uri != null) scope.launch {
            val name = withContext(Dispatchers.IO) { ops.covers.fromUri(uri) }
            if (name == null) status = R.string.ed_bad_picture else {
                val old = g.cover
                ops.store.update(g.id) { it.copy(cover = name, coverCustom = true) }; ops.covers.delete(old)
                g = ops.store.byId(g.id) ?: g; ops.reload(); status = null
            }
        }
    }
    AlertDialog(onDismissRequest = onClose, containerColor = Palette.panel,
        title = { Text(stringResource(R.string.ed_edit), color = Palette.cream) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(stringResource(R.string.ed_title), color = Palette.dim, fontSize = 12.sp)
                Box(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(Palette.ink).padding(12.dp)) {
                    BasicTextField(title, { title = it }, singleLine = true, textStyle = TextStyle(color = Palette.cream, fontSize = 15.sp), cursorBrush = SolidColor(Palette.pink), modifier = Modifier.fillMaxWidth().testTag("ed-title"))
                }
                Text(stringResource(R.string.ed_cover), color = Palette.dim, fontSize = 12.sp)
                Box(Modifier.width(120.dp).testTag("ed-art")) { GameArt(g, ops.covers) }
                Pill(stringResource(R.string.ed_pick), Palette.boothHi, Modifier.fillMaxWidth().testTag("ed-pick")) { picker.launch("image/*") }
                Pill(stringResource(R.string.ed_find), Palette.boothHi, Modifier.fillMaxWidth().testTag("ed-find")) {
                    if (busy) return@Pill
                    if (g.coverCustom) { status = R.string.ed_kept; return@Pill }
                    busy = true; status = R.string.ed_working
                    scope.launch {
                        val r = withContext(Dispatchers.IO) { ops.covers.fetch(g) }
                        when (r) {
                            is Covers.Outcome.Fetched -> { val old = g.cover; ops.store.update(g.id) { it.copy(cover = r.name, coverCustom = false) }; ops.covers.delete(old); g = ops.store.byId(g.id) ?: g; ops.reload(); status = R.string.ed_found }
                            Covers.Outcome.NotAvailable -> status = R.string.ed_none
                            Covers.Outcome.KeptCustom -> status = R.string.ed_kept
                            is Covers.Outcome.Offline -> status = R.string.ed_offline
                            is Covers.Outcome.Failed -> status = R.string.ed_none
                        }
                        busy = false
                    }
                }
                if (g.cover.isNotEmpty()) Pill(stringResource(R.string.ed_clear), Palette.panel, Modifier.fillMaxWidth().testTag("ed-clear")) {
                    val old = g.cover; ops.store.update(g.id) { it.copy(cover = "", coverCustom = false) }; ops.covers.delete(old); g = ops.store.byId(g.id) ?: g; ops.reload(); status = null
                }
                status?.let { Text(stringResource(it), color = Palette.pink, fontSize = 13.sp, modifier = Modifier.testTag("ed-status")) }
                Text(stringResource(R.string.ed_note), color = Palette.dim, fontSize = 11.sp)
            }
        },
        confirmButton = { TextButton({
            val t = title.trim()
            if (t.isNotEmpty() && t != game.title) { ops.store.update(g.id) { it.copy(title = t, titleCustom = true) }; ops.reload() }
            onClose()
        }, Modifier.testTag("ed-save")) { Text(stringResource(R.string.ed_save), color = Palette.pink) } },
        dismissButton = { TextButton(onClose) { Text(stringResource(R.string.ed_cancel), color = Palette.cream) } })
}
