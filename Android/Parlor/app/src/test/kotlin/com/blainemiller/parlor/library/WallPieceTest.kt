package com.blainemiller.parlor.library

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.io.File

class WallPieceTest {
    private fun look(id: String, era: String, w: Int = 0, h: Int = 0, screens: Int = 1, kind: String = "cart") =
        SystemLook(id, era, "", kind, null, "matte", 1f, "none", "none", FloatArray(4), 0xFF000000, 0, 0, 0, 1f, w, h, screens)
    private fun data(name: String) = listOf("../../data/$name", "../../../data/$name", "data/$name").map { File(it) }.first { it.exists() }.readText()
    private val art by lazy { WallArt.parse(data("console-art.json")) }

    @Test fun everySystemInTheSharedLooksTableHasADrawingOfItsOwn() {
        val arr = JSONObject(data("system-looks.json")).getJSONArray("looks")
        val ids = (0 until arr.length()).map { arr.getJSONObject(it) }
        for (o in ids) {
            val id = o.getString("id")
            assertEquals(id, WallPiece.Drawn(id), WallPiece.of(look(id, o.getString("era"))))
            assertEquals(id, o.getString("era") == "handheld", id in WallPiece.handhelds)
            assertTrue(id, id in art)
        }
        assertEquals(art.keys, WallPiece.handhelds + WallPiece.consoles)
        assertEquals(WallPiece.Cabinet, WallPiece.of(null))
    }

    @Test fun aNewSystemBorrowsTheNearestDrawing() {
        fun id(l: SystemLook) = (WallPiece.of(l) as WallPiece.Drawn).artId
        assertEquals("nds", id(look("x", "handheld", 256, 192, 2)))
        assertEquals("psp", id(look("x", "handheld", 480, 272)))
        assertEquals("gba", id(look("x", "handheld", 240, 160)))
        assertEquals("gb", id(look("x", "handheld", 160, 144)))
        assertEquals("flash", id(look("x", "web")))
        assertEquals("psx", id(look("x", "bit3d", kind = "disc")))
        assertEquals("nes", id(look("x", "bit8")))
        assertEquals("snes", id(look("x", "bit16")))
    }

    @Test fun drawingsFitTheWallCell() {
        val count = mapOf('M' to 2, 'L' to 2, 'C' to 6, 'E' to 4, 'Z' to 0)
        for ((id, a) in art) {
            var bottom = 0f
            for (s in (a.back + a.front).flatMap { it.steps }) {
                assertEquals("$id ${s.op}", count[s.op], s.n.size)
                val pts = when (s.op) { 'E' -> listOf(s.n[0] - s.n[2] to s.n[1] - s.n[3], s.n[0] + s.n[2] to s.n[1] + s.n[3]); 'Z' -> emptyList(); else -> listOf(s.n[s.n.size - 2] to s.n.last()) }
                for ((x, y) in pts) { assertTrue("$id $x $y", x in -1f..101f && y in -1f..169f); bottom = maxOf(bottom, y) }
            }
            assertTrue("$id stands on the floor", bottom > 160f)
            assertTrue("$id screen", a.screen[0] >= 0 && a.screen[1] >= 0 && a.screen[0] + a.screen[2] <= 100f && a.screen[1] + a.screen[3] <= 168f)
        }
    }

    @Test fun coloursAndPathsParse() {
        assertEquals(0xFF102030L, WallArt.color("#102030"))
        assertEquals(0x80102030L, WallArt.color("#10203080"))
        val s = WallArt.steps("M0 -1.5L10 2E5 5 1 2Z")
        assertEquals("MLEZ", s.map { it.op }.joinToString(""))
        assertEquals(-1.5f, s[0].n[1], 0f)
    }
}
