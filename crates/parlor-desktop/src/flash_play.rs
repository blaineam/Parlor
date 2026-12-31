// SPDX-License-Identifier: AGPL-3.0-or-later
//! Playing a Flash movie from the library: starts the pinned Ruffle player on the game's file (flash.rs), shows Parlor's "playing"
//! screen while it runs, and comes back to the library when the player's window closes, Esc is pressed in it, or Menu is pressed on a
//! controller. Saves a movie makes (`SharedObject`) live in `Saves/flash/<game id>/`.
use crate::app::App;
use crate::flash::{self, Ended, Run, Spec};
use crate::pad::Nav;
use crate::theme::*;
use crate::ui_kit;
use eframe::egui::{self, vec2, Align, CornerRadius, RichText, Stroke};
use parlor_import::Game;
use std::time::Duration;

/// A movie that is running.
pub struct FlashPlay {
    pub run: Run,
    pub game_id: String,
    pub title: String,
    exe: std::path::PathBuf,
    spec: Spec,
}

impl App {
    /// Starts a Flash game, or says plainly why it cannot start.
    pub fn play_flash(&mut self, g: &Game, ctx: &egui::Context) {
        let t = crate::i18n::fill;
        let Some(file) = g.rom_path(&self.paths) else {
            self.say(t("{game} has no file in the library, so it cannot start.", &[("game", &g.title)]));
            return;
        };
        let Some(exe) = flash::locate() else {
            self.say(t("{game} is a Flash movie, and the Flash player (Ruffle) is not part of this install, so it cannot start.", &[("game", &g.title)]));
            return;
        };
        let stage = std::fs::read(&file).ok().and_then(|d| parlor_import::flash::stage_size(&d)).unwrap_or((550, 400));
        let spec = Spec { swf: file, stage, save_dir: self.paths.saves().join("flash").join(&g.id), config_dir: self.paths.dir("Flash"), way: 0 };
        self.finish_play();
        match Run::start(&exe, &spec) {
            Ok(run) => {
                self.flash = Some(FlashPlay { run, game_id: g.id.clone(), title: g.title.clone(), exe, spec });
                ctx.request_repaint();
            }
            Err(why) => self.say(t("The Flash player could not start {game}: {detail}", &[("game", &g.title), ("detail", &why)])),
        }
    }

    /// Ends the running movie (the player is stopped and waited for, so its saves are on disk) and books the time played.
    pub fn finish_flash(&mut self) {
        let Some(mut p) = self.flash.take() else { return };
        let secs = p.run.started.elapsed().as_secs_f64();
        p.run.stop();
        if let Some(g) = self.lib.get_mut(&p.game_id) {
            g.play_seconds += secs;
            g.last_played_at = Some(parlor_import::library::now_ms());
            let _ = self.lib.save();
        }
        self.mirror.due = true;
    }

    /// The "playing" screen. Returns after handling what ends the movie.
    pub fn flash_ui(&mut self, ui: &mut egui::Ui, ctx: &egui::Context, navs: &[Nav]) {
        let t = crate::i18n::tr;
        let mut back = navs.iter().any(|n| matches!(n, Nav::Menu | Nav::Back));
        back |= ui.input(|i| i.key_pressed(egui::Key::Escape));
        if let Some(p) = &mut self.flash {
            back |= p.run.esc_tapped();
            if let (false, Some(code)) = (back, p.run.exited()) {
                back = true;
                let mut why = None;
                match flash::after_end(code, p.run.started.elapsed(), p.spec.way) {
                    Ended::Closed => {}
                    Ended::TryWay(way) => {
                        p.spec.way = way;
                        match Run::start(&p.exe, &p.spec) {
                            Ok(run) => {
                                p.run = run;
                                back = false;
                            }
                            Err(e) => why = Some(crate::i18n::fill("The Flash player could not start {game}: {detail}", &[("game", &p.title), ("detail", &e)])),
                        }
                    }
                    Ended::NeverStarted => why = Some(crate::i18n::fill("The Flash player could not draw {game} on this computer. A newer graphics driver may help.", &[("game", &p.title)])),
                    Ended::Crashed => why = Some(crate::i18n::fill("The Flash player stopped unexpectedly while playing {game}.", &[("game", &p.title)])),
                }
                if let Some(why) = why {
                    self.say(why);
                }
            }
        }
        let title = self.flash.as_ref().map(|p| p.title.clone()).unwrap_or_default();
        ui_kit::paint_backdrop(ui.painter(), ui.max_rect(), VIOLET);
        egui::CentralPanel::default().frame(egui::Frame::new()).show(ui, |ui| {
            let h = ui.available_height();
            ui.add_space(((h - 330.0) * 0.4).max(24.0));
            ui.vertical_centered(|ui| {
                ui.label(RichText::new("Flash").size(13.0).color(TEXT_FAINT));
                neon_text(ui, &title, 44.0, VIOLET);
                ui.add_space(6.0);
                ui.label(RichText::new(t("Playing in the Ruffle window")).size(19.0).color(CREAM));
                ui.add_space(14.0);
                let w = ui.available_width().min(520.0);
                ui.allocate_ui_with_layout(vec2(w, 0.0), egui::Layout::top_down(Align::Min), |ui| {
                    egui::Frame::new().fill(BOOTH).corner_radius(CornerRadius::same(R_CARD)).stroke(Stroke::new(1.0, alpha(LINE, 0.6))).inner_margin(egui::Margin::symmetric(20, 14)).show(ui, |ui| {
                        ui.set_width(w - 40.0);
                        ui.label(RichText::new(t("Press Esc in the game window, press Menu on a controller, or close the window to come back to your library.")).size(14.5).color(TEXT_MUTED));
                        ui.add_space(8.0);
                        ui.label(RichText::new(t("The movie plays offline: it cannot reach the internet.")).size(13.0).color(TEXT_FAINT));
                    });
                });
                ui.add_space(18.0);
                let b = egui::Button::new(RichText::new(t("Back to library")).color(INK).strong().size(16.0)).fill(PINK).corner_radius(CornerRadius::same(R_SMALL)).min_size(vec2(260.0, 42.0));
                if ui.add(b).on_hover_cursor(egui::CursorIcon::PointingHand).clicked() {
                    back = true;
                }
            });
        });
        if back {
            self.finish_flash();
            ctx.request_repaint();
        } else {
            // The player's window and the keyboard do not wake egui: look again soon.
            ctx.request_repaint_after(Duration::from_millis(33));
        }
    }
}
