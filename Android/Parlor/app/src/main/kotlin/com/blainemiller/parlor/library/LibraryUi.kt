// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.library

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

object Palette {
    val ink = Color(0xFF0B0720); val panel = Color(0xFF17112F); val line = Color(0xFF2E2552)
    val cream = Color(0xFFFFF3EA); val dim = Color(0xFF9A8FC8); val violet = Color(0xFF8E7CF0); val coral = Color(0xFFFF5D6C)
}

/** State the activity owns; the library UI is a pure function of it. */
class LibraryState {
    var games by mutableStateOf<List<Game>>(emptyList())
    var filter by mutableStateOf<String?>(null)
    var busy by mutableStateOf<String?>(null)
    var report by mutableStateOf<ImportReport?>(null)
    var message by mutableStateOf<String?>(null)
    var coreIds by mutableStateOf<Set<String>>(emptySet())   // systems that have a core in this build
    var shelf by mutableStateOf(true)                         // media shelf (default) or cover grid
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun LibraryScreen(
    st: LibraryState, onPlay: (Game) -> Unit, onAddFiles: () -> Unit, onAddFolder: () -> Unit,
    onRemove: (Game) -> Unit, onAbout: () -> Unit, onCancelImport: () -> Unit, onLayout: (Boolean) -> Unit = {},
) {
    var menu by remember { mutableStateOf(false) }
    var confirm by remember { mutableStateOf<Game?>(null) }
    val shown = st.games.filter { st.filter == null || it.systemId == st.filter }
    val recent = st.games.filter { it.lastPlayed > 0 }.sortedByDescending { it.lastPlayed }.take(6)
    val present = Systems.list.filter { s -> st.games.any { it.systemId == s.id } }
    Column(Modifier.fillMaxSize().background(Palette.ink).windowInsetsPadding(WindowInsets.safeDrawing)) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
            // The title takes what the pills leave and ellipsizes; the pills never wrap ("About" broke into "Abo/ut" on a 411 dp phone).
            Row(Modifier.weight(1f), verticalAlignment = Alignment.CenterVertically) {
                Text("Neon Parlor", color = Palette.cream, fontSize = 22.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false))
                Spacer(Modifier.width(8.dp)); BetaBadge()
            }
            Box {
                Pill("Add games", Palette.violet, Modifier.testTag("add").semantics { contentDescription = "Add games" }) { menu = true }
                DropdownMenu(menu, { menu = false }) {
                    DropdownMenuItem({ Text("Choose files") }, { menu = false; onAddFiles() }, Modifier.testTag("add-files"))
                    DropdownMenuItem({ Text("Choose a folder") }, { menu = false; onAddFolder() }, Modifier.testTag("add-folder"))
                }
            }
            Spacer(Modifier.width(6.dp))
            Pill(if (st.shelf) "Grid" else "Shelf", Palette.panel, Modifier.testTag("layout")) { st.shelf = !st.shelf; onLayout(st.shelf) }
            Spacer(Modifier.width(6.dp))
            Pill("About", Palette.panel, Modifier.testTag("about")) { onAbout() }
        }
        LazyRow(Modifier.fillMaxWidth(), contentPadding = PaddingValues(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            item { Chip("All ${st.games.size}", st.filter == null, Palette.violet) { st.filter = null } }
            items(present) { s -> Chip("${s.shortName} ${st.games.count { it.systemId == s.id }}", st.filter == s.id, Color(s.accent)) { st.filter = if (st.filter == s.id) null else s.id } }
        }
        st.busy?.let {
            Row(Modifier.fillMaxWidth().padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
                CircularProgressIndicator(Modifier.size(18.dp), color = Palette.violet, strokeWidth = 2.dp)
                Spacer(Modifier.width(12.dp)); Text(it, color = Palette.cream, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                Pill("Stop", Palette.panel) { onCancelImport() }
            }
        }
        st.message?.let { Text(it, color = Palette.coral, fontSize = 13.sp, modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp)) }
        if (st.shelf) MediaShelf(st, shown, recent, onPlay) { confirm = it } else
        LazyVerticalGrid(GridCells.Adaptive(150.dp), Modifier.fillMaxSize(), contentPadding = PaddingValues(16.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            if (st.filter == null && recent.isNotEmpty()) {
                item(span = { GridItemSpan(maxLineSpan) }) { Text("Continue", color = Palette.dim, fontSize = 13.sp, fontWeight = FontWeight.SemiBold) }
                items(recent.take(2), key = { "r-" + it.id }) { g -> GameCard(g, st.coreIds, onPlay) { confirm = g } }
                item(span = { GridItemSpan(maxLineSpan) }) { Text("Shelf", color = Palette.dim, fontSize = 13.sp, fontWeight = FontWeight.SemiBold) }
            }
            items(shown, key = { it.id }) { g -> GameCard(g, st.coreIds, onPlay) { confirm = g } }
            if (st.games.isEmpty()) item(span = { GridItemSpan(maxLineSpan) }) {
                Text("Your shelf is empty. Add games you own with Add games.", color = Palette.dim, fontSize = 14.sp)
            }
        }
    }
    confirm?.let { g ->
        AlertDialog(onDismissRequest = { confirm = null }, containerColor = Palette.panel,
            title = { Text(g.title, color = Palette.cream) },
            text = { Text("Remove from this device? Its saves go with it.", color = Palette.dim) },
            confirmButton = { TextButton({ onRemove(g); confirm = null }) { Text("Remove", color = Palette.coral) } },
            dismissButton = { TextButton({ confirm = null }) { Text("Keep", color = Palette.cream) } })
    }
    st.report?.let { r ->
        AlertDialog(onDismissRequest = { st.report = null }, containerColor = Palette.panel,
            title = { Text("Import finished", color = Palette.cream) },
            text = {
                Column(Modifier.verticalScroll(rememberScrollState())) {
                    Text("Added ${r.added.size}, already in your library ${r.already.size}, not imported ${r.skipped.size}.", color = Palette.cream)
                    for ((n, why) in r.skipped.take(30)) Text("$n: $why", color = Palette.dim, fontSize = 12.sp)
                }
            },
            confirmButton = { TextButton({ st.report = null }) { Text("OK", color = Palette.cream) } })
    }
}

/**
 * The media shelf (docs/SYSTEMS-UX.md): games stand on planks grouped by era and system, each as its own media (cartridge, card, disc)
 * with the title on the label. "Continue" rows come first.
 */
@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
@Composable
private fun MediaShelf(st: LibraryState, shown: List<Game>, recent: List<Game>, onPlay: (Game) -> Unit, onLong: (Game) -> Unit) {
    val bySystem = shown.groupBy { it.systemId }
    androidx.compose.foundation.lazy.LazyColumn(Modifier.fillMaxSize().testTag("shelf"), contentPadding = PaddingValues(vertical = 12.dp)) {
        if (st.games.isEmpty()) item { Text("Your shelf is empty. Add games you own with Add games.", color = Palette.dim, fontSize = 14.sp, modifier = Modifier.padding(16.dp)) }
        if (st.filter == null && recent.isNotEmpty()) {
            item { ShelfHeader("Continue", "") }
            item { ShelfRow(recent.take(6), st.coreIds, onPlay, onLong) }
        }
        for ((era, heading) in Looks.eras) {
            val systems = Systems.list.filter { (Looks.of(it.id)?.era ?: "handheld") == era && bySystem.containsKey(it.id) } +
                (if (era == "bit8") listOfNotNull(Systems.byId("parlor")?.takeIf { bySystem.containsKey("parlor") }) else emptyList())
            if (systems.isEmpty()) continue
            item(key = "era-$era") { Text(heading, color = Palette.cream, fontSize = 20.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(start = 16.dp, top = 14.dp, bottom = 2.dp)) }
            for (s in systems) {
                item(key = "sys-${s.id}") { ShelfHeader(s.name, Looks.of(s.id)?.years ?: "") }
                item(key = "row-${s.id}") { ShelfRow(bySystem[s.id].orEmpty(), st.coreIds, onPlay, onLong) }
            }
        }
    }
}

@Composable
private fun ShelfHeader(name: String, years: String) {
    Row(Modifier.padding(start = 16.dp, end = 16.dp, top = 10.dp), verticalAlignment = Alignment.Bottom) {
        Text(name, color = Palette.cream, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
        if (years.isNotEmpty()) Text("  $years", color = Palette.dim, fontSize = 11.sp)
    }
}

@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
@Composable
private fun ShelfRow(games: List<Game>, cores: Set<String>, onPlay: (Game) -> Unit, onLong: (Game) -> Unit) {
    Box(Modifier.fillMaxWidth().padding(top = 4.dp)) {
        // The plank the media rests on.
        Box(Modifier.align(Alignment.BottomStart).fillMaxWidth().height(10.dp).background(Brush.verticalGradient(listOf(Color(0xFF3A2D66), Color(0xFF1B1438)))))
        LazyRow(contentPadding = PaddingValues(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(14.dp)) {
            items(games, key = { it.id }) { g ->
                val sys = Systems.byId(g.systemId); val ready = g.systemId in cores
                Column(Modifier.width(112.dp).combinedClickable(onClick = { onPlay(g) }, onLongClick = { onLong(g) }).padding(bottom = 8.dp)
                    .semantics { contentDescription = "${g.title}, ${sys?.name ?: ""}" + if (ready) "" else ", core not in this build" }) {
                    MediaTile(Looks.of(g.systemId), Color(sys?.accent ?: 0xFF8E7CF0), g.title)
                    Text(g.title, color = Palette.cream, fontSize = 11.sp, maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 4.dp))
                    if (!ready) Text("Not in this build", color = Palette.coral, fontSize = 9.sp)
                    else if (sys?.experimental == true) Text("Experimental", color = Palette.dim, fontSize = 9.sp)
                }
            }
        }
    }
}

@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
@Composable
private fun GameCard(g: Game, cores: Set<String>, onPlay: (Game) -> Unit, onLong: () -> Unit) {
    val sys = Systems.byId(g.systemId)
    val accent = Color(sys?.accent ?: 0xFF8E7CF0)
    val ready = g.systemId in cores
    Column(Modifier.clip(RoundedCornerShape(14.dp)).background(Palette.panel)
        .combinedClickable(onClick = { onPlay(g) }, onLongClick = onLong)
        .semantics { contentDescription = "${g.title}, ${sys?.name ?: ""}" + if (ready) "" else ", core not in this build" }) {
        Box(Modifier.fillMaxWidth().aspectRatio(1.4f).background(Brush.linearGradient(listOf(accent, Palette.ink))), contentAlignment = Alignment.Center) {
            Text(sys?.shortName ?: "?", color = Palette.cream, fontSize = 30.sp, fontWeight = FontWeight.Black)
            if (!ready) Text("Core not in this build", color = Palette.cream, fontSize = 10.sp,
                modifier = Modifier.align(Alignment.BottomStart).padding(8.dp).clip(RoundedCornerShape(6.dp)).background(Color(0x99000000)).padding(horizontal = 6.dp, vertical = 2.dp))
        }
        Column(Modifier.padding(10.dp)) {
            Text(g.title, color = Palette.cream, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = TextOverflow.Ellipsis)
            Text(if (g.starter) "Starter pack" else sys?.name ?: "", color = Palette.dim, fontSize = 11.sp, maxLines = 1)
        }
    }
}

@Composable
fun BetaBadge() {
    Text("BETA", color = Palette.cream, fontSize = 10.sp, fontWeight = FontWeight.Bold,
        modifier = Modifier.clip(RoundedCornerShape(6.dp)).background(Palette.violet).padding(horizontal = 6.dp, vertical = 2.dp).testTag("beta-badge"))
}

@Composable
fun Pill(text: String, bg: Color, modifier: Modifier = Modifier, onClick: () -> Unit) {
    Text(text, color = Palette.cream, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, softWrap = false,
        modifier = modifier.clip(RoundedCornerShape(20.dp)).background(bg).clickable(onClick = onClick).padding(horizontal = 12.dp, vertical = 8.dp))
}

@Composable
private fun Chip(text: String, on: Boolean, accent: Color, onClick: () -> Unit) {
    Text(text, color = Palette.cream, fontSize = 12.sp, fontWeight = FontWeight.SemiBold,
        modifier = Modifier.clip(RoundedCornerShape(16.dp)).background(if (on) accent.copy(alpha = 0.55f) else Palette.panel)
            .clickable(onClick = onClick).padding(horizontal = 12.dp, vertical = 7.dp)
            .semantics { contentDescription = "Filter $text" })
}

@Composable
fun AboutScreen(version: String, onCredits: () -> Unit, onControllers: () -> Unit, onBack: () -> Unit) {
    Column(Modifier.fillMaxSize().background(Palette.ink).windowInsetsPadding(WindowInsets.safeDrawing).verticalScroll(rememberScrollState()).padding(20.dp)) {
        Pill("Back", Palette.panel) { onBack() }
        Spacer(Modifier.height(20.dp))
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text("Neon Parlor", color = Palette.cream, fontSize = 28.sp, fontWeight = FontWeight.Bold); Spacer(Modifier.width(10.dp)); BetaBadge()
        }
        Text("Version $version", color = Palette.dim, fontSize = 14.sp, modifier = Modifier.padding(top = 4.dp).testTag("version"))
        Spacer(Modifier.height(16.dp))
        Text("This is a beta. Things will break, and the games you add stay on this device. Parlor ships no commercial games: add backups of games you own, or play the free homebrew in the starter pack.",
            color = Palette.cream, fontSize = 15.sp)
        Spacer(Modifier.height(12.dp))
        Text("Free and open source under AGPL-3.0-or-later. No ads, no accounts, no analytics. This beta does not use the network.", color = Palette.dim, fontSize = 14.sp)
        Spacer(Modifier.height(20.dp))
        Pill("Controllers", Palette.panel, Modifier.testTag("controllers-settings")) { onControllers() }
        Spacer(Modifier.height(12.dp))
        Pill("Credits and licences", Palette.violet, Modifier.testTag("credits")) { onCredits() }
    }
}

@Composable
fun CreditsScreen(text: String, onBack: () -> Unit) {
    Column(Modifier.fillMaxSize().background(Palette.ink).windowInsetsPadding(WindowInsets.safeDrawing).padding(20.dp)) {
        Pill("Back", Palette.panel) { onBack() }
        Spacer(Modifier.height(12.dp))
        Text(text, color = Palette.cream, fontSize = 12.sp, modifier = Modifier.verticalScroll(rememberScrollState()))
    }
}
