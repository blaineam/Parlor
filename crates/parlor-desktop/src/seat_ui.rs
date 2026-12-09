// SPDX-License-Identifier: AGPL-3.0-or-later
//! Remote seats in the window: "A friend in a web browser" in a game's menu, the invite panel (link, QR, New link, quality, let people in
//! without asking), the guest list with Let in / Just watch / No and a seat chip per guest, and the small badge over the game. Port of
//! `Apple/Parlor/Sources/RemoteSeat/RemoteSeatViews.swift` over `seat.rs`. No yellow anywhere: the palette is the app's (pink, cyan, mint).
use crate::app::App;
use crate::i18n::{fill, tr};
use crate::seat::{GameCfg, SeatHost, State, Status};
use crate::seat_policy::{self as policy, Quality};
use crate::theme::*;
use eframe::egui::{self, vec2, Align2, CornerRadius, RichText, Stroke};
use std::time::Duration;

#[derive(Default)]
pub struct SeatUi {
    pub open: bool,
    pub qr: Option<(String, egui::TextureHandle)>,
}

fn quality_name(q: Quality) -> &'static str {
    match q {
        Quality::Auto => tr("Automatic"),
        Quality::Distance => tr("Long distance"),
        Quality::Smooth => tr("Smooth, low data"),
        Quality::Balanced => tr("Balanced"),
        Quality::Sharp => tr("Sharp"),
    }
}

impl App {
    /// Starts the game (if it is not the one already running) and opens the invite panel for it.
    pub fn host_seat(&mut self, id: &str, ctx: &egui::Context) {
        if self.room.is_some() {
            return; // a netplay room owns the table
        }
        if self.seat.is_some() && self.playing.as_ref().map(|p| p.game_id == id).unwrap_or(false) {
            self.seat_ui.open = true;
            return;
        }
        let Some(g) = self.lib.get(id).cloned() else { return };
        self.play(id, ctx);
        if self.playing.is_none() {
            return; // the core is missing: play() already said so
        }
        let game = GameCfg { title: g.title.clone(), layout: policy::layout_for_core(&g.core_id()).into(), sys: g.system_id.clone(), core_ports: policy::ports_for_system(&g.system_id) };
        self.seat = Some(SeatHost::start(self.seat_tap.clone(), &crate::relay::base(), game, false));
        self.seat_ui.open = true;
    }

    /// Once a frame while a seat session exists: relay and engine, the pause bar, the end of the game.
    pub fn seat_poll(&mut self, ctx: &egui::Context) {
        let Some(h) = &mut self.seat else { return };
        if self.playing.is_none() || self.playing.as_ref().map(|p| p.handle.launch.net.is_some()).unwrap_or(false) {
            self.seat = None; // the game ended (or became a netplay match): the table closes with it
            self.seat_ui.open = false;
            return;
        }
        h.poll();
        h.set_paused(if self.menu.open { Some("menu") } else { None });
        for n in h.take_notices() {
            self.say(n);
        }
        ctx.request_repaint_after(Duration::from_millis(100));
    }

    /// The badge over the game: guests at the table, or people asking. Click opens the panel.
    pub fn seat_badge(&mut self, ctx: &egui::Context) {
        let Some(h) = &self.seat else { return };
        let asking = h.table.guests().iter().filter(|g| g.state == State::Pending).count();
        let live = h.table.live_count();
        if asking == 0 && live == 0 {
            return;
        }
        let text = if asking > 0 { fill("{n} asking to join", &[("n", &asking.to_string())]) } else { fill("{n} in browser", &[("n", &live.to_string())]) };
        let mut open = false;
        egui::Area::new(egui::Id::NULL.with("seat-badge")).anchor(Align2::RIGHT_TOP, vec2(-14.0, 14.0)).order(egui::Order::Tooltip).show(ctx, |ui| {
            let b = egui::Button::new(RichText::new(text).small().color(if asking > 0 { INK } else { CREAM })).fill(if asking > 0 { PINK } else { alpha(INK, 0.85) }).stroke(Stroke::new(1.0, alpha(CYAN, 0.7))).corner_radius(CornerRadius::same(12));
            if ui.add(b).clicked() {
                open = true;
            }
        });
        if open {
            self.seat_ui.open = true;
        }
    }

    pub fn seat_panel(&mut self, ctx: &egui::Context) {
        if !self.seat_ui.open || self.seat.is_none() {
            return;
        }
        enum Do {
            Approve(u32, bool),
            Deny(u32),
            Kick(u32),
            Assign(u32, Option<usize>),
            NewLink,
            Quality(Quality),
            Auto(bool),
            Stop,
            Close,
        }
        let mut todo: Vec<Do> = vec![];
        let mut copy: Option<String> = None;
        let (url, link, status, code, guests, auto, quality, cfg, plan) = {
            let h = self.seat.as_ref().unwrap();
            (h.invite_url(), h.app_link(), h.status.clone(), h.code.clone(), h.table.guests(), h.table.cfg.auto_approve, h.quality, h.table.cfg.clone(), h.plan.clone())
        };
        if matches!(status, Status::Ready) && self.seat_ui.qr.as_ref().map(|(t, _)| t != &url).unwrap_or(true) {
            if let Some(img) = crate::friends::qr_image(&url) {
                self.seat_ui.qr = Some((url.clone(), ctx.load_texture("seat-qr", img, egui::TextureOptions::NEAREST)));
            }
        }
        let qr = self.seat_ui.qr.as_ref().map(|(_, t)| t.clone());
        egui::Window::new(tr("Friends in a browser")).collapsible(false).resizable(false).anchor(Align2::CENTER_CENTER, vec2(0.0, 0.0)).show(ctx, |ui| {
            ui.set_width(480.0);
            ui.label(RichText::new(&cfg.title).heading().color(CREAM));
            match &status {
                Status::Connecting => {
                    ui.label(RichText::new(tr("Connecting\u{2026}")).color(TEXT_MUTED));
                }
                Status::Failed(why) => {
                    ui.label(RichText::new(format!("{} {why}", tr("Couldn't reach the lobby"))).color(RED));
                }
                Status::Ready => {
                    ui.horizontal(|ui| {
                        if let Some(t) = &qr {
                            ui.add(egui::Image::new((t.id(), vec2(132.0, 132.0))));
                        }
                        ui.vertical(|ui| {
                            label_caps(ui, tr("Room code"));
                            ui.label(RichText::new(&code).monospace().size(26.0).color(MINT));
                            ui.horizontal(|ui| {
                                if ui.button(tr("Copy link")).clicked() {
                                    copy = Some(url.clone());
                                }
                                if ui.button(tr("Copy link for Parlor")).clicked() {
                                    copy = Some(link.clone());
                                }
                            });
                            if ui.button(tr("New link")).clicked() {
                                todo.push(Do::NewLink);
                            }
                            ui.label(RichText::new(tr("Anyone with this link can ask to join. You decide who plays.")).small().color(TEXT_FAINT));
                        });
                    });
                }
            }
            ui.add_space(6.0);
            if guests.is_empty() && status == Status::Ready {
                ui.label(RichText::new(tr("Waiting for friends to join\u{2026}")).color(TEXT_MUTED));
            }
            let seats: Vec<usize> = (cfg.host_players..cfg.core_ports).collect();
            for g in &guests {
                ui.horizontal(|ui| {
                    ui.label(RichText::new(&g.name).color(CREAM));
                    match g.state {
                        State::Pending => {
                            ui.label(RichText::new(tr("Asking")).color(CYAN));
                            if ui.add(primary_button(tr("Let in to play"))).clicked() {
                                todo.push(Do::Approve(g.id, false));
                            }
                            if ui.button(tr("Just watch")).clicked() {
                                todo.push(Do::Approve(g.id, true));
                            }
                            if ui.button(tr("No")).clicked() {
                                todo.push(Do::Deny(g.id));
                            }
                        }
                        _ => {
                            ui.label(RichText::new(if g.state == State::Live { tr("Playing") } else { tr("Connecting") }).color(if g.state == State::Live { MINT } else { TEXT_MUTED }));
                            let chip = match g.seat {
                                Some(s) => format!("P{}", s + 1),
                                None => tr("Watching").to_string(),
                            };
                            egui::ComboBox::from_id_salt(("seat", g.id)).selected_text(chip).show_ui(ui, |ui| {
                                for s in &seats {
                                    if ui.selectable_label(g.seat == Some(*s), format!("P{}", s + 1)).clicked() {
                                        todo.push(Do::Assign(g.id, Some(*s)));
                                    }
                                }
                                if ui.selectable_label(g.seat.is_none(), tr("Watching")).clicked() {
                                    todo.push(Do::Assign(g.id, None));
                                }
                            });
                            if g.state == State::Live && g.rtt_ms >= 0 {
                                ui.label(RichText::new(fill("{ms} ms", &[("ms", &g.rtt_ms.to_string())])).small().color(TEXT_FAINT));
                            }
                            if ui.button(tr("Remove")).clicked() {
                                todo.push(Do::Kick(g.id));
                            }
                        }
                    }
                });
            }
            ui.add_space(8.0);
            let mut a = auto;
            if ui.checkbox(&mut a, tr("Let people in without asking")).changed() {
                todo.push(Do::Auto(a));
            }
            ui.horizontal(|ui| {
                ui.label(tr("Picture quality"));
                egui::ComboBox::from_id_salt("seat-quality").selected_text(quality_name(quality)).show_ui(ui, |ui| {
                    for q in Quality::ALL {
                        if ui.selectable_label(q == quality, quality_name(q)).clicked() {
                            todo.push(Do::Quality(q));
                        }
                    }
                });
                if let Some(n) = &plan.note {
                    ui.label(RichText::new(n).small().color(TEXT_FAINT));
                }
            });
            ui.add_space(6.0);
            ui.horizontal(|ui| {
                if ui.button(tr("Stop sharing")).clicked() {
                    todo.push(Do::Stop);
                }
                if ui.button(tr("Close")).clicked() {
                    todo.push(Do::Close);
                }
            });
        });
        if let Some(t) = copy {
            ctx.copy_text(t);
            self.say(tr("Copied"));
        }
        for d in todo {
            match d {
                Do::Close => self.seat_ui.open = false,
                Do::Stop => {
                    self.seat = None;
                    self.seat_ui.open = false;
                }
                other => {
                    let Some(h) = &mut self.seat else { continue };
                    match other {
                        Do::Approve(id, watch) => h.approve(id, watch),
                        Do::Deny(id) => h.deny(id),
                        Do::Kick(id) => h.kick(id),
                        Do::Assign(id, s) => h.assign(id, s),
                        Do::NewLink => h.new_link(),
                        Do::Quality(q) => h.set_quality(q),
                        Do::Auto(on) => h.set_auto_approve(on),
                        _ => {}
                    }
                }
            }
        }
    }
}
