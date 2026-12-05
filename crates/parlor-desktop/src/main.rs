// SPDX-License-Identifier: AGPL-3.0-or-later
//! Parlor for Windows and Linux (spike). See docs/DESKTOP.md.
//!   parlor --core <core.so|dll> [--rom <file>]            play in a window
//!   parlor --core C --rom R --shot out.png [--shot-after N]   play, save a PNG of the window after N frames, exit
//!   parlor ... --lang <tag>                               force the language (else PARLOR_LANG, else the system's)
//!   parlor --smoke --core C --rom R [--png out.png]       headless boot check (CI)
#![cfg_attr(all(windows, not(debug_assertions)), windows_subsystem = "windows")]
mod app;
mod audio;
mod emu;
mod fonts;
mod pad;
mod smoke;
mod strings;

fn arg(a: &[String], name: &str) -> Option<String> {
    a.iter()
        .position(|x| x == name)
        .and_then(|i| a.get(i + 1))
        .cloned()
}

/// Opened from the Start menu there are no arguments: play the original game that ships beside the program (`cores/`), when it is there.
fn default_core() -> String {
    let ext = if cfg!(windows) { "dll" } else { "so" };
    std::env::current_exe()
        .ok()
        .and_then(|e| e.parent().map(|d| d.join("cores").join(format!("bumperbash_libretro.{ext}"))))
        .filter(|p| p.exists())
        .map(|p| p.to_string_lossy().into_owned())
        .unwrap_or_default()
}

fn main() {
    let a: Vec<String> = std::env::args().collect();
    let core = arg(&a, "--core").unwrap_or_else(default_core);
    let rom = arg(&a, "--rom").unwrap_or_default();
    if a.iter().any(|x| x == "--smoke") {
        std::process::exit(smoke::run(&core, &rom, arg(&a, "--png").as_deref()));
    }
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
    let opts = app::Options { lang: strings::detect(arg(&a, "--lang")), core, rom, shot };
    if let Err(e) = eframe::run_native(
        "Parlor",
        native,
        Box::new(|cc| Ok(Box::new(app::App::new(cc, opts)))),
    ) {
        eprintln!("parlor: {e}");
        std::process::exit(1);
    }
}
