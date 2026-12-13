// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.library

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.clickable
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
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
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
    val ctx = androidx.compose.ui.platform.LocalContext.current
    val sys = Systems.byId(game.systemId)
    var idMsg by remember { mutableStateOf<String?>(null) }
    var query by remember { mutableStateOf("") }
    var results by remember { mutableStateOf<List<com.blainemiller.parlor.identify.GameCandidate>?>(null) }
    fun failText(f: com.blainemiller.parlor.identify.GameDatabase.Failure) = ctx.getString(when (f) {
        com.blainemiller.parlor.identify.GameDatabase.Failure.NoDatabase -> R.string.id_no_db
        com.blainemiller.parlor.identify.GameDatabase.Failure.NotDownloaded, is com.blainemiller.parlor.identify.GameDatabase.Failure.Offline -> R.string.id_offline
        is com.blainemiller.parlor.identify.GameDatabase.Failure.NotPublished -> R.string.id_not_published
        com.blainemiller.parlor.identify.GameDatabase.Failure.Unreadable -> R.string.id_unreadable
    })
    fun methodText(m: com.blainemiller.parlor.identify.DatIndex.Method) = ctx.getString(when (m) {
        com.blainemiller.parlor.identify.DatIndex.Method.SHA1 -> R.string.id_m_sha1; com.blainemiller.parlor.identify.DatIndex.Method.CRC -> R.string.id_m_crc
        com.blainemiller.parlor.identify.DatIndex.Method.SERIAL -> R.string.id_m_serial; com.blainemiller.parlor.identify.DatIndex.Method.NAME -> R.string.id_m_name
        com.blainemiller.parlor.identify.DatIndex.Method.SIMILAR_NAME -> R.string.id_m_similar
    })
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
    fun findCover() {
        if (busy) return
        if (g.coverCustom) { status = R.string.ed_kept; return }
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
                Pill(stringResource(R.string.ed_find), Palette.boothHi, Modifier.fillMaxWidth().testTag("ed-find")) { findCover() }
                status?.let { Text(stringResource(it), color = Palette.pink, fontSize = 13.sp, modifier = Modifier.testTag("ed-status")) }
                if (g.cover.isNotEmpty()) Pill(stringResource(R.string.ed_clear), Palette.panel, Modifier.fillMaxWidth().testTag("ed-clear")) {
                    val old = g.cover; ops.store.update(g.id) { it.copy(cover = "", coverCustom = false) }; ops.covers.delete(old); g = ops.store.byId(g.id) ?: g; ops.reload(); status = null
                }
                Text(stringResource(R.string.id_title), color = Palette.dim, fontSize = 12.sp)
                Text(if (g.identified) g.databaseTitle else stringResource(R.string.id_none), color = Palette.cream, fontSize = 14.sp, modifier = Modifier.testTag("id-current"))
                if (g.identified && (g.region.isNotEmpty() || g.year > 0)) Text(listOf(g.region, if (g.year > 0) g.year.toString() else "").filter { it.isNotEmpty() }.joinToString("  \u00b7  "), color = Palette.dim, fontSize = 12.sp)
                if (sys != null) {
                    Pill(stringResource(R.string.id_identify), Palette.boothHi, Modifier.fillMaxWidth().testTag("ed-identify")) {
                        if (busy) return@Pill
                        busy = true; idMsg = ctx.getString(R.string.id_working)
                        scope.launch {
                            val out = withContext(Dispatchers.IO) {
                                ops.db.forgetFailure(sys)
                                ops.store.byId(g.id)?.let { ops.store.update(g.id) { it.copy(identityPinned = false) }; ops.identifier.identify(ops.store.byId(g.id) ?: it, download = true) }
                            }
                            g = ops.store.byId(g.id) ?: g
                            if (!g.titleCustom) title = g.title
                            ops.reload()
                            idMsg = when (out) {
                                is com.blainemiller.parlor.identify.Identifier.Outcome.Matched -> ctx.getString(R.string.id_matched, methodText(out.method), com.blainemiller.parlor.identify.TitleCleaner.displayTitle(out.name))
                                com.blainemiller.parlor.identify.Identifier.Outcome.NotInDatabase -> ctx.getString(R.string.id_not_in)
                                is com.blainemiller.parlor.identify.Identifier.Outcome.Unavailable -> failText(out.why)
                                com.blainemiller.parlor.identify.Identifier.Outcome.FileUnreadable -> ctx.getString(R.string.id_file)
                                com.blainemiller.parlor.identify.Identifier.Outcome.Bundled -> ctx.getString(R.string.id_bundled)
                                else -> ctx.getString(R.string.id_not_in)
                            }
                            busy = false
                        }
                    }
                    Box(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(Palette.ink).padding(12.dp)) {
                        if (query.isEmpty()) Text(stringResource(R.string.id_search), color = Palette.dim, fontSize = 14.sp)
                        BasicTextField(query, { query = it }, singleLine = true, textStyle = TextStyle(color = Palette.cream, fontSize = 14.sp), cursorBrush = SolidColor(Palette.pink), modifier = Modifier.fillMaxWidth().testTag("id-search"))
                    }
                    Pill(stringResource(R.string.id_search_btn), Palette.boothHi, Modifier.fillMaxWidth().testTag("id-search-go")) {
                        if (busy || query.isBlank()) return@Pill
                        busy = true; idMsg = ctx.getString(R.string.id_working)
                        scope.launch {
                            val (found, failure) = withContext(Dispatchers.IO) { ops.db.forgetFailure(sys); ops.db.search(query, sys, download = true, preferredRegions = listOf(g.region).filter { it.isNotEmpty() }) }
                            results = found; idMsg = if (failure != null) failText(failure) else if (found.isEmpty()) ctx.getString(R.string.id_no_results) else null
                            busy = false
                        }
                    }
                    results?.take(8)?.forEach { c ->
                        Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(10.dp)).background(Palette.ink).clickable {
                            ops.store.update(g.id) { com.blainemiller.parlor.identify.Identifier.apply(c.entry, it, pin = true) }
                            g = ops.store.byId(g.id) ?: g; title = g.title; ops.reload(); results = null
                            idMsg = ctx.getString(R.string.id_chosen, c.title)
                            if (!g.coverCustom) findCover()
                        }.padding(10.dp).testTag("id-candidate").semantics { contentDescription = c.title + (if (c.region.isNotEmpty()) ", " + c.region else "") }) {
                            Text(c.title, color = Palette.cream, fontSize = 14.sp)
                            Text(listOf(c.region, c.year?.toString() ?: "").filter { it.isNotEmpty() }.joinToString("  \u00b7  "), color = Palette.dim, fontSize = 11.sp)
                        }
                    }
                    Pill(stringResource(R.string.id_not_listed), Palette.panel, Modifier.fillMaxWidth().testTag("id-not-listed")) {
                        ops.store.update(g.id) { com.blainemiller.parlor.identify.Identifier.markNotListed(it) }
                        g = ops.store.byId(g.id) ?: g; ops.reload(); results = null; idMsg = ctx.getString(R.string.id_unlisted_done)
                    }
                    idMsg?.let { Text(it, color = Palette.pink, fontSize = 13.sp, modifier = Modifier.testTag("id-status")) }
                    Text(stringResource(R.string.id_note), color = Palette.dim, fontSize = 11.sp)
                }
                Text(stringResource(R.string.ed_note), color = Palette.dim, fontSize = 11.sp)
            }
        },
        confirmButton = { TextButton({
            val t = title.trim()
            if (t.isNotEmpty() && t != g.title) { ops.store.update(g.id) { it.copy(title = t, titleCustom = true) }; ops.reload() }
            onClose()
        }, Modifier.testTag("ed-save")) { Text(stringResource(R.string.ed_save), color = Palette.pink) } },
        dismissButton = { TextButton(onClose) { Text(stringResource(R.string.ed_cancel), color = Palette.cream) } })
}
