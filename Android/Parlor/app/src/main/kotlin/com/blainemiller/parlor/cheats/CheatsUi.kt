// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.cheats

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.blainemiller.parlor.R
import com.blainemiller.parlor.library.Palette
import com.blainemiller.parlor.library.Pill
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * The cheat manager for one game (the Apple app's CheatManagerView): a switch per code with how it is applied, add/edit with live
 * validation from the Rust engine, and a user-initiated download of community codes. [apply] pushes the list to the running core.
 */
@Composable
fun CheatsScreen(title: String, systemId: String, store: CheatStore, apply: (List<Cheat>) -> Map<String, CheatMode>, onBack: () -> Unit) {
    var list by remember { mutableStateOf(store.cheats) }
    var modes by remember { mutableStateOf(emptyMap<String, CheatMode>()) }
    var editing by remember { mutableStateOf<Cheat?>(null) }
    var creating by remember { mutableStateOf(false) }
    var downloading by remember { mutableStateOf(false) }
    val supported = CheatSystems.hostId(systemId) != null
    fun refresh() { list = store.cheats; modes = apply(list) }
    LaunchedEffect(Unit) { modes = apply(list) }
    Column(Modifier.fillMaxSize().background(Palette.ink).windowInsetsPadding(WindowInsets.safeDrawing).verticalScroll(rememberScrollState()).padding(20.dp)) {
        Pill(stringResource(R.string.cheat_back), Palette.panel, Modifier.testTag("back")) { onBack() }
        Spacer(Modifier.height(16.dp))
        Text(stringResource(R.string.cheats), color = Palette.cream, fontSize = 26.sp, fontWeight = FontWeight.Bold)
        Text(title, color = Palette.dim, fontSize = 14.sp)
        Spacer(Modifier.height(12.dp))
        if (!supported) Text(stringResource(R.string.cheat_unsupported), color = Palette.violetText, fontSize = 14.sp, modifier = Modifier.padding(vertical = 8.dp))
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Pill(stringResource(R.string.cheat_add), if (supported) Palette.pink else Palette.panel, Modifier.testTag("cheat-add")) { if (supported) creating = true }
            Pill(stringResource(R.string.cheat_find), Palette.boothHi, Modifier.testTag("cheat-find")) { if (supported) downloading = true }
        }
        Spacer(Modifier.height(14.dp))
        if (list.isEmpty()) {
            Column(Modifier.fillMaxWidth().padding(vertical = 28.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Text(stringResource(R.string.cheat_none_title), color = Palette.cream, fontSize = 18.sp, fontWeight = FontWeight.SemiBold)
                Text(stringResource(R.string.cheat_none_msg), color = Palette.dim, fontSize = 14.sp, modifier = Modifier.padding(top = 4.dp))
            }
        }
        list.forEach { c ->
            val name = c.desc.ifBlank { stringResource(R.string.cheat_untitled) }
            Column(Modifier.fillMaxWidth().padding(bottom = 10.dp).clip(RoundedCornerShape(16.dp)).background(Palette.panel).border(BorderStroke(1.dp, Palette.line), RoundedCornerShape(16.dp)).padding(14.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(name, color = Palette.cream, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
                        Text(c.code, color = Palette.dim, fontSize = 12.sp, fontFamily = FontFamily.Monospace, maxLines = 2)
                    }
                    Switch(c.enabled, { on -> store.setEnabled(c.id, on); refresh() }, Modifier.semantics { contentDescription = name }.testTag("cheat-switch"))
                }
                Row(Modifier.padding(top = 8.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    val m = modes[c.id]
                    if (c.enabled && m != null) Text(stringResource(when (m) { CheatMode.CORE -> R.string.cheat_mode_core; CheatMode.POKE -> R.string.cheat_mode_poke; else -> R.string.cheat_mode_none }),
                        color = if (m == CheatMode.NONE) Palette.pink else Palette.mint, fontSize = 11.sp, fontWeight = FontWeight.Bold,
                        modifier = Modifier.border(1.dp, if (m == CheatMode.NONE) Palette.pink else Palette.mint, RoundedCornerShape(8.dp)).padding(horizontal = 8.dp, vertical = 2.dp))
                    Spacer(Modifier.weight(1f))
                    Pill(stringResource(R.string.cheat_edit_btn), Palette.boothHi) { editing = c }
                    Pill(stringResource(R.string.cheat_delete), Palette.boothHi) { store.remove(c.id); refresh() }
                }
            }
        }
        store.attribution?.let { Text(stringResource(R.string.cheat_credits, it), color = Palette.faint, fontSize = 12.sp, modifier = Modifier.padding(top = 8.dp)) }
    }
    if (creating || editing != null) CheatEditor(systemId, editing, { creating = false; editing = null }) { saved -> store.upsert(saved); creating = false; editing = null; refresh() }
    if (downloading) CheatDownload(title, systemId, store, { downloading = false }) { refresh() }
}

@Composable
private fun CheatEditor(systemId: String, existing: Cheat?, onDismiss: () -> Unit, onSave: (Cheat) -> Unit) {
    var name by remember { mutableStateOf(existing?.desc ?: "") }
    var code by remember { mutableStateOf(existing?.code ?: "") }
    val trimmed = code.trim()
    val a = remember(trimmed) { if (trimmed.isEmpty()) null else CheatCodec.analyze(systemId, trimmed) }
    AlertDialog(onDismissRequest = onDismiss, containerColor = Palette.panel,
        title = { Text(stringResource(if (existing == null) R.string.cheat_new else R.string.cheat_edit_title), color = Palette.cream) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.verticalScroll(rememberScrollState())) {
                OutlinedTextField(name, { name = it }, label = { Text(stringResource(R.string.cheat_name)) }, singleLine = true, modifier = Modifier.fillMaxWidth().testTag("cheat-name"))
                OutlinedTextField(code, { code = it }, label = { Text(stringResource(R.string.cheat_code)) }, minLines = 2, maxLines = 6, textStyle = androidx.compose.ui.text.TextStyle(fontFamily = FontFamily.Monospace),
                    keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Characters, autoCorrectEnabled = false), modifier = Modifier.fillMaxWidth().testTag("cheat-code"))
                Text(stringResource(R.string.cheat_code_help), color = Palette.dim, fontSize = 12.sp)
                a?.let { if (it.valid) Text(stringResource(R.string.cheat_recognised, it.format), color = Palette.mint, fontSize = 13.sp)
                    else Text(it.error.ifEmpty { stringResource(R.string.cheat_invalid) }, color = Palette.pink, fontSize = 13.sp) }
            }
        },
        confirmButton = { TextButton({ onSave(Cheat(existing?.id ?: java.util.UUID.randomUUID().toString(), name.trim(), trimmed, existing?.enabled ?: false, existing?.source ?: "custom")) }, enabled = trimmed.isNotEmpty() && a?.valid == true, modifier = Modifier.testTag("cheat-save")) { Text(stringResource(R.string.cheat_save), color = Palette.cream) } },
        dismissButton = { TextButton(onDismiss) { Text(stringResource(R.string.cheat_cancel), color = Palette.dim) } })
}

private sealed interface Phase { data object Idle : Phase; data object Searching : Phase; data object Downloading : Phase; data class Message(val res: Int, val n: Int = 0) : Phase }

@Composable
private fun CheatDownload(title: String, systemId: String, store: CheatStore, onDismiss: () -> Unit, onAdded: () -> Unit) {
    var phase by remember { mutableStateOf<Phase>(Phase.Idle) }
    var files by remember { mutableStateOf(emptyList<CheatDatabase.File>()) }
    val scope = rememberCoroutineScope()
    fun failure(e: Throwable) = Phase.Message(when ((e as? CheatDatabase.Failure)?.kind) {
        CheatDatabase.Failure.Kind.UNSUPPORTED -> R.string.cheat_unsupported; CheatDatabase.Failure.Kind.NOT_FOUND -> R.string.cheat_err_notfound; else -> R.string.cheat_err_offline })
    fun get(f: CheatDatabase.File) { phase = Phase.Downloading; files = emptyList()
        scope.launch { phase = try {
            val found = withContext(Dispatchers.IO) { CheatDatabase.download(f) }
            val n = store.addDownloaded(found, "${f.title} - ${CheatDatabase.LICENSE}"); onAdded()
            if (n == 0) Phase.Message(R.string.cheat_dl_dup) else Phase.Message(R.string.cheat_dl_added, n)
        } catch (e: Exception) { failure(e) } } }
    fun search() { phase = Phase.Searching; files = emptyList()
        scope.launch { try {
            val f = withContext(Dispatchers.IO) { CheatDatabase.find(title, systemId) }
            if (f.size == 1) get(f[0]) else { files = f; phase = Phase.Idle }
        } catch (e: Exception) { phase = failure(e) } } }
    AlertDialog(onDismissRequest = onDismiss, containerColor = Palette.panel,
        title = { Text(stringResource(R.string.cheat_find), color = Palette.cream) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.verticalScroll(rememberScrollState())) {
                Text(stringResource(R.string.cheat_dl_about), color = Palette.dim, fontSize = 12.sp)
                when (val p = phase) {
                    Phase.Idle -> Pill(stringResource(R.string.cheat_dl_lookup, title), Palette.pink, Modifier.testTag("cheat-lookup")) { search() }
                    Phase.Searching, Phase.Downloading -> Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        CircularProgressIndicator(Modifier.size(20.dp), color = Palette.cyan, strokeWidth = 2.dp)
                        Text(stringResource(if (p == Phase.Searching) R.string.cheat_dl_searching else R.string.cheat_dl_downloading), color = Palette.dim, fontSize = 14.sp) }
                    is Phase.Message -> {
                        Text(if (p.n > 0) stringResource(p.res, p.n) else stringResource(p.res), color = Palette.cream, fontSize = 14.sp, modifier = Modifier.testTag("cheat-dl-result"))
                        Pill(stringResource(R.string.cheat_dl_retry), Palette.boothHi) { search() }
                    }
                }
                files.forEach { f -> Pill(f.title, Palette.boothHi, Modifier.fillMaxWidth()) { get(f) } }
            }
        },
        confirmButton = { TextButton(onDismiss) { Text(stringResource(R.string.np_close), color = Palette.cream) } })
}
