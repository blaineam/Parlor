// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.library

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.blainemiller.parlor.R

/** The header menu's rows, top to bottom: the same split and order as the iPhone app. */
enum class HeaderItem { LayoutAndSort, Romm, StartLobby, Join, Settings }

/** What the menu shows. The RomM row is there only when a server is connected. A divider stands above [HeaderItem.Settings]. */
fun headerMenu(rommConnected: Boolean): List<HeaderItem> = HeaderItem.entries.filter { it != HeaderItem.Romm || rommConnected }

/** The buttons go under the wordmark when both cannot be on one line: the wordmark is never shortened or shrunk. */
fun headerStacks(available: Int, title: Int, gap: Int, buttons: Int): Boolean = title + gap + buttons > available

/** The wordmark at its full width, the buttons at the end of the same line, or on their own line when that is too narrow. */
@Composable
fun LibraryTitleRow(modifier: Modifier = Modifier, buttons: @Composable () -> Unit) {
    Layout({
        Text("Parlor", maxLines = 1, softWrap = false, modifier = Modifier.testTag("wordmark"),
            style = TextStyle(brush = Brush.verticalGradient(listOf(Color.White.copy(alpha = 0.92f), Palette.pink, Palette.pink)),
                shadow = Shadow(Palette.pink.copy(alpha = 0.75f), Offset.Zero, 22f), fontFamily = Wordmark, fontSize = 44.sp))
        Row(verticalAlignment = Alignment.CenterVertically) { buttons() }
    }, modifier) { measurables, constraints ->
        val free = Constraints()
        val title = measurables[0].measure(free); val row = measurables[1].measure(free)
        val width = constraints.maxWidth
        if (headerStacks(width, title.width, 8.dp.roundToPx(), row.width)) layout(width, title.height + row.height) {
            title.placeRelative(0, 0); row.placeRelative(width - row.width, title.height)
        } else {
            val height = maxOf(title.height, row.height)
            layout(width, height) { title.placeRelative(0, (height - title.height) / 2); row.placeRelative(width - row.width, (height - row.height) / 2) }
        }
    }
}

private fun layoutGlyph(l: LibLayout) = when (l) { LibLayout.Shelf -> Glyph.Shelf; LibLayout.Wall -> Glyph.Wall; LibLayout.Grid -> Glyph.Grid; LibLayout.List -> Glyph.List }
private fun layoutName(l: LibLayout) = when (l) { LibLayout.Shelf -> R.string.hdr_shelves; LibLayout.Wall -> R.string.hdr_wall; LibLayout.Grid -> R.string.hdr_grid; LibLayout.List -> R.string.hdr_list }
private fun sortName(o: LibSort) = when (o) { LibSort.Title -> R.string.hdr_sort_title; LibSort.Recent -> R.string.hdr_sort_recent; LibSort.Added -> R.string.hdr_sort_added; LibSort.System -> R.string.hdr_sort_system }
/** The order the iPhone app lists the layouts in. */
private val layoutOrder = listOf(LibLayout.Wall, LibLayout.Grid, LibLayout.List, LibLayout.Shelf)

/** An icon and a name; the chosen layout or sort is pink and marked selected. */
@Composable
private fun MenuRow(name: String, glyph: Glyph?, tag: String, chosen: Boolean = false, onClick: () -> Unit) {
    val color = if (chosen) Palette.pink else Palette.cream
    DropdownMenuItem({ Text(name, color = color) }, onClick, Modifier.testTag(tag).semantics { contentDescription = name; selected = chosen },
        leadingIcon = { if (glyph != null) GlyphIcon(glyph, color, 20.dp) else Spacer(Modifier.width(20.dp)) })
}

@Composable
private fun SectionName(name: String) =
    Text(name, color = Palette.dim, fontSize = 12.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(horizontal = 12.dp, vertical = 6.dp))

/** The header's one menu. "Layout and sort" opens its choices in place (Compose menus have no submenus). */
@Composable
fun HeaderMenu(
    rommConnected: Boolean, layout: LibLayout, sort: LibSort, onLayout: (LibLayout) -> Unit, onSort: (LibSort) -> Unit,
    onRomm: () -> Unit, onStartLobby: () -> Unit, onJoin: () -> Unit, onSettings: () -> Unit,
) {
    var open by remember { mutableStateOf(false) }
    var choices by remember { mutableStateOf(false) }
    fun pick(action: () -> Unit) { open = false; action() }
    Box {
        RoundButton(Glyph.Menu, stringResource(R.string.hdr_menu), Modifier.testTag("more")) { choices = false; open = true }
        DropdownMenu(open, { open = false }, containerColor = Palette.panel) {
            if (choices) {
                MenuRow(stringResource(R.string.hdr_layout_sort), Glyph.Back, "layout-back") { choices = false }
                HorizontalDivider(color = Palette.line)
                SectionName(stringResource(R.string.hdr_layout))
                for (l in layoutOrder) MenuRow(stringResource(layoutName(l)), layoutGlyph(l), "layout-" + l.name.lowercase(), layout == l) { pick { onLayout(l) } }
                HorizontalDivider(color = Palette.line)
                SectionName(stringResource(R.string.hdr_sort))
                for (o in LibSort.entries) MenuRow(stringResource(sortName(o)), null, "sort-" + o.name.lowercase(), sort == o) { pick { onSort(o) } }
            } else for (item in headerMenu(rommConnected)) when (item) {
                HeaderItem.LayoutAndSort -> MenuRow(stringResource(R.string.hdr_layout_sort), layoutGlyph(layout), "layout") { choices = true }
                HeaderItem.Romm -> MenuRow(stringResource(R.string.hdr_romm), Glyph.Server, "romm") { pick(onRomm) }
                HeaderItem.StartLobby -> MenuRow(stringResource(R.string.hdr_lobby), Glyph.People, "lobby") { pick(onStartLobby) }
                HeaderItem.Join -> MenuRow(stringResource(R.string.hdr_join), Glyph.PersonPlus, "join") { pick(onJoin) }
                HeaderItem.Settings -> {
                    HorizontalDivider(color = Palette.line)
                    MenuRow(stringResource(R.string.hdr_settings), Glyph.Gear, "about") { pick(onSettings) }
                }
            }
        }
    }
}
