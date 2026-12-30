// SPDX-License-Identifier: AGPL-3.0-or-later
//! The Settings screen, the same screen as Apple's `SettingsView.swift`: Controls, Library, RetroAchievements, Look and feel, Saving,
//! Friends, Game cards and About, as cards of rows, with the controllers, systems and About pages one step in. What Apple has only
//! for iCloud, touch skins and haptics is not here (docs/PARITY-DESKTOP.md); what a desktop needs instead (interface size, reduce
//! motion) is.
use crate::app::{App, Sheet};
use crate::club::locked_row;
use crate::club_policy::{self as policy, Access};
use crate::licence::ClubFeature;
use crate::pad;
use crate::prefs::Filter;
use crate::theme::*;
use crate::ui_kit::{self, Glyph};
use std::path::Path;
use eframe::egui::{self, pos2, vec2, Align, Align2, Color32, CornerRadius, FontId, Rect, Response, RichText, Sense, Stroke};

#[derive(Clone, Copy, PartialEq, Eq, Default, Debug)]
pub enum Page {
    #[default]
    Main,
    Controllers,
    Systems,
    /// One system's picture (the system is `App::settings_system`).
    System,
    About,
}

/// The interface sizes offered (a zoom on egui's points; 100 % follows the display's own scale).
pub const UI_SCALES: [(f32, &str); 4] = [(1.0, "100 %"), (1.15, "115 %"), (1.3, "130 %"), (1.5, "150 %")];
/// How far the pause menu's and the B hotkey's "go back" jump reaches, as on Apple (10, 30 or 60 seconds).
pub const JUMP_STEPS: [u32; 3] = [10, 30, 60];

pub(crate) fn section(ui: &mut egui::Ui, title: &str, tint: Color32, footer: Option<&str>, add: impl FnOnce(&mut egui::Ui)) {
    ui.add_space(12.0);
    ui.horizontal(|ui| {
        let (r, _) = ui.allocate_exact_size(vec2(10.0, 10.0), Sense::hover());
        ui.painter().circle_filled(r.center(), 4.0, tint);
        ui.label(RichText::new(title.to_uppercase()).size(11.5).strong().color(TEXT_FAINT));
    });
    egui::Frame::new().fill(BOOTH).corner_radius(CornerRadius::same(R_CARD)).stroke(Stroke::new(1.0, alpha(LINE, 0.6))).inner_margin(egui::Margin::symmetric(14, 4)).show(ui, |ui| {
        ui.set_width(ui.available_width());
        add(ui);
    });
    if let Some(f) = footer {
        ui.add_space(2.0);
        ui.label(RichText::new(f).small().color(TEXT_FAINT));
    }
}

/// One row: title (and a line under it), a value and a chevron on the right.
pub(crate) fn row(ui: &mut egui::Ui, title: &str, sub: Option<&str>, value: &str, chevron: bool) -> Response {
    let h = if sub.is_some() { 54.0 } else { 42.0 };
    let (rect, resp) = ui.allocate_exact_size(vec2(ui.available_width(), h), Sense::click());
    resp.widget_info(|| egui::WidgetInfo::labeled(egui::Role::Button, true, title));
    if ui.is_rect_visible(rect) {
        let p = ui.painter();
        if resp.hovered() && chevron {
            p.rect_filled(rect.shrink2(vec2(-6.0, 2.0)), CornerRadius::same(R_SMALL), alpha(BOOTH_HI, 0.7));
        }
        let right = rect.right() - if chevron { 22.0 } else { 0.0 };
        let ty = if sub.is_some() { rect.center().y - 10.0 } else { rect.center().y };
        p.text(pos2(rect.left(), ty), Align2::LEFT_CENTER, title, FontId::proportional(15.0), CREAM);
        if let Some(s) = sub {
            p.text(pos2(rect.left(), rect.center().y + 11.0), Align2::LEFT_CENTER, s, FontId::proportional(12.5), TEXT_MUTED);
        }
        if !value.is_empty() {
            p.text(pos2(right, rect.center().y), Align2::RIGHT_CENTER, value, FontId::proportional(14.0), TEXT_MUTED);
        }
        if chevron {
            ui_kit::paint_glyph(p, pos2(rect.right() - 8.0, rect.center().y), 18.0, Glyph::Chevron, TEXT_FAINT);
        }
        p.line_segment([pos2(rect.left(), rect.bottom() - 0.5), pos2(rect.right(), rect.bottom() - 0.5)], Stroke::new(0.5, alpha(LINE, 0.45)));
    }
    resp.on_hover_cursor(if chevron { egui::CursorIcon::PointingHand } else { egui::CursorIcon::Default })
}

/// The on/off switch.
fn switch(ui: &mut egui::Ui, on: &mut bool, label: &str) -> Response {
    let (rect, mut resp) = ui.allocate_exact_size(vec2(46.0, 26.0), Sense::click());
    resp.widget_info(|| egui::WidgetInfo::selected(egui::Role::Switch, true, *on, label));
    if resp.clicked() {
        *on = !*on;
        resp.mark_changed();
    }
    let t = ui.ctx().animate_bool_responsive(resp.id, *on);
    let p = ui.painter();
    p.rect_filled(rect, CornerRadius::same(13), if *on { alpha(PINK, 0.30 + 0.0 * t) } else { BOOTH_HI });
    p.rect_stroke(rect, CornerRadius::same(13), Stroke::new(1.5, if *on { PINK } else { LINE }), egui::StrokeKind::Inside);
    let x = rect.left() + 13.0 + 20.0 * t;
    p.circle_filled(pos2(x, rect.center().y), 9.0, if *on { PINK } else { TEXT_MUTED });
    resp.on_hover_cursor(egui::CursorIcon::PointingHand)
}

fn toggle_row(ui: &mut egui::Ui, title: &str, on: &mut bool) -> bool {
    let mut changed = false;
    ui.horizontal(|ui| {
        ui.set_min_height(42.0);
        ui.label(RichText::new(title).size(15.0).color(CREAM));
        ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
            changed = switch(ui, on, title).changed();
        });
    });
    changed
}

impl App {
    fn open_page(&mut self, p: Page) {
        self.sheet = Sheet::Settings(p);
        // Leaving a page ends any button capture that was waiting.
        self.pads.capture = false;
        self.menu.remap_bit = None;
    }

    pub fn settings_sheet(&mut self, ctx: &egui::Context) {
        let t = crate::i18n::tr;
        let Sheet::Settings(page) = self.sheet else { return };
        let mut close = false;
        let mut go: Option<Page> = None;
        let screen = ctx.content_rect();
        let width = (screen.width() - 40.0).clamp(300.0, 580.0);
        let height = (screen.height() * 0.84 - 70.0).clamp(220.0, 780.0);
        self.settings_capture(ctx);
        ctx.layer_painter(egui::LayerId::new(egui::Order::Background, egui::Id::NULL.with("settings-scrim"))).rect_filled(screen, 0.0, alpha(Color32::BLACK, 0.5));
        let frame = egui::Frame::window(&ctx.global_style()).corner_radius(CornerRadius::same(24)).inner_margin(egui::Margin::symmetric(20, 14));
        egui::Window::new("settings").title_bar(false).frame(frame).collapsible(false).resizable(false).anchor(Align2::CENTER_CENTER, vec2(0.0, 0.0)).show(ctx, |ui| {
            ui.set_width(width);
            ui.horizontal(|ui| {
                if page != Page::Main && ui_kit::flat_icon(ui, Glyph::Back, t("Back"), 18.0).clicked() {
                    go = Some(if page == Page::System { Page::Systems } else { Page::Main });
                }
                let title = match page {
                    Page::Main => t("Settings"),
                    Page::Controllers => t("Controllers and buttons"),
                    Page::Systems => t("Systems and cores"),
                    Page::System => parlor_import::systems::system(&self.settings_system).map(|s| s.name.as_str()).unwrap_or(t("Systems and cores")),
                    Page::About => t("About Parlor"),
                };
                ui.label(RichText::new(title).size(21.0).strong().color(CREAM));
                ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
                    if ui.add(primary_button(t("Done"))).clicked() {
                        close = true;
                    }
                });
            });
            ui.add_space(4.0);
            egui::ScrollArea::vertical().max_height(height).min_scrolled_height(height).auto_shrink([false, false]).show(ui, |ui| {
                ui.set_width(ui.available_width() - 14.0); // clear of the scroll bar
                match page {
                    Page::Main => self.settings_main(ui, &mut go),
                    Page::Controllers => self.settings_controllers(ui),
                    Page::Systems => {
                        if let Some(id) = settings_systems(ui) {
                            self.settings_system = id;
                            go = Some(Page::System);
                        }
                    }
                    Page::System => self.settings_system_page(ui, ctx),
                    Page::About => settings_about(ui),
                }
                ui.add_space(8.0);
            });
        });
        if let Some(p) = go {
            self.open_page(p);
        }
        if close {
            self.pads.capture = false;
            self.menu.remap_bit = None;
            self.sheet = Sheet::None;
        }
    }

    /// A test card drawn with the filter the game uses (the same code path as the game window).
    fn picture_preview(&mut self, ui: &mut egui::Ui, ctx: egui::Context, system: Option<&str>, filter: Filter) {
        let (w, h): (usize, usize) = match system {
            Some("gb") | Some("gbc") => (160, 144),
            Some("gba") => (240, 160),
            Some("lynx") => (160, 102),
            _ => (256, 224),
        };
        let key = format!("{w}x{h}-{}", filter == Filter::Crt);
        if self.card_tex.as_ref().map(|(k, _)| k != &key).unwrap_or(true) {
            let img = egui::ColorImage::from_rgba_unmultiplied([w, h], &crate::picture::test_card(w, h));
            let opt = if filter == Filter::Crt { egui::TextureOptions::LINEAR } else { egui::TextureOptions::NEAREST };
            self.card_tex = Some((key, ctx.load_texture("picture-card", img, opt)));
        }
        let Some((_, tex)) = &self.card_tex else { return };
        let width = ui.available_width().min(420.0);
        let (rect, resp) = ui.allocate_exact_size(vec2(width, width * h as f32 / w as f32), Sense::hover());
        resp.widget_info(|| egui::WidgetInfo::labeled(egui::Role::Image, true, crate::i18n::tr("Picture preview")));
        ui.painter().rect_filled(rect.expand(3.0), CornerRadius::same(R_SMALL), BOOTH_HI);
        crate::picture::paint(ui.painter(), &self.shader, rect, tex.id(), [w as f32, h as f32], filter);
        ui.add_space(6.0);
    }

    /// Settings > Sync across platforms (Apple's `MirrorSettingsSection`). Returns whether a preference changed.
    fn settings_mirror(&mut self, ui: &mut egui::Ui) -> bool {
        let t = crate::i18n::tr;
        let mut changed = false;
        let mut forget = false;
        let mut now = false;
        let mut set_pass: Option<String> = None;
        let busy = self.mirror.job.is_some();
        let report = self.mirror.report.clone();
        let enc = report.as_ref().map(|r| r.encrypted).unwrap_or_else(|| crate::mirror_sync::load_passphrase().is_some());
        section(ui, t("Across platforms"), VIOLET, Some(t("Mirrors your saves, save states and library list into a folder you choose, for example one in Enter Space storage, so Parlor on Android, Windows, Linux or Apple devices can pick them up. Parlor never uploads anything to us. Game files are not mirrored. The folder is on third-party storage, so set a passphrase: everything but a small header is encrypted on this computer first. If you lose the passphrase the mirror cannot be read; your games and local saves are unaffected.")), |ui| {
            changed |= toggle_row(ui, t("Sync across platforms"), &mut self.prefs.mirror.enabled);
            if self.prefs.mirror.enabled {
                let status = if busy {
                    t("Mirroring\u{2026}").to_string()
                } else if self.prefs.mirror.folder.is_empty() {
                    t("Choose a folder to start.").to_string()
                } else if let Some(e) = report.as_ref().and_then(|r| r.error.clone()) {
                    crate::i18n::fill("Mirroring hit a problem: {why}", &[("why", &e)])
                } else if self.mirror.last.is_some() {
                    t("Up to date").to_string()
                } else {
                    t("Ready").to_string()
                };
                row(ui, t("Status"), None, &status, false);
                let folder_name = Path::new(&self.prefs.mirror.folder).file_name().map(|n| n.to_string_lossy().into_owned()).filter(|n| !n.is_empty()).unwrap_or_else(|| t("None chosen").to_string());
                if row(ui, t("Folder"), Some(&self.prefs.mirror.folder).filter(|f| !f.is_empty()).map(|s| s.as_str()), &folder_name, true).clicked() {
                    if let Some(f) = rfd::FileDialog::new().set_title(t("Choose the sync folder")).pick_folder() {
                        self.prefs.mirror.folder = f.to_string_lossy().into_owned();
                        self.mirror.due = true;
                        changed = true;
                    }
                }
                ui.horizontal(|ui| {
                    ui.set_min_height(42.0);
                    ui.add(egui::TextEdit::singleline(&mut self.mirror.passphrase_input).password(true).hint_text(t("Passphrase")).desired_width(ui.available_width() - 90.0));
                    if ui.add_enabled(!self.mirror.passphrase_input.is_empty(), egui::Button::new(t("Save"))).clicked() {
                        set_pass = Some(std::mem::take(&mut self.mirror.passphrase_input));
                    }
                });
                ui.label(RichText::new(if enc { t("Encrypted with a passphrase kept in this computer's credential store.") } else { t("No passphrase set: this folder would be readable by anyone with access to the storage.") }).small().color(if enc { TEXT_MUTED } else { PINK }));
                changed |= toggle_row(ui, t("Battery saves"), &mut self.prefs.mirror.sram);
                changed |= toggle_row(ui, t("Save states (3 slots + auto)"), &mut self.prefs.mirror.states);
                changed |= toggle_row(ui, t("Library list (titles only)"), &mut self.prefs.mirror.library);
                ui.horizontal(|ui| {
                    if ui.add_enabled(!busy && !self.prefs.mirror.folder.is_empty(), egui::Button::new(t("Mirror now"))).clicked() {
                        now = true;
                    }
                });
                if let Some(r) = &report {
                    row(ui, t("Items in folder"), None, &r.items.to_string(), false);
                    if r.known_elsewhere > 0 {
                        row(ui, t("Games known from other platforms"), None, &r.known_elsewhere.to_string(), false);
                    }
                    for (name, platform, _) in &r.devices {
                        row(ui, if name.is_empty() { platform } else { name }, None, platform, false);
                    }
                }
                if ui.add(egui::Button::new(RichText::new(t("Stop using this folder")).color(RED))).clicked() {
                    forget = true;
                }
                ui.add_space(6.0);
            }
        });
        if let Some(p) = set_pass {
            let _ = crate::mirror_sync::save_passphrase(&p);
            self.mirror.report = None;
            self.mirror.due = true;
        }
        if forget {
            self.mirror_forget();
        }
        if changed {
            self.mirror.due = true;
        }
        if now {
            self.mirror_now();
        }
        changed
    }

    /// One system's picture: preview, filter and reset (Apple's `SystemPictureView`).
    fn settings_system_page(&mut self, ui: &mut egui::Ui, ctx: &egui::Context) {
        let t = crate::i18n::tr;
        let id = self.settings_system.clone();
        let Some(sys) = parlor_import::systems::system(&id) else { return };
        let filter = self.filter_for(&id);
        let access = self.club_access();
        let core = parlor_import::systems::core(&sys.default_core).map(|c| c.name.clone()).unwrap_or_else(|| t("No core in this build").to_string());
        if access == Access::Absent {
            section(ui, t("Core"), VIOLET, None, |ui| {
                row(ui, t("Core"), Some(sys.summary.as_str()), &core, false);
            });
            return;
        }
        self.picture_preview(ui, ctx.clone(), Some(&id), filter);
        let mut save = false;
        let mut locked = false;
        section(ui, t("Picture"), VIOLET, Some(crate::i18n::tr("A test card drawn with the same filter the game uses. Changes apply to every game of this system.")), |ui| {
            if access == Access::Locked {
                locked = locked_row(ui, t("CRT and LCD looks"));
                row(ui, t("Core"), Some(sys.summary.as_str()), &core, false);
                return;
            }
            ui.horizontal(|ui| {
                ui.set_min_height(42.0);
                ui.label(RichText::new(t("Picture")).size(15.0).color(CREAM));
                ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
                    let mut cur = filter;
                    egui::ComboBox::from_id_salt("sys-filter").selected_text(cur.label()).show_ui(ui, |ui| {
                        for f in Filter::ALL {
                            ui.selectable_value(&mut cur, f, f.label());
                        }
                    });
                    if cur != filter {
                        self.prefs.system_filter.insert(id.clone(), cur);
                        save = true;
                    }
                });
            });
            row(ui, t("Core"), Some(sys.summary.as_str()), &core, false);
        });
        if locked {
            self.club_gate(ClubFeature::Customization);
        }
        if access != Access::Open {
            return;
        }
        section(ui, t("Reset"), RED, None, |ui| {
            if row(ui, t("Reset to defaults"), None, "", true).clicked() && self.prefs.system_filter.remove(&id).is_some() {
                save = true;
            }
        });
        if save {
            self.save_prefs();
        }
    }

    fn settings_main(&mut self, ui: &mut egui::Ui, go: &mut Option<Page>) {
        let t = crate::i18n::tr;
        let mut save = false;
        let access = self.club_access();
        let mut locked: Option<ClubFeature> = None;
        section(ui, t("Controls"), CYAN, None, |ui| {
            if row(ui, t("Controllers and buttons"), Some(t("Players, remapping, hotkeys")), "", true).clicked() {
                *go = Some(Page::Controllers);
            }
        });
        section(ui, t("Library"), PINK, None, |ui| {
            row(ui, t("Games"), None, &self.lib.games.len().to_string(), false);
            if row(ui, t("Systems and cores"), Some(if access == Access::Absent { t("What Parlor can play") } else { t("What Parlor can play, CRT and LCD looks") }), "", true).clicked() {
                *go = Some(Page::Systems);
            }
            if self.catalog.is_some() && row(ui, t("Starter games"), Some(t("Free games from their authors")), "", true).clicked() {
                self.open_starter();
            }
            ui.add_space(4.0);
            ui.label(RichText::new(t("Library folder")).size(12.5).color(TEXT_MUTED));
            ui.label(RichText::new(self.paths.root.display().to_string()).monospace().size(12.0).color(TEXT_FAINT));
            ui.add_space(6.0);
        });
        let romm_state = if self.prefs.romm_address.is_empty() { t("Not connected").to_string() } else { self.prefs.romm_user.clone() };
        section(ui, t("RomM server"), SKY, None, |ui| {
            if row(ui, t("RomM server"), Some(t("Browse and download games from a server you run.")), &romm_state, true).clicked() {
                self.open_romm();
            }
        });
        let ra = match &self.ra.login {
            crate::achievements::Login::SignedIn(n) => n.clone(),
            _ => t("Signed out").to_string(),
        };
        section(ui, t("RetroAchievements"), VIOLET, None, |ui| {
            if row(ui, t("RetroAchievements"), Some(t("Earn achievements in supported games")), &ra, true).clicked() {
                self.sheet = Sheet::Account;
            }
        });
        let picture_note = (access != Access::Absent).then(|| t("Picture changes apply right away, in the game and in the library."));
        section(ui, t("Look and feel"), MINT, picture_note, |ui| {
            if access == Access::Open {
                ui.horizontal(|ui| {
                    ui.set_min_height(42.0);
                    ui.label(RichText::new(t("Picture")).size(15.0).color(CREAM));
                    ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
                        egui::ComboBox::from_id_salt("set-filter").selected_text(self.prefs.filter.label()).show_ui(ui, |ui| {
                            for f in Filter::ALL {
                                if ui.selectable_value(&mut self.prefs.filter, f, f.label()).changed() {
                                    save = true;
                                }
                            }
                        });
                    });
                });
                let (default_filter, pctx) = (self.prefs.filter, ui.ctx().clone());
                self.picture_preview(ui, pctx, None, default_filter);
                save |= toggle_row(ui, t("Whole-number scaling"), &mut self.prefs.integer_scale);
            } else if access == Access::Locked {
                let pctx = ui.ctx().clone();
                self.picture_preview(ui, pctx, None, Filter::Sharp);
                if locked_row(ui, t("CRT and LCD looks")) {
                    locked = Some(ClubFeature::Customization);
                }
                if locked_row(ui, t("Whole-number scaling")) {
                    locked = Some(ClubFeature::PictureControls);
                }
            }
            ui.horizontal(|ui| {
                ui.set_min_height(42.0);
                ui.label(RichText::new(t("Interface size")).size(15.0).color(CREAM));
                ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
                    let cur = UI_SCALES.iter().find(|(s, _)| (*s - self.prefs.ui_scale).abs() < 0.01).map(|(_, l)| *l).unwrap_or("100 %");
                    egui::ComboBox::from_id_salt("set-scale").selected_text(cur).show_ui(ui, |ui| {
                        for (s, l) in UI_SCALES {
                            if ui.selectable_value(&mut self.prefs.ui_scale, s, l).changed() {
                                save = true;
                            }
                        }
                    });
                });
            });
            save |= toggle_row(ui, t("Reduce motion"), &mut self.prefs.reduce_motion);
        });
        section(ui, t("Saving"), MINT, Some(t("On: Parlor saves your exact place every 30 seconds, when you pause or leave a game, and puts you back there next time.")), |ui| {
            save |= toggle_row(ui, t("Resume where I left off"), &mut self.prefs.resume);
            ui.horizontal(|ui| {
                ui.set_min_height(42.0);
                ui.label(RichText::new(t("Back button goes back")).size(15.0).color(CREAM));
                ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
                    egui::ComboBox::from_id_salt("set-jump").selected_text(crate::i18n::fill("{n} seconds", &[("n", &self.jump_secs().to_string())])).show_ui(ui, |ui| {
                        for n in JUMP_STEPS.into_iter().filter(|n| policy::jump_secs(*n, access == Access::Open) == *n) {
                            if ui.selectable_value(&mut self.prefs.jump_secs, n, crate::i18n::fill("{n} seconds", &[("n", &n.to_string())])).changed() {
                                save = true;
                            }
                        }
                    });
                });
            });
            if access == Access::Locked && locked_row(ui, t("Long rewind and 60 second jump")) {
                locked = Some(ClubFeature::LongRewind);
            }
        });
        if let Some(f) = locked {
            self.club_gate(f);
        }
        save |= self.settings_mirror(ui);
        section(ui, t("Friends"), VIOLET, Some(t("Adds \u{201c}A friend in a web browser\u{201d} to a game's menu. Your friend opens a link on any phone or computer, no install and no account; this computer streams the picture.")), |ui| {
            save |= toggle_row(ui, t("Friends can play in a web browser"), &mut self.prefs.remote_seat);
        });
        section(ui, t("Game cards"), PINK, Some(t("Last frame needs Resume where I left off. The frame stays on this computer and falls back to artwork when a game has no saved state.")), |ui| {
            ui.horizontal(|ui| {
                ui.set_min_height(42.0);
                ui.label(RichText::new(t("Cover shows")).size(15.0).color(CREAM));
                ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
                    let cur = if self.prefs.cover_last_frame { t("Last frame") } else { t("Artwork") };
                    egui::ComboBox::from_id_salt("set-cover").selected_text(cur).show_ui(ui, |ui| {
                        if ui.selectable_value(&mut self.prefs.cover_last_frame, false, t("Artwork")).changed() | ui.selectable_value(&mut self.prefs.cover_last_frame, true, t("Last frame")).changed() {
                            save = true;
                            self.covers.clear();
                        }
                    });
                });
            });
            if row(ui, t("Clear saved last frames"), None, "", false).clicked() {
                let ids: Vec<String> = self.lib.games.iter().map(|g| g.id.clone()).collect();
                for id in ids {
                    let _ = std::fs::remove_file(self.paths.last_frame(&id));
                }
                self.covers.clear();
                self.say(t("Last frames cleared."));
            }
        });
        self.settings_club(ui);
        section(ui, t("About"), VIOLET, None, |ui| {
            if row(ui, t("About Parlor"), Some(t("Free and open source. No games, no accounts, no ads.")), "", true).clicked() {
                *go = Some(Page::About);
            }
        });
        if save {
            self.apply_prefs(ui.ctx());
            self.save_prefs();
        }
    }

    /// Applies the prefs the whole window shows (interface size, reduced motion). Runs at start and whenever one changes.
    pub fn apply_prefs(&mut self, ctx: &egui::Context) {
        ctx.set_zoom_factor(self.prefs.ui_scale.clamp(0.75, 2.0));
        let reduce = self.prefs.reduce_motion;
        ctx.all_styles_mut(|s| s.animation_time = if reduce { 0.0 } else { 1.0 / 12.0 });
    }

    /// While a button is being captured on the controllers page, the next press becomes the binding (Esc cancels).
    fn settings_capture(&mut self, ctx: &egui::Context) {
        if self.menu.remap_bit.is_none() {
            return;
        }
        if ctx.input(|i| i.key_pressed(egui::Key::Escape)) {
            self.pads.capture = false;
            self.menu.remap_bit = None;
            return;
        }
        if let (Some(bit), Some((name, phys))) = (self.menu.remap_bit, self.pads.captured.take()) {
            let prof = self.pads.profiles.entry(name).or_default();
            prof.retain(|_, v| *v != bit);
            prof.insert(phys.into(), bit);
            self.menu.remap_bit = None;
            self.save_prefs();
            self.say(crate::i18n::fill("{button} is now {key}", &[("button", crate::player::bit_name(bit)), ("key", pad::physical_label(phys))]));
        }
    }

    fn settings_controllers(&mut self, ui: &mut egui::Ui) {
        let t = crate::i18n::tr;
        let access = self.club_access();
        let roster = self.pads.roster();
        let mut reset = false;
        let mut capture: Option<u16> = None;
        section(ui, t("Players"), CYAN, Some(t("The first controller to connect is player 1, and keeps its place until it is unplugged.")), |ui| {
            if roster.is_empty() {
                row(ui, t("No controller connected"), Some(t("Plug one in, or play with the keyboard.")), "", false);
            }
            for (port, name) in &roster {
                row(ui, &crate::i18n::fill("Player {n}", &[("n", &(port + 1).to_string())]), None, name, false);
            }
        });
        if let Some((_, name)) = roster.first() {
            let name = name.clone();
            section(ui, t("Button layout"), PINK, Some(t("Pick a button, then press the one you want on the controller. Esc cancels.")), |ui| {
                for (label, bit) in pad::REMAPPABLE {
                    let cur = pad::PHYSICAL.iter().find(|(_, b)| self.pads.bit_for(&name, *b) == Some(bit)).map(|(n, _)| pad::physical_label(n).to_string()).unwrap_or_else(|| t("unassigned").to_string());
                    let shown = if self.menu.remap_bit == Some(bit) { t("press a button\u{2026}").to_string() } else { cur };
                    if row(ui, label, None, &shown, true).clicked() {
                        capture = Some(bit);
                    }
                }
                if row(ui, t("Reset button layout"), None, "", false).clicked() {
                    reset = true;
                }
            });
        }
        section(ui, t("Keyboard"), VIOLET, None, |ui| {
            for (who, keys) in [
                (t("Player 1"), "Arrows  Z X A S  Q W  E R  Enter  Shift"),
                (t("Player 2"), "I J K L  M N , .  U O  Y P"),
                (t("Player 3"), "T D G H  V C ; 1  2 3"),
                (t("Player 4"), "8 5 4 6  9 7 0 -  ` ="),
            ] {
                row(ui, who, None, keys, false);
            }
        });
        section(ui, t("Hotkeys"), MINT, None, |ui| {
            let capture = [(t("Screenshot"), "F12"), (t("Record a clip"), "F9")]; // club: named only where the club is on sale
            for (what, key) in [
                (t("Pause menu"), "Esc"),
                (t("Save state"), "F5"),
                (t("Load state"), "F7"),
                (t("Next state slot"), "F6"),
                (t("Previous state slot"), "F4"),
                (t("Fast forward (hold)"), "Tab"),
                (t("Fast forward (toggle)"), "F"),
                (t("Rewind (hold)"), "Backspace"),
                (t("Go back in time"), "B"),
                (t("Full screen"), "F11"),
            ]
            .into_iter()
            .chain(capture.into_iter().filter(|_| access != Access::Absent))
            {
                row(ui, what, None, key, false);
            }
        });
        if let Some(bit) = capture {
            if self.pads.connected() == 0 {
                self.say(crate::i18n::tr("Connect a controller to change its layout."));
            } else {
                self.menu.remap_bit = Some(bit);
                self.pads.capture = true;
            }
        }
        if reset {
            if let Some((_, name)) = roster.first() {
                self.pads.profiles.remove(name);
                self.save_prefs();
                self.say(t("Button layout reset."));
            }
        }
    }
}

/// Ruffle's licence texts, the same files the Apple app shows (docs/FLASH.md section 13, THIRD_PARTY_NOTICES.md).
const RUFFLE_MIT: &str = include_str!("../../../Apple/Parlor/Resources/Flash/ruffle/LICENSE_MIT");
const RUFFLE_APACHE: &str = include_str!("../../../Apple/Parlor/Resources/Flash/ruffle/LICENSE_APACHE");

fn settings_systems(ui: &mut egui::Ui) -> Option<String> {
    let mut open = None;
    let t = crate::i18n::tr;
    section(ui, t("Systems"), CYAN, Some(t("Each core is a separate open source emulator with its own license. Parlor ships no games or BIOS files.")), |ui| {
        for s in parlor_import::systems::systems() {
            let core = parlor_import::systems::core(&s.default_core);
            // Flash is played by the Ruffle player that ships beside the program, not by a core file.
            let have = if core.map(|c| c.is_external()).unwrap_or(false) { crate::flash::locate().is_some() } else { crate::app::core_file(&s.default_core).is_some() };
            let width = ui.available_width();
            let sum = ui.painter().layout(s.summary.clone(), FontId::proportional(12.5), TEXT_MUTED, width - 110.0);
            let sh = sum.size().y;
            let (rect, resp) = ui.allocate_exact_size(vec2(width, 30.0 + sh + 8.0 + 14.0 + 10.0), Sense::click());
            resp.widget_info(|| egui::WidgetInfo::labeled(egui::Role::Button, true, s.name.as_str()));
            if resp.hovered() {
                ui.painter().rect_filled(rect.shrink2(vec2(-6.0, 2.0)), CornerRadius::same(R_SMALL), alpha(BOOTH_HI, 0.6));
            }
            if resp.on_hover_cursor(egui::CursorIcon::PointingHand).clicked() {
                open = Some(s.id.clone());
            }
            let p = ui.painter();
            p.circle_filled(pos2(rect.left() + 5.0, rect.top() + 17.0), 4.5, hex(&s.accent));
            p.text(pos2(rect.left() + 18.0, rect.top() + 17.0), Align2::LEFT_CENTER, &s.name, FontId::proportional(15.0), CREAM);
            p.galley(pos2(rect.left() + 18.0, rect.top() + 30.0), sum, TEXT_MUTED);
            let core_line = core.map(|c| crate::i18n::fill("Core: {name}", &[("name", &c.name)])).unwrap_or_else(|| t("No core in this build").to_string());
            p.text(pos2(rect.left() + 18.0, rect.top() + 30.0 + sh + 8.0), Align2::LEFT_CENTER, core_line, FontId::proportional(12.0), TEXT_FAINT);
            let (label, col) = if have { (t("READY"), MINT) } else { (t("SOON"), TEXT_FAINT) };
            let badge = Rect::from_center_size(pos2(rect.right() - 36.0, rect.top() + 17.0), vec2(64.0, 22.0));
            p.rect_stroke(badge, CornerRadius::same(11), Stroke::new(1.0, col), egui::StrokeKind::Inside);
            p.text(badge.center(), Align2::CENTER_CENTER, label, FontId::proportional(11.0), col);
        }
    });
    section(ui, t("Cores"), PINK, None, |ui| {
        for c in &parlor_import::systems::registry().cores {
            if c.runtime.is_some() {
                continue;
            }
            let plays = c.systems.iter().filter_map(|id| parlor_import::systems::system(id).map(|s| s.short_name.clone())).collect::<Vec<_>>().join(", ");
            let resume = if c.auto_resume { t("Resumes where you left off") } else { t("Battery saves") };
            let line = format!("{} \u{b7} {} \u{b7} {}", c.license, plays, resume);
            row(ui, &c.name, Some(line.as_str()), "", false);
        }
    });
    open
}

/// The signing-vote link from `data/signing-vote.json`, baked in at build time. Only the Windows app shows it (the
/// signature matters there), and only when the owner has filled the URL in. `PARLOR_SIGNING_VOTE_PREVIEW=1` forces the row
/// with a placeholder link so CI can photograph it on any platform. The app never fetches the page itself.
fn signing_vote_url() -> Option<String> {
    if std::env::var_os("PARLOR_SIGNING_VOTE_PREVIEW").is_some() {
        return Some("https://github.com/blaineam/Parlor/issues".into());
    }
    if !cfg!(windows) {
        return None;
    }
    vote_url_from(include_str!("../../../data/signing-vote.json"))
}

fn vote_url_from(json: &str) -> Option<String> {
    let v: serde_json::Value = serde_json::from_str(json).ok()?;
    let u = v.get("url")?.as_str()?.trim();
    u.starts_with("https://github.com/").then(|| u.to_string())
}

fn settings_about(ui: &mut egui::Ui) {
    let t = crate::i18n::tr;
    ui.add_space(6.0);
    ui.vertical_centered(|ui| {
        neon_text(ui, "Parlor", 64.0, PINK);
        ui.label(RichText::new(crate::i18n::fill("Version {v}", &[("v", env!("CARGO_PKG_VERSION"))])).small().color(TEXT_FAINT));
    });
    section(ui, t("About"), VIOLET, None, |ui| {
        ui.add_space(6.0);
        ui.label(RichText::new(t("Parlor is free and open source (AGPL-3.0-or-later). It includes no games. Emulator cores keep their own licenses.")).size(14.5).color(CREAM));
        ui.add_space(8.0);
        ui.label(RichText::new(t("Game identification uses libretro-database (CC BY-SA 4.0). Cover art comes from libretro-thumbnails only when you ask. All trademarks belong to their owners; Parlor is not affiliated with or endorsed by any of them.")).size(13.0).color(TEXT_MUTED));
        ui.add_space(8.0);
    });
    section(ui, t("Flash games"), VIOLET, None, |ui| {
        ui.add_space(4.0);
        ui.label(RichText::new(t("Flash games play with Ruffle, an open source Flash player (MIT or Apache-2.0). It runs offline in its own window. Parlor includes no Flash games.")).size(13.5).color(CREAM));
        ui.add_space(6.0);
        if let Some(p) = crate::flash::pin() {
            ui.label(RichText::new(format!("Ruffle {}", p.version)).small().color(TEXT_FAINT));
        }
        egui::CollapsingHeader::new(RichText::new(t("Ruffle licence (MIT)")).size(13.0).color(TEXT_MUTED)).id_salt("ruffle-mit").show(ui, |ui| {
            ui.label(RichText::new(RUFFLE_MIT).small().color(TEXT_FAINT));
        });
        egui::CollapsingHeader::new(RichText::new(t("Ruffle licence (Apache-2.0)")).size(13.0).color(TEXT_MUTED)).id_salt("ruffle-apache").show(ui, |ui| {
            ui.label(RichText::new(RUFFLE_APACHE).small().color(TEXT_FAINT));
        });
    });
    if let Some(url) = signing_vote_url() {
        section(ui, t("Signed builds"), MINT, None, |ui| {
            ui.add_space(4.0);
            ui.label(RichText::new(t("Windows warns about apps without a paid signature. Parlor is free; signing is optional and costs about $10 a month, so it only happens if enough people want it.")).size(13.0).color(TEXT_MUTED));
            if row(ui, t("Signed Windows builds"), Some(t("Opens in your web browser")), t("Cast your vote"), true).clicked() {
                crate::link::open_in_browser(&url);
            }
        });
    }
    section(ui, t("Free and open source"), MINT, None, |ui| {
        if row(ui, t("Source code"), Some(t("Opens in your web browser")), "github.com/blaineam/Parlor", true).clicked() {
            crate::link::open_in_browser("https://github.com/blaineam/Parlor");
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn the_defaults_are_among_the_choices_offered() {
        let d = crate::prefs::Prefs::default();
        assert!(UI_SCALES.iter().any(|(s, _)| (*s - d.ui_scale).abs() < 0.001));
        assert!(JUMP_STEPS.contains(&d.jump_secs));
    }
    #[test]
    fn the_ruffle_licences_are_in_the_credits() {
        assert!(RUFFLE_MIT.contains("Permission is hereby granted") && RUFFLE_MIT.contains("Ruffle"));
        assert!(RUFFLE_APACHE.contains("Apache License") && RUFFLE_APACHE.contains("Version 2.0"));
    }
    #[test]
    fn the_signing_vote_file_parses_and_an_empty_url_hides_the_row() {
        assert_eq!(vote_url_from(include_str!("../../../data/signing-vote.json")).is_some(), !include_str!("../../../data/signing-vote.json").contains("\"url\": \"\""));
        assert_eq!(vote_url_from(r#"{"url":""}"#), None);
        assert_eq!(vote_url_from(r#"{"url":"http://evil.example/x"}"#), None);
        assert_eq!(vote_url_from(r#"{"url":"https://github.com/blaineam/Parlor/issues/1"}"#).as_deref(), Some("https://github.com/blaineam/Parlor/issues/1"));
    }
    #[test]
    fn jump_steps_are_the_ones_apple_offers() {
        assert_eq!(JUMP_STEPS, [10, 30, 60]);
    }
}
