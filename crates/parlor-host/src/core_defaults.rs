// SPDX-License-Identifier: AGPL-3.0-or-later
//! Per-core libretro option defaults, the same table as `Apple/Parlor/Sources/Core/CoreDefaults.swift` (and its online-play
//! "off" set), for the shells that are not Swift (Windows, Linux). Apply them before the game loads; the player's own
//! overrides go on top. Keep the two tables in step: the unit test below pins the values.
//! `high` is the device class the Swift side calls `Tier.high` (8 GB or more memory): the desktop shell passes true.

/// Option key and value pairs for `core`, or an empty list for a core that runs on its own defaults.
pub fn core_defaults(core: &str, high: bool) -> Vec<(&'static str, &'static str)> {
    match core {
        "mupen64plus_next" => vec![
            ("mupen64plus-rdp-plugin", "gliden64"),
            ("mupen64plus-rsp-plugin", "hle"),
            ("mupen64plus-cpucore", "cached_interpreter"),
            ("mupen64plus-43screensize", if high { "640x480" } else { "320x240" }),
            ("mupen64plus-EnableNativeResFactor", "0"),
            ("mupen64plus-ThreadedRenderer", "False"),
            ("mupen64plus-Framerate", "Original"),
            ("mupen64plus-FrameDuping", "False"),
            ("mupen64plus-CorrectTexrectCoords", "Force"),
        ],
        "ppsspp" => vec![
            ("ppsspp_cpu_core", "IR JIT"),
            ("ppsspp_internal_resolution", if high { "960x544" } else { "480x272" }),
            ("ppsspp_software_rendering", "disabled"),
            ("ppsspp_auto_frameskip", if high { "disabled" } else { "enabled" }),
            // Networking is off unless the player turns on Online play.
            ("ppsspp_enable_wlan", "disabled"),
            ("ppsspp_enable_builtin_pro_ad_hoc_server", "disabled"),
            ("ppsspp_enable_upnp", "disabled"),
        ],
        "melonds_ds" => vec![
            ("melonds_network_mode", "disabled"),
            ("melonds_touch_mode", "touch"),
            ("melonds_show_cursor", "disabled"),
            ("melonds_number_of_screen_layouts", "1"),
            ("melonds_screen_gap", "0"),
            ("melonds_mic_input", "silence"),
            ("melonds_show_mic_state", "disabled"),
            ("melonds_show_camera_state", "disabled"),
            ("melonds_show_lid_state", "disabled"),
            ("melonds_show_sensor_reading", "disabled"),
            ("melonds_show_current_layout", "disabled"),
            ("melonds_show_unsupported_features", "disabled"),
        ],
        "melonds" => vec![("melonds_boot_directly", "enabled"), ("melonds_touch_mode", "Touch")],
        "atari800" => vec![("atari800_ntscpal", "NTSC")],
        "pokemini" => vec![("pokemini_lcdmode", "3shades")],
        _ => Vec::new(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn tables_match_the_swift_ones() {
        assert!(core_defaults("mgba", true).is_empty());
        let n64 = core_defaults("mupen64plus_next", true);
        assert!(n64.contains(&("mupen64plus-cpucore", "cached_interpreter")) && n64.contains(&("mupen64plus-43screensize", "640x480")));
        assert!(core_defaults("mupen64plus_next", false).contains(&("mupen64plus-43screensize", "320x240")));
        assert!(core_defaults("ppsspp", false).contains(&("ppsspp_auto_frameskip", "enabled")));
        assert!(core_defaults("atari800", true).contains(&("atari800_ntscpal", "NTSC")));
        assert_eq!(core_defaults("melonds_ds", true).len(), 12);
    }
}
