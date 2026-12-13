package com.blainemiller.parlor.library

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.io.File

class WallPieceTest {
    private fun look(id: String, era: String, w: Int = 0, h: Int = 0, screens: Int = 1) =
        SystemLook(id, era, "", "cart", null, "matte", 1f, "none", "none", FloatArray(4), 0xFF000000, 0, 0, 0, 1f, w, h, screens)

    @Test fun handheldsAreNotCabinets() {
        val expect = mapOf("gb" to HandheldForm.GameBoy, "gbc" to HandheldForm.GameBoyColor, "gba" to HandheldForm.Advance, "nds" to HandheldForm.Clamshell,
            "psp" to HandheldForm.Psp, "gg" to HandheldForm.GameGear, "lynx" to HandheldForm.Lynx, "wswan" to HandheldForm.WonderSwan,
            "ngpc" to HandheldForm.PocketColor, "pokemini" to HandheldForm.Mini)
        for ((id, f) in expect) assertEquals(id, WallPiece.Handheld(f), WallPiece.of(look(id, "handheld")))
        assertEquals(WallPiece.Cabinet, WallPiece.of(look("nes", "bit8")))
        assertEquals(WallPiece.Cabinet, WallPiece.of(null))
    }

    @Test fun anUnknownHandheldFallsBackToItsNativeScreen() {
        assertEquals(HandheldForm.Clamshell, HandheldForm.of(look("x", "handheld", 256, 192, 2)))
        assertEquals(HandheldForm.Psp, HandheldForm.of(look("x", "handheld", 480, 272)))
        assertEquals(HandheldForm.Advance, HandheldForm.of(look("x", "handheld", 240, 160)))
        assertEquals(HandheldForm.GameBoy, HandheldForm.of(look("x", "handheld", 160, 144)))
    }

    @Test fun everyPartStaysInsideItsBody() {
        for (f in HandheldForm.entries) {
            val s = f.spec
            assertTrue(f.name, s.height > 20f && f.aspect > 0f && f.widthFraction in 0.5f..1f)
            for (r in s.bodies + s.bezels + s.screens + s.stripe) assertTrue(f.name, r.x >= 0 && r.y >= 0 && r.x + r.w <= 100.01f && r.y + r.h <= s.height + 0.01f)
            assertEquals(f.name, s.bezels.size, s.screens.size)
            for (p in s.buttons + s.pills + s.dots + listOf(s.dpad)) assertTrue(f.name, p.x in 0f..100f && p.y in 0f..s.height)
        }
        // tall bodies are narrower so they stand about as tall as their neighbours; wide ones fill the cell
        assertTrue(HandheldForm.PocketColor.widthFraction < 0.8f)
        assertEquals(1f, HandheldForm.Psp.widthFraction, 0f)
    }

    @Test fun everyHandheldInTheSharedLooksTableGetsAHandheld() {
        val f = listOf("../../data/system-looks.json", "../../../data/system-looks.json", "data/system-looks.json").map { File(it) }.first { it.exists() }
        val arr = JSONObject(f.readText()).getJSONArray("looks")
        var n = 0
        for (i in 0 until arr.length()) {
            val o = arr.getJSONObject(i); val nat = o.getJSONObject("native")
            val l = look(o.getString("id"), o.getString("era"), nat.getInt("width"), nat.getInt("height"), nat.optInt("screens", 1))
            if (l.era == "handheld") { n++; assertTrue(l.id, WallPiece.of(l) is WallPiece.Handheld) } else assertEquals(l.id, WallPiece.Cabinet, WallPiece.of(l))
        }
        assertTrue(n >= 10)
    }
}
