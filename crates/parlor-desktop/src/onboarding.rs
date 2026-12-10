// SPDX-License-Identifier: AGPL-3.0-or-later
//! First launch: the wordmark and three lines on what Parlor is, then "Open the doors" (Apple's `OnboardingView`). The library that
//! follows offers the opt-in starter pack once. Nothing here asks for an account or sends anything anywhere.
use crate::app::App;
use crate::theme::*;
use crate::ui_kit;
use eframe::egui::{self, vec2, Align, CornerRadius, RichText, Stroke};

impl App {
    /// Shows the first-launch screen when this is a fresh install with an empty library.
    pub fn needs_onboarding(&self) -> bool {
        !self.prefs.onboarded && self.lib.games.is_empty()
    }

    pub fn onboarding_ui(&mut self, ui: &mut egui::Ui, ctx: &egui::Context) {
        let t = crate::i18n::tr;
        ui_kit::paint_backdrop(ui.painter(), ui.max_rect(), PINK);
        let lit = if self.prefs.reduce_motion { 1.0 } else { ctx.animate_bool_with_time(ui.scope_id().with("onboarding-lit"), true, 0.6) };
        let mut open = false;
        egui::CentralPanel::default().frame(egui::Frame::new()).show(ui, |ui| {
            ui.set_opacity(0.2 + 0.8 * lit);
            egui::ScrollArea::vertical().auto_shrink([false, false]).show(ui, |ui| {
                let h = ui.available_height();
                ui.add_space(((h - 560.0) * 0.4).max(24.0));
                ui.vertical_centered(|ui| {
                    neon_text(ui, "Parlor", 96.0, PINK);
                    ui.label(RichText::new(t("Pull up a chair. Play with friends.")).size(20.0).color(TEXT_MUTED));
                    ui.add_space(22.0);
                    let w = ui.available_width().min(520.0);
                    ui.allocate_ui_with_layout(vec2(w, 0.0), egui::Layout::top_down(Align::Min), |ui| {
                        egui::Frame::new().fill(BOOTH).corner_radius(CornerRadius::same(R_CARD)).stroke(Stroke::new(1.0, alpha(LINE, 0.6))).inner_margin(egui::Margin::symmetric(20, 16)).show(ui, |ui| {
                            ui.set_width(w - 40.0);
                            for (i, (head, body)) in [
                                (t("Your own arcade"), t("Your games sit on shelves, in a cover grid or on a wall of cabinets, as you like. Add what you own; Parlor never includes or downloads games.")),
                                (t("Room for friends"), t("Open a booth, share a link or QR code, and play together over the internet.")),
                                (t("Made for every screen"), t("Plug in a controller or use the keyboard. Resize the window, go full screen, play on any display.")),
                            ]
                            .into_iter()
                            .enumerate()
                            {
                                if i > 0 {
                                    ui.add_space(14.0);
                                }
                                ui.label(RichText::new(head).size(17.0).strong().color(CREAM));
                                ui.label(RichText::new(body).size(14.5).color(TEXT_MUTED));
                            }
                        });
                    });
                    ui.add_space(22.0);
                    let b = egui::Button::new(RichText::new(t("Open the doors")).color(INK).strong().size(17.0)).fill(PINK).corner_radius(CornerRadius::same(R_SMALL)).min_size(vec2(300.0, 46.0));
                    if ui.add(b).on_hover_cursor(egui::CursorIcon::PointingHand).clicked() || ui.input(|i| i.key_pressed(egui::Key::Enter)) {
                        open = true;
                    }
                    ui.add_space(8.0);
                    ui.label(RichText::new(t("Free and open source. No account, no ads, no tracking.")).small().color(TEXT_FAINT));
                });
            });
        });
        if open {
            self.finish_onboarding();
        }
    }

    pub fn finish_onboarding(&mut self) {
        self.onboarding = false;
        self.prefs.onboarded = true;
        self.save_prefs();
        // The library offers the starter games once, the way Apple's does after "Open the doors".
        if self.lib.games.is_empty() && !self.prefs.first_run_done && self.catalog.is_some() {
            self.open_starter();
        }
    }
}
