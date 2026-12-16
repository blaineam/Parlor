// SPDX-License-Identifier: AGPL-3.0-or-later
//! Play with friends, in the window: the join entry, the room (invite link and QR, roster, ready, start) and the match HUD. Port of
//! `Apple/Parlor/Sources/Netplay/{NetplayViews,RoomView}.swift` over `room.rs`.
use crate::app::{App, Sheet};
use crate::i18n::{fill, tr};
use crate::room::{Action, GameInfo, Phase, Room};
use crate::theme::*;
use eframe::egui::{self, vec2, Align2, CornerRadius, RichText, Stroke};
use std::time::Duration;

pub struct FriendsUi {
    pub join_text: String,
    pub qr: Option<(String, egui::TextureHandle)>,
    pub name: String,
}

impl FriendsUi {
    pub fn new(name: &str) -> FriendsUi {
        FriendsUi { join_text: String::new(), qr: None, name: name.to_string() }
    }
}

/// Black modules on white with a quiet zone, scaled up: what phone cameras read.
pub fn qr_image(text: &str) -> Option<egui::ColorImage> {
    let code = qrcode::QrCode::with_error_correction_level(text.as_bytes(), qrcode::EcLevel::M).ok()?;
    let w = code.width();
    let (scale, quiet) = (6usize, 3usize);
    let side = (w + quiet * 2) * scale;
    let mut px = vec![255u8; side * side * 4];
    for (i, c) in code.to_colors().into_iter().enumerate() {
        if c == qrcode::Color::Dark {
            let (x, y) = ((i % w + quiet) * scale, (i / w + quiet) * scale);
            for dy in 0..scale {
                for dx in 0..scale {
                    let o = ((y + dy) * side + x + dx) * 4;
                    px[o..o + 3].fill(0);
                }
            }
        }
    }
    Some(egui::ColorImage::from_rgba_unmultiplied([side, side], &px))
}

impl App {
    /// Starts hosting `id` (a library game): the room opens as a sheet.
    pub fn host_friends(&mut self, id: &str) {
        let Some(g) = self.lib.get(id).cloned() else { return };
        if self.room.is_some() {
            return;
        }
        let name = self.friends.name.clone();
        self.room = Some(Room::host(GameInfo { id: g.id.clone(), core_id: g.core_id(), system_id: g.system_id.clone(), title: g.title.clone(), crc: g.crc32.clone() }, &name));
        self.room_games_ready = false;
        self.sheet = Sheet::Room;
    }

    /// Opens a room with no game chosen yet, so everyone picks together.
    pub fn start_lobby(&mut self) {
        if self.room.is_some() {
            self.sheet = Sheet::Room; // already in a room: show it
            return;
        }
        let name = self.friends.name.clone();
        self.room = Some(Room::lobby(&name));
        self.room_games_ready = false;
        self.sheet = Sheet::Room;
    }

    pub fn join_friends(&mut self, invite: &str) {
        if self.room.is_some() {
            return;
        }
        // A remote-seat invite (a friend's game streamed to a browser seat) opens the seat page; a room code or room invite joins a room.
        if let Some(url) = crate::link::seat_from_text(invite, &crate::relay::base()) {
            crate::link::open_in_browser(&url);
            self.say(tr("Opening the seat in your browser."));
            return;
        }
        let name = self.friends.name.clone();
        self.room = Some(Room::join(invite, &name));
        self.room_games_ready = false;
        self.sheet = Sheet::Room;
    }

    /// The games this player can offer a room, rebuilt only when the library changed (a cheap signature per frame, no allocation) so
    /// the allow-list checks and file checks never run every frame. A game whose file is not on this device is left out.
    fn refresh_room_games(&mut self, room: &mut Room) {
        use std::hash::{Hash, Hasher};
        let mut h = std::collections::hash_map::DefaultHasher::new();
        for g in &self.lib.games {
            (&g.id, &g.crc32, &g.title, &g.system_id, &g.core_override, &g.file_name).hash(&mut h);
        }
        let sig = h.finish();
        if sig == self.room_games_sig && self.room_games_ready {
            return;
        }
        self.room_games_sig = sig;
        self.room_games_ready = true;
        self.room_games = self
            .lib
            .games
            .iter()
            .filter(|g| g.storage_path(&self.paths).map(|p| p.exists()).unwrap_or(true))
            .map(|g| GameInfo { id: g.id.clone(), core_id: g.core_id(), system_id: g.system_id.clone(), title: g.title.clone(), crc: g.crc32.clone() })
            .collect();
        room.set_library(&self.room_games);
    }

    /// Once a frame: relay events, roster, and the hand-off to a match.
    pub fn room_poll(&mut self, ctx: &egui::Context) {
        let Some(mut room) = self.room.take() else { return };
        self.refresh_room_games(&mut room);
        let found = &self.room_games;
        let find = |core: &str, crc: &str, title: &str| -> Option<GameInfo> { crate::room::find_game(found, core, crc, title) };
        let action = room.poll(&find);
        ctx.request_repaint_after(Duration::from_millis(60));
        if let Some(Action::Start(game, shared)) = action {
            self.sheet = Sheet::None;
            self.play_with(&game.id, ctx, Some(shared));
        }
        let notices = room.take_notices();
        self.room = Some(room);
        for n in notices {
            self.say(tr(n));
        }
        let ended = match &self.room.as_ref().unwrap().phase {
            Phase::Ended(why) => Some(why.clone()),
            _ => None,
        };
        if let Some(why) = ended {
            let was_playing = self.playing.as_ref().map(|p| p.handle.launch.net.is_some()).unwrap_or(false);
            if was_playing {
                self.finish_play();
            }
            self.room = None;
            if matches!(self.sheet, Sheet::Room) {
                self.sheet = Sheet::None;
            }
            if !why.is_empty() {
                self.say(tr_room(&why));
            }
        }
    }

    /// The join entry and the room.
    pub fn room_sheet(&mut self, ctx: &egui::Context) {
        enum Do {
            None,
            Close,
            Join,
            Lobby,
            Choose(String, String),
            Suggest(String, String),
            Unsuggest,
            Back,
            Leave,
            Start,
            Ready(bool),
            Rename(String),
        }
        let mut todo = Do::None;
        let mut copy: Option<String> = None;
        if self.room.is_none() {
            egui::Window::new(tr("Join a friend's game")).collapsible(false).resizable(false).anchor(Align2::CENTER_CENTER, vec2(0.0, 0.0)).show(ctx, |ui| {
                ui.set_width(420.0);
                ui.label(RichText::new(tr("Paste the room code or the invite link your friend sent you.")).small().color(TEXT_MUTED));
                let r = ui.add(egui::TextEdit::singleline(&mut self.friends.join_text).hint_text(tr("Room code or link")).desired_width(f32::INFINITY));
                let ok = crate::relay::code_from_invite(&self.friends.join_text).is_some();
                ui.horizontal(|ui| {
                    if ui.add_enabled(ok, primary_button(tr("Join"))).clicked() || (ok && r.lost_focus() && ui.input(|i| i.key_pressed(egui::Key::Enter))) {
                        todo = Do::Join;
                    }
                    if ui.button(tr("Cancel")).clicked() {
                        todo = Do::Close;
                    }
                });
                ui.add_space(4.0);
                ui.separator();
                ui.label(RichText::new(tr("Or open a room first and pick the game together.")).small().color(TEXT_MUTED));
                if ui.button(tr("Start a lobby")).clicked() {
                    todo = Do::Lobby;
                }
            });
        } else {
            let (invite, link, qr_text) = {
                let r = self.room.as_ref().unwrap();
                (r.invite_url(), r.app_link(), r.invite_url())
            };
            if self.room.as_ref().unwrap().phase == Phase::Lobby && self.friends.qr.as_ref().map(|(t, _)| t != &qr_text).unwrap_or(true) {
                if let Some(img) = qr_image(&qr_text) {
                    self.friends.qr = Some((qr_text.clone(), ctx.load_texture("room-qr", img, egui::TextureOptions::NEAREST)));
                }
            }
            let qr = self.friends.qr.as_ref().map(|(_, t)| t.clone());
            let room = self.room.as_mut().unwrap();
            let title = if room.is_host { tr("Play with friends") } else { tr("Friend's game") };
            egui::Window::new(title).collapsible(false).resizable(false).anchor(Align2::CENTER_CENTER, vec2(0.0, 0.0)).show(ctx, |ui| {
                ui.set_width(460.0);
                match room.phase.clone() {
                    Phase::Connecting => {
                        ui.label(RichText::new(tr("Connecting\u{2026}")).color(TEXT_MUTED));
                    }
                    Phase::Ended(_) => {}
                    _ => {
                        let heading = if room.roster.pre { tr("Pick a game").to_string() } else { room.roster.title.clone() };
                        ui.label(RichText::new(heading).heading().color(CREAM));
                        if room.is_host {
                            ui.horizontal(|ui| {
                                if let Some(t) = &qr {
                                    ui.add(egui::Image::new((t.id(), vec2(132.0, 132.0))));
                                }
                                ui.vertical(|ui| {
                                    label_caps(ui, tr("Room code"));
                                    ui.label(RichText::new(&room.code).monospace().size(26.0).color(MINT));
                                    if ui.button(tr("Copy invite link")).clicked() {
                                        copy = Some(invite.clone());
                                    }
                                    if ui.button(tr("Copy link for Parlor")).clicked() {
                                        copy = Some(link.clone());
                                    }
                                    ui.label(RichText::new(tr("Friends on a phone or in a browser can scan the picture.")).small().color(TEXT_FAINT));
                                });
                            });
                            ui.add_space(6.0);
                        }
                        label_caps(ui, tr("Players"));
                        let members = room.roster.members.clone();
                        for m in &members {
                            ui.horizontal(|ui| {
                                let name = if m.peer < 0 { tr("Away").to_string() } else { room.name_of(m) };
                                let mine = m.token == room.token;
                                ui.label(RichText::new(if mine { fill("{name} (you)", &[("name", &name)]) } else { name }).color(CREAM));
                                let seat = if m.spectator {
                                    tr("Watching").to_string()
                                } else {
                                    m.slots.iter().map(|s| format!("P{}", s + 1)).collect::<Vec<_>>().join("+")
                                };
                                ui.label(RichText::new(seat).color(CYAN));
                                if !m.spectator && m.ready {
                                    ui.label(RichText::new(tr("Ready")).color(MINT));
                                }
                            });
                        }
                        if room.roster.pre && room.phase == Phase::Lobby {
                            ui.add_space(6.0);
                            label_caps(ui, tr("Suggested"));
                            let picks = room.roster.picks.clone();
                            if picks.is_empty() {
                                ui.label(RichText::new(tr("Nothing suggested yet.")).small().color(TEXT_FAINT));
                            }
                            for p in &picks {
                                ui.horizontal(|ui| {
                                    let who = room.roster.me(&p.token).map(|m| if m.token == room.token { tr("You").to_string() } else { room.name_of(m) }).unwrap_or_default();
                                    ui.label(RichText::new(&p.title).color(CREAM));
                                    ui.label(RichText::new(who).small().color(CYAN));
                                    if room.is_host && ui.button(tr("Play this")).clicked() {
                                        todo = Do::Choose(p.core.clone(), p.crc.clone());
                                    }
                                    if p.token == room.token && ui.button(tr("Withdraw")).clicked() {
                                        todo = Do::Unsuggest;
                                    }
                                });
                            }
                            ui.add_space(6.0);
                            label_caps(ui, tr("Games you all have"));
                            if room.common.is_empty() {
                                ui.label(RichText::new(tr("No game in common yet. Add the same game on each computer.")).small().color(TEXT_FAINT));
                            }
                            let mine = room.roster.picks.iter().find(|p| p.token == room.token).map(|p| (p.core.clone(), p.crc.clone()));
                            egui::ScrollArea::vertical().max_height(180.0).id_salt("common").show(ui, |ui| {
                                for g in &room.common {
                                    ui.horizontal(|ui| {
                                        ui.label(RichText::new(&g.title).color(CREAM));
                                        if room.is_host && ui.button(tr("Play this")).clicked() {
                                            todo = Do::Choose(g.core.clone(), g.crc.clone());
                                        }
                                        if mine.as_ref().map(|(c, k)| c == &g.core && k == &g.crc).unwrap_or(false) {
                                            if ui.button(tr("Withdraw")).clicked() {
                                                todo = Do::Unsuggest;
                                            }
                                        } else if ui.button(tr("Suggest")).clicked() {
                                            todo = Do::Suggest(g.core.clone(), g.crc.clone());
                                        }
                                    });
                                }
                            });
                        }
                        if let Some(e) = &room.error {
                            ui.add_space(4.0);
                            ui.label(RichText::new(tr_room(e)).color(RED));
                        }
                        ui.add_space(8.0);
                        ui.horizontal(|ui| {
                            let mut n = self.friends.name.clone();
                            if ui.add(egui::TextEdit::singleline(&mut n).desired_width(140.0).hint_text(tr("Your name"))).changed() {
                                self.friends.name = n.chars().take(20).collect();
                            }
                            if ui.button(tr("Rename")).clicked() {
                                todo = Do::Rename(self.friends.name.clone());
                            }
                        });
                        if room.phase == Phase::Lobby && !room.roster.started {
                            ui.horizontal(|ui| {
                                ui.label(tr("Players on this computer"));
                                let max = room.roster.max_players as usize;
                                egui::ComboBox::from_id_salt("couch").selected_text(room.couch.to_string()).show_ui(ui, |ui| {
                                    for n in 1..=max {
                                        ui.selectable_value(&mut room.couch, n, n.to_string());
                                    }
                                });
                            });
                        }
                        ui.add_space(6.0);
                        ui.horizontal(|ui| {
                            let want = !room.ready;
                            if ui.add_enabled(room.error.is_none() && !room.spectate && !room.roster.pre, egui::Button::new(if room.ready { tr("Not ready") } else { tr("Ready") })).clicked() {
                                todo = Do::Ready(want);
                            }
                            if room.is_host && ui.add_enabled(room.can_start(), primary_button(tr("Start"))).clicked() {
                                todo = Do::Start;
                            }
                            if room.is_host && room.pregame && !room.roster.pre && !room.roster.started && ui.button(tr("Back to picking")).clicked() {
                                todo = Do::Back;
                            }
                        });
                    }
                }
                ui.add_space(6.0);
                if ui.button(tr("Leave")).clicked() {
                    todo = Do::Leave;
                }
            });
        }
        if let Some(t) = copy {
            ctx.copy_text(t);
            self.say(tr("Copied"));
        }
        match todo {
            Do::None => {}
            Do::Close => self.sheet = Sheet::None,
            Do::Join => {
                let t = std::mem::take(&mut self.friends.join_text);
                self.join_friends(&t);
            }
            Do::Lobby => self.start_lobby(),
            Do::Choose(core, crc) => {
                if let Some(r) = &mut self.room {
                    r.choose(&core, &crc);
                }
            }
            Do::Suggest(core, crc) => {
                if let Some(r) = &mut self.room {
                    r.suggest(&core, &crc);
                }
            }
            Do::Unsuggest => {
                if let Some(r) = &mut self.room {
                    r.unsuggest();
                }
            }
            Do::Back => {
                if let Some(r) = &mut self.room {
                    r.back_to_picking();
                }
            }
            Do::Leave => {
                if let Some(r) = &mut self.room {
                    r.leave();
                }
                self.room = None;
                self.sheet = Sheet::None;
            }
            Do::Rename(n) => {
                if let Some(r) = &mut self.room {
                    r.rename(&n);
                }
                self.prefs.net_name = n.trim().chars().take(20).collect();
                self.save_prefs();
            }
            Do::Ready(on) => {
                if let Some(r) = &mut self.room {
                    r.set_ready(on);
                }
            }
            Do::Start => {
                let act = self.room.as_mut().and_then(|r| r.start());
                if let Some(Action::Start(game, shared)) = act {
                    self.sheet = Sheet::None;
                    self.play_with(&game.id, ctx, Some(shared));
                }
            }
        }
    }

    /// Ping and "waiting" while a match runs.
    pub fn room_hud(&mut self, ctx: &egui::Context) {
        let Some(room) = &self.room else { return };
        let Some(st) = room.status() else { return };
        let mut parts = vec![];
        if st.rtt_ms > 0.0 {
            parts.push(fill("{ms} ms", &[("ms", &format!("{:.0}", st.rtt_ms))]));
        }
        if st.waiting_for_state {
            parts.push(tr("Getting the game from the host\u{2026}").to_string());
        } else if st.stalled {
            parts.push(tr("Waiting for the other players\u{2026}").to_string());
        }
        if let Some(n) = &room.notice {
            parts.push(tr_room(n));
        }
        if parts.is_empty() {
            return;
        }
        let text = parts.join("  \u{b7}  ");
        egui::Area::new(egui::Id::NULL.with("room-hud")).anchor(Align2::LEFT_TOP, vec2(14.0, 14.0)).order(egui::Order::Tooltip).show(ctx, |ui| {
            egui::Frame::new().fill(alpha(INK, 0.85)).stroke(Stroke::new(1.0, alpha(CYAN, 0.7))).corner_radius(CornerRadius::same(12)).inner_margin(egui::Margin::symmetric(10, 5)).show(ui, |ui| {
                ui.label(RichText::new(text).small().color(CREAM));
            });
        });
    }
}

/// Room messages are English text from the engine or the relay; the ones the app knows are translated, the rest shown as they are.
fn tr_room(s: &str) -> String {
    const KNOWN: &[&str] = &["The host left the game.", "That room is full.", "That is not a room code or invite link.", "Reconnecting\u{2026}", "The connection to the relay was lost.", "Remote play stopped."];
    KNOWN.iter().find(|k| **k == s).map(|k| tr(k).to_string()).unwrap_or_else(|| s.to_string())
}
