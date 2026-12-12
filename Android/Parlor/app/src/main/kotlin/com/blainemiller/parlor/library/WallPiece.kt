// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.library

/**
 * WallPiece: which object the library wall draws for a game. Arcade cabinets for everything except systems whose era is "handheld",
 * which are drawn as a handheld device of the right proportions. The shapes are the Apple app's (Core/WallPiece.swift, PR #44): original,
 * generic bodies, no logos and no console silhouettes copied; the system colour is the accent. Pure data so it is unit tested.
 */
class Rc(val x: Float, val y: Float, val w: Float, val h: Float)
class Pt(val x: Float, val y: Float)

/** Every part of a handheld in a design grid 100 wide. The first screen holds the cover. */
class HandheldSpec(
    val height: Float, val radius: Float, val bottomTrailingRadius: Float,
    val bodies: List<Rc>, val bezels: List<Rc>, val screens: List<Rc>, val stripe: Rc, val label: Pt?,
    val dpad: Pt, val dpadArm: Float, val buttons: List<Pt>, val buttonRadius: Float, val pills: List<Pt>, val dots: List<Pt>,
)

/** One body per real device family, each with its own proportions and control layout. */
enum class HandheldForm {
    GameBoy, GameBoyColor, Advance, Clamshell, Psp, GameGear, Lynx, WonderSwan, PocketColor, Mini;

    val spec: HandheldSpec get() = specOf(this)
    /** Body width / height. */
    val aspect: Float get() = 100f / spec.height
    /** Share of the wall cell's width the body takes: tall bodies are narrower so they stand about as tall as their neighbours. */
    val widthFraction: Float get() = if (spec.height >= 100f) minOf(0.9f, 128f / spec.height) else 1f

    companion object {
        /** Explicit shapes for the shipped handhelds; anything new falls back to its native screen: two screens = clamshell, a wide screen = psp, a landscape one = advance, else the upright brick. */
        fun of(look: SystemLook): HandheldForm = when (look.id) {
            "gb" -> GameBoy; "gbc" -> GameBoyColor; "gba" -> Advance; "nds" -> Clamshell; "psp" -> Psp; "gg" -> GameGear
            "lynx" -> Lynx; "wswan" -> WonderSwan; "ngpc" -> PocketColor; "pokemini" -> Mini
            else -> {
                if (look.screens > 1) Clamshell else {
                    val r = look.nativeW.toFloat() / maxOf(1, look.nativeH)
                    if (r >= 1.7f) Psp else if (r >= 1.3f) Advance else GameBoy
                }
            }
        }

        private fun specOf(f: HandheldForm): HandheldSpec = when (f) {
        HandheldForm.GameBoy -> HandheldSpec(
            height = 160f, radius = 6f, bottomTrailingRadius = 22f,
            bodies = listOf(Rc(0f, 0f, 100f, 160f)),
            bezels = listOf(Rc(6f, 6f, 88f, 76f)), screens = listOf(Rc(17f, 15f, 66f, 58f)),
            stripe = Rc(6f, 84f, 88f, 2f), label = Pt(50f, 92f),
            dpad = Pt(27f, 114f), dpadArm = 7f,
            buttons = listOf(Pt(82f, 106f), Pt(68f, 115f)), buttonRadius = 5.5f,
            pills = listOf(Pt(38f, 142f), Pt(54f, 142f)),
            dots = listOf(Pt(70f, 148f), Pt(74.5f, 143.5f), Pt(79f, 139f), Pt(83.5f, 134.5f), Pt(88f, 130f))),
        HandheldForm.GameBoyColor -> HandheldSpec(
            height = 150f, radius = 9f, bottomTrailingRadius = 9f,
            bodies = listOf(Rc(0f, 0f, 100f, 150f)),
            bezels = listOf(Rc(8f, 6f, 84f, 68f)), screens = listOf(Rc(18f, 13f, 64f, 54f)),
            stripe = Rc(8f, 76f, 84f, 2f), label = Pt(50f, 83f),
            dpad = Pt(26f, 106f), dpadArm = 6.5f,
            buttons = listOf(Pt(80f, 98f), Pt(67f, 106f)), buttonRadius = 5f,
            pills = listOf(Pt(38f, 134f), Pt(54f, 134f)),
            dots = listOf(Pt(74f, 138f), Pt(78f, 134f), Pt(82f, 130f))),
        HandheldForm.Advance -> HandheldSpec(
            height = 56f, radius = 14f, bottomTrailingRadius = 14f,
            bodies = listOf(Rc(0f, 0f, 100f, 56f)),
            bezels = listOf(Rc(25f, 7f, 50f, 42f)), screens = listOf(Rc(29f, 13f, 42f, 30f)),
            stripe = Rc(25f, 50f, 50f, 1.5f), label = null,
            dpad = Pt(12f, 26f), dpadArm = 5f,
            buttons = listOf(Pt(89f, 22f), Pt(81f, 30f)), buttonRadius = 4f,
            pills = listOf(Pt(12f, 44f), Pt(88f, 44f)),
            dots = listOf()),
        HandheldForm.Clamshell -> HandheldSpec(
            height = 109f, radius = 5f, bottomTrailingRadius = 5f,
            bodies = listOf(Rc(0f, 0f, 100f, 52f), Rc(0f, 57f, 100f, 52f)),
            bezels = listOf(Rc(20f, 4f, 60f, 45f), Rc(20f, 60f, 60f, 45f)), screens = listOf(Rc(24f, 7f, 52f, 39f), Rc(24f, 63f, 52f, 39f)),
            stripe = Rc(0f, 52f, 100f, 5f), label = null,
            dpad = Pt(10f, 83f), dpadArm = 4.5f,
            buttons = listOf(Pt(91f, 78f), Pt(86f, 86f)), buttonRadius = 3.8f,
            pills = listOf(),
            dots = listOf(Pt(8f, 18f), Pt(8f, 22f), Pt(8f, 26f), Pt(92f, 18f), Pt(92f, 22f), Pt(92f, 26f))),
        HandheldForm.Psp -> HandheldSpec(
            height = 41f, radius = 12f, bottomTrailingRadius = 12f,
            bodies = listOf(Rc(0f, 0f, 100f, 41f)),
            bezels = listOf(Rc(21f, 3.5f, 58f, 34f)), screens = listOf(Rc(23.5f, 6f, 53f, 29f)),
            stripe = Rc(21f, 38.5f, 58f, 1f), label = null,
            dpad = Pt(10.5f, 17f), dpadArm = 4.2f,
            buttons = listOf(Pt(89f, 11.5f), Pt(86f, 17f), Pt(92f, 17f), Pt(89f, 22.5f)), buttonRadius = 2.6f,
            pills = listOf(Pt(84f, 32f), Pt(92f, 32f)),
            dots = listOf(Pt(8f, 8f), Pt(11f, 8f), Pt(14f, 8f))),
        HandheldForm.GameGear -> HandheldSpec(
            height = 58f, radius = 6f, bottomTrailingRadius = 6f,
            bodies = listOf(Rc(0f, 0f, 100f, 58f)),
            bezels = listOf(Rc(22f, 5f, 56f, 48f)), screens = listOf(Rc(27f, 10f, 46f, 38f)),
            stripe = Rc(22f, 54.5f, 56f, 1.5f), label = null,
            dpad = Pt(11f, 30f), dpadArm = 5.5f,
            buttons = listOf(Pt(86f, 33f), Pt(93f, 26f)), buttonRadius = 3.5f,
            pills = listOf(Pt(90f, 12f)),
            dots = listOf(Pt(88f, 48f), Pt(91f, 48f), Pt(94f, 48f))),
        HandheldForm.Lynx -> HandheldSpec(
            height = 45f, radius = 5f, bottomTrailingRadius = 5f,
            bodies = listOf(Rc(0f, 0f, 100f, 45f)),
            bezels = listOf(Rc(24f, 5f, 52f, 35f)), screens = listOf(Rc(27f, 8f, 46f, 29f)),
            stripe = Rc(24f, 41.5f, 52f, 1.5f), label = null,
            dpad = Pt(11f, 22f), dpadArm = 5.5f,
            buttons = listOf(Pt(86f, 17f), Pt(92f, 25f)), buttonRadius = 4f,
            pills = listOf(Pt(11f, 7f), Pt(89f, 7f)),
            dots = listOf(Pt(8f, 40f), Pt(11f, 40f), Pt(14f, 40f))),
        HandheldForm.WonderSwan -> HandheldSpec(
            height = 62f, radius = 10f, bottomTrailingRadius = 10f,
            bodies = listOf(Rc(0f, 0f, 100f, 62f)),
            bezels = listOf(Rc(25f, 8f, 50f, 35f)), screens = listOf(Rc(28f, 11.5f, 44f, 28.5f)),
            stripe = Rc(25f, 45f, 50f, 1.5f), label = null,
            dpad = Pt(12f, 31f), dpadArm = 5f,
            buttons = listOf(Pt(88f, 26f), Pt(80f, 33f)), buttonRadius = 3.6f,
            pills = listOf(Pt(88f, 50f)),
            dots = listOf(Pt(10f, 52f), Pt(13f, 52f), Pt(16f, 52f))),
        HandheldForm.PocketColor -> HandheldSpec(
            height = 170f, radius = 10f, bottomTrailingRadius = 10f,
            bodies = listOf(Rc(0f, 0f, 100f, 170f)),
            bezels = listOf(Rc(10f, 7f, 80f, 66f)), screens = listOf(Rc(22f, 14f, 56f, 52f)),
            stripe = Rc(10f, 75f, 80f, 1.5f), label = Pt(50f, 82f),
            dpad = Pt(30f, 118f), dpadArm = 6f,
            buttons = listOf(Pt(76f, 112f), Pt(66f, 120f)), buttonRadius = 4.5f,
            pills = listOf(Pt(50f, 148f)),
            dots = listOf(Pt(44f, 160f), Pt(50f, 160f), Pt(56f, 160f))),
        HandheldForm.Mini -> HandheldSpec(
            height = 128f, radius = 22f, bottomTrailingRadius = 22f,
            bodies = listOf(Rc(0f, 0f, 100f, 128f)),
            bezels = listOf(Rc(14f, 10f, 72f, 50f)), screens = listOf(Rc(21f, 16f, 58f, 38f)),
            stripe = Rc(14f, 62f, 72f, 1.5f), label = Pt(50f, 70f),
            dpad = Pt(28f, 92f), dpadArm = 6f,
            buttons = listOf(Pt(74f, 88f), Pt(66f, 98f)), buttonRadius = 4f,
            pills = listOf(Pt(50f, 116f)),
            dots = listOf())
        }
    }
}

sealed interface WallPiece {
    data object Cabinet : WallPiece
    data class Handheld(val form: HandheldForm) : WallPiece
    companion object {
        /** A system the table does not know (and the Parlor Arcade shelf) stays a cabinet. */
        fun of(systemId: String): WallPiece = of(Looks.of(systemId))
        fun of(look: SystemLook?): WallPiece {
            return if (look == null || look.era != "handheld") Cabinet else Handheld(HandheldForm.of(look))
        }
    }
}
