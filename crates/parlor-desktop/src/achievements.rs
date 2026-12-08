// SPDX-License-Identifier: AGPL-3.0-or-later
//! RetroAchievements in the app: sign-in and the account sheet, unlock toasts with badges, the game's achievement list and the
//! hardcore rules. The engine side is `ra.rs`. Without an account nothing here does anything and no request is made.
use crate::app::{App, Sheet};
use crate::i18n::{fill, tr};
use crate::ra::{self, Event};
use crate::theme::*;
use eframe::egui::{self, vec2, Align2, CornerRadius, RichText, Stroke};
use std::collections::HashMap;
use std::time::{Duration, Instant};

#[derive(Clone, PartialEq, Debug)]
pub enum Login {
    SignedOut,
    SigningIn,
    SignedIn(String),
    Failed(String),
}

pub struct Toast {
    pub title: String,
    pub text: String,
    pub badge: String,
    pub at: Instant,
}

pub struct RaState {
    pub login: Login,
    /// The username being signed in (the event only carries the display name).
    pub pending_user: String,
    pub toasts: Vec<Toast>,
    pub badges: HashMap<String, Option<egui::TextureHandle>>,
    pub badge_rx: Option<std::sync::mpsc::Receiver<(String, Option<egui::ColorImage>)>>,
    pub badge_tx: std::sync::mpsc::Sender<(String, Option<egui::ColorImage>)>,
    pub form_user: String,
    pub form_password: String,
}

impl RaState {
    pub fn new() -> RaState {
        let (tx, rx) = std::sync::mpsc::channel();
        RaState { login: Login::SignedOut, pending_user: String::new(), toasts: vec![], badges: HashMap::new(), badge_rx: Some(rx), badge_tx: tx, form_user: String::new(), form_password: String::new() }
    }
}

impl App {
    /// Creates the client and signs in with the saved token, if there is an account.
    pub fn ra_startup(&mut self) {
        let h = ra::ensure(env!("CARGO_PKG_VERSION"));
        h.set_hardcore(self.prefs.ra_hardcore);
        if self.prefs.ra_enabled && !self.prefs.ra_user.is_empty() {
            if let Some(token) = ra::load_token(&self.prefs.ra_user) {
                self.ra.login = Login::SigningIn;
                self.ra.pending_user = self.prefs.ra_user.clone();
                h.login_token(&self.prefs.ra_user, &token);
            }
        }
    }

    /// Signed in, or about to be: games started now get a session.
    pub fn ra_wanted(&self) -> bool {
        self.prefs.ra_enabled && matches!(self.ra.login, Login::SignedIn(_) | Login::SigningIn)
    }

    /// Hardcore will apply to the game about to start (the load is asynchronous), so resume and cheats are skipped up front.
    pub fn ra_hardcore_likely(&self) -> bool {
        self.ra_wanted() && self.prefs.ra_hardcore
    }

    pub fn ra_hardcore_active(&self) -> bool {
        ra::client().map(|h| h.hardcore_active()).unwrap_or(false)
    }

    pub fn ra_sign_in(&mut self) {
        let (u, p) = (self.ra.form_user.trim().to_string(), std::mem::take(&mut self.ra.form_password));
        if u.is_empty() || p.is_empty() {
            return;
        }
        if let Some(h) = ra::client() {
            self.ra.login = Login::SigningIn;
            self.ra.pending_user = u.clone();
            h.login_password(&u, &p);
        }
    }

    pub fn ra_sign_out(&mut self) {
        if let Some(h) = ra::client() {
            h.unload_game();
            h.logout();
        }
        ra::delete_token(&self.prefs.ra_user);
        self.prefs.ra_user.clear();
        self.ra.login = Login::SignedOut;
        self.save_prefs();
    }

    /// Drains rcheevos' events once a frame.
    pub fn ra_poll(&mut self, ctx: &egui::Context) {
        let Some(h) = ra::client() else { return };
        for ev in h.poll() {
            match ev {
                Event::Login { ok: true, name, token, .. } => {
                    let user = self.ra.pending_user.clone();
                    if !token.is_empty() {
                        match ra::save_token(&user, &token) {
                            Ok(()) => {}
                            Err(_) => self.say(tr("The sign-in could not be saved to the system's credential store.")),
                        }
                    }
                    self.prefs.ra_user = user;
                    self.ra.login = Login::SignedIn(name);
                    self.save_prefs();
                }
                Event::Login { ok: false, error, .. } => {
                    self.ra.login = Login::Failed(error);
                }
                Event::Game { ok: true, title, .. } => {
                    if let Some(s) = h.summary() {
                        let mode = if h.hardcore() { tr("Hardcore") } else { tr("Softcore") };
                        let text = fill("{n} of {total} achievements, {mode}", &[("n", &s.unlocked.to_string()), ("total", &s.total.to_string()), ("mode", mode)]);
                        self.ra_toast(&title, &text, "");
                    }
                }
                Event::Game { ok: false, error, .. } => {
                    if !error.is_empty() {
                        self.say(error);
                    }
                }
                Event::Unlock { title, description, points, badge } => {
                    let text = format!("{description}  \u{b7}  {}", fill("{n} points", &[("n", &points.to_string())]));
                    self.ra_toast(&title, &text, &badge);
                }
                Event::LeaderboardSubmitted { title } => self.ra_toast(&title, tr("Leaderboard entry submitted"), ""),
                Event::Completed { title } => self.ra_toast(&title, tr("All achievements unlocked"), ""),
                Event::Reset => {
                    if let Some(p) = &self.playing {
                        p.handle.send(crate::emu::Cmd::Reset);
                    }
                }
                Event::Disconnected => self.say(tr("RetroAchievements is offline: unlocks are kept and sent when it is back.")),
                Event::Reconnected => self.say(tr("RetroAchievements is back online.")),
                Event::ServerError(e) => self.say(e),
            }
        }
        // Badge pictures arrive from worker threads.
        let mut got = vec![];
        if let Some(rx) = &self.ra.badge_rx {
            while let Ok(x) = rx.try_recv() {
                got.push(x);
            }
        }
        for (url, img) in got {
            let tex = img.map(|i| ctx.load_texture(format!("badge-{url}"), i, egui::TextureOptions::LINEAR));
            self.ra.badges.insert(url, tex);
        }
    }

    fn ra_toast(&mut self, title: &str, text: &str, badge: &str) {
        if !badge.is_empty() && !self.ra.badges.contains_key(badge) {
            self.ra.badges.insert(badge.to_string(), None);
            let (tx, url) = (self.ra.badge_tx.clone(), badge.to_string());
            std::thread::spawn(move || {
                let img = crate::http::get(&url, "Parlor").ok().filter(|(s, _)| *s == 200).and_then(|(_, b)| image::load_from_memory(&b).ok()).map(|i| {
                    let i = i.thumbnail(96, 96).to_rgba8();
                    egui::ColorImage::from_rgba_unmultiplied([i.width() as usize, i.height() as usize], i.as_raw())
                });
                let _ = tx.send((url, img));
            });
        }
        self.ra.toasts.push(Toast { title: title.into(), text: text.into(), badge: badge.into(), at: Instant::now() });
        if self.ra.toasts.len() > 4 {
            self.ra.toasts.remove(0);
        }
    }

    /// Unlock toasts, top right, over the game.
    pub fn ra_toasts_ui(&mut self, ctx: &egui::Context) {
        self.ra.toasts.retain(|t| t.at.elapsed() < Duration::from_millis(5500));
        if self.ra.toasts.is_empty() {
            return;
        }
        ctx.request_repaint_after(Duration::from_millis(200));
        let items: Vec<(String, String, Option<egui::TextureId>)> = self.ra.toasts.iter().map(|t| (t.title.clone(), t.text.clone(), self.ra.badges.get(&t.badge).and_then(|b| b.as_ref()).map(|b| b.id()))).collect();
        egui::Area::new(egui::Id::NULL.with("ra-toasts")).anchor(Align2::RIGHT_TOP, vec2(-16.0, 16.0)).order(egui::Order::Tooltip).show(ctx, |ui| {
            for (title, text, badge) in items {
                egui::Frame::new().fill(alpha(INK, 0.94)).stroke(Stroke::new(1.5, MINT)).corner_radius(CornerRadius::same(14)).inner_margin(egui::Margin::same(10)).show(ui, |ui| {
                    ui.set_max_width(340.0);
                    ui.horizontal(|ui| {
                        if let Some(id) = badge {
                            ui.add(egui::Image::new((id, vec2(48.0, 48.0))).corner_radius(CornerRadius::same(8)));
                        }
                        ui.vertical(|ui| {
                            ui.label(RichText::new(title).strong().color(MINT));
                            ui.label(RichText::new(text).small().color(CREAM));
                        });
                    });
                });
                ui.add_space(6.0);
            }
        });
    }

    /// Account sheet (library): sign in or out, hardcore.
    pub fn ra_sheet(&mut self, ctx: &egui::Context) {
        let mut close = false;
        let mut sign_in = false;
        let mut sign_out = false;
        let mut hard = self.prefs.ra_hardcore;
        let mut on = self.prefs.ra_enabled;
        let login = self.ra.login.clone();
        let (user, pass) = (&mut self.ra.form_user, &mut self.ra.form_password);
        egui::Window::new(tr("RetroAchievements")).collapsible(false).resizable(false).anchor(Align2::CENTER_CENTER, vec2(0.0, 0.0)).show(ctx, |ui| {
            ui.set_width(420.0);
            ui.label(RichText::new(tr("Earn achievements in supported games. Your password is sent to RetroAchievements once and never kept; only a sign-in token is stored, in the system's credential store.")).small().color(TEXT_MUTED));
            ui.add_space(6.0);
            ui.checkbox(&mut on, tr("Use RetroAchievements"));
            match &login {
                Login::SignedIn(name) => {
                    ui.label(RichText::new(fill("Signed in as {name}", &[("name", name)])).color(MINT));
                    ui.checkbox(&mut hard, tr("Hardcore mode"));
                    ui.label(RichText::new(tr("Hardcore turns off loading states, cheats and rewind while a game with achievements is playing.")).small().color(TEXT_FAINT));
                    if ui.button(tr("Sign out")).clicked() {
                        sign_out = true;
                    }
                }
                _ => {
                    label_caps(ui, tr("Username"));
                    ui.add(egui::TextEdit::singleline(user).desired_width(f32::INFINITY));
                    label_caps(ui, tr("Password"));
                    let r = ui.add(egui::TextEdit::singleline(pass).password(true).desired_width(f32::INFINITY));
                    match &login {
                        Login::SigningIn => {
                            ui.label(RichText::new(tr("Signing in\u{2026}")).color(TEXT_MUTED));
                        }
                        Login::Failed(e) => {
                            ui.label(RichText::new(e.as_str()).color(RED));
                        }
                        _ => {}
                    }
                    if ui.add_enabled(!matches!(login, Login::SigningIn), primary_button(tr("Sign in"))).clicked() || (r.lost_focus() && ui.input(|i| i.key_pressed(egui::Key::Enter))) {
                        sign_in = true;
                    }
                }
            }
            ui.add_space(8.0);
            if ui.button(tr("Done")).clicked() {
                close = true;
            }
        });
        if on != self.prefs.ra_enabled || hard != self.prefs.ra_hardcore {
            self.prefs.ra_enabled = on;
            self.prefs.ra_hardcore = hard;
            if let Some(h) = ra::client() {
                h.set_hardcore(hard);
            }
            self.save_prefs();
        }
        if sign_in {
            self.ra_sign_in();
        }
        if sign_out {
            self.ra_sign_out();
        }
        if close {
            self.sheet = Sheet::None;
        }
    }

    /// Pause menu rows for the current game's achievements.
    pub fn ra_rows(&self) -> Vec<(String, String, bool)> {
        let Some(h) = ra::client() else { return vec![] };
        let mut v = vec![];
        if let Some(s) = h.summary() {
            v.push((s.title.clone(), fill("{n} of {total} points", &[("n", &s.points.to_string()), ("total", &s.points_total.to_string())]).to_string(), false));
        }
        let rp = h.rich_presence();
        if !rp.is_empty() {
            v.push((tr("Now").to_string(), rp, false));
        }
        for a in h.achievements() {
            let pts = fill("{n} points", &[("n", &a.points.to_string())]);
            let detail = if a.unlocked || a.progress.is_empty() { format!("{} \u{b7} {pts}", a.description) } else { format!("{} \u{b7} {}", a.description, a.progress) };
            v.push((a.title, detail, a.unlocked));
        }
        v
    }
}
