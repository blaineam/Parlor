// SPDX-License-Identifier: AGPL-3.0-or-later
//! The window: the game picture, centred and letterboxed, over a near-black field. No chrome while playing.
use crate::emu::{Cmd, Failure, Handle};
use crate::strings::{self, Lang};
use crate::pad::{self, Pads, PORTS};
use eframe::egui::{self, Color32, Key, Rect, TextureHandle, TextureOptions, Vec2};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;

pub struct Options {
    pub lang: Lang,
    pub core: String,
    pub rom: String,
    /// Save a PNG of the rendered window after this many emulated frames, then exit.
    pub shot: Option<(String, u64)>,
}

pub struct App {
    opts: Options,
    emu: Option<Handle>,
    tex: Option<TextureHandle>,
    pads: Pads,
    paused: bool,
    shot_requested: bool,
    shot_done: Arc<AtomicBool>,
    full: bool,
    lang: Lang,
}

impl App {
    pub fn new(cc: &eframe::CreationContext<'_>, opts: Options) -> App {
        let lang = opts.lang;
        if let Some(font) = crate::fonts::install(&cc.egui_ctx, lang) {
            eprintln!("parlor: {} text uses {}", lang.tag(), font.display());
        }
        let mut v = egui::Visuals::dark();
        v.panel_fill = Color32::from_rgb(8, 9, 12);
        cc.egui_ctx.set_visuals(v);
        let mut a = App {
            opts,
            emu: None,
            tex: None,
            pads: Pads::new(),
            paused: false,
            shot_requested: false,
            shot_done: Arc::new(AtomicBool::new(false)),
            full: false,
            lang,
        };
        if !a.opts.core.is_empty() {
            a.start(cc.egui_ctx.clone());
        }
        a
    }
    fn start(&mut self, ctx: egui::Context) {
        self.emu = None; // drops (and joins) the previous session first: one core per process
        self.tex = None;
        self.emu = Some(Handle::start(
            self.opts.core.clone(),
            self.opts.rom.clone(),
            move || ctx.request_repaint(),
        ));
    }
}

fn party_game(core: &str) -> bool {
    let name = std::path::Path::new(core).file_name().and_then(|n| n.to_str()).unwrap_or_default();
    ["bumperbash", "sliceshowdown", "pizzapuck", "toppingpanic"].iter().any(|g| name.starts_with(g))
}

fn failure_text(t: &strings::Strings, f: &Failure) -> String {
    match f {
        Failure::Core(d) => strings::fill(t.err_core, &[("detail", d)]),
        Failure::File(p, d) => strings::fill(t.err_file, &[("path", p), ("detail", d)]),
        Failure::Load(d) => strings::fill(t.err_load, &[("detail", d)]),
    }
}

fn keyboard(ui: &egui::Ui) -> u16 {
    ui.input(|i| {
        let map = [
            (Key::ArrowUp, pad::UP),
            (Key::ArrowDown, pad::DOWN),
            (Key::ArrowLeft, pad::LEFT),
            (Key::ArrowRight, pad::RIGHT),
            (Key::Z, pad::B),
            (Key::X, pad::A),
            (Key::A, pad::Y),
            (Key::S, pad::X),
            (Key::Q, pad::L),
            (Key::W, pad::R),
            (Key::Enter, pad::START),
            (Key::Backspace, pad::SELECT),
        ];
        map.iter()
            .filter(|(k, _)| i.key_down(*k))
            .fold(0, |m, (_, b)| m | b)
    })
}

impl eframe::App for App {
    fn clear_color(&self, _v: &egui::Visuals) -> [f32; 4] {
        [0.03, 0.035, 0.047, 1.0]
    }

    fn ui(&mut self, ui: &mut egui::Ui, _frame: &mut eframe::Frame) {
        let ctx = ui.ctx().clone();
        self.pads.poll();
        let kb = keyboard(ui);
        if ui.input(|i| i.key_pressed(Key::F11)) {
            self.full = !self.full;
            ctx.send_viewport_cmd(egui::ViewportCommand::Fullscreen(self.full));
        }
        if ui.input(|i| i.key_pressed(Key::P)) {
            self.paused = !self.paused;
            if let Some(e) = &self.emu {
                let _ = e.tx.send(Cmd::Pause(self.paused));
            }
        }
        if ui.input(|i| i.key_pressed(Key::F1)) {
            if let Some(e) = &self.emu {
                let _ = e.tx.send(Cmd::Reset);
            }
        }
        if ui.input(|i| i.modifiers.command && i.key_pressed(Key::O)) {
            if let Some(p) = rfd::FileDialog::new().set_title(self.lang.strings().open_title).pick_file() {
                self.opts.rom = p.to_string_lossy().into_owned();
                self.start(ctx.clone());
            }
        }
        if let Some(f) = ui.input(|i| i.raw.dropped_files.first().map(|f| f.path().to_path_buf())) {
            self.opts.rom = f.to_string_lossy().into_owned();
            self.start(ctx.clone());
        }

        // In Parlor's own party games the keyboard is a player of its own; elsewhere it doubles player 1's controller.
        let seat = if party_game(&self.opts.core) { self.pads.keyboard_seat(kb) } else { 0 };
        let mut state = self.pads.state;
        state[seat].mask |= kb;
        if let Some(e) = &self.emu {
            *e.pads.lock().unwrap() = state;
        }

        let mut error = None;
        let mut frames = 0;
        let mut aspect = 4.0 / 3.0;
        if let Some(e) = &self.emu {
            let mut g = e.shared.lock().unwrap();
            error = g.error.clone();
            frames = g.frames_run;
            if g.aspect > 0.0 {
                aspect = g.aspect;
            }
            if g.fresh && g.frame.width > 0 {
                g.fresh = false;
                let rgba: Vec<u8> = g
                    .frame
                    .bgra
                    .chunks_exact(4)
                    .flat_map(|p| [p[2], p[1], p[0], 255])
                    .collect();
                let img = egui::ColorImage::from_rgba_unmultiplied(
                    [g.frame.width as usize, g.frame.height as usize],
                    &rgba,
                );
                match &mut self.tex {
                    Some(t) => t.set(img, TextureOptions::NEAREST),
                    None => self.tex = Some(ctx.load_texture("game", img, TextureOptions::NEAREST)),
                }
            }
        }

        egui::CentralPanel::default().show(ui, |ui| {
            let avail = ui.available_rect_before_wrap();
            if let Some(t) = &self.tex {
                // Fit the display aspect; whole-number scale when it fits so pixels stay square.
                let tex_h = t.size()[1] as f32;
                let mut size = Vec2::new(avail.height() * aspect, avail.height());
                if size.x > avail.width() {
                    size = Vec2::new(avail.width(), avail.width() / aspect);
                }
                let k = (size.y / tex_h).floor();
                if k >= 1.0 {
                    size = Vec2::new(tex_h * k * aspect, tex_h * k);
                }
                let r = Rect::from_center_size(avail.center(), size);
                ui.painter().image(
                    t.id(),
                    r,
                    Rect::from_min_max(egui::pos2(0.0, 0.0), egui::pos2(1.0, 1.0)),
                    Color32::WHITE,
                );
            } else {
                let t = self.lang.strings();
                let msg = match (&error, &self.emu) {
                    (Some(e), _) => failure_text(t, e),
                    (None, Some(_)) => t.starting.to_string(),
                    _ => t.drop_hint.to_string(),
                };
                // Wrapped, so a long reason from the system stays inside the window.
                let galley = ui.painter().layout(
                    msg,
                    egui::FontId::proportional(18.0),
                    Color32::from_gray(150),
                    (avail.width() - 48.0).max(100.0),
                );
                let pos = avail.center() - galley.size() / 2.0;
                ui.painter().galley(pos, galley, Color32::from_gray(150));
            }
        });

        if let Some((path, after)) = self.opts.shot.clone() {
            if !self.shot_requested && frames >= after {
                self.shot_requested = true;
                let done = self.shot_done.clone();
                ctx.request_screenshot(move |img| {
                    let f = parlor_host::Frame {
                        width: img.size[0] as u32,
                        height: img.size[1] as u32,
                        bgra: img
                            .pixels
                            .iter()
                            .flat_map(|c| [c.b(), c.g(), c.r(), 255])
                            .collect(),
                        seq: 0,
                    };
                    crate::smoke::write_png(&path, &f);
                    done.store(true, Ordering::SeqCst);
                });
                ctx.request_repaint();
            }
            if self.shot_done.load(Ordering::SeqCst) {
                ctx.send_viewport_cmd(egui::ViewportCommand::Close);
            }
            ctx.request_repaint_after(std::time::Duration::from_millis(50));
        }
        let _ = PORTS;
    }
}
