// SPDX-License-Identifier: AGPL-3.0-or-later
//! The player: the game picture (sharp, CRT or LCD, integer scaled), the keyboard and controllers into the game, the hotkeys,
//! and the pause menu (resume, reset, states, rewind, fast forward, screenshots, core options, controllers, display).
use crate::app::{failure_text, App, OptRow, Panel};
use crate::club_policy::{self as policy, Access};
use crate::emu::Cmd;
use crate::licence::ClubFeature;
use crate::pad::{self, Nav, REMAPPABLE};
use crate::prefs::Filter;
use crate::theme::*;
use eframe::egui::{self, pos2, vec2, Align2, Color32, CornerRadius, FontId, Key, Rect, RichText, Sense, Stroke, TextureOptions};

/// Player 1's keys; the layout matches the Apple app so muscle memory carries across.
pub const P1: [(Key, u16); 12] = [
    (Key::ArrowUp, pad::UP), (Key::ArrowDown, pad::DOWN), (Key::ArrowLeft, pad::LEFT), (Key::ArrowRight, pad::RIGHT),
    (Key::X, pad::A), (Key::Z, pad::B), (Key::S, pad::X), (Key::A, pad::Y),
    (Key::Q, pad::L), (Key::W, pad::R), (Key::E, pad::L2), (Key::R, pad::R2),
];
/// Player 2 (shared keyboard): the right-hand block.
pub const P2: [(Key, u16); 12] = [
    (Key::I, pad::UP), (Key::K, pad::DOWN), (Key::J, pad::LEFT), (Key::L, pad::RIGHT),
    (Key::M, pad::A), (Key::N, pad::B), (Key::Comma, pad::X), (Key::Period, pad::Y),
    (Key::U, pad::L), (Key::O, pad::R), (Key::Y, pad::SELECT), (Key::P, pad::START),
];
/// Player 3: T D G H with V C ; and the digits 1 to 3.
pub const P3: [(Key, u16); 10] = [
    (Key::T, pad::UP), (Key::G, pad::DOWN), (Key::D, pad::LEFT), (Key::H, pad::RIGHT),
    (Key::V, pad::A), (Key::C, pad::B), (Key::Semicolon, pad::X), (Key::Num3, pad::Y),
    (Key::Num2, pad::SELECT), (Key::Num1, pad::START),
];
/// Player 4: the digits 8 5 4 6 as a d-pad, with 9 7 0 and the keys beside 0.
pub const P4: [(Key, u16); 10] = [
    (Key::Num8, pad::UP), (Key::Num5, pad::DOWN), (Key::Num4, pad::LEFT), (Key::Num6, pad::RIGHT),
    (Key::Num9, pad::A), (Key::Num7, pad::B), (Key::Num0, pad::X), (Key::Minus, pad::Y),
    (Key::Backtick, pad::SELECT), (Key::Equals, pad::START),
];

fn keys_mask(i: &egui::InputState, map: &[(Key, u16)]) -> u16 {
    map.iter().filter(|(k, _)| i.key_down(*k)).fold(0, |m, (_, b)| m | b)
}

#[derive(Clone, Copy, PartialEq)]
enum Act {
    Resume, Reset, Save, Load, Slot, JumpBack, Ff, Shot, Record, Go(Panel), Exit, Back,
    Filter, Integer, ResumeOpt, RewindOpt, Opt(usize), Remap(u16), ProfileReset, Device(usize), Info,
    Cheat(usize), CheatAdd, CheatFind, DiscPick(u32),
    /// A row that only says what the club would add here (more slots, longer rewind); a member has the real thing instead.
    ClubOnly(ClubFeature),
}

/// The club feature an action belongs to, if it is one. `App::run` asks the club before any of these, and the menu draws them locked or
/// leaves them out, so a new row cannot forget its lock.
fn club_feature(act: Act) -> Option<ClubFeature> {
    match act {
        Act::Shot | Act::Record => Some(ClubFeature::Capture),
        Act::Go(Panel::Cheats) | Act::Cheat(_) | Act::CheatAdd | Act::CheatFind => Some(ClubFeature::Cheats),
        Act::Filter => Some(ClubFeature::Customization),
        Act::Integer => Some(ClubFeature::PictureControls),
        Act::ClubOnly(f) => Some(f),
        _ => None,
    }
}

/// The menu rows as this player sees them: club rows are gone where the club is not on sale, and the "club only" rows are gone for a member.
fn visible_items(items: Vec<Item>, access: Access) -> Vec<Item> {
    let mut head = "";
    let mut out: Vec<Item> = vec![];
    for mut it in items {
        // A heading belongs to the first row of its group that is shown.
        if !it.head.is_empty() {
            head = it.head;
        }
        let keep = match (club_feature(it.act), access) {
            (None, _) => true,
            (Some(_), Access::Absent) => false,
            (Some(_), Access::Locked) => true,
            (Some(_), Access::Open) => !matches!(it.act, Act::ClubOnly(_)),
        };
        if keep {
            it.head = std::mem::take(&mut head);
            it.locked = club_feature(it.act).is_some() && access == Access::Locked;
            if it.locked {
                it.value = String::new();
            }
            out.push(it);
        }
    }
    out
}

struct Item {
    label: String,
    value: String,
    act: Act,
    /// A section heading drawn above this row (grouping the long main menu like Apple's pause sheet does).
    head: &'static str,
    /// A club feature this player does not have: drawn dimmed with the club's chip, and choosing it opens the club sheet.
    locked: bool,
}

fn item(label: &str, value: impl Into<String>, act: Act) -> Item {
    Item { label: label.into(), value: value.into(), act, head: "", locked: false }
}

impl Item {
    fn head(mut self, h: &'static str) -> Self {
        self.head = h;
        self
    }
}

impl App {
    pub fn open_menu(&mut self) {
        self.menu.open = true;
        self.menu.panel = Panel::Main;
        self.menu.idx = 0;
        if let Some(p) = &self.playing {
            p.handle.send(Cmd::Pause(true));
        }
    }

    fn close_menu(&mut self) {
        self.menu.open = false;
        self.pads.capture = false;
        self.menu.remap_bit = None;
        if let Some(p) = &self.playing {
            p.handle.send(Cmd::Pause(false));
        }
    }

    pub fn player_ui(&mut self, ui: &mut egui::Ui, ctx: &egui::Context, navs: &[Nav]) {
        let typing = self.cheat_sheets(ctx) || self.club.sheet;
        let navs: &[Nav] = if typing { &[] } else { navs };
        let menu_open = self.menu.open;
        // Keyboard: a seat of its own in Parlor's party games, else it doubles player 1; the second block plays seat 2.
        let (k1, k2, k3, k4, mut hot) = ui.input(|i| {
            let hot = Hot {
                esc: i.key_pressed(Key::Escape),
                save: i.key_pressed(Key::F5),
                load: i.key_pressed(Key::F7),
                next_slot: i.key_pressed(Key::F6),
                prev_slot: i.key_pressed(Key::F4),
                shot: i.key_pressed(Key::F12),
                clip: i.key_pressed(Key::F9),
                ff_hold: i.key_down(Key::Tab),
                rw_hold: i.key_down(Key::Backspace),
                jump: i.key_pressed(Key::B),
                ff_toggle: i.key_pressed(Key::F),
                shift: i.modifiers.shift,
            };
            (keys_mask(i, &P1) | if hot.shift { pad::SELECT } else { 0 } | if i.key_pressed(Key::Enter) || i.key_down(Key::Enter) { pad::START } else { 0 }, keys_mask(i, &P2), keys_mask(i, &P3), keys_mask(i, &P4), hot)
        });
        let native = self.playing.as_ref().map(|p| p.system_id == parlor_import::library::NATIVE_SYSTEM).unwrap_or(false);
        let mut state = self.pads.state;
        if !menu_open {
            if native {
                // Each keyboard block is a player of its own, seated at the next seat no controller holds.
                for (seat, m) in self.pads.free_seats().into_iter().zip([k1, k2, k3, k4]) {
                    state[seat].mask |= m;
                }
            } else {
                state[0].mask |= k1;
            }
        } else {
            state = Default::default();
        }

        if typing {
            hot = Hot { esc: false, save: false, load: false, next_slot: false, prev_slot: false, shot: false, clip: false, ff_hold: false, rw_hold: false, jump: false, ff_toggle: false, shift: false };
        }
        // Hotkeys and the menu's own keys.
        let mut menu_keys: Vec<Nav> = navs.to_vec();
        if menu_open && !typing {
            ui.input(|i| {
                for (k, n) in [(Key::ArrowUp, Nav::Up), (Key::ArrowDown, Nav::Down), (Key::ArrowLeft, Nav::Left), (Key::ArrowRight, Nav::Right), (Key::Enter, Nav::Confirm)] {
                    if i.key_pressed(k) {
                        menu_keys.push(n);
                    }
                }
            });
            if hot.esc {
                menu_keys.push(Nav::Back);
            }
            if ui.input(|i| i.key_pressed(Key::Backspace)) {
                menu_keys.push(Nav::Alt);
            }
        } else if hot.esc {
            self.open_menu();
        }
        let capturing = self.menu.remap_bit.is_some();
        if capturing && hot.esc {
            self.pads.capture = false;
            self.menu.remap_bit = None;
        }
        if let (Some(bit), Some((name, phys))) = (self.menu.remap_bit, self.pads.captured.take()) {
            let prof = self.pads.profiles.entry(name).or_default();
            prof.retain(|_, v| *v != bit);
            prof.insert(phys.into(), bit);
            self.menu.remap_bit = None;
            self.save_prefs();
            self.say(crate::i18n::fill("{button} is now {key}", &[("button", bit_name(bit)), ("key", &pad::physical_label(phys))]));
        }
        let mut commands: Vec<Cmd> = vec![];
        let mut toast: Option<String> = None;
        let mut clip_toggle = false;
        if !menu_open {
            if hot.save {
                self.save_slot();
            }
            if hot.load {
                commands.push(Cmd::LoadSlot(self.slot()));
            }
            if hot.next_slot || hot.prev_slot {
                let ns = policy::step_slot(&self.slot_choices(), self.slot(), if hot.next_slot { 1 } else { -1 });
                self.prefs.slot = ns;
                toast = Some(crate::i18n::fill("State slot {n}", &[("n", &ns.to_string())]));
            }
            if hot.shot && self.club_gate(ClubFeature::Capture) {
                commands.push(Cmd::Screenshot(self.paths.root.join("Screenshots").join(format!("parlor-{}.png", parlor_import::library::now_ms()))));
            }
            if hot.jump {
                commands.push(Cmd::JumpBack(self.jump_secs()));
            }
            if hot.clip {
                clip_toggle = true;
            }
        }
        if let Some(t) = toast {
            self.say(t);
        }
        if clip_toggle {
            self.toggle_recording();
        }
        // Held hotkeys and the pad's own menu button.
        let (mut ff, mut rw) = (false, false);
        if let Some(p) = &mut self.playing {
            if !menu_open && hot.ff_toggle {
                p.ff_toggle = !p.ff_toggle;
            }
            ff = !menu_open && (hot.ff_hold || p.ff_toggle);
            rw = !menu_open && hot.rw_hold;
            if ff != p.ff_held {
                p.ff_held = ff;
                commands.push(Cmd::FastForward(ff));
            }
            if rw != p.rw_held {
                p.rw_held = rw;
                commands.push(Cmd::Rewind(rw));
            }
            *p.handle.pads.lock().unwrap() = state;
            for c in commands {
                p.handle.send(c);
            }
        }
        for n in menu_keys {
            if menu_open {
                self.menu_nav(n);
            }
        }

        self.sync_from_emu(ctx);
        self.draw_game(ui, ctx, ff, rw);
        if self.menu.open {
            self.draw_menu(ctx);
        }
    }

    /// Pulls the picture, notices, rumble and the core's options out of the emulation thread.
    fn sync_from_emu(&mut self, ctx: &egui::Context) {
        let filter = self.playing.as_ref().map(|p| self.filter_for(&p.system_id)).unwrap_or(Filter::Sharp);
        let mut say: Option<String> = None;
        let mut stop_clip = false;
        let rumble;
        let Some(p) = &mut self.playing else { return };
        {
            let mut g = p.handle.shared.lock().unwrap();
            if g.notice_seq != p.last_notice {
                p.last_notice = g.notice_seq;
                say = Some(g.notice.clone());
            }
            rumble = g.rumble;
            if g.options_rev != p.opts_rev {
                p.opts_rev = g.options_rev;
                p.opts = parse_options(&g.options_json);
            }
            let want_opts = p.tex.is_none() || p.tex_filter != filter;
            if (g.fresh || want_opts) && g.frame.width > 0 {
                g.fresh = false;
                let rgba: Vec<u8> = g.frame.bgra.chunks_exact(4).flat_map(|px| [px[2], px[1], px[0], 255]).collect();
                let img = egui::ColorImage::from_rgba_unmultiplied([g.frame.width as usize, g.frame.height as usize], &rgba);
                let opt = if filter == Filter::Crt { TextureOptions::LINEAR } else { TextureOptions::NEAREST };
                p.tex_filter = filter;
                if let Some(r) = &mut self.recorder {
                    if r.offer(&g.frame.bgra, g.frame.width as usize, g.frame.height as usize) {
                        stop_clip = true;
                    }
                }
                match &mut p.tex {
                    Some(t) if !want_opts => t.set(img, opt),
                    _ => p.tex = Some(ctx.load_texture("game", img, opt)),
                }
            }
        }
        for (port, (s, w)) in rumble.iter().enumerate() {
            self.pads.rumble(port, *s, *w);
        }
        if stop_clip {
            self.stop_recording();
        }
        if let Some(s) = say {
            self.say(s);
        }
    }

    fn draw_game(&mut self, ui: &mut egui::Ui, ctx: &egui::Context, ff: bool, rw: bool) {
        let integer = policy::whole_number_scaling(&self.prefs, self.club_open());
        let Some(p) = &self.playing else { return };
        let filter = self.filter_for(&p.system_id);
        let (error, aspect) = {
            let g = p.handle.shared.lock().unwrap();
            (g.error.clone(), if g.aspect > 0.0 { g.aspect } else { 4.0 / 3.0 })
        };
        let mut back = false;
        egui::CentralPanel::default().frame(egui::Frame::new().fill(Color32::from_rgb(8, 9, 12))).show(ui, |ui| {
            let avail = ui.available_rect_before_wrap();
            if let Some(t) = &p.tex {
                let tex_h = t.size()[1] as f32;
                let tex_w = t.size()[0] as f32;
                let mut size = vec2(avail.height() * aspect, avail.height());
                if size.x > avail.width() {
                    size = vec2(avail.width(), avail.width() / aspect);
                }
                if integer {
                    let k = (size.y / tex_h).floor();
                    if k >= 1.0 {
                        size = vec2(tex_h * k * aspect, tex_h * k);
                    }
                }
                let r = Rect::from_center_size(avail.center(), size);
                let painter = ui.painter();
                crate::picture::paint(painter, &self.shader, r, t.id(), [tex_w, tex_h], filter);
                if self.recorder.is_some() {
                    let c = avail.left_top() + vec2(26.0, 26.0);
                    let pulse = (ui.input(|i| i.time) * 3.0).sin() as f32 * 0.5 + 0.5;
                    painter.circle_filled(c, 7.0, alpha(RED, 0.6 + 0.4 * pulse));
                    painter.text(c + vec2(14.0, 0.0), Align2::LEFT_CENTER, crate::i18n::tr("REC"), FontId::proportional(13.0), CREAM);
                }
                let badge = if rw { Some(("\u{23ea}  Rewind", PINK)) } else if ff { Some(("\u{23e9}  Fast forward", CYAN)) } else { None };
                if let Some((text, color)) = badge {
                    let font = FontId::proportional(15.0);
                    let g = ui.painter().layout_no_wrap(text.into(), font, color);
                    let br = Rect::from_min_size(avail.right_top() + vec2(-g.size().x - 34.0, 14.0), g.size() + vec2(20.0, 10.0));
                    ui.painter().rect_filled(br, CornerRadius::same(14), alpha(INK, 0.85));
                    ui.painter().galley(br.min + vec2(10.0, 5.0), g, color);
                }
            } else {
                let msg = match &error {
                    Some(e) => failure_text(e),
                    None => "Starting\u{2026}".to_string(),
                };
                let galley = ui.painter().layout(msg, FontId::proportional(18.0), CREAM, (avail.width() - 48.0).max(100.0));
                let pos = avail.center() - galley.size() / 2.0;
                ui.painter().galley(pos, galley.clone(), CREAM);
                if error.is_some() {
                    let br = Rect::from_center_size(avail.center() + vec2(0.0, galley.size().y / 2.0 + 36.0), vec2(160.0, 36.0));
                    if ui.put(br, primary_button(crate::i18n::tr("Back to library"))).clicked() {
                        back = true;
                    }
                }
            }
        });
        let _ = ctx;
        if back {
            self.finish_play();
        }
    }

    // ---------------------------------------------------------------- the pause menu

    /// The slots of this game that hold a save.
    fn existing_slots(&self) -> Vec<u8> {
        let Some(p) = &self.playing else { return vec![] };
        (1..=policy::MEMBER_SLOTS).filter(|n| self.paths.slot(&p.game_id, *n).exists()).collect()
    }

    fn slot_choices(&self) -> Vec<u8> {
        policy::slots(&self.existing_slots(), self.club_open())
    }

    /// The chosen slot, or the first when the chosen one is not offered for this game.
    fn slot(&self) -> u8 {
        policy::step_slot(&self.slot_choices(), self.prefs.slot, 0)
    }

    /// Saves to the chosen slot. Past the free slots of a game the club is asked first; a slot that already holds a save never is.
    fn save_slot(&mut self) -> bool {
        let slot = self.slot();
        if !policy::can_save_slot(slot, &self.existing_slots(), self.club_open()) {
            if self.club_access() == Access::Absent {
                self.say(crate::i18n::tr("This game's save slots are all in use. Pick one of them to save over."));
            } else {
                self.club_gate(ClubFeature::SaveSlots);
            }
            return false;
        }
        if let Some(p) = &self.playing {
            p.handle.send(Cmd::SaveSlot(slot));
        }
        true
    }

    fn items(&self) -> Vec<Item> {
        visible_items(self.all_items(), self.club_access())
    }

    fn all_items(&self) -> Vec<Item> {
        let p = self.playing.as_ref().unwrap();
        let g = p.handle.shared.lock().unwrap();
        let slot = self.slot();
        match self.menu.panel {
            Panel::Main => {
                let t = crate::i18n::tr;
                let has = |n: u8| self.paths.slot(&p.game_id, n).exists();
                let mut v = vec![
                    item(t("Resume"), "", Act::Resume),
                    item(t("Reset game"), "", Act::Reset),
                ];
                if g.can_rewind {
                    v.push(item(&crate::i18n::fill("Rewind {n} seconds", &[("n", &self.jump_secs().to_string())]), "", Act::JumpBack));
                }
                v.push(item(t("Fast forward"), if p.ff_toggle { t("on") } else { t("off") }, Act::Ff));
                v.push(item(t("Screenshot"), "", Act::Shot));
                v.push(item(if self.recorder.is_some() { t("Stop recording") } else { t("Record a clip") }, if self.recorder.is_some() { t("recording") } else { "GIF" }, Act::Record));
                v.push(item(t("Save state"), crate::i18n::fill("slot {n}", &[("n", &slot.to_string())]), Act::Save).head(t("Save states")));
                let load_value = if has(slot) { crate::i18n::fill("slot {n}", &[("n", &slot.to_string())]) } else { crate::i18n::fill("slot {n}, empty", &[("n", &slot.to_string())]) };
                v.push(item(t("Load state"), load_value, Act::Load));
                v.push(item(t("State slot"), format!("{slot}"), Act::Slot));
                v.push(item(t("More save slots"), "", Act::ClubOnly(ClubFeature::SaveSlots)));
                if g.disc_count > 1 {
                    v.push(item(t("Change disc"), format!("{} / {}", g.disc_index + 1, g.disc_count), Act::Go(Panel::Discs)));
                }
                let mut extra_head = t("Extras");
                if let Some(c) = &self.cheats {
                    let on = c.store.cheats.iter().filter(|x| x.enabled).count();
                    v.push(item(t("Cheats"), if on > 0 { format!("{on} {}", t("on")) } else { String::new() }, Act::Go(Panel::Cheats)).head(std::mem::take(&mut extra_head)));
                }
                if let Some(s) = crate::ra::client().and_then(|h| h.summary()) {
                    let mode = if self.ra_hardcore_active() { t("Hardcore") } else { t("Softcore") };
                    v.push(item(t("Achievements"), format!("{}/{} \u{b7} {mode}", s.unlocked, s.total), Act::Go(Panel::Achievements)).head(std::mem::take(&mut extra_head)));
                }
                v.push(item(t("Core options"), if p.opts.is_empty() { t("none").to_string() } else { format!("{}", p.opts.len()) }, Act::Go(Panel::Options)).head(t("Settings")));
                v.push(item(t("Controllers"), crate::i18n::fill("{n} connected", &[("n", &self.pads.connected().to_string())]), Act::Go(Panel::Controllers)));
                v.push(item(t("Display and play"), "", Act::Go(Panel::Display)));
                v.push(item(t("Exit to library"), "", Act::Exit).head(" "));
                v
            }
            Panel::Options => {
                let mut v = vec![item(crate::i18n::tr("Back"), "", Act::Back)];
                for (i, o) in p.opts.iter().enumerate() {
                    let shown = o.values.iter().find(|(val, _)| *val == o.value).map(|(_, l)| if l.is_empty() { o.value.clone() } else { l.clone() }).unwrap_or(o.value.clone());
                    v.push(item(&o.desc, shown, Act::Opt(i)));
                }
                v
            }
            Panel::Achievements => {
                let mut v = vec![item(crate::i18n::tr("Back"), "", Act::Back)];
                for (title, detail, done) in self.ra_rows() {
                    let mark = if done { crate::i18n::tr("unlocked") } else { "" };
                    let value = if done { format!("{mark} \u{b7} {detail}") } else { detail };
                    v.push(item(&title, value, Act::Info));
                }
                v
            }
            Panel::Discs => {
                let mut v = vec![item(crate::i18n::tr("Back"), "", Act::Back)];
                for i in 0..g.disc_count {
                    v.push(item(&crate::i18n::fill("Disc {n}", &[("n", &(i + 1).to_string())]), if i == g.disc_index { crate::i18n::tr("in the drive") } else { "" }, Act::DiscPick(i)));
                }
                v
            }
            Panel::Cheats => {
                let mut v = vec![item(crate::i18n::tr("Back"), "", Act::Back)];
                if let Some(c) = &self.cheats {
                    for (i, ch) in c.store.cheats.iter().enumerate() {
                        let mode = g.cheat_modes.get(i).copied().unwrap_or(0);
                        let value = if ch.enabled { format!("{} \u{b7} {}", crate::i18n::tr("on"), crate::cheat::mode_label(mode)) } else { crate::i18n::tr("off").to_string() };
                        v.push(item(&ch.desc, value, Act::Cheat(i)));
                    }
                    v.push(item(crate::i18n::tr("Add a code"), "", Act::CheatAdd));
                    v.push(item(crate::i18n::tr("Find codes online"), if c.job.is_some() { "looking\u{2026}".to_string() } else { c.status.clone() }, Act::CheatFind));
                }
                v
            }
            Panel::Display => vec![
                item(crate::i18n::tr("Back"), "", Act::Back),
                item(crate::i18n::tr("Picture"), self.filter_for(&p.system_id).label(), Act::Filter),
                item(crate::i18n::tr("Whole-number scaling"), if self.prefs.integer_scale { crate::i18n::tr("on") } else { crate::i18n::tr("off") }, Act::Integer),
                item(crate::i18n::tr("Resume where I left off"), if self.prefs.resume { crate::i18n::tr("on") } else { crate::i18n::tr("off") }, Act::ResumeOpt),
                item(crate::i18n::tr("Rewind"), rewind_label(policy::rewind_level(self.prefs.rewind_level(), self.club_open()).as_str()), Act::RewindOpt),
                item(crate::i18n::tr("Long rewind and 60 second jump"), "", Act::ClubOnly(ClubFeature::LongRewind)),
            ],
            Panel::Controllers => {
                let mut v = vec![item(crate::i18n::tr("Back"), "", Act::Back)];
                let roster = self.pads.roster();
                for (port, name) in &roster {
                    v.push(item(&crate::i18n::fill("Player {n}", &[("n", &(port + 1).to_string())]), name.clone(), Act::Info));
                }
                if roster.is_empty() {
                    v.push(item(crate::i18n::tr("No controller connected"), crate::i18n::tr("plug one in"), Act::Info));
                } else {
                    v.push(item(crate::i18n::tr("Change button layout"), "", Act::Go(Panel::Remap)));
                    v.push(item(crate::i18n::tr("Reset button layout"), "", Act::ProfileReset));
                }
                for port in 0..2usize {
                    if let Some(types) = g.controller_types.get(port) {
                        if types.len() > 1 {
                            v.push(item(&crate::i18n::fill("Port {n} device", &[("n", &(port + 1).to_string())]), types.first().map(|t| t.0.clone()).unwrap_or_default(), Act::Device(port)));
                        }
                    }
                }
                v.push(item(crate::i18n::tr("Keyboard"), "P1 arrows Z X A S, P2 I J K L, P3 T D G H, P4 digits", Act::Info));
                v
            }
            Panel::Remap => {
                let name = self.pads.roster().first().map(|(_, n)| n.clone()).unwrap_or_default();
                let mut v = vec![item(crate::i18n::tr("Back"), "", Act::Back)];
                for (label, bit) in REMAPPABLE {
                    let cur = pad::PHYSICAL
                        .iter()
                        .find(|(_, b)| self.pads.bit_for(&name, *b) == Some(bit))
                        .map(|(n, _)| pad::physical_label(n).to_string())
                        .unwrap_or_else(|| crate::i18n::tr("unassigned").into());
                    let shown = if self.menu.remap_bit == Some(bit) { "press a button\u{2026}".to_string() } else { cur };
                    v.push(item(label, shown, Act::Remap(bit)));
                }
                v
            }
        }
    }

    fn menu_nav(&mut self, n: Nav) {
        if self.menu.remap_bit.is_some() {
            return;
        }
        let items = self.items();
        if items.is_empty() {
            return;
        }
        self.menu.idx = self.menu.idx.min(items.len() - 1);
        match n {
            Nav::Up => self.menu.idx = (self.menu.idx + items.len() - 1) % items.len(),
            Nav::Down => self.menu.idx = (self.menu.idx + 1) % items.len(),
            Nav::Left => self.run(items[self.menu.idx].act, -1),
            Nav::Right => self.run(items[self.menu.idx].act, 1),
            Nav::Confirm => self.run(items[self.menu.idx].act, 1),
            // Y on a core option puts it back to the core's own default.
            Nav::Alt | Nav::Edit => {
                if let Act::Cheat(i) = items[self.menu.idx].act {
                    if !self.club_gate(ClubFeature::Cheats) {
                        return;
                    }
                    if let Some(c) = &mut self.cheats {
                        c.store.remove(i);
                    }
                    self.push_cheats();
                    return;
                }
                if let Act::Opt(i) = items[self.menu.idx].act {
                    if let Some(o) = self.playing.as_ref().and_then(|p| p.opts.get(i).cloned()) {
                        if let Some(p) = &self.playing {
                            p.handle.send(Cmd::ResetOption(o.key));
                        }
                    }
                }
            }
            Nav::Back | Nav::Menu => {
                if self.menu.panel == Panel::Main {
                    self.close_menu();
                } else {
                    self.go(if self.menu.panel == Panel::Remap { Panel::Controllers } else { Panel::Main });
                }
            }
            _ => {}
        }
    }

    /// Sends the current cheat list to the emulation thread (nothing for a player who is not a member; the saved list is kept).
    pub fn push_cheats(&mut self) {
        let open = self.club_open();
        if let (Some(c), Some(p)) = (&self.cheats, &self.playing) {
            p.handle.send(Cmd::Cheats(if open { c.store.slots() } else { vec![] }));
        }
    }

    fn find_cheats(&mut self) {
        let Some(c) = &mut self.cheats else { return };
        if c.job.is_some() {
            return;
        }
        let (tx, rx) = std::sync::mpsc::channel();
        let (system, names) = (c.system.clone(), c.names.clone());
        std::thread::spawn(move || {
            let r = crate::cheat::find(&system, &names).and_then(|files| {
                let file = files.first().cloned().unwrap_or_default();
                crate::cheat::download(&system, &file).map(|e| (file, e))
            });
            let _ = tx.send(r);
        });
        c.job = Some(rx);
        c.status = String::new();
    }

    /// Collects a finished online lookup and draws the add-a-code sheet. Returns true while the sheet has the keyboard.
    pub fn cheat_sheets(&mut self, ctx: &egui::Context) -> bool {
        let mut done = None;
        if let Some(c) = &mut self.cheats {
            if let Some(rx) = &c.job {
                if let Ok(r) = rx.try_recv() {
                    done = Some(r);
                } else {
                    ctx.request_repaint_after(std::time::Duration::from_millis(200));
                }
            }
        }
        if let Some(r) = done {
            if let Some(c) = &mut self.cheats {
                c.job = None;
                c.status = match r {
                    Ok((file, entries)) => crate::i18n::fill("added {n} from {file}", &[("n", &c.store.add_downloaded(&entries, crate::cheat::LICENSE).to_string()), ("file", file.trim_end_matches(".cht"))]),
                    Err(e) => e,
                };
            }
        }
        let Some(c) = &mut self.cheats else { return false };
        let Some((desc, code, err)) = &mut c.add else { return false };
        let (mut save, mut cancel) = (false, false);
        egui::Window::new(crate::i18n::tr("Add a cheat code")).collapsible(false).resizable(false).anchor(Align2::CENTER_CENTER, vec2(0.0, 0.0)).order(egui::Order::Tooltip).show(ctx, |ui| {
            ui.set_width(400.0);
            label_caps(ui, crate::i18n::tr("Name"));
            ui.add(egui::TextEdit::singleline(desc).desired_width(f32::INFINITY).hint_text(crate::i18n::tr("Infinite lives")));
            label_caps(ui, crate::i18n::tr("Code"));
            ui.add(egui::TextEdit::singleline(code).desired_width(f32::INFINITY).hint_text(crate::i18n::tr("GameShark, Action Replay or Game Genie")));
            ui.label(RichText::new(crate::i18n::tr("Several lines can be joined with +.")).small().color(TEXT_FAINT));
            if !err.is_empty() {
                ui.label(RichText::new(err.as_str()).color(RED));
            }
            ui.horizontal(|ui| {
                if ui.add(primary_button(crate::i18n::tr("Add"))).clicked() {
                    save = true;
                }
                if ui.button(crate::i18n::tr("Cancel")).clicked() {
                    cancel = true;
                }
            });
        });
        if ctx.input(|i| i.key_pressed(Key::Escape)) {
            cancel = true;
        }
        if save {
            match crate::cheat::check(&c.system, code.trim()) {
                Ok(()) => {
                    let name = if desc.trim().is_empty() { crate::i18n::tr("Cheat").to_string() } else { desc.trim().to_string() };
                    c.store.add(&name, code.trim(), "custom");
                    c.add = None;
                }
                Err(e) => *err = e,
            }
        } else if cancel {
            c.add = None;
        }
        true
    }

    fn go(&mut self, p: Panel) {
        self.menu.panel = p;
        self.menu.idx = 0;
    }

    fn run(&mut self, act: Act, d: i32) {
        if let Some(f) = club_feature(act) {
            if !self.club_gate(f) {
                return;
            }
        }
        let send = |s: &mut App, c: Cmd| {
            if let Some(p) = &s.playing {
                p.handle.send(c);
            }
        };
        match act {
            Act::Resume => self.close_menu(),
            Act::Reset => {
                send(self, Cmd::Reset);
                self.close_menu();
            }
            Act::Save => {
                if self.save_slot() {
                    self.close_menu();
                }
            }
            Act::Load => {
                let slot = self.slot();
                send(self, Cmd::LoadSlot(slot));
                self.close_menu();
            }
            Act::Slot => self.prefs.slot = policy::step_slot(&self.slot_choices(), self.slot(), d),
            Act::JumpBack => {
                let secs = self.jump_secs();
                send(self, Cmd::JumpBack(secs));
                self.close_menu();
            }
            Act::Ff => {
                if let Some(p) = &mut self.playing {
                    p.ff_toggle = !p.ff_toggle;
                }
            }
            Act::Shot => {
                let path = self.paths.root.join("Screenshots").join(format!("parlor-{}.png", parlor_import::library::now_ms()));
                send(self, Cmd::Screenshot(path));
                self.close_menu();
            }
            Act::Record => {
                self.toggle_recording();
                self.close_menu();
            }
            Act::Go(p) => self.go(p),
            Act::Back => self.go(if self.menu.panel == Panel::Remap { Panel::Controllers } else { Panel::Main }),
            Act::Exit => {
                self.close_menu();
                self.finish_play();
            }
            Act::Filter => {
                // The pause menu changes this system's picture only, like Apple's per-system settings.
                let sys = self.playing.as_ref().map(|p| p.system_id.clone()).unwrap_or_default();
                let cur = self.filter_for(&sys);
                let i = Filter::ALL.iter().position(|f| *f == cur).unwrap_or(0) as i32;
                self.prefs.system_filter.insert(sys, Filter::ALL[(i + d).rem_euclid(3) as usize]);
                self.save_prefs();
            }
            Act::Integer => {
                self.prefs.integer_scale = !self.prefs.integer_scale;
                self.save_prefs();
            }
            Act::ResumeOpt => {
                self.prefs.resume = !self.prefs.resume;
                self.save_prefs();
                self.say(crate::i18n::tr("Applies the next time a game starts."));
            }
            Act::RewindOpt => {
                let order: &[&str] = if self.club_open() { &["off", "short", "long"] } else { &["off", "short"] };
                let i = order.iter().position(|o| *o == self.prefs.rewind).unwrap_or(1) as i32;
                self.prefs.rewind = order[(i + d).rem_euclid(order.len() as i32) as usize].into();
                self.save_prefs();
                self.say(crate::i18n::tr("Applies the next time a game starts."));
            }
            Act::Opt(i) => {
                let Some(o) = self.playing.as_ref().and_then(|p| p.opts.get(i).cloned()) else { return };
                if o.values.is_empty() {
                    return;
                }
                let cur = o.values.iter().position(|(v, _)| *v == o.value).unwrap_or(0) as i32;
                let next = &o.values[(cur + d).rem_euclid(o.values.len() as i32) as usize].0;
                send(self, Cmd::SetOption(o.key.clone(), next.clone()));
            }
            Act::Remap(bit) => {
                if self.pads.connected() == 0 {
                    self.say(crate::i18n::tr("Connect a controller to change its layout."));
                } else {
                    self.menu.remap_bit = Some(bit);
                    self.pads.capture = true;
                }
            }
            Act::ProfileReset => {
                if let Some((_, name)) = self.pads.roster().first() {
                    self.pads.profiles.remove(name);
                    self.save_prefs();
                    self.say(crate::i18n::tr("Button layout reset."));
                }
            }
            Act::Device(port) => {
                let types = self.playing.as_ref().and_then(|p| p.handle.shared.lock().unwrap().controller_types.get(port).cloned()).unwrap_or_default();
                if types.len() > 1 {
                    let id = types[(d.rem_euclid(types.len() as i32)) as usize % types.len()].1;
                    send(self, Cmd::SetPortDevice(port as u32, id));
                }
            }
            Act::Cheat(i) => {
                if let Some(c) = &mut self.cheats {
                    c.store.toggle(i);
                }
                self.push_cheats();
            }
            Act::CheatAdd => {
                if let Some(c) = &mut self.cheats {
                    c.add = Some((String::new(), String::new(), String::new()));
                }
            }
            Act::CheatFind => self.find_cheats(),
            Act::DiscPick(i) => {
                send(self, Cmd::SetDisc(i));
                self.close_menu();
            }
            Act::Info | Act::ClubOnly(_) => {}
        }
    }

    fn draw_menu(&mut self, ctx: &egui::Context) {
        // Dim the picture behind it.
        egui::Area::new(egui::Id::NULL.with("dim")).order(egui::Order::Middle).fixed_pos(egui::pos2(0.0, 0.0)).show(ctx, |ui| {
            let r = ctx.content_rect();
            ui.painter().rect_filled(r, 0.0, Color32::from_black_alpha(150));
        });
        let items = self.items();
        let title = self.playing.as_ref().map(|p| if p.title.is_empty() { "Parlor".to_string() } else { p.title.clone() }).unwrap_or_default();
        let sub = match self.menu.panel {
            Panel::Main => crate::i18n::tr("Paused"),
            Panel::Options => crate::i18n::tr("Core options"),
            Panel::Controllers => crate::i18n::tr("Controllers"),
            Panel::Display => crate::i18n::tr("Display and play"),
            Panel::Cheats => crate::i18n::tr("Cheats"),
            Panel::Discs => crate::i18n::tr("Change disc"),
            Panel::Achievements => crate::i18n::tr("Achievements"),
            Panel::Remap => crate::i18n::tr("Button layout"),
        };
        let mut clicked: Option<(usize, i32)> = None;
        self.menu.idx = self.menu.idx.min(items.len().saturating_sub(1));
        egui::Area::new(egui::Id::NULL.with("menu")).order(egui::Order::Foreground).anchor(Align2::CENTER_CENTER, vec2(0.0, 0.0)).show(ctx, |ui| {
            egui::Frame::new().fill(alpha(INK, 0.96)).stroke(Stroke::new(1.5, alpha(PINK, 0.8))).corner_radius(CornerRadius::same(18)).inner_margin(egui::Margin::same(18)).show(ui, |ui| {
                ui.set_width(520.0);
                ui.label(RichText::new(title).size(22.0).color(CREAM).strong());
                ui.label(RichText::new(sub).small().color(TEXT_FAINT));
                ui.add_space(8.0);
                egui::ScrollArea::vertical().max_height((ctx.content_rect().height() - 190.0).max(160.0)).show(ui, |ui| {
                    for (i, it) in items.iter().enumerate() {
                        if !it.head.is_empty() {
                            ui.add_space(6.0);
                            if it.head.trim().is_empty() {
                                ui.add_space(2.0);
                            } else {
                                ui.label(RichText::new(it.head.to_uppercase()).size(11.5).color(TEXT_FAINT));
                            }
                        }
                        let (r, resp) = ui.allocate_exact_size(vec2(ui.available_width(), 34.0), Sense::click());
                        resp.widget_info(|| egui::WidgetInfo::labeled(egui::Role::Button, true, if it.locked { format!("{}, {}", it.label, crate::i18n::tr(crate::club::S_CLUB_TAG)) } else { it.label.clone() }));
                        let on = i == self.menu.idx;
                        if on {
                            ui.painter().rect_filled(r, CornerRadius::same(9), alpha(PINK, 0.20));
                            ui.painter().rect_stroke(r, CornerRadius::same(9), Stroke::new(1.5, PINK), egui::StrokeKind::Inside);
                            if resp.rect.max.y > 0.0 {
                                resp.scroll_to_me(None);
                            }
                        } else if resp.hovered() {
                            ui.painter().rect_filled(r, CornerRadius::same(9), alpha(BOOTH_HI, 0.8));
                        }
                        let ink = if it.locked { alpha(CREAM, 0.6) } else if matches!(it.act, Act::Info) { TEXT_MUTED } else { CREAM };
                        ui.painter().text(r.left_center() + vec2(12.0, 0.0), Align2::LEFT_CENTER, ellipsis(&it.label, 40), FontId::proportional(16.0), ink);
                        if it.locked {
                            crate::club::paint_chip(ui.painter(), r.right_center() - vec2(12.0, 0.0));
                        } else if it.act == Act::Slot {
                            // One pill per slot; the filled one is selected, a dot marks a slot with a saved state.
                            let choices = self.slot_choices();
                            let cur = policy::step_slot(&choices, self.prefs.slot, 0);
                            for (i, n) in choices.iter().copied().enumerate() {
                                let c = pos2(r.right() - 24.0 - (choices.len() - 1 - i) as f32 * 30.0, r.center().y);
                                let sel = n == cur;
                                ui.painter().circle_filled(c, 12.0, if sel { PINK } else { alpha(BOOTH_HI, 0.9) });
                                ui.painter().text(c, Align2::CENTER_CENTER, n.to_string(), FontId::proportional(13.5), if sel { INK } else { CREAM });
                                if self.paths.slot(&self.playing.as_ref().map(|p| p.game_id.clone()).unwrap_or_default(), n).exists() {
                                    ui.painter().circle_filled(c + vec2(9.0, -9.0), 3.0, CYAN);
                                }
                            }
                        } else if !it.value.is_empty() {
                            let arrows = matches!(it.act, Act::Opt(_) | Act::Slot | Act::Filter | Act::RewindOpt);
                            let v = if arrows && on { format!("\u{25c0}  {}  \u{25b6}", it.value) } else { it.value.clone() };
                            ui.painter().text(r.right_center() - vec2(12.0, 0.0), Align2::RIGHT_CENTER, ellipsis(&v, 46), FontId::proportional(14.5), if on { CYAN } else { TEXT_MUTED });
                        }
                        if resp.clicked() {
                            clicked = Some((i, 1));
                        }
                        if resp.hovered() && ui.input(|i| i.pointer.delta() != egui::Vec2::ZERO) {
                            self.menu.idx = i;
                        }
                    }
                });
                ui.add_space(6.0);
                ui.label(RichText::new(if self.pads.connected() > 0 { "A choose    B back    left / right change    Y reset option" } else { "Enter choose    Esc back    left / right change    Backspace reset option" }).small().color(TEXT_FAINT));
            });
        });
        if let Some((i, d)) = clicked {
            self.menu.idx = i;
            if let Some(it) = items.get(i) {
                self.run(it.act, d);
            }
        }
    }
}

struct Hot {
    esc: bool, save: bool, load: bool, next_slot: bool, prev_slot: bool, shot: bool, clip: bool,
    ff_hold: bool, rw_hold: bool, jump: bool, ff_toggle: bool, shift: bool,
}

fn ellipsis(s: &str, n: usize) -> String {
    if s.chars().count() <= n { s.to_string() } else { format!("{}\u{2026}", s.chars().take(n - 1).collect::<String>()) }
}

fn rewind_label(s: &str) -> &'static str {
    match s {
        "off" => crate::i18n::tr("off"),
        "long" => crate::i18n::tr("long"),
        _ => crate::i18n::tr("short"),
    }
}

pub fn bit_name(bit: u16) -> &'static str {
    REMAPPABLE.iter().find(|(_, b)| *b == bit).map(|(n, _)| *n).unwrap_or("Button")
}

/// The core's declared options (parlor-host's `options_json`), visible ones only.
pub fn parse_options(json: &str) -> Vec<OptRow> {
    let Ok(v) = serde_json::from_str::<serde_json::Value>(json) else { return vec![] };
    let s = |x: &serde_json::Value, k: &str| x.get(k).and_then(|y| y.as_str()).unwrap_or_default().to_string();
    v.get("options")
        .and_then(|o| o.as_array())
        .map(|a| {
            a.iter()
                .filter(|o| o.get("visible").and_then(|b| b.as_bool()).unwrap_or(true))
                .map(|o| OptRow {
                    key: s(o, "key"),
                    desc: s(o, "desc"),
                    value: s(o, "value"),
                    values: o.get("values").and_then(|x| x.as_array()).map(|a| a.iter().map(|x| (s(x, "value"), s(x, "label"))).collect()).unwrap_or_default(),
                })
                .collect()
        })
        .unwrap_or_default()
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn options_parse_and_hidden_ones_drop() {
        let j = r#"{"options":[{"key":"a","desc":"Scale","value":"2x","default":"1x","visible":true,"values":[{"value":"1x","label":"1x"},{"value":"2x","label":""}]},{"key":"b","desc":"Hidden","value":"x","default":"x","visible":false,"values":[]}]}"#;
        let o = parse_options(j);
        assert_eq!(o.len(), 1);
        assert_eq!(o[0].key, "a");
        assert_eq!(o[0].values.len(), 2);
        assert!(parse_options("nope").is_empty());
    }
    fn rows() -> Vec<Item> {
        vec![
            item("Resume", "", Act::Resume),
            item("Screenshot", "", Act::Shot),
            item("Record a clip", "GIF", Act::Record),
            item("State slot", "1", Act::Slot),
            item("More save slots", "", Act::ClubOnly(ClubFeature::SaveSlots)),
            item("Cheats", "2 on", Act::Go(Panel::Cheats)).head("Extras"),
            item("Achievements", "3/9", Act::Go(Panel::Achievements)),
            item("Picture", "CRT glow", Act::Filter),
            item("Whole-number scaling", "on", Act::Integer),
            item("Long rewind", "", Act::ClubOnly(ClubFeature::LongRewind)),
        ]
    }

    #[test]
    fn every_club_feature_has_a_locked_row_and_free_ones_have_none() {
        let seen: Vec<&str> = rows().iter().filter_map(|r| club_feature(r.act)).map(|f| f.name()).collect();
        for f in ClubFeature::ALL {
            assert!(seen.contains(&f.name()), "{}", f.name());
        }
        for a in [Act::Cheat(0), Act::CheatAdd, Act::CheatFind] {
            assert_eq!(club_feature(a), Some(ClubFeature::Cheats));
        }
        for a in [Act::Resume, Act::Reset, Act::Save, Act::Load, Act::Slot, Act::JumpBack, Act::Ff, Act::ResumeOpt, Act::RewindOpt, Act::Opt(0), Act::Remap(1), Act::DiscPick(0), Act::Go(Panel::Achievements), Act::Go(Panel::Controllers), Act::Exit] {
            assert_eq!(club_feature(a), None, "free on Apple, so free here");
        }
    }

    #[test]
    fn a_closed_build_leaves_club_rows_out_without_a_trace() {
        let v = visible_items(rows(), Access::Absent);
        let names: Vec<&str> = v.iter().map(|i| i.label.as_str()).collect();
        assert_eq!(names, ["Resume", "State slot", "Achievements"]);
        assert!(v.iter().all(|i| !i.locked));
        assert_eq!(v[2].head, "Extras", "the group keeps its heading when its first row is left out");
    }

    #[test]
    fn a_free_player_sees_locks_and_a_member_sees_the_features() {
        let v = visible_items(rows(), Access::Locked);
        assert_eq!(v.len(), rows().len());
        for i in &v {
            assert_eq!(i.locked, club_feature(i.act).is_some(), "{}", i.label);
            assert!(!i.locked || i.value.is_empty(), "a locked row does not show a value it does not use");
        }
        let m = visible_items(rows(), Access::Open);
        assert!(m.iter().all(|i| !i.locked && !matches!(i.act, Act::ClubOnly(_))));
        assert_eq!(m.len(), rows().len() - 2);
        assert_eq!(m.iter().find(|i| i.label == "Cheats").unwrap().value, "2 on");
    }

    #[test]
    fn the_two_keyboard_blocks_do_not_share_a_key() {
        for (k, _) in P1 {
            assert!(!P2.iter().any(|(k2, _)| *k2 == k), "{k:?}");
        }
        let blocks: [Vec<Key>; 4] = [P1.iter().map(|x| x.0).collect(), P2.iter().map(|x| x.0).collect(), P3.iter().map(|x| x.0).collect(), P4.iter().map(|x| x.0).collect()];
        for i in 0..4 {
            for j in i + 1..4 {
                assert!(!blocks[i].iter().any(|k| blocks[j].contains(k)), "blocks {i} and {j} share a key");
            }
        }
        // none of them take a hotkey
        for k in [Key::Escape, Key::F, Key::B, Key::Tab, Key::Backspace, Key::Enter] {
            assert!(!blocks.iter().any(|b| b.contains(&k)), "{k:?} is a hotkey");
        }
    }
}
