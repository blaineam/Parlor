// SPDX-License-Identifier: AGPL-3.0-or-later
//! The player: the game picture (sharp, CRT or LCD, integer scaled), the keyboard and controllers into the game, the hotkeys,
//! and the pause menu (resume, reset, states, rewind, fast forward, screenshots, core options, controllers, display).
use crate::app::{failure_text, App, OptRow, Panel};
use crate::emu::Cmd;
use crate::pad::{self, Nav, REMAPPABLE};
use crate::prefs::Filter;
use crate::theme::*;
use eframe::egui::{self, vec2, Align2, Color32, CornerRadius, FontId, Key, Rect, RichText, Sense, Stroke, TextureOptions};

/// Player 1's keys; the layout matches the Apple app so muscle memory carries across.
pub const P1: [(Key, u16); 12] = [
    (Key::ArrowUp, pad::UP), (Key::ArrowDown, pad::DOWN), (Key::ArrowLeft, pad::LEFT), (Key::ArrowRight, pad::RIGHT),
    (Key::X, pad::A), (Key::Z, pad::B), (Key::S, pad::X), (Key::A, pad::Y),
    (Key::Q, pad::L), (Key::W, pad::R), (Key::E, pad::L2), (Key::R, pad::R2),
];
/// Player 2 (shared keyboard): the right-hand block.
pub const P2: [(Key, u16); 12] = [
    (Key::I, pad::UP), (Key::K, pad::DOWN), (Key::J, pad::LEFT), (Key::L, pad::RIGHT),
    (Key::M, pad::A), (Key::N, pad::B), (Key::H, pad::X), (Key::G, pad::Y),
    (Key::U, pad::L), (Key::O, pad::R), (Key::Y, pad::SELECT), (Key::P, pad::START),
];

fn keys_mask(i: &egui::InputState, map: &[(Key, u16)]) -> u16 {
    map.iter().filter(|(k, _)| i.key_down(*k)).fold(0, |m, (_, b)| m | b)
}

#[derive(Clone, Copy, PartialEq)]
enum Act {
    Resume, Reset, Save, Load, Slot, JumpBack, Ff, Shot, Go(Panel), Exit, Back,
    Filter, Integer, ResumeOpt, RewindOpt, Opt(usize), Remap(u16), ProfileReset, Disc, Device(usize), Info,
    Cheat(usize), CheatAdd, CheatFind,
}

struct Item {
    label: String,
    value: String,
    act: Act,
}

fn item(label: &str, value: impl Into<String>, act: Act) -> Item {
    Item { label: label.into(), value: value.into(), act }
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
        let typing = self.cheat_sheets(ctx);
        let navs: &[Nav] = if typing { &[] } else { navs };
        let menu_open = self.menu.open;
        // Keyboard: a seat of its own in Parlor's party games, else it doubles player 1; the second block plays seat 2.
        let (k1, k2, mut hot) = ui.input(|i| {
            let hot = Hot {
                esc: i.key_pressed(Key::Escape),
                save: i.key_pressed(Key::F5),
                load: i.key_pressed(Key::F7),
                next_slot: i.key_pressed(Key::F6),
                prev_slot: i.key_pressed(Key::F4),
                shot: i.key_pressed(Key::F12),
                ff_hold: i.key_down(Key::Tab),
                rw_hold: i.key_down(Key::Backspace),
                jump: i.key_pressed(Key::B),
                ff_toggle: i.key_pressed(Key::F),
                shift: i.modifiers.shift,
            };
            (keys_mask(i, &P1) | if hot.shift { pad::SELECT } else { 0 } | if i.key_pressed(Key::Enter) || i.key_down(Key::Enter) { pad::START } else { 0 }, keys_mask(i, &P2), hot)
        });
        let native = self.playing.as_ref().map(|p| p.system_id == parlor_import::library::NATIVE_SYSTEM).unwrap_or(false);
        let mut state = self.pads.state;
        if !menu_open {
            let seat = if native { self.pads.keyboard_seat(k1) } else { 0 };
            state[seat].mask |= k1;
            if native {
                let s2 = if seat == 0 { 1 } else { 0 };
                state[s2].mask |= k2;
            }
        } else {
            state = Default::default();
        }

        if typing {
            hot = Hot { esc: false, save: false, load: false, next_slot: false, prev_slot: false, shot: false, ff_hold: false, rw_hold: false, jump: false, ff_toggle: false, shift: false };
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
            self.say(format!("{} is now {}", bit_name(bit), pad::physical_label(phys)));
        }
        let slot = self.prefs.slot;
        let mut commands: Vec<Cmd> = vec![];
        let mut toast: Option<String> = None;
        let change_slot = |s: &mut u8, d: i32| {
            *s = ((*s as i32 - 1 + d).rem_euclid(4) + 1) as u8;
        };
        if !menu_open {
            if hot.save {
                commands.push(Cmd::SaveSlot(slot));
            }
            if hot.load {
                commands.push(Cmd::LoadSlot(slot));
            }
            let mut ns = self.prefs.slot;
            if hot.next_slot {
                change_slot(&mut ns, 1);
            }
            if hot.prev_slot {
                change_slot(&mut ns, -1);
            }
            if ns != self.prefs.slot {
                self.prefs.slot = ns;
                toast = Some(format!("State slot {ns}"));
            }
            if hot.shot {
                commands.push(Cmd::Screenshot(self.paths.root.join("Screenshots").join(format!("parlor-{}.png", parlor_import::library::now_ms()))));
            }
            if hot.jump {
                commands.push(Cmd::JumpBack(10));
            }
        }
        if let Some(t) = toast {
            self.say(t);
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
        let filter = self.prefs.filter;
        let mut say: Option<String> = None;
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
                match &mut p.tex {
                    Some(t) if !want_opts => t.set(img, opt),
                    _ => p.tex = Some(ctx.load_texture("game", img, opt)),
                }
            }
        }
        for (port, (s, w)) in rumble.iter().enumerate() {
            self.pads.rumble(port, *s, *w);
        }
        if let Some(s) = say {
            self.say(s);
        }
    }

    fn draw_game(&mut self, ui: &mut egui::Ui, ctx: &egui::Context, ff: bool, rw: bool) {
        let integer = self.prefs.integer_scale;
        let filter = self.prefs.filter;
        let Some(p) = &self.playing else { return };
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
                painter.image(t.id(), r, Rect::from_min_max(egui::pos2(0.0, 0.0), egui::pos2(1.0, 1.0)), Color32::WHITE);
                let (sx, sy) = (size.x / tex_w, size.y / tex_h);
                match filter {
                    Filter::Crt if sy >= 2.0 && tex_h <= 600.0 => {
                        for y in 0..tex_h as u32 {
                            let top = r.min.y + y as f32 * sy + sy * 0.62;
                            painter.rect_filled(Rect::from_min_max(egui::pos2(r.min.x, top), egui::pos2(r.max.x, top + sy * 0.38)), 0.0, Color32::from_black_alpha(70));
                        }
                        // a soft vignette
                        for k in 0..6 {
                            let a = 22 - k * 3;
                            painter.rect_stroke(r.shrink(k as f32 * size.y * 0.012), CornerRadius::same(18), Stroke::new(size.y * 0.02, Color32::from_black_alpha(a as u8)), egui::StrokeKind::Inside);
                        }
                    }
                    Filter::Lcd if sx >= 3.0 && sy >= 3.0 && tex_w + tex_h <= 1400.0 => {
                        let c = Color32::from_black_alpha(46);
                        for x in 1..tex_w as u32 {
                            let px = r.min.x + x as f32 * sx;
                            painter.line_segment([egui::pos2(px, r.min.y), egui::pos2(px, r.max.y)], Stroke::new(1.0, c));
                        }
                        for y in 1..tex_h as u32 {
                            let py = r.min.y + y as f32 * sy;
                            painter.line_segment([egui::pos2(r.min.x, py), egui::pos2(r.max.x, py)], Stroke::new(1.0, c));
                        }
                    }
                    _ => {}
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
                    if ui.put(br, primary_button("Back to library")).clicked() {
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

    fn items(&self) -> Vec<Item> {
        let p = self.playing.as_ref().unwrap();
        let g = p.handle.shared.lock().unwrap();
        let slot = self.prefs.slot;
        match self.menu.panel {
            Panel::Main => {
                let mut v = vec![
                    item("Resume", "", Act::Resume),
                    item("Reset game", "", Act::Reset),
                    item("Save state", format!("slot {slot}"), Act::Save),
                    item("Load state", format!("slot {slot}"), Act::Load),
                    item("State slot", format!("{slot}"), Act::Slot),
                ];
                if g.can_rewind {
                    v.push(item("Rewind 10 seconds", "", Act::JumpBack));
                }
                v.push(item("Fast forward", if p.ff_toggle { "on" } else { "off" }, Act::Ff));
                if g.disc_count > 1 {
                    v.push(item("Change disc", format!("{} of {}", g.disc_index + 1, g.disc_count), Act::Disc));
                }
                v.push(item("Screenshot", "", Act::Shot));
                if let Some(c) = &self.cheats {
                    let on = c.store.cheats.iter().filter(|x| x.enabled).count();
                    v.push(item("Cheats", if on > 0 { format!("{on} on") } else { String::new() }, Act::Go(Panel::Cheats)));
                }
                v.push(item("Core options", if p.opts.is_empty() { "none".to_string() } else { format!("{}", p.opts.len()) }, Act::Go(Panel::Options)));
                v.push(item("Controllers", format!("{} connected", self.pads.connected()), Act::Go(Panel::Controllers)));
                v.push(item("Display and play", "", Act::Go(Panel::Display)));
                v.push(item("Exit to library", "", Act::Exit));
                v
            }
            Panel::Options => {
                let mut v = vec![item("Back", "", Act::Back)];
                for (i, o) in p.opts.iter().enumerate() {
                    let shown = o.values.iter().find(|(val, _)| *val == o.value).map(|(_, l)| if l.is_empty() { o.value.clone() } else { l.clone() }).unwrap_or(o.value.clone());
                    v.push(item(&o.desc, shown, Act::Opt(i)));
                }
                v
            }
            Panel::Cheats => {
                let mut v = vec![item("Back", "", Act::Back)];
                if let Some(c) = &self.cheats {
                    for (i, ch) in c.store.cheats.iter().enumerate() {
                        let mode = g.cheat_modes.get(i).copied().unwrap_or(0);
                        let value = if ch.enabled { format!("on \u{b7} {}", crate::cheat::mode_label(mode)) } else { "off".to_string() };
                        v.push(item(&ch.desc, value, Act::Cheat(i)));
                    }
                    v.push(item("Add a code", "", Act::CheatAdd));
                    v.push(item("Find codes online", if c.job.is_some() { "looking\u{2026}".to_string() } else { c.status.clone() }, Act::CheatFind));
                }
                v
            }
            Panel::Display => vec![
                item("Back", "", Act::Back),
                item("Picture", self.prefs.filter.label(), Act::Filter),
                item("Whole-number scaling", if self.prefs.integer_scale { "on" } else { "off" }, Act::Integer),
                item("Resume where I left off", if self.prefs.resume { "on" } else { "off" }, Act::ResumeOpt),
                item("Rewind", rewind_label(&self.prefs.rewind), Act::RewindOpt),
            ],
            Panel::Controllers => {
                let mut v = vec![item("Back", "", Act::Back)];
                let roster = self.pads.roster();
                for (port, name) in &roster {
                    v.push(item(&format!("Player {}", port + 1), name.clone(), Act::Info));
                }
                if roster.is_empty() {
                    v.push(item("No controller connected", "plug one in", Act::Info));
                } else {
                    v.push(item("Change button layout", "", Act::Go(Panel::Remap)));
                    v.push(item("Reset button layout", "", Act::ProfileReset));
                }
                for port in 0..2usize {
                    if let Some(types) = g.controller_types.get(port) {
                        if types.len() > 1 {
                            v.push(item(&format!("Port {} device", port + 1), types.first().map(|t| t.0.clone()).unwrap_or_default(), Act::Device(port)));
                        }
                    }
                }
                v.push(item("Keyboard", "arrows, Z X, A S, Q W, Enter, Shift. Player 2: I J K L", Act::Info));
                v
            }
            Panel::Remap => {
                let name = self.pads.roster().first().map(|(_, n)| n.clone()).unwrap_or_default();
                let mut v = vec![item("Back", "", Act::Back)];
                for (label, bit) in REMAPPABLE {
                    let cur = pad::PHYSICAL
                        .iter()
                        .find(|(_, b)| self.pads.bit_for(&name, *b) == Some(bit))
                        .map(|(n, _)| pad::physical_label(n).to_string())
                        .unwrap_or_else(|| "unassigned".into());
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

    /// Sends the current cheat list to the emulation thread.
    fn push_cheats(&mut self) {
        if let (Some(c), Some(p)) = (&self.cheats, &self.playing) {
            p.handle.send(Cmd::Cheats(c.store.slots()));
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
                    Ok((file, entries)) => format!("added {} from {}", c.store.add_downloaded(&entries, crate::cheat::LICENSE), file.trim_end_matches(".cht")),
                    Err(e) => e,
                };
            }
        }
        let Some(c) = &mut self.cheats else { return false };
        let Some((desc, code, err)) = &mut c.add else { return false };
        let (mut save, mut cancel) = (false, false);
        egui::Window::new("Add a cheat code").collapsible(false).resizable(false).anchor(Align2::CENTER_CENTER, vec2(0.0, 0.0)).order(egui::Order::Tooltip).show(ctx, |ui| {
            ui.set_width(400.0);
            label_caps(ui, "Name");
            ui.add(egui::TextEdit::singleline(desc).desired_width(f32::INFINITY).hint_text("Infinite lives"));
            label_caps(ui, "Code");
            ui.add(egui::TextEdit::singleline(code).desired_width(f32::INFINITY).hint_text("GameShark, Action Replay or Game Genie"));
            ui.label(RichText::new("Several lines can be joined with +.").small().color(TEXT_FAINT));
            if !err.is_empty() {
                ui.label(RichText::new(err.as_str()).color(RED));
            }
            ui.horizontal(|ui| {
                if ui.add(primary_button("Add")).clicked() {
                    save = true;
                }
                if ui.button("Cancel").clicked() {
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
                    let name = if desc.trim().is_empty() { "Cheat".to_string() } else { desc.trim().to_string() };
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
        let slot = self.prefs.slot;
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
                send(self, Cmd::SaveSlot(slot));
                self.close_menu();
            }
            Act::Load => {
                send(self, Cmd::LoadSlot(slot));
                self.close_menu();
            }
            Act::Slot => self.prefs.slot = ((slot as i32 - 1 + d).rem_euclid(4) + 1) as u8,
            Act::JumpBack => {
                send(self, Cmd::JumpBack(10));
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
            Act::Go(p) => self.go(p),
            Act::Back => self.go(if self.menu.panel == Panel::Remap { Panel::Controllers } else { Panel::Main }),
            Act::Exit => {
                self.close_menu();
                self.finish_play();
            }
            Act::Filter => {
                let i = Filter::ALL.iter().position(|f| *f == self.prefs.filter).unwrap_or(0) as i32;
                self.prefs.filter = Filter::ALL[(i + d).rem_euclid(3) as usize];
                self.save_prefs();
            }
            Act::Integer => {
                self.prefs.integer_scale = !self.prefs.integer_scale;
                self.save_prefs();
            }
            Act::ResumeOpt => {
                self.prefs.resume = !self.prefs.resume;
                self.save_prefs();
                self.say("Applies the next time a game starts.");
            }
            Act::RewindOpt => {
                let order = ["off", "short", "long"];
                let i = order.iter().position(|o| *o == self.prefs.rewind).unwrap_or(1) as i32;
                self.prefs.rewind = order[(i + d).rem_euclid(3) as usize].into();
                self.save_prefs();
                self.say("Applies the next time a game starts.");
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
                    self.say("Connect a controller to change its layout.");
                } else {
                    self.menu.remap_bit = Some(bit);
                    self.pads.capture = true;
                }
            }
            Act::ProfileReset => {
                if let Some((_, name)) = self.pads.roster().first() {
                    self.pads.profiles.remove(name);
                    self.save_prefs();
                    self.say("Button layout reset.");
                }
            }
            Act::Disc => {
                let (n, i) = self.playing.as_ref().map(|p| { let g = p.handle.shared.lock().unwrap(); (g.disc_count.max(1), g.disc_index) }).unwrap_or((1, 0));
                send(self, Cmd::SetDisc(((i as i32 + d).rem_euclid(n as i32)) as u32));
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
            Act::Info => {}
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
            Panel::Main => "Paused",
            Panel::Options => "Core options",
            Panel::Controllers => "Controllers",
            Panel::Display => "Display and play",
            Panel::Cheats => "Cheats",
            Panel::Remap => "Button layout",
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
                        let (r, resp) = ui.allocate_exact_size(vec2(ui.available_width(), 34.0), Sense::click());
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
                        let ink = if matches!(it.act, Act::Info) { TEXT_MUTED } else { CREAM };
                        ui.painter().text(r.left_center() + vec2(12.0, 0.0), Align2::LEFT_CENTER, ellipsis(&it.label, 40), FontId::proportional(16.0), ink);
                        if !it.value.is_empty() {
                            let arrows = matches!(it.act, Act::Opt(_) | Act::Slot | Act::Filter | Act::RewindOpt | Act::Disc);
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
    esc: bool, save: bool, load: bool, next_slot: bool, prev_slot: bool, shot: bool,
    ff_hold: bool, rw_hold: bool, jump: bool, ff_toggle: bool, shift: bool,
}

fn ellipsis(s: &str, n: usize) -> String {
    if s.chars().count() <= n { s.to_string() } else { format!("{}\u{2026}", s.chars().take(n - 1).collect::<String>()) }
}

fn rewind_label(s: &str) -> &'static str {
    match s {
        "off" => "off",
        "long" => "long",
        _ => "short",
    }
}

fn bit_name(bit: u16) -> &'static str {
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
    #[test]
    fn the_two_keyboard_blocks_do_not_share_a_key() {
        for (k, _) in P1 {
            assert!(!P2.iter().any(|(k2, _)| *k2 == k), "{k:?}");
        }
    }
}
