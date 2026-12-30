// SPDX-License-Identifier: AGPL-3.0-or-later
//! Parlor for Windows and Linux (spike). See docs/DESKTOP.md.
//!   parlor --core <core.so|dll> [--rom <file>]            play in a window
//!   parlor --core C --rom R --shot out.png [--shot-after N]   play, save a PNG of the window after N frames, exit
//!   parlor ... --lang <tag>                               force the language (else PARLOR_LANG, else the system's)
//!   parlor --smoke --core C --rom R [--png out.png]       headless boot check (CI)
//!   parlor --flash-check                                  is the pinned Flash player (Ruffle) installed and unmodified (CI, support)
#![cfg_attr(all(windows, not(debug_assertions)), windows_subsystem = "windows")]
mod achievements;
mod app;
mod cheat;
mod club;
mod club_policy;
mod http;
mod i18n;
mod identify;
mod audio;
mod cabinet;
mod console;
mod grid;
mod handheld;
mod capture;
mod emu;
mod flash;
mod flash_play;
mod friends;
mod fonts;
mod library;
mod licence;
mod link;
mod looks;
mod media;
mod mirror_sync;
mod media_geom;
mod netcode;
mod netsmoke;
mod onboarding;
mod pad;
mod picture;
mod ra;
mod relay;
mod romm;
mod romm_ui;
mod room;
mod seat;
mod seat_policy;
mod seat_ui;
mod encode;
#[cfg(windows)]
mod h264_mf;
#[cfg(not(windows))]
mod h264_oh;
mod roster;
mod settings;
mod player;
mod prefs;
mod shader;
mod smoke;
mod strings;
mod theme;
mod ui_kit;
#[cfg(test)]
mod testrelay;

fn arg(a: &[String], name: &str) -> Option<String> {
    a.iter()
        .position(|x| x == name)
        .and_then(|i| a.get(i + 1))
        .cloned()
}

fn main() {
    relay::install_tls();
    let a: Vec<String> = std::env::args().collect();
    let core = arg(&a, "--core").unwrap_or_default();
    let rom = arg(&a, "--rom").unwrap_or_default();
    if a.iter().any(|x| x == "--net-selftest") {
        std::process::exit(netsmoke::run(&a));
    }
    if a.iter().any(|x| x == "--flash-check") {
        std::process::exit(flash::check());
    }
    if let Some(swf) = arg(&a, "--flash-args") {
        let data = arg(&a, "--data").map(std::path::PathBuf::from).unwrap_or_else(std::env::temp_dir);
        std::process::exit(flash::print_args(std::path::Path::new(&swf), &data));
    }
    if a.iter().any(|x| x == "--smoke") {
        std::process::exit(smoke::run(&core, &rom, arg(&a, "--png").as_deref()));
    }
    let shot_values: Vec<String> = ["--core", "--rom", "--data", "--play", "--open", "--lang", "--shot", "--shot-after", "--png", "--filter", "--size", "--layout", "--scope", "--era", "--flash-args"].iter().filter_map(|k| arg(&a, k)).collect();
    let shot = arg(&a, "--shot").map(|p| {
        (
            p,
            arg(&a, "--shot-after")
                .and_then(|n| n.parse().ok())
                .unwrap_or(120),
        )
    });
    // `--size WxH` opens the window at that size (screenshots at a phone, tablet or desktop width).
    let size = arg(&a, "--size")
        .and_then(|s| s.split_once('x').and_then(|(w, h)| Some([w.parse::<f32>().ok()?, h.parse::<f32>().ok()?])))
        .unwrap_or([1100.0, 760.0]);
    let native = eframe::NativeOptions {
        viewport: eframe::egui::ViewportBuilder::default()
            .with_title("Parlor")
            .with_inner_size(size)
            .with_min_inner_size([320.0, 240.0]),
        ..Default::default()
    };
    let opts = app::Options {
        lang: strings::detect(arg(&a, "--lang")),
        core,
        rom,
        shot,
        data: arg(&a, "--data").map(std::path::PathBuf::from),
        seed: a.iter().any(|x| x == "--seed"),
        play: arg(&a, "--play"),
        open: arg(&a, "--open"),
        filter: arg(&a, "--filter"),
        layout: arg(&a, "--layout"),
        scope: arg(&a, "--scope"),
        era: arg(&a, "--era"),
        link: a.iter().find(|x| x.to_lowercase().starts_with("neonparlor://")).cloned(),
        files: a.iter().skip(1).filter(|x| !x.starts_with("--") && !x.to_lowercase().starts_with("neonparlor://") && std::path::Path::new(x).exists() && !shot_values.contains(x)).map(std::path::PathBuf::from).collect(),
    };
    if let Err(e) = eframe::run_native(
        "Parlor",
        native,
        Box::new(|cc| Ok(Box::new(app::App::new(cc, opts)))),
    ) {
        eprintln!("parlor: {e}");
        // A windowed launch with no usable OpenGL (a VM, Remote Desktop, the basic display adapter)
        // would otherwise exit silently; say what to do. Headless modes never reach here.
        rfd::MessageDialog::new().set_level(rfd::MessageLevel::Error).set_title("Parlor cannot open its window").set_description(window_failure_text(&e.to_string(), cfg!(windows))).show();
        std::process::exit(1);
    }
}

/// What the player is told when the window cannot open. Parlor needs a graphics driver with OpenGL 2.0 or newer (3.3 for the 3D cores).
/// It does not bundle a software renderer: Mesa's `opengl32.dll` (llvmpipe) is 13 to 16 MB compressed per architecture and a few tens of
/// MB installed, for a case that is rare (a Remote Desktop session, a virtual machine without 3D, a missing graphics driver) and where a
/// CPU renderer could not keep a game at full speed anyway. docs/DESKTOP.md ("No graphics driver") records the decision. So the message
/// says what is wrong and what fixes it, in the order a person can act on it.
fn window_failure_text(err: &str, windows: bool) -> String {
    let fix = if windows {
        "On Windows this usually means the PC is using Microsoft's basic display driver, or you are connected through Remote Desktop. \
         Install the driver from your graphics card's maker (NVIDIA, AMD or Intel) or from Windows Update, or sit at the PC itself instead of \
         using Remote Desktop. In a virtual machine, turn on 3D acceleration for it."
    } else {
        "On Linux this usually means no OpenGL driver is installed for this display. Install your distribution's Mesa packages (for example \
         libgl1-mesa-dri) or your graphics card's driver, and make sure the session is a graphical one."
    };
    format!("Parlor needs a graphics driver with OpenGL 2.0 or newer, and this computer is not offering one.\n\n{fix}\n\nDetails: {err}")
}

#[cfg(test)]
mod tests {
    use super::window_failure_text;

    #[test]
    fn the_no_graphics_message_says_what_is_wrong_and_what_fixes_it() {
        let w = window_failure_text("no suitable pixel format", true);
        assert!(w.contains("OpenGL 2.0") && w.contains("Remote Desktop") && w.contains("driver") && w.contains("no suitable pixel format"));
        let l = window_failure_text("x", false);
        assert!(l.contains("Mesa") && !l.contains("Remote Desktop"));
    }
}
