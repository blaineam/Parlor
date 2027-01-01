// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.library

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.blainemiller.parlor.R

object Palette {
    // The Apple app's night palette (Design/Palette.swift). No yellow, gold or amber anywhere.
    val ink = Color(0xFF0B0A1A); val navy = Color(0xFF100E26); val panel = Color(0xFF1A1738); val boothHi = Color(0xFF262250); val line = Color(0xFF37336A)
    val pink = Color(0xFFFF4D9D); val cyan = Color(0xFF2EE6FF); val red = Color(0xFFFF3B4E); val mint = Color(0xFF3DFFB0); val violet = Color(0xFF9A6BFF)
    val cream = Color(0xFFFFF3EA); val dim = Color(0xFFB4ABDC); val faint = Color(0xFF9489C8); val violetText = Color(0xFFB595FF)
    val coral = red
    val floor = Brush.verticalGradient(listOf(navy, ink))
}

val Wordmark = FontFamily(Font(R.font.yellowtail))

/** State the activity owns; the library UI is a pure function of it. */
class LibraryState {
    var games by mutableStateOf<List<Game>>(emptyList())
    var filter by mutableStateOf<String?>(null)
    var query by mutableStateOf("")
    var recentOnly by mutableStateOf(false)
    var era by mutableStateOf<String?>(null)
    var busy by mutableStateOf<String?>(null)
    var report by mutableStateOf<ImportReport?>(null)
    var message by mutableStateOf<String?>(null)
    var coreIds by mutableStateOf<Set<String>>(emptySet())   // systems that have a core in this build
    var loaded by mutableStateOf(false)                        // first read of the library (and the starter seeding) is done: no empty-shelf flash before it
    var layout by mutableStateOf(LibLayout.Shelf)
    var sort by mutableStateOf(LibSort.Title)
    var favoritesOnly by mutableStateOf(false)
}

enum class LibLayout { Shelf, Wall, Grid, List }
enum class LibSort { Title, Recent, Added, System }

/** What the library screen can change besides playing: the store, covers, and where layout and sort are remembered. */
class LibraryOps(
    val store: LibraryStore, val covers: Covers, val onLayout: (LibLayout) -> Unit, val onSort: (LibSort) -> Unit,
    /** Reloads the list after a change. */
    val reload: () -> Unit,
    /** Game identification against the libretro-database lists (editor: Identify, search). */
    val identifier: com.blainemiller.parlor.identify.Identifier, val db: com.blainemiller.parlor.identify.GameDatabase,
)

/** Era years as the Apple app prints them (`Era.span`). */
val eraSpans = mapOf("bit8" to "1977\u20131995", "bit16" to "1987\u20132003", "bit3d" to "1994\u20132006", "handheld" to "1989\u20132014")
@Composable private fun eraName(era: String) = stringResource(when (era) { "bit8" -> R.string.era_bit8; "bit16" -> R.string.era_bit16; "bit3d" -> R.string.era_bit3d; else -> R.string.era_handheld })

/** The games a given view shows: search, system chip, Recent, favorites and era applied together, then the sort (pure, unit tested). */
fun visibleGames(all: List<Game>, query: String, filter: String?, recentOnly: Boolean, era: String?, eraOf: (String) -> String?,
                 favoritesOnly: Boolean = false, sort: LibSort? = null, systemName: (String) -> String = { it }): List<Game> {
    var g = all
    if (filter != null) g = g.filter { it.systemId == filter }
    if (favoritesOnly) g = g.filter { it.favorite }
    if (recentOnly) g = g.filter { it.lastPlayed > 0 }.sortedByDescending { it.lastPlayed }
    if (era != null) g = g.filter { eraOf(it.systemId) == era }
    if (query.isNotBlank()) g = g.filter { it.title.contains(query.trim(), ignoreCase = true) }
    if (!recentOnly && sort != null) {
        val byTitle = compareBy<Game, String>(String.CASE_INSENSITIVE_ORDER) { it.title }
        g = when (sort) {
            LibSort.Title -> g.sortedWith(byTitle)
            LibSort.Recent -> g.sortedWith(compareByDescending<Game> { it.lastPlayed }.then(byTitle))
            LibSort.Added -> g.sortedWith(compareByDescending<Game> { it.addedAt }.then(byTitle))
            LibSort.System -> g.sortedWith(compareBy<Game, String>(String.CASE_INSENSITIVE_ORDER) { systemName(it.systemId) }.then(byTitle))
        }
    }
    return g
}

@Composable
fun LibraryScreen(
    st: LibraryState, onPlay: (Game) -> Unit, onAddFiles: () -> Unit, onAddFolder: () -> Unit,
    onRemove: (Game) -> Unit, onAbout: () -> Unit, onCancelImport: () -> Unit, ops: LibraryOps, onJoin: () -> Unit = {}, onHost: (Game) -> Unit = {}, onRomm: (() -> Unit)? = null,
) {
    var menu by remember { mutableStateOf(false) }
    var confirm by remember { mutableStateOf<Game?>(null) }
    var removing by remember { mutableStateOf<String?>(null) }
    var editing by remember { mutableStateOf<Game?>(null) }
    var layoutMenu by remember { mutableStateOf(false) }
    var sortMenu by remember { mutableStateOf(false) }
    val shown = visibleGames(st.games, st.query, st.filter, st.recentOnly, st.era, { Looks.of(it)?.era ?: if (it == "parlor") "bit8" else "handheld" }, favoritesOnly = st.favoritesOnly, sort = st.sort, systemName = { Systems.byId(it)?.name ?: it })
    val recent = st.games.filter { it.lastPlayed > 0 }.sortedByDescending { it.lastPlayed }.take(8)
    val present = Systems.list.filter { s -> s.id != "parlor" && st.games.any { it.systemId == s.id } }
    val browsing = st.filter == null && st.query.isBlank() && !st.recentOnly && st.era == null && !st.favoritesOnly
    BoxWithConstraints(Modifier.fillMaxSize()) {
    // Regular width (tablet, unfolded foldable, landscape tablet): the systems move into a sidebar. A phone in landscape is short, so it keeps the chips.
    val wide = maxWidth >= 720.dp && maxHeight >= 480.dp
    Box(Modifier.fillMaxSize().background(Palette.floor).drawBehind {
        drawRect(Brush.radialGradient(listOf(Palette.pink.copy(alpha = 0.10f), Color.Transparent), Offset(size.width / 2, 0f), 420.dp.toPx()))
    }.windowInsetsPadding(WindowInsets.safeDrawing), contentAlignment = Alignment.TopCenter) {
    Row(Modifier.fillMaxSize()) {
    if (wide) Sidebar(st, present)
    Column(Modifier.weight(1f).fillMaxHeight().then(if (wide) Modifier else Modifier.widthIn(max = 1100.dp))) {
        Row(Modifier.fillMaxWidth().padding(start = 20.dp, end = 16.dp, top = 8.dp, bottom = 6.dp), verticalAlignment = Alignment.CenterVertically) {
            // The wordmark takes what the buttons leave; the buttons are fixed-size circles, so nothing here can wrap.
            Text("Parlor", fontFamily = Wordmark, fontSize = 44.sp, maxLines = 1, softWrap = false, modifier = Modifier.weight(1f).testTag("wordmark"),
                style = TextStyle(brush = Brush.verticalGradient(listOf(Color.White.copy(alpha = 0.92f), Palette.pink, Palette.pink)),
                    shadow = Shadow(Palette.pink.copy(alpha = 0.75f), Offset.Zero, 22f), fontFamily = Wordmark, fontSize = 44.sp))
            Box {
                RoundButton(when (st.layout) { LibLayout.Shelf -> Glyph.Shelf; LibLayout.Wall -> Glyph.Wall; LibLayout.Grid -> Glyph.Grid; LibLayout.List -> Glyph.Grid }, stringResource(R.string.lib_layout), Modifier.testTag("layout")) { layoutMenu = true }
                DropdownMenu(layoutMenu, { layoutMenu = false }, containerColor = Palette.panel) {
                    for (l in LibLayout.entries) DropdownMenuItem({ Text(stringResource(when (l) { LibLayout.Shelf -> R.string.layout_shelf; LibLayout.Wall -> R.string.layout_wall; LibLayout.Grid -> R.string.layout_grid; LibLayout.List -> R.string.layout_list }),
                        color = if (st.layout == l) Palette.pink else Palette.cream) }, { layoutMenu = false; st.layout = l; ops.onLayout(l) }, Modifier.testTag("layout-" + l.name.lowercase()))
                }
            }
            Spacer(Modifier.width(8.dp))
            Box {
                val add = stringResource(R.string.add_games)
                RoundButton(Glyph.Plus, add, Modifier.testTag("add")) { menu = true }
                DropdownMenu(menu, { menu = false }, containerColor = Palette.panel) {
                    DropdownMenuItem({ Text(stringResource(R.string.add_files), color = Palette.cream) }, { menu = false; onAddFiles() }, Modifier.testTag("add-files"))
                    DropdownMenuItem({ Text(stringResource(R.string.add_folder), color = Palette.cream) }, { menu = false; onAddFolder() }, Modifier.testTag("add-folder"))
                    if (onRomm != null) DropdownMenuItem({ Text(stringResource(R.string.romm_menu), color = Palette.cream) }, { menu = false; onRomm() }, Modifier.testTag("add-romm"))
                }
            }
            Spacer(Modifier.width(8.dp))
            RoundButton(Glyph.People, stringResource(R.string.join_title), Modifier.testTag("join")) { onJoin() }
            Spacer(Modifier.width(8.dp))
            RoundButton(Glyph.Info, stringResource(R.string.about), Modifier.testTag("about")) { onAbout() }
        }
        SearchField(st.query, { st.query = it })
        Spacer(Modifier.height(10.dp))
        LazyRow(Modifier.fillMaxWidth(), contentPadding = PaddingValues(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            item { Box { NeonChip(stringResource(R.string.lib_sort) + ": " + stringResource(sortName(st.sort)), null, false, Modifier.testTag("sort")) { sortMenu = true }
                DropdownMenu(sortMenu, { sortMenu = false }, containerColor = Palette.panel) {
                    for (o in LibSort.entries) DropdownMenuItem({ Text(stringResource(sortName(o)), color = if (st.sort == o) Palette.pink else Palette.cream) }, { sortMenu = false; st.sort = o; ops.onSort(o) }, Modifier.testTag("sort-" + o.name.lowercase()))
                } } }
            if (!wide) item { NeonChip(stringResource(R.string.chip_all), null, st.filter == null && !st.recentOnly && !st.favoritesOnly) { st.filter = null; st.recentOnly = false; st.favoritesOnly = false } }
            if (!wide) item { NeonChip(stringResource(R.string.chip_favorites), null, st.favoritesOnly, Modifier.testTag("chip-favorites")) { st.favoritesOnly = !st.favoritesOnly; st.recentOnly = false } }
            if (!wide) item { NeonChip(stringResource(R.string.chip_recent), null, st.recentOnly) { st.recentOnly = !st.recentOnly; st.filter = null; st.favoritesOnly = false } }
            if (!wide) if (st.games.any { it.systemId == "parlor" }) item { NeonChip("Parlor Arcade", Palette.pink, st.filter == "parlor") { st.filter = if (st.filter == "parlor") null else "parlor"; st.recentOnly = false } }
            if (!wide) items(present) { s -> NeonChip(s.shortName, Color(s.accent), st.filter == s.id) { st.filter = if (st.filter == s.id) null else s.id; st.recentOnly = false } }
        }
        st.busy?.let {
            Row(Modifier.fillMaxWidth().padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
                CircularProgressIndicator(Modifier.size(18.dp), color = Palette.pink, strokeWidth = 2.dp)
                Spacer(Modifier.width(12.dp)); Text(it, color = Palette.cream, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                Pill(stringResource(R.string.stop), Palette.panel) { onCancelImport() }
            }
        }
        st.message?.let { Text(it, color = Palette.pink, fontSize = 13.sp, modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp)) }
        if (st.games.isEmpty()) { if (st.loaded) EmptyShelf(onAddFiles) }
        else if (shown.isEmpty()) Text(stringResource(if (st.favoritesOnly && st.query.isBlank()) R.string.fav_empty else R.string.no_results), color = Palette.dim, fontSize = 15.sp, modifier = Modifier.padding(24.dp).testTag("no-results"))
        else if (st.layout == LibLayout.Shelf) MediaShelf(st, shown, recent, browsing, ops.covers, onPlay) { confirm = it }
        else if (st.layout == LibLayout.Wall) LazyVerticalGrid(GridCells.Adaptive(if (wide) 150.dp else 100.dp), Modifier.fillMaxSize().testTag("wall"), contentPadding = PaddingValues(16.dp),
            horizontalArrangement = Arrangement.spacedBy(14.dp), verticalArrangement = Arrangement.spacedBy(18.dp)) {
            items(shown, key = { it.id }) { g -> WallTile(g, st.coreIds, ops.covers, onPlay) { confirm = g } }
        }
        else if (st.layout == LibLayout.List) LazyColumn(Modifier.fillMaxSize().testTag("list"), contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            items(shown, key = { it.id }) { g -> GameRow(g, st.coreIds, ops.covers, onPlay) { confirm = g } }
        } else
        LazyVerticalGrid(GridCells.Adaptive(150.dp), Modifier.fillMaxSize().testTag("grid"), contentPadding = PaddingValues(16.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            items(shown, key = { it.id }) { g -> GameCard(g, st.coreIds, ops.covers, onPlay) { confirm = g } }
        }
    }
    }
    }
    }
    confirm?.let { g ->
        // Long-press on a game: Play with friends (or the plain reason it is not available for this one), and Remove.
        val why = remember(g.id) { com.blainemiller.parlor.netplay.NetplayDriver.unavailableReason(com.blainemiller.parlor.netplay.coreIdOf(g), g.systemId) }
        val playable = g.systemId in st.coreIds
        AlertDialog(onDismissRequest = { confirm = null; removing = null }, containerColor = Palette.panel,
            title = { Text(g.title, color = Palette.cream) },
            text = {
                if (removing == g.id) Text(stringResource(R.string.remove_body), color = Palette.dim)
                else Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    if (why != null || !playable) Text(why ?: stringResource(R.string.no_core), color = Palette.dim, fontSize = 13.sp, modifier = Modifier.testTag("friends-why"))
                    Pill(stringResource(if (g.favorite) R.string.fav_remove else R.string.fav_add), Palette.boothHi, Modifier.fillMaxWidth().testTag("favorite")) {
                        ops.store.update(g.id) { it.copy(favorite = !it.favorite) }; ops.reload(); confirm = null
                    }
                    if (g.systemId != "parlor") Pill(stringResource(R.string.ed_edit), Palette.boothHi, Modifier.fillMaxWidth().testTag("edit-game")) { editing = g; confirm = null }
                    Pill(stringResource(R.string.np_play_friends), if (why == null && playable) Palette.pink else Palette.boothHi, Modifier.fillMaxWidth().testTag("friends-host")) {
                        if (why == null && playable) { onHost(g); confirm = null }
                    }
                }
            },
            confirmButton = { TextButton({ if (removing == g.id) { onRemove(g); confirm = null; removing = null } else removing = g.id }) { Text(stringResource(R.string.remove), color = Palette.red) } },
            dismissButton = { TextButton({ confirm = null; removing = null }) { Text(stringResource(R.string.keep), color = Palette.cream) } })
    }
    editing?.let { g -> GameEditor(g, ops) { editing = null } }
    st.report?.let { r ->
        AlertDialog(onDismissRequest = { st.report = null }, containerColor = Palette.panel,
            title = { Text(stringResource(R.string.import_done), color = Palette.cream) },
            text = {
                Column(Modifier.verticalScroll(rememberScrollState())) {
                    Text(stringResource(R.string.import_summary, r.added.size, r.already.size, r.skipped.size), color = Palette.cream)
                    for ((n, why) in r.skipped.take(30)) Text("$n: $why", color = Palette.dim, fontSize = 12.sp)
                }
            },
            confirmButton = { TextButton({ st.report = null }) { Text(stringResource(R.string.ok), color = Palette.cream) } })
    }
}

/** The regular-width sidebar (Apple's NavigationSplitView sidebar): All, Favorites, Recent, then every system on the shelf under its era. */
@Composable
private fun Sidebar(st: LibraryState, present: List<SystemInfo>) {
    fun pick(filter: String? = null, recent: Boolean = false, fav: Boolean = false) { st.filter = filter; st.recentOnly = recent; st.favoritesOnly = fav; st.era = null }
    val all = st.filter == null && !st.recentOnly && !st.favoritesOnly
    LazyColumn(Modifier.width(250.dp).fillMaxHeight().background(Palette.ink.copy(alpha = 0.55f)).testTag("sidebar"), contentPadding = PaddingValues(start = 12.dp, end = 8.dp, top = 12.dp, bottom = 24.dp)) {
        item { SideRow(stringResource(R.string.chip_all), st.games.size, null, all, "side-all") { pick() } }
        item { SideRow(stringResource(R.string.chip_favorites), st.games.count { it.favorite }, null, st.favoritesOnly, "side-favorites") { pick(fav = true) } }
        item { SideRow(stringResource(R.string.chip_recent), st.games.count { it.lastPlayed > 0 }, null, st.recentOnly, "side-recent") { pick(recent = true) } }
        if (st.games.any { it.systemId == "parlor" }) item { SideRow("Parlor Arcade", st.games.count { it.systemId == "parlor" }, Palette.pink, st.filter == "parlor", "side-parlor") { pick("parlor") } }
        for ((era, _) in Looks.eras) {
            val systems = present.filter { (Looks.of(it.id)?.era ?: "handheld") == era }
            if (systems.isEmpty()) continue
            item(key = "side-era-$era") { Text(eraName(era).uppercase(), color = Palette.dim, fontSize = 11.sp, fontWeight = FontWeight.Bold, letterSpacing = 1.5.sp, modifier = Modifier.padding(start = 10.dp, top = 18.dp, bottom = 4.dp)) }
            items(systems, key = { "side-" + it.id }) { s -> SideRow(s.name, st.games.count { it.systemId == s.id }, Color(s.accent), st.filter == s.id, "side-" + s.id) { pick(s.id) } }
        }
    }
}

@Composable
private fun SideRow(label: String, count: Int, dot: Color?, selected: Boolean, tag: String, onClick: () -> Unit) {
    val desc = stringResource(R.string.side_label, label)
    Row(Modifier.fillMaxWidth().padding(vertical = 1.dp).clip(RoundedCornerShape(10.dp)).background(if (selected) Palette.boothHi else Color.Transparent).clickable(onClick = onClick)
        .padding(horizontal = 10.dp, vertical = 10.dp).testTag(tag).semantics { contentDescription = desc; this.selected = selected }, verticalAlignment = Alignment.CenterVertically) {
        if (dot != null) { Box(Modifier.size(9.dp).clip(CircleShape).background(dot)); Spacer(Modifier.width(9.dp)) }
        Text(label, color = if (selected) Palette.cream else Palette.dim, fontSize = 14.sp, fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
        Text("$count", color = Palette.faint, fontSize = 12.sp)
    }
}

@Composable
private fun EmptyShelf(onAdd: () -> Unit) {
    Column(Modifier.fillMaxSize().padding(32.dp).testTag("empty"), verticalArrangement = Arrangement.Center, horizontalAlignment = Alignment.CenterHorizontally) {
        Box(Modifier.size(84.dp).clip(CircleShape).background(Palette.panel), contentAlignment = Alignment.Center) { GlyphIcon(Glyph.Shelf, Palette.pink, 44.dp) }
        Spacer(Modifier.height(18.dp))
        Text(stringResource(R.string.empty_title), color = Palette.cream, fontSize = 22.sp, fontWeight = FontWeight.Bold)
        Spacer(Modifier.height(8.dp))
        Text(stringResource(R.string.empty_body), color = Palette.dim, fontSize = 15.sp, textAlign = TextAlign.Center, modifier = Modifier.widthIn(max = 420.dp))
        Spacer(Modifier.height(20.dp))
        Pill(stringResource(R.string.add_games), Palette.pink, Modifier.testTag("empty-add")) { onAdd() }
    }
}

@Composable
private fun SearchField(q: String, onChange: (String) -> Unit) {
    val hint = stringResource(R.string.lib_search)
    Row(Modifier.padding(horizontal = 16.dp).fillMaxWidth().height(48.dp).clip(RoundedCornerShape(24.dp)).background(Palette.panel).padding(horizontal = 16.dp),
        verticalAlignment = Alignment.CenterVertically) {
        GlyphIcon(Glyph.Search, Palette.dim, 20.dp); Spacer(Modifier.width(10.dp))
        Box(Modifier.weight(1f)) {
            if (q.isEmpty()) Text(hint, color = Palette.faint, fontSize = 16.sp)
            BasicTextField(q, onChange, singleLine = true, textStyle = TextStyle(color = Palette.cream, fontSize = 16.sp), cursorBrush = SolidColor(Palette.pink),
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search), modifier = Modifier.fillMaxWidth().testTag("search").semantics { contentDescription = hint })
        }
        if (q.isNotEmpty()) Text("\u2715", color = Palette.dim, fontSize = 16.sp, modifier = Modifier.clickable { onChange("") }.padding(4.dp))
    }
}

/** The media shelf (docs/SYSTEMS-UX.md): games stand on planks grouped by era and system, each as its own media with the title on the label. */
@Composable
private fun MediaShelf(st: LibraryState, shown: List<Game>, recent: List<Game>, browsing: Boolean, covers: Covers, onPlay: (Game) -> Unit, onLong: (Game) -> Unit) {
    val bySystem = shown.groupBy { it.systemId }
    LazyColumn(Modifier.fillMaxSize().testTag("shelf"), contentPadding = PaddingValues(bottom = 24.dp)) {
        if (browsing && recent.isNotEmpty()) {
            item(key = "continue") { SectionTitle(stringResource(R.string.continue_playing)) }
            item(key = "continue-row") {
                LazyRow(contentPadding = PaddingValues(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    items(recent, key = { "r-" + it.id }) { g -> ContinueCard(g, covers, onPlay) { onLong(g) } }
                }
            }
        }
        item(key = "scrub") { EraScrubber(st.era) { st.era = if (it == st.era) null else it } }
        if (bySystem.containsKey("parlor") && st.era == null || (bySystem.containsKey("parlor") && st.era == "bit8")) {
            item(key = "arcade") { Row(Modifier.padding(start = 16.dp, top = 18.dp), verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.size(12.dp).clip(CircleShape).background(Palette.pink)); Spacer(Modifier.width(10.dp)); Text("Parlor Arcade", color = Palette.cream, fontSize = 22.sp, fontWeight = FontWeight.SemiBold) } }
            item(key = "arcade-row") { ShelfRow(bySystem["parlor"].orEmpty(), st.coreIds, covers, onPlay, onLong) }
        }
        for ((era, _) in Looks.eras) {
            val systems = Systems.list.filter { it.id != "parlor" && (Looks.of(it.id)?.era ?: "handheld") == era && bySystem.containsKey(it.id) }
            if (systems.isEmpty()) continue
            item(key = "era-$era") { EraHeader(era) }
            for (s in systems) {
                item(key = "sys-${s.id}") { SystemHeader(s, bySystem[s.id].orEmpty().size) }
                item(key = "row-${s.id}") { ShelfRow(bySystem[s.id].orEmpty(), st.coreIds, covers, onPlay, onLong) }
            }
        }
    }
}

@Composable
private fun SectionTitle(t: String) = Text(t, color = Palette.cream, fontSize = 22.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(start = 16.dp, top = 18.dp, bottom = 10.dp))

@Composable
private fun EraHeader(era: String) {
    Row(Modifier.padding(start = 16.dp, end = 16.dp, top = 26.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(eraName(era).uppercase(), color = Palette.cream, fontSize = 15.sp, fontWeight = FontWeight.Bold, letterSpacing = 2.sp)
        Spacer(Modifier.width(12.dp)); Text(eraSpans[era] ?: "", color = Palette.violetText, fontSize = 15.sp)
        Spacer(Modifier.width(12.dp)); Box(Modifier.weight(1f).height(1.dp).background(Palette.line))
    }
}

@Composable
private fun SystemHeader(s: SystemInfo, count: Int) {
    Row(Modifier.padding(start = 16.dp, end = 16.dp, top = 14.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(10.dp).clip(CircleShape).background(Color(s.accent))); Spacer(Modifier.width(8.dp))
        Text(s.shortName, color = Palette.cream, fontSize = 14.sp, fontWeight = FontWeight.Black, letterSpacing = 1.sp)
        Spacer(Modifier.width(10.dp))
        Text(s.name, color = Palette.violetText, fontSize = 14.sp, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
        Spacer(Modifier.width(8.dp)); Text("$count", color = Palette.dim, fontSize = 14.sp)
    }
}

/** All / 8-bit / 16-bit / 32-64-bit / Handheld: five stops on a line, the Apple app's era scrubber. */
@Composable
private fun EraScrubber(era: String?, onPick: (String?) -> Unit) {
    val stops = listOf<Pair<String?, Int>>(null to R.string.chip_all, "bit8" to R.string.era_bit8, "bit16" to R.string.era_bit16, "bit3d" to R.string.era_bit3d, "handheld" to R.string.era_handheld)
    Box(Modifier.padding(horizontal = 16.dp, vertical = 16.dp).fillMaxWidth()) {
        Box(Modifier.padding(top = 5.dp).fillMaxWidth().height(2.dp).background(Palette.line))
        Row(Modifier.fillMaxWidth()) {
            for ((e, label) in stops) {
                val on = era == e
                Column(Modifier.weight(1f).clickable { onPick(e) }.testTag("era-" + (e ?: "all")), horizontalAlignment = Alignment.CenterHorizontally) {
                    Box(Modifier.size(if (on) 12.dp else 9.dp).clip(CircleShape).background(if (on) Palette.pink else Palette.line))
                    Spacer(Modifier.height(if (on) 6.dp else 8.dp))
                    Text(stringResource(label), color = if (on) Palette.cream else Palette.dim, fontSize = 13.sp, maxLines = 1, softWrap = false, textAlign = TextAlign.Center)
                }
            }
        }
    }
}

@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
@Composable
private fun ContinueCard(g: Game, covers: Covers, onPlay: (Game) -> Unit, onLong: () -> Unit) {
    val sys = Systems.byId(g.systemId)
    val a11y = stringResource(R.string.lib_a11y_game, g.title, sys?.name ?: "")
    Row(Modifier.width(280.dp).clip(RoundedCornerShape(16.dp)).background(Palette.panel).border(1.dp, Palette.line, RoundedCornerShape(16.dp))
        .combinedClickable(onClick = { onPlay(g) }, onLongClick = onLong).padding(12.dp).semantics { contentDescription = a11y },
        verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(76.dp)) { GameArt(g, covers) }
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(g.title, color = Palette.cream, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = TextOverflow.Ellipsis)
            Spacer(Modifier.height(6.dp))
            Row(verticalAlignment = Alignment.CenterVertically) { GlyphIcon(Glyph.Play, Palette.pink, 14.dp); Spacer(Modifier.width(6.dp)); Text(stringResource(R.string.resume), color = Palette.pink, fontSize = 15.sp, fontWeight = FontWeight.Medium) }
        }
    }
}

@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
@Composable
private fun ShelfRow(games: List<Game>, cores: Set<String>, covers: Covers, onPlay: (Game) -> Unit, onLong: (Game) -> Unit) {
    Box(Modifier.fillMaxWidth().padding(top = 8.dp)) {
        // The plank the media rests on: a lit top edge over a dark band, under the tiles (a 120 dp tile is 104 dp high), behind the titles.
        Box(Modifier.padding(top = 100.dp).fillMaxWidth().height(7.dp).background(Brush.verticalGradient(listOf(Palette.line, Palette.navy))))
        LazyRow(contentPadding = PaddingValues(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            items(games, key = { it.id }) { g ->
                val sys = Systems.byId(g.systemId); val ready = g.systemId in cores
                val a11y = stringResource(if (ready) R.string.lib_a11y_game else R.string.lib_a11y_nocore, g.title, sys?.name ?: "")
                Column(Modifier.width(120.dp).combinedClickable(onClick = { onPlay(g) }, onLongClick = { onLong(g) }).padding(bottom = 10.dp)
                    .semantics { contentDescription = a11y }) {
                    Box { GameArt(g, covers, Modifier.padding(bottom = 4.dp)); if (g.favorite) Heart(Modifier.align(Alignment.TopEnd)) }
                    Text(g.title, color = Palette.cream, fontSize = 13.sp, maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 6.dp))
                    if (!ready) Text(stringResource(R.string.no_core), color = Palette.pink, fontSize = 11.sp)
                    else if (sys?.experimental == true) Text(stringResource(R.string.experimental), color = Palette.dim, fontSize = 11.sp)
                }
            }
        }
    }
}

/** A Parlor Arcade title: the game's own cover is not shipped with the APK, so a neon-tinted face with the name stands in. */
@Composable
private fun ArcadeCover(title: String, modifier: Modifier = Modifier) {
    Box(modifier.fillMaxWidth().aspectRatio(1f).clip(RoundedCornerShape(16.dp)).background(Brush.verticalGradient(listOf(Color(0xFF7A2C66), Color(0xFF1A0D22))))
        .border(1.dp, Palette.line, RoundedCornerShape(16.dp)), contentAlignment = Alignment.Center) {
        Text(title, color = Palette.cream, fontSize = 17.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center, modifier = Modifier.padding(8.dp))
    }
}

@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
@Composable
private fun GameCard(g: Game, cores: Set<String>, covers: Covers, onPlay: (Game) -> Unit, onLong: () -> Unit) {
    val sys = Systems.byId(g.systemId)
    val ready = g.systemId in cores
    val a11y = stringResource(if (ready) R.string.lib_a11y_game else R.string.lib_a11y_nocore, g.title, sys?.name ?: "")
    Column(Modifier.clip(RoundedCornerShape(16.dp)).background(Palette.panel).border(1.dp, Palette.line, RoundedCornerShape(16.dp))
        .combinedClickable(onClick = { onPlay(g) }, onLongClick = onLong)
        .semantics { contentDescription = a11y }) {
        Box(Modifier.fillMaxWidth().padding(14.dp), contentAlignment = Alignment.Center) {
            Box { GameArt(g, covers); if (g.favorite) Heart(Modifier.align(Alignment.TopEnd)) }
        }
        Column(Modifier.padding(start = 12.dp, end = 12.dp, bottom = 12.dp)) {
            Text(g.title, color = Palette.cream, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = TextOverflow.Ellipsis)
            Text(if (!ready) stringResource(R.string.no_core) else if (g.starter) stringResource(R.string.starter_pack) else sys?.name ?: "", color = if (ready) Palette.dim else Palette.pink, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

private fun sortName(o: LibSort) = when (o) { LibSort.Title -> R.string.sort_title; LibSort.Recent -> R.string.sort_recent; LibSort.Added -> R.string.sort_added; LibSort.System -> R.string.sort_system }

/** A small heart on a favorite (pink, never yellow). */
@Composable
private fun Heart(modifier: Modifier = Modifier) {
    Box(modifier.padding(4.dp).size(22.dp).clip(CircleShape).background(Palette.ink.copy(alpha = 0.7f)), contentAlignment = Alignment.Center) { Text("\u2665", color = Palette.pink, fontSize = 13.sp) }
}

/** The game's cover when it has one, else the system's own media (or the Arcade face). */
@Composable
fun GameArt(g: Game, covers: Covers, modifier: Modifier = Modifier) {
    val sys = Systems.byId(g.systemId)
    val bmp = rememberCover(covers, g)
    if (bmp != null) Image(bmp, g.title, modifier.fillMaxWidth().aspectRatio(1f).clip(RoundedCornerShape(12.dp)).border(1.dp, Palette.line, RoundedCornerShape(12.dp)), contentScale = ContentScale.Crop)
    else if (g.systemId == "parlor") ArcadeCover(g.title, modifier)
    else MediaTile(Looks.of(g.systemId), Color(sys?.accent ?: 0xFF9A6BFF), g.title, modifier)
}

/** Decodes a cover off the main thread (a 720 px JPEG), keyed by its file name so a new cover redraws. */
@Composable
fun rememberCover(covers: Covers, g: Game): androidx.compose.ui.graphics.ImageBitmap? {
    val f = covers.file(g) ?: return null
    return produceState<androidx.compose.ui.graphics.ImageBitmap?>(null, f.name) {
        value = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) { runCatching { android.graphics.BitmapFactory.decodeFile(f.path)?.asImageBitmap() }.getOrNull() }
    }.value
}

@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
@Composable
private fun GameRow(g: Game, cores: Set<String>, covers: Covers, onPlay: (Game) -> Unit, onLong: () -> Unit) {
    val sys = Systems.byId(g.systemId); val ready = g.systemId in cores
    val a11y = stringResource(if (ready) R.string.lib_a11y_game else R.string.lib_a11y_nocore, g.title, sys?.name ?: "")
    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(Palette.panel).combinedClickable(onClick = { onPlay(g) }, onLongClick = onLong).padding(10.dp)
        .semantics { contentDescription = a11y }, verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(56.dp)) { GameArt(g, covers) }
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(g.title, color = Palette.cream, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = TextOverflow.Ellipsis)
            Text(if (!ready) stringResource(R.string.no_core) else sys?.name ?: "", color = if (ready) Palette.dim else Palette.pink, fontSize = 12.sp)
        }
        if (g.favorite) Text("\u2665", color = Palette.pink, fontSize = 16.sp)
    }
}

@Composable
fun BetaBadge() {
    Text("BETA", color = Palette.cream, fontSize = 10.sp, fontWeight = FontWeight.Bold,
        modifier = Modifier.clip(RoundedCornerShape(6.dp)).background(Palette.violet).padding(horizontal = 6.dp, vertical = 2.dp).testTag("beta-badge"))
}

@Composable
fun Pill(text: String, bg: Color, modifier: Modifier = Modifier, onClick: () -> Unit) {
    val fg = if (bg == Palette.pink || bg == Palette.violet) Palette.ink else Palette.cream
    Box(modifier.heightIn(min = 40.dp).clip(RoundedCornerShape(20.dp)).background(bg).clickable(onClick = onClick).padding(horizontal = 16.dp, vertical = 8.dp), contentAlignment = Alignment.Center) {
        Text(text, color = fg, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, softWrap = false)
    }
}

@Composable
fun AboutScreen(version: String, onCredits: () -> Unit, onControllers: () -> Unit, onAchievements: () -> Unit, onSettings: () -> Unit, onBack: () -> Unit) {
    Box(Modifier.fillMaxSize().background(Palette.floor).windowInsetsPadding(WindowInsets.safeDrawing), contentAlignment = Alignment.TopCenter) {
        Column(Modifier.widthIn(max = 640.dp).fillMaxSize().verticalScroll(rememberScrollState()).padding(20.dp)) {
            Pill(stringResource(R.string.join_back), Palette.panel, Modifier.testTag("back")) { onBack() }
            Spacer(Modifier.height(20.dp))
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text("Parlor", fontFamily = Wordmark, fontSize = 48.sp, style = TextStyle(brush = Brush.verticalGradient(listOf(Color.White.copy(alpha = 0.92f), Palette.pink, Palette.pink)),
                    shadow = Shadow(Palette.pink.copy(alpha = 0.75f), Offset.Zero, 22f), fontFamily = Wordmark, fontSize = 48.sp)); Spacer(Modifier.width(12.dp)); BetaBadge()
            }
            Text(stringResource(R.string.version, version), color = Palette.dim, fontSize = 14.sp, modifier = Modifier.padding(top = 4.dp).testTag("version"))
            Spacer(Modifier.height(18.dp))
            Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(Palette.panel).border(1.dp, Palette.line, RoundedCornerShape(18.dp)).padding(18.dp)) {
                Text(stringResource(R.string.about_beta), color = Palette.cream, fontSize = 15.sp)
                Spacer(Modifier.height(12.dp))
                Text(stringResource(R.string.about_oss), color = Palette.dim, fontSize = 14.sp)
            }
            Spacer(Modifier.height(20.dp))
            Pill(stringResource(R.string.set_title), Palette.boothHi, Modifier.testTag("settings")) { onSettings() }
            Spacer(Modifier.height(12.dp))
            Pill(stringResource(R.string.controllers), Palette.panel, Modifier.testTag("controllers-settings")) { onControllers() }
            Spacer(Modifier.height(12.dp))
            Pill(stringResource(R.string.ra_title), Palette.panel, Modifier.testTag("ra-settings")) { onAchievements() }
            Spacer(Modifier.height(12.dp))
            Pill(stringResource(R.string.credits), Palette.violet, Modifier.testTag("credits")) { onCredits() }
        }
    }
}

/** The licence notices. credits.txt is generated at build time; lines that start with @ are markers shown in the reader's language. */
@Composable
fun CreditsScreen(text: String, notices: List<String>, onBack: () -> Unit) {
    val lines = text.lines().map { l ->
        when {
            l == "@intro1" -> stringResource(R.string.cr_intro1)
            l == "@intro2" -> stringResource(R.string.cr_intro2)
            l == "@starter" -> stringResource(R.string.cr_starter)
            l == "@cores" -> stringResource(R.string.cr_cores)
            l == "@database" -> stringResource(R.string.cr_database)
            l == "@wordmark" -> stringResource(R.string.cr_wordmark)
            l == "@outro" -> stringResource(R.string.cr_outro)
            l.startsWith("@entry|") -> l.split("|").let { p -> stringResource(R.string.cr_entry, p[1], p[2], p[3], p[4]) }
            l.startsWith("@licence|") -> stringResource(R.string.cr_licence, l.removePrefix("@licence|"))
            else -> l
        }
    }.joinToString("\n")
    Column(Modifier.fillMaxSize().background(Palette.floor).windowInsetsPadding(WindowInsets.safeDrawing).padding(20.dp)) {
        Pill(stringResource(R.string.join_back), Palette.panel) { onBack() }
        Spacer(Modifier.height(12.dp))
        // Lazy: the licence notices are a megabyte of text, laid out only as they scroll into view.
        LazyColumn {
            item { Text(lines, color = Palette.cream, fontSize = 12.sp, modifier = Modifier.testTag("credits-text")) }
            items(notices) { Text(it, color = Palette.cream, fontSize = 11.sp, modifier = Modifier.padding(top = 10.dp)) }
        }
    }
}

@Composable
fun NeonChip(text: String, dot: Color?, on: Boolean, modifier: Modifier = Modifier, onClick: () -> Unit) {
    val a11y = stringResource(R.string.lib_filter_a11y, text)
    Row(modifier.heightIn(min = 40.dp).clip(RoundedCornerShape(20.dp)).background(if (on) Palette.boothHi else Palette.panel)
        .border(if (on) 1.5.dp else 0.dp, if (on) Palette.pink else Color.Transparent, RoundedCornerShape(20.dp))
        .clickable(onClick = onClick).padding(horizontal = 16.dp).semantics { contentDescription = a11y; selected = on },
        verticalAlignment = Alignment.CenterVertically) {
        if (dot != null) { Box(Modifier.size(8.dp).clip(CircleShape).background(dot)); Spacer(Modifier.width(8.dp)) }
        Text(text, color = if (on) Palette.cream else Palette.dim, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, softWrap = false)
    }
}

enum class Glyph { Grid, Shelf, Wall, Plus, People, Info, Search, Play }

/** The header's round 44 dp button (a 48 dp touch target would crowd a 360 dp phone; the label is read by TalkBack). */
@Composable
fun RoundButton(glyph: Glyph, label: String, modifier: Modifier = Modifier, onClick: () -> Unit) {
    Box(modifier.size(44.dp).clip(CircleShape).background(Palette.panel).clickable(onClick = onClick).semantics { contentDescription = label; role = Role.Button }, contentAlignment = Alignment.Center) {
        GlyphIcon(glyph, Palette.cream, 22.dp)
    }
}

/** Line icons drawn on a canvas, so the app needs no icon font and the shapes match on every device. */
@Composable
fun GlyphIcon(g: Glyph, color: Color, size: Dp) {
    Canvas(Modifier.size(size)) {
        val s = this.size.minDimension; val st = Stroke(s * 0.09f, cap = StrokeCap.Round, join = StrokeJoin.Round)
        when (g) {
            Glyph.Grid -> for (i in 0..1) for (j in 0..1) drawRoundRect(color, Offset(s * (0.1f + 0.46f * i), s * (0.1f + 0.46f * j)), Size(s * 0.34f, s * 0.34f), CornerRadius(s * 0.07f), style = st)
            Glyph.Shelf -> { for (i in 0..2) drawRoundRect(color, Offset(s * (0.1f + 0.28f * i), s * (0.18f + 0.07f * (2 - i))), Size(s * 0.2f, s * (0.64f - 0.07f * (2 - i))), CornerRadius(s * 0.04f), style = st); drawLine(color, Offset(s * 0.04f, s * 0.92f), Offset(s * 0.96f, s * 0.92f), s * 0.09f, StrokeCap.Round) }
            Glyph.Wall -> { drawRoundRect(color, Offset(s * 0.12f, s * 0.08f), Size(s * 0.34f, s * 0.84f), CornerRadius(s * 0.07f), style = st); drawRoundRect(color, Offset(s * 0.58f, s * 0.34f), Size(s * 0.3f, s * 0.58f), CornerRadius(s * 0.07f), style = st); drawLine(color, Offset(s * 0.19f, s * 0.22f), Offset(s * 0.39f, s * 0.22f), s * 0.07f, StrokeCap.Round) }
            Glyph.Plus -> { drawLine(color, Offset(s * 0.5f, s * 0.15f), Offset(s * 0.5f, s * 0.85f), s * 0.1f, StrokeCap.Round); drawLine(color, Offset(s * 0.15f, s * 0.5f), Offset(s * 0.85f, s * 0.5f), s * 0.1f, StrokeCap.Round) }
            Glyph.People -> {
                drawCircle(color, s * 0.15f, Offset(s * 0.36f, s * 0.3f), style = st)
                drawArc(color, 180f, 180f, false, Offset(s * 0.06f, s * 0.58f), Size(s * 0.6f, s * 0.6f), style = st)
                drawCircle(color, s * 0.11f, Offset(s * 0.72f, s * 0.36f), style = st)
                drawArc(color, 200f, 140f, false, Offset(s * 0.52f, s * 0.58f), Size(s * 0.44f, s * 0.44f), style = st)
            }
            Glyph.Info -> { drawCircle(color, s * 0.42f, Offset(s / 2, s / 2), style = st); drawLine(color, Offset(s * 0.5f, s * 0.46f), Offset(s * 0.5f, s * 0.72f), s * 0.09f, StrokeCap.Round); drawCircle(color, s * 0.05f, Offset(s * 0.5f, s * 0.3f)) }
            Glyph.Search -> { drawCircle(color, s * 0.3f, Offset(s * 0.42f, s * 0.42f), style = st); drawLine(color, Offset(s * 0.66f, s * 0.66f), Offset(s * 0.9f, s * 0.9f), s * 0.1f, StrokeCap.Round) }
            Glyph.Play -> drawPath(Path().apply { moveTo(s * 0.2f, s * 0.1f); lineTo(s * 0.9f, s * 0.5f); lineTo(s * 0.2f, s * 0.9f); close() }, color)
        }
    }
}
