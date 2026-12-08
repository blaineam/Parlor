// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Per-core libretro option defaults for the cores that need tuning to run well without a JIT. Foundation-only
// so tests can read it. Applied by PlayerSession before the game loads; the user's own overrides (when the
// options screen exists) are applied after and win.
import Foundation

enum CoreDefaults {
    /// Device class. `high` = 8 GB or more memory (iPhone 15 Pro and newer, M-series iPad and Mac); everything else,
    /// including Apple TV 4K, is `baseline`.
    enum Tier: String, Sendable { case baseline, high }

    static var currentTier: Tier {
        ProcessInfo.processInfo.physicalMemory >= 7_500_000_000 ? .high : .baseline
    }

    /// Option key -> value. Unknown keys are ignored by the core.
    static func options(core: String, tier: Tier) -> [String: String] {
        switch core {
        case "mupen64plus_next":
            // GLideN64 on the host GL bridge, HLE RSP (fast; microcode-HLE games), cached interpreter (no dynarec in store builds).
            // Texture-cache and framebuffer-copy options stay at upstream defaults, which are the compatible ones.
            // Exception: "Continuous texrect coords". GLideN64 draws every 2D texture rectangle (tile maps, backgrounds, fonts,
            // HUD strips) as its own float quad in N64 pixels and Parlor always renders at 2x (640x480 from the 320x240 N64
            // picture, NativeResFactor 0). Neighbouring rects whose edges the game rounds by a fraction of a pixel then leave
            // one unrasterised screen column between them: vertical black lines on part of the picture. "Auto" snaps an edge
            // to the previous rect's edge when they nearly meet (GraphicsDrawer::correctTexturedRectParams, tcSmart) and
            // changes nothing else; it only applies while native-res texrects are off, which is our configuration.
            return [
                "mupen64plus-rdp-plugin": "gliden64",
                "mupen64plus-rsp-plugin": "hle",
                "mupen64plus-cpucore": "cached_interpreter",
                "mupen64plus-43screensize": tier == .high ? "640x480" : "320x240",
                "mupen64plus-EnableNativeResFactor": "0",
                "mupen64plus-ThreadedRenderer": "False",
                "mupen64plus-Framerate": "Original",
                "mupen64plus-FrameDuping": "False",
                "mupen64plus-CorrectTexrectCoords": "Force",
            ]
        case "ppsspp":
            // IR interpreter (the host also answers GET_JIT_CAPABLE=false); native 480x272 on baseline, 2x on high.
            return [
                "ppsspp_cpu_core": "IR JIT",
                "ppsspp_internal_resolution": tier == .high ? "960x544" : "480x272",
                "ppsspp_software_rendering": "disabled",
                "ppsspp_auto_frameskip": tier == .high ? "disabled" : "enabled",
                // Networking is OFF unless the player turns it on in Online play (which then overrides these; see OnlineOptions).
                "ppsspp_enable_wlan": "disabled",
                "ppsspp_enable_builtin_pro_ad_hoc_server": "disabled",
                "ppsspp_enable_upnp": "disabled",
            ]
        case "melonds_ds":
            // melonDS DS (JesseTG/melonds-ds). Built without JIT and OpenGL, so the software renderer is the only one. Its own
            // defaults that Parlor changes:
            //  * Wi-Fi emulation is ON by default (Indirect mode, Kaeru WFC); Parlor starts it off (Online play turns it on).
            //  * Touch: the host feeds the touch screen through the libretro pointer device; "Pointer" ignores the joystick
            //    entirely (PlayerSession.pollPointer turns sticks into pointer positions itself).
            //  * No cursor drawn by the core (Parlor draws its own), one screen layout (Parlor sets it each launch, see DSScreens),
            //    no gap between the screens, no on-screen status messages about lid, mic, camera, sensors or the layout.
            //  * Microphone: the host offers none, so say so instead of letting the core look for one.
            var o = OnlineOptions.off(core: "melonds_ds")
            o["melonds_touch_mode"] = "touch"
            o["melonds_show_cursor"] = "disabled"
            o["melonds_number_of_screen_layouts"] = "1"
            o["melonds_screen_gap"] = "0"
            o["melonds_mic_input"] = "silence"
            for k in ["melonds_show_mic_state", "melonds_show_camera_state", "melonds_show_lid_state", "melonds_show_sensor_reading", "melonds_show_current_layout", "melonds_show_unsupported_features"] { o[k] = "disabled" }
            return o
        case "atari800":
            // NTSC (60 Hz) so the game paces with the 60 Hz screens it is shown on; the core's own default is PAL (50 Hz).
            // Everything else stays at upstream defaults (800XL with 64 KB, AltirraOS replacement firmware); a .a52 file
            // selects the 5200 by itself.
            return ["atari800_ntscpal": "NTSC"]
        case "pokemini":
            // The analogue LCD mode keeps a ghosting buffer outside the core's save state, so a restored state would not replay
            // frame for frame; the 3-shade mode is the same picture without the afterglow and replays exactly.
            return ["pokemini_lcdmode": "3shades"]
        case "melonds":
            // Software rasteriser only: this build has no OpenGL renderer (and so no melonds_opengl_renderer option; upstream's
            // default would be "disabled" anyway), GL is only the other cores' business here.
            return [
                "melonds_boot_directly": "enabled",
                // The host feeds the touch screen through the libretro pointer device (finger, mouse or on-screen cursor).
                "melonds_touch_mode": "Touch",
            ]
        default:
            return [:]
        }
    }
}
