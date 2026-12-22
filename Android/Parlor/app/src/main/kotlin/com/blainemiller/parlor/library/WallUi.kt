// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.library

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Fill
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.foundation.focusable
import androidx.compose.ui.graphics.ImageBitmap
import com.blainemiller.parlor.R

/** Width / height of the cabinet's design grid (100 x 168); every wall piece fills this cell so rows stay aligned. */
const val CABINET_ASPECT = 100f / 168f

private val Bezel = Color(0xFF07060F)

/**
 * The library wall's cell for a game: that system's handheld, or its console with a television and a controller, or for the Parlor Arcade an
 * upright cabinet. The cover is on the screen; [lit] (focus) adds the only glow; [top] cuts empty space (grid units) off the cell's top. No logos.
 */
@Composable
fun WallPieceView(g: Game, covers: Covers, lit: Boolean, modifier: Modifier = Modifier, top: Float = 0f) {
    val sys = Systems.byId(g.systemId)
    val accent = Color(sys?.accent ?: 0xFF9A6BFF)
    val bmp = rememberCover(covers, g)
    BoxWithConstraints(modifier.fillMaxWidth().aspectRatio(100f / (168f - top))) {
        val w = maxWidth
        val art = (WallPiece.of(g.systemId) as? WallPiece.Drawn)?.let { WallArt.all[it.artId] }
        Box(Modifier.wrapContentHeight(Alignment.Bottom, unbounded = true).size(w, w / CABINET_ASPECT)) {
            if (art == null) Cabinet(g, sys?.shortName ?: "", accent, bmp, w, lit) else Drawn(g, art, accent, bmp, w, lit)
        }
    }
}

/** A part ready to paint: its path in grid units and what fills it. */
private class PaintedPart(val path: Path, val brush: Brush, val stroke: Stroke?, val glows: Boolean)

private fun painted(p: ArtPart): PaintedPart {
    val path = Path()
    for (s in p.steps) {
        val n = s.n
        when (s.op) {
            'M' -> path.moveTo(n[0], n[1])
            'L' -> path.lineTo(n[0], n[1])
            'C' -> path.cubicTo(n[0], n[1], n[2], n[3], n[4], n[5])
            'E' -> path.addOval(Rect(n[0] - n[2], n[1] - n[3], n[0] + n[2], n[1] + n[3]))
            'Z' -> path.close()
        }
    }
    val b = path.getBounds()
    val brush = p.bottom?.let { Brush.verticalGradient(listOf(Color(p.top), Color(it)), b.top, b.bottom) } ?: SolidColor(Color(p.top))
    return PaintedPart(path, brush, p.stroke?.let { Stroke(it, cap = StrokeCap.Round, join = StrokeJoin.Round) }, p.stroke == null && p.top ushr 24 == 0xFFL && b.width * b.height > 250f)
}

/** The parts of a drawing are turned into paths once and shared by every tile that shows it. */
private val paintedArt = HashMap<WallArt, Pair<List<PaintedPart>, List<PaintedPart>>>()

@Composable
private fun Drawn(g: Game, art: WallArt, accent: Color, bmp: ImageBitmap?, w: Dp, lit: Boolean) {
    val (back, front) = remember(art) { paintedArt.getOrPut(art) { art.back.map(::painted) to art.front.map(::painted) } }
    @Composable
    fun Layer(parts: List<PaintedPart>, glow: List<PaintedPart>) = Canvas(Modifier.fillMaxSize()) {
        scale(size.width / 100f, Offset.Zero) {
            // The glow follows the machine: faint, growing outlines of its big parts, painted under them.
            for (q in glow) for ((width, a) in listOf(9f to 0.05f, 5.5f to 0.08f, 2.5f to 0.16f)) drawPath(q.path, accent.copy(alpha = a), style = Stroke(width, join = StrokeJoin.Round))
            for (q in parts) drawPath(q.path, q.brush, style = q.stroke ?: Fill)
        }
    }
    Box(Modifier.fillMaxSize().testTag("wall-drawn")) {
        Layer(back, if (lit) (back + front).filter { it.glows } else emptyList())
        val s = art.screen
        CoverSlot(g, bmp, accent, u(w, s[0]), u(w, s[1]), u(w, s[2]), u(w, s[3]), u(w, art.radius))
        Layer(front, emptyList())
    }
}

private fun u(d: Dp, v: Float): Dp = d * (v / 100f)

@Composable
private fun CoverSlot(g: Game, bmp: ImageBitmap?, accent: Color, x: Dp, y: Dp, w: Dp, h: Dp, radius: Dp) {
    val shape = RoundedCornerShape(radius)
    Box(Modifier.offset(x, y).size(w, h).clip(shape)) {
        if (bmp != null) Image(bmp, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
        else Box(Modifier.fillMaxSize().background(Brush.linearGradient(listOf(accent.copy(alpha = 0.55f), Palette.ink))), contentAlignment = Alignment.Center) {
            Text(g.title, color = Palette.cream, fontSize = (w.value * 0.13f).coerceIn(6f, 13f).sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center, maxLines = 4, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(4.dp))
        }
        Box(Modifier.fillMaxSize().background(Brush.linearGradient(listOf(Color.White.copy(alpha = 0.14f), Color.Transparent), start = Offset.Zero, end = Offset(w.value * 3f, h.value * 3f))))
    }
}

@Composable
private fun Cabinet(g: Game, label: String, accent: Color, bmp: ImageBitmap?, w: Dp, lit: Boolean) {
    Box(Modifier.fillMaxSize()) {
        Canvas(Modifier.fillMaxSize()) {
            val k = size.width / 100f
            val r5 = CornerRadius(5 * k, 5 * k)
            val bodyRect = RoundRect(0f, 0f, size.width, 168 * k, r5)
            if (lit) drawRoundRect(accent.copy(alpha = 0.35f), Offset(-3 * k, -3 * k), Size(size.width + 6 * k, 168 * k + 6 * k), CornerRadius(8 * k, 8 * k))
            drawRoundRect(Bezel, Offset.Zero, Size(size.width, 168 * k), r5)
            // side art, clipped to the body's rounding
            val body = Path().apply { addRoundRect(bodyRect) }
            clipPath(body) {
                drawRect(accent.copy(alpha = 0.85f), Offset(0f, 14 * k), Size(3 * k, 154 * k))
                drawRect(accent.copy(alpha = 0.85f), Offset(97 * k, 14 * k), Size(3 * k, 154 * k))
            }
            drawRoundRect(Palette.line.copy(alpha = 0.7f), Offset.Zero, Size(size.width, 168 * k), r5, style = Stroke(maxOf(0.75f, k * 0.5f)))
            // marquee, backlit
            drawRoundRect(Brush.verticalGradient(listOf(accent.copy(alpha = 0.95f), accent.copy(alpha = 0.6f)), 6 * k, 19 * k), Offset(10 * k, 6 * k), Size(80 * k, 13 * k), CornerRadius(2 * k, 2 * k))
            // bezel
            drawRoundRect(Color.Black, Offset(8 * k, 23 * k), Size(84 * k, 72 * k), CornerRadius(3 * k, 3 * k))
            // control panel: angled, one stick, two buttons
            val panel = Path().apply { moveTo(6 * k + 88 * k * 0.05f, 100 * k); lineTo(94 * k - 88 * k * 0.05f, 100 * k); lineTo(94 * k, 117 * k); lineTo(6 * k, 117 * k); close() }
            drawPath(panel, Palette.boothHi)
            drawCircle(Palette.cream.copy(alpha = 0.85f), 2.5f * k, Offset(26 * k, 109.5f * k))
            drawCircle(Palette.pink.copy(alpha = 0.9f), 2.25f * k, Offset(64 * k, 110.25f * k))
            drawCircle(Palette.cream.copy(alpha = 0.85f), 2.25f * k, Offset(75 * k, 110.25f * k))
            // coin door: two slots with a small red lamp each
            drawRoundRect(Palette.panel, Offset(33 * k, 128 * k), Size(34 * k, 26 * k), CornerRadius(2 * k, 2 * k))
            for (i in 0..1) {
                val cx = 50 * k + (if (i == 0) -4.8f else 4.8f) * k
                drawCircle(Palette.red.copy(alpha = 0.9f), 1.3f * k, Offset(cx, 135.3f * k))
                drawRoundRect(Color.Black, Offset(cx - 1 * k, 138.6f * k), Size(2 * k, 8 * k), CornerRadius(0.5f * k, 0.5f * k))
            }
        }
        // marquee text, then the cover on the bezel's screen
        Box(Modifier.offset(u(w, 10f), u(w, 6f)).size(u(w, 80f), u(w, 13f)), contentAlignment = Alignment.Center) {
            Text(label, color = Palette.ink.copy(alpha = 0.85f), fontSize = maxOf(6f, 6.6f * w.value / 100f).sp, fontWeight = FontWeight.ExtraBold, letterSpacing = (w.value / 100f * 0.5f).sp, maxLines = 1, overflow = TextOverflow.Clip)
        }
        CoverSlot(g, bmp, accent, u(w, 12f), u(w, 27f), u(w, 76f), u(w, 64f), u(w, 1.5f))
    }
}

/** The wall's tile: the piece, a faint contact shadow where it stands, then the title. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun WallTile(g: Game, cores: Set<String>, covers: Covers, top: Float, onPlay: (Game) -> Unit, onLong: () -> Unit) {
    val sys = Systems.byId(g.systemId)
    val ready = g.systemId in cores
    val a11y = stringResource(if (ready) R.string.lib_a11y_game else R.string.lib_a11y_nocore, g.title, sys?.name ?: "")
    var lit by remember { mutableStateOf(false) }
    Column(Modifier.clip(RoundedCornerShape(12.dp)).onFocusChanged { lit = it.isFocused }.focusable()
        .combinedClickable(onClick = { onPlay(g) }, onLongClick = onLong).semantics { contentDescription = a11y }.testTag("wall-tile"),
        horizontalAlignment = Alignment.CenterHorizontally) {
        Box { WallPieceView(g, covers, lit, top = top); if (g.favorite) Box(Modifier.align(Alignment.TopEnd)) { WallHeart() } }
        Canvas(Modifier.fillMaxWidth().padding(horizontal = 6.dp).height(10.dp)) {
            drawOval(Brush.radialGradient(listOf(Color.Black.copy(alpha = 0.5f), Color.Transparent), Offset(size.width / 2, size.height / 2), size.width / 2), Offset.Zero, size)
        }
        Spacer(Modifier.height(4.dp))
        Text(g.title, color = if (ready) Palette.cream else Palette.dim, fontSize = 12.sp, maxLines = 2, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.Center, modifier = Modifier.fillMaxWidth())
    }
}

@Composable
private fun WallHeart() {
    Box(Modifier.padding(2.dp).size(20.dp).clip(androidx.compose.foundation.shape.CircleShape).background(Palette.ink.copy(alpha = 0.75f)), contentAlignment = Alignment.Center) { Text("♥", color = Palette.pink, fontSize = 12.sp) }
}
