// SPDX-License-Identifier: AGPL-3.0-or-later
//! Parlor for Windows and Linux (spike). See docs/DESKTOP.md.
//!   parlor --core <core.so|dll> [--rom <file>]            play in a window
//!   parlor --core C --rom R --shot out.png [--shot-after N]   play, save a PNG of the window after N frames, exit
//!   parlor ... --lang <tag>                               force the language (else PARLOR_LANG, else the system's)
//!   parlor --smoke --core C --rom R [--png out.png]       headless boot check (CI)
#![cfg_attr(all(windows, not(debug_assertions)), windows_subsystem = "windows")]
mod achievements;
mod app;
mod cheat;
mod http;
mod i18n;
mod audio;
mod emu;
mod friends;
mod fonts;
mod library;
mod link;
mod looks;
mod media;
mod media_geom;
mod netcode;
mod netsmoke;
mod pad;
mod ra;
mod relay;
mod room;
mod roster;
mod player;
mod prefs;
mod shader;
mod smoke;
mod strings;
mod theme;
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
    if a.iter().any(|x| x == "--smoke") {
        std::process::exit(smoke::run(&core, &rom, arg(&a, "--png").as_deref()));
    }
    let shot_values: Vec<String> = ["--core", "--rom", "--data", "--play", "--open", "--lang", "--shot", "--shot-after", "--png", "--filter"].iter().filter_map(|k| arg(&a, k)).collect();
    let shot = arg(&a, "--shot").map(|p| {
        (
            p,
            arg(&a, "--shot-after")
                .and_then(|n| n.parse().ok())
                .unwrap_or(120),
        )
    });
    let native = eframe::NativeOptions {
        viewport: eframe::egui::ViewportBuilder::default()
            .with_title("Parlor")
            .with_inner_size([960.0, 720.0])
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
        rfd::MessageDialog::new()
            .set_level(rfd::MessageLevel::Error)
            .set_title("Parlor cannot open its window")
            .set_description(format!("Parlor needs a graphics driver with OpenGL 2.0 or newer. Install your graphics card's driver, or run Parlor on a computer with a graphics card, then try again.\n\n{e}"))
            .show();
        std::process::exit(1);
    }
}
