// SPDX-License-Identifier: AGPL-3.0-or-later
//! The library screen: the era-grouped media shelf (or a grid, or a list), the search and system chips, favorites, per-game edit
//! and delete, the starter pack sheet and the system pages. Controller-first: every action has a pad button, a key and a click.
use crate::app::{App, EditState, Scope, Sheet};
use crate::looks::{self, Era};
use crate::media;
use crate::pad::Nav;
use crate::prefs::{Layout, Sort};
use crate::theme::*;
use eframe::egui::{self, vec2, Align2, Color32, CornerRadius, FontId, Key, Rect, RichText, Sense, Stroke};
use parlor_import::library::Game;
use parlor_import::starter::Catalog;

const UNIT: f32 = 168.0;

impl App {
    /// The games the current scope, search and sort show, grouped into rows (shelves) in reading order.
    fn visible(&self) -> Vec<Vec<usize>> {
        let q = self.query.trim().to_lowercase();
        let mut idx: Vec<usize> = (0..self.lib.games.len())
            .filter(|&i| {
                let g = &self.lib.games[i];
                (q.is_empty() || g.title.to_lowercase().contains(&q) || g.system_id.contains(&q))
                    && match &self.scope {
                        Scope::All => true,
                        Scope::Favorites => g.is_favorite,
                        Scope::Recent => g.last_played_at.is_some(),
                        Scope::Arcade => g.is_arcade() || g.is_native(),
                        Scope::System(s) => &g.system_id == s,
                    }
            })
            .collect();
        let g = &self.lib.games;
        match (self.prefs.sort, &self.scope) {
            (_, Scope::Recent) | (Sort::Recent, _) => idx.sort_by_key(|&i| std::cmp::Reverse(g[i].last_played_at.unwrap_or(0))),
            (Sort::Added, _) => idx.sort_by_key(|&i| std::cmp::Reverse(g[i].added_at)),
            (Sort::Played, _) => idx.sort_by(|&a, &b| g[b].play_seconds.partial_cmp(&g[a].play_seconds).unwrap_or(std::cmp::Ordering::Equal)),
            _ => idx.sort_by_key(|&i| g[i].sort_title()),
        }
        if self.prefs.layout != Layout::Shelf {
            return vec![idx];
        }
        // Shelves: Parlor's own arcade first, then one shelf per system, oldest era first, systems in registry order.
        let mut rows: Vec<Vec<usize>> = vec![];
        let arcade: Vec<usize> = idx.iter().copied().filter(|&i| g[i].is_native()).collect();
        if !arcade.is_empty() {
            rows.push(arcade);
        }
        for era in Era::ALL {
            for s in parlor_import::systems::systems() {
                if looks::look(&s.id).era != era {
                    continue;
                }
                let r: Vec<usize> = idx.iter().copied().filter(|&i| g[i].system_id == s.id).collect();
                if !r.is_empty() {
                    rows.push(r);
                }
            }
        }
        let known: std::collections::HashSet<usize> = rows.iter().flatten().copied().collect();
        let rest: Vec<usize> = idx.into_iter().filter(|i| !known.contains(i)).collect();
        if !rest.is_empty() {
            rows.push(rest);
        }
        rows
    }

    fn move_focus(&mut self, n: Nav) {
        let rows = self.rows.clone();
        let total: usize = rows.iter().map(|r| r.len()).sum();
        if total == 0 {
            return;
        }
        self.focus = self.focus.min(total - 1);
        let (mut r, mut c, mut base) = (0, 0, 0);
        for (ri, row) in rows.iter().enumerate() {
            if self.focus < base + row.len() {
                r = ri;
                c = self.focus - base;
                break;
            }
            base += row.len();
        }
        let start = |ri: usize| rows[..ri].iter().map(|x| x.len()).sum::<usize>();
        let shelf = self.prefs.layout == Layout::Shelf;
        let list = self.prefs.layout == Layout::List;
        let cols = if shelf { usize::MAX } else if list { 1 } else { self.cols.max(1) };
        let new = match n {
            Nav::Left => (self.focus > 0 && !list).then(|| self.focus - 1),
            Nav::Right => (self.focus + 1 < total && !list).then(|| self.focus + 1),
            Nav::Up if shelf => (r > 0).then(|| start(r - 1) + c.min(rows[r - 1].len() - 1)),
            Nav::Down if shelf => (r + 1 < rows.len()).then(|| start(r + 1) + c.min(rows[r + 1].len() - 1)),
            Nav::Up => self.focus.checked_sub(cols),
            Nav::Down => (self.focus + cols < total).then(|| self.focus + cols),
            _ => None,
        };
        if let Some(f) = new {
            self.focus = f;
            self.scroll_to_focus = true;
        }
    }

    pub fn library_ui(&mut self, ui: &mut egui::Ui, ctx: &egui::Context, navs: &[Nav]) {
        let modal = !self.sheet_is_none() || self.import.is_some();
        let typing = ctx.egui_wants_keyboard_input();
        let mut act: Option<LibAct> = None;
        self.rows = self.visible();
        let order: Vec<usize> = self.rows.iter().flatten().copied().collect();
        if !modal {
            let mut keys = navs.to_vec();
            if !typing {
                ui.input(|i| {
                    for (k, n) in [(Key::ArrowUp, Nav::Up), (Key::ArrowDown, Nav::Down), (Key::ArrowLeft, Nav::Left), (Key::ArrowRight, Nav::Right)] {
                        if i.key_pressed(k) {
                            keys.push(n);
                        }
                    }
                    if i.key_pressed(Key::Enter) {
                        keys.push(Nav::Confirm);
                    }
                    if i.key_pressed(Key::F2) {
                        keys.push(Nav::Edit);
                    }
                    if i.key_pressed(Key::Space) {
                        keys.push(Nav::Alt);
                    }
                });
            }
            for n in keys {
                match n {
                    Nav::Up | Nav::Down | Nav::Left | Nav::Right => self.move_focus(n),
                    Nav::Confirm => act = order.get(self.focus).map(|&i| LibAct::Play(self.lib.games[i].id.clone())),
                    Nav::Alt => act = order.get(self.focus).map(|&i| LibAct::Fav(self.lib.games[i].id.clone())),
                    Nav::Edit => act = order.get(self.focus).map(|&i| LibAct::Edit(self.lib.games[i].id.clone())),
                    Nav::Prev | Nav::Next => self.cycle_scope(n == Nav::Next),
                    _ => {}
                }
            }
        } else if !navs.is_empty() || ui.input(|i| i.key_pressed(Key::Escape)) {
            if navs.contains(&Nav::Back) || ui.input(|i| i.key_pressed(Key::Escape)) {
                if let Sheet::Starter(_) = self.sheet {
                    self.prefs.first_run_done = true;
                    self.save_prefs();
                }
                if self.import.as_ref().map(|j| j.report.is_some()).unwrap_or(false) {
                    self.import = None;
                }
                self.sheet = Sheet::None;
            }
        }

        egui::Panel::top("top").frame(egui::Frame::new().fill(INK).inner_margin(egui::Margin::symmetric(18, 10))).show(ui, |ui| self.top_bar(ui, &mut act));
        egui::Panel::bottom("hints").frame(egui::Frame::new().fill(INK).inner_margin(egui::Margin::symmetric(18, 6))).show(ui, |ui| {
            ui.horizontal(|ui| {
                let hint = if self.pads.connected() > 0 {
                    crate::i18n::tr("A play    X edit    Y favorite    LB / RB switch shelf")
                } else {
                    crate::i18n::tr("Enter play    F2 edit    Space favorite    Esc back    drop files to add")
                };
                ui.label(RichText::new(hint).small().color(TEXT_FAINT));
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    ui.label(RichText::new(crate::i18n::fill("{n} games", &[("n", &self.lib.games.len().to_string())])).small().color(TEXT_FAINT));
                });
            });
        });
        egui::CentralPanel::default().frame(egui::Frame::new().fill(NAVY).inner_margin(egui::Margin::symmetric(18, 8))).show(ui, |ui| {
            if self.lib.games.is_empty() {
                self.empty_state(ui, &mut act);
            } else if order.is_empty() {
                ui.add_space(60.0);
                ui.vertical_centered(|ui| ui.label(RichText::new(crate::i18n::tr("Nothing matches. Try another search or shelf.")).color(TEXT_MUTED).size(17.0)));
            } else {
                match self.prefs.layout {
                    Layout::Shelf => self.shelves(ui, ctx, &mut act),
                    Layout::Grid => self.grid(ui, ctx, &mut act),
                    Layout::List => self.list(ui, &mut act),
                }
            }
        });
        let hovering = ui.input(|i| !i.raw.hovered_files.is_empty());
        if hovering {
            egui::Area::new(egui::Id::NULL.with("drop")).anchor(Align2::CENTER_CENTER, vec2(0.0, 0.0)).order(egui::Order::Foreground).show(ctx, |ui| {
                egui::Frame::new().fill(alpha(INK, 0.9)).stroke(Stroke::new(2.0, PINK)).corner_radius(CornerRadius::same(22)).inner_margin(egui::Margin::symmetric(40, 28)).show(ui, |ui| {
                    ui.label(RichText::new(crate::i18n::tr("Drop to add to your library")).size(22.0).color(CREAM));
                });
            });
        }
        self.sheets(ctx, &mut act);
        if let Some(a) = act {
            self.apply(a, ctx);
        }
    }

    fn cycle_scope(&mut self, fwd: bool) {
        let mut scopes = vec![Scope::All, Scope::Favorites, Scope::Recent];
        for s in self.present_systems() {
            scopes.push(Scope::System(s));
        }
        let i = scopes.iter().position(|s| *s == self.scope).unwrap_or(0);
        let n = scopes.len();
        self.scope = scopes[if fwd { (i + 1) % n } else { (i + n - 1) % n }].clone();
        self.focus = 0;
    }

    fn present_systems(&self) -> Vec<String> {
        parlor_import::systems::systems().iter().filter(|s| self.lib.games.iter().any(|g| g.system_id == s.id)).map(|s| s.id.clone()).collect()
    }

    fn top_bar(&mut self, ui: &mut egui::Ui, act: &mut Option<LibAct>) {
        ui.horizontal(|ui| {
            neon_text(ui, "Parlor", 40.0, PINK);
            ui.add_space(8.0);
            let search = egui::TextEdit::singleline(&mut self.query).hint_text(crate::i18n::tr("Search your games")).desired_width(240.0).margin(vec2(10.0, 6.0));
            if ui.add(search).changed() {
                self.focus = 0;
            }
            ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                ui.menu_button(crate::i18n::tr("Add"), |ui| {
                    if ui.button(crate::i18n::tr("Game files")).clicked() {
                        let exts = parlor_import::systems::importable_extensions();
                        let ext: Vec<&str> = exts.iter().map(|s| s.as_str()).chain(["zip"]).collect();
                        if let Some(f) = rfd::FileDialog::new().set_title(crate::i18n::tr("Add games")).add_filter(crate::i18n::tr("Games and archives"), &ext).pick_files() {
                            *act = Some(LibAct::Import(f));
                        }
                        ui.close();
                    }
                    if ui.button(crate::i18n::tr("A folder of games")).clicked() {
                        if let Some(f) = rfd::FileDialog::new().set_title(crate::i18n::tr("Add a folder of games")).pick_folder() {
                            *act = Some(LibAct::Import(vec![f]));
                        }
                        ui.close();
                    }
                    if self.catalog.is_some() && ui.button(crate::i18n::tr("Starter pack")).clicked() {
                        self.open_starter();
                        ui.close();
                    }
                });
                if ui.button(crate::i18n::tr("Account")).clicked() {
                    self.sheet = Sheet::Account;
                }
                if ui.button(crate::i18n::tr("Join a friend's game")).clicked() {
                    self.sheet = Sheet::Room;
                }
                for (l, name) in [(Layout::List, crate::i18n::tr("List")), (Layout::Grid, crate::i18n::tr("Grid")), (Layout::Shelf, crate::i18n::tr("Shelf"))] {
                    if ui.selectable_label(self.prefs.layout == l, name).clicked() {
                        self.prefs.layout = l;
                        self.focus = 0;
                        self.save_prefs();
                    }
                }
                egui::ComboBox::from_id_salt("sort").selected_text(self.prefs.sort.label()).show_ui(ui, |ui| {
                    for s in Sort::ALL {
                        if ui.selectable_value(&mut self.prefs.sort, s, s.label()).changed() {
                            self.save_prefs();
                        }
                    }
                });
            });
        });
        ui.add_space(4.0);
        egui::ScrollArea::horizontal().id_salt("chips").show(ui, |ui| {
            ui.horizontal(|ui| {
                let chip = |ui: &mut egui::Ui, s: &mut Self, label: &str, scope: Scope, color: Color32| {
                    let on = s.scope == scope;
                    let text = RichText::new(label).color(if on { INK } else { CREAM }).size(14.0);
                    let b = egui::Button::new(text).fill(if on { color } else { BOOTH }).corner_radius(CornerRadius::same(16)).stroke(Stroke::new(1.0, if on { color } else { LINE }));
                    if ui.add(b).clicked() {
                        s.scope = scope;
                        s.focus = 0;
                    }
                };
                chip(ui, self, crate::i18n::tr("All"), Scope::All, PINK);
                chip(ui, self, crate::i18n::tr("Favorites"), Scope::Favorites, PINK);
                chip(ui, self, crate::i18n::tr("Recent"), Scope::Recent, CYAN);
                if self.lib.games.iter().any(|g| g.is_native()) {
                    chip(ui, self, crate::i18n::tr("Arcade"), Scope::Arcade, VIOLET);
                }
                for id in self.present_systems() {
                    let (name, accent) = parlor_import::systems::system(&id).map(|s| (s.short_name.clone(), hex(&s.accent))).unwrap_or((id.clone(), CYAN));
                    chip(ui, self, &name, Scope::System(id), accent);
                }
                if let Scope::System(id) = self.scope.clone() {
                    if ui.small_button(crate::i18n::tr("About this system")).clicked() {
                        self.sheet = Sheet::Info(id);
                    }
                }
            });
        });
    }

    fn empty_state(&mut self, ui: &mut egui::Ui, act: &mut Option<LibAct>) {
        ui.add_space(ui.available_height() * 0.18);
        ui.vertical_centered(|ui| {
            neon_text(ui, crate::i18n::tr("Your parlor is empty"), 54.0, CYAN);
            ui.label(RichText::new(crate::i18n::tr("Add games you own, or start with the free starter pack.")).size(17.0).color(TEXT_MUTED));
            ui.add_space(14.0);
            ui.horizontal(|ui| {
                ui.add_space((ui.available_width() - 470.0).max(0.0) / 2.0);
                if ui.add(primary_button(crate::i18n::tr("Add game files"))).clicked() {
                    let exts = parlor_import::systems::importable_extensions();
                    let ext: Vec<&str> = exts.iter().map(|s| s.as_str()).chain(["zip"]).collect();
                    if let Some(f) = rfd::FileDialog::new().set_title(crate::i18n::tr("Add games")).add_filter(crate::i18n::tr("Games and archives"), &ext).pick_files() {
                        *act = Some(LibAct::Import(f));
                    }
                }
                if ui.button(crate::i18n::tr("Add a folder")).clicked() {
                    if let Some(f) = rfd::FileDialog::new().set_title(crate::i18n::tr("Add a folder of games")).pick_folder() {
                        *act = Some(LibAct::Import(vec![f]));
                    }
                }
                if self.catalog.is_some() && ui.button(crate::i18n::tr("Starter pack")).clicked() {
                    self.open_starter();
                }
            });
            ui.add_space(10.0);
            ui.label(RichText::new(crate::i18n::tr("You can also drop files or folders onto this window.")).small().color(TEXT_FAINT));
        });
    }

    fn shelves(&mut self, ui: &mut egui::Ui, ctx: &egui::Context, act: &mut Option<LibAct>) {
        let rows = self.rows.clone();
        let mut base = 0;
        egui::ScrollArea::vertical().auto_shrink([false, false]).show(ui, |ui| {
            // A Continue row: what was played last, across systems, when nothing narrows the view.
            let mut cont: Vec<usize> = (0..self.lib.games.len()).filter(|&i| self.lib.games[i].last_played_at.is_some()).collect();
            cont.sort_by_key(|&i| std::cmp::Reverse(self.lib.games[i].last_played_at));
            cont.truncate(8);
            if self.scope == Scope::All && self.query.is_empty() && !cont.is_empty() {
                shelf_head(ui, crate::i18n::tr("Continue"), crate::i18n::tr("Pick up where you left off."), CYAN);
                ui.horizontal(|ui| {
                    for &i in &cont {
                        let g = self.lib.games[i].clone();
                        self.card(ui, ctx, &g, usize::MAX, act);
                    }
                });
                ui.add_space(14.0);
            }
            for row in &rows {
                let sys = &self.lib.games[row[0]].system_id;
                let (title, sub, accent) = match parlor_import::systems::system(sys) {
                    Some(s) => (s.name.clone(), format!("{} \u{b7} {}", crate::i18n::tr(looks::look(sys).era.title()), looks::look(sys).years), hex(&s.accent)),
                    None => (crate::i18n::tr("Parlor Arcade").to_string(), crate::i18n::tr("Original games that ship with Parlor.").to_string(), PINK),
                };
                shelf_head(ui, &title, &sub, accent);
                egui::ScrollArea::horizontal().id_salt(format!("shelf-{sys}")).auto_shrink([false, true]).show(ui, |ui| {
                    ui.horizontal(|ui| {
                        for (c, &i) in row.iter().enumerate() {
                            let g = self.lib.games[i].clone();
                            self.card(ui, ctx, &g, base + c, act);
                        }
                    });
                });
                // The shelf board the cartridges stand on.
                let (r, _) = ui.allocate_exact_size(vec2(ui.available_width(), 6.0), Sense::hover());
                ui.painter().rect_filled(r, CornerRadius::same(3), alpha(LINE, 0.8));
                ui.add_space(18.0);
                base += row.len();
            }
        });
    }

    fn card(&mut self, ui: &mut egui::Ui, ctx: &egui::Context, g: &Game, flat: usize, act: &mut Option<LibAct>) {
        let look = looks::look(&g.system_id);
        let size = media::size_for(look, UNIT);
        let slot = vec2(size.x.max(120.0) + 8.0, UNIT * 1.12 + 40.0);
        let (rect, resp) = ui.allocate_exact_size(slot, Sense::click());
        let art = Rect::from_center_size(egui::pos2(rect.center().x, rect.min.y + UNIT * 0.58), size);
        let focused = flat != usize::MAX && flat == self.focus;
        if focused && std::mem::take(&mut self.scroll_to_focus) {
            resp.scroll_to_me(None);
        }
        if ui.is_rect_visible(rect) {
            let cover = self.cover(ctx, g);
            let p = ui.painter();
            let lift = if resp.hovered() || focused { -4.0 } else { 0.0 };
            media::paint_media(p, art.translate(vec2(0.0, lift)), look, cover, &g.title);
            if focused {
                p.rect_stroke(rect.shrink(1.0), CornerRadius::same(12), Stroke::new(2.5, CYAN), egui::StrokeKind::Inside);
            }
            let tr = Rect::from_min_size(egui::pos2(rect.min.x, art.max.y + 8.0), vec2(rect.width(), 18.0));
            p.text(tr.center_top(), Align2::CENTER_TOP, ellipsize(&g.title, 22), FontId::proportional(14.0), if focused { CREAM } else { Color32::from_rgb(0xD8, 0xDC, 0xF0) });
            if g.is_favorite {
                p.text(art.right_top() + vec2(-4.0, 2.0), Align2::RIGHT_TOP, "\u{2665}", FontId::proportional(18.0), PINK);
            }
        }
        if flat != usize::MAX && resp.clicked() {
            self.focus = flat;
        }
        if resp.double_clicked() {
            *act = Some(LibAct::Play(g.id.clone()));
        }
        self.context_menu(resp, g, act);
    }

    fn context_menu(&self, resp: egui::Response, g: &Game, act: &mut Option<LibAct>) {
        resp.context_menu(|ui| {
            if ui.button(crate::i18n::tr("Play")).clicked() {
                *act = Some(LibAct::Play(g.id.clone()));
                ui.close();
            }
            match crate::room::available(&g.core_id(), &g.system_id) {
                Ok(()) => {
                    if ui.button(crate::i18n::tr("Play with friends")).clicked() {
                        *act = Some(LibAct::Friends(g.id.clone()));
                        ui.close();
                    }
                }
                Err(why) => {
                    ui.add_enabled(false, egui::Button::new(crate::i18n::tr("Play with friends: not available"))).on_disabled_hover_text(why);
                }
            }
            if ui.button(crate::i18n::tr("A friend in a web browser")).clicked() {
                *act = Some(LibAct::Seat(g.id.clone()));
                ui.close();
            }
            if ui.button(if g.is_favorite { crate::i18n::tr("Remove from favorites") } else { crate::i18n::tr("Add to favorites") }).clicked() {
                *act = Some(LibAct::Fav(g.id.clone()));
                ui.close();
            }
            if ui.button(crate::i18n::tr("Edit")).clicked() {
                *act = Some(LibAct::Edit(g.id.clone()));
                ui.close();
            }
            if ui.button(crate::i18n::tr("Delete")).clicked() {
                *act = Some(LibAct::Delete(g.id.clone()));
                ui.close();
            }
        });
    }

    fn grid(&mut self, ui: &mut egui::Ui, ctx: &egui::Context, act: &mut Option<LibAct>) {
        let row = self.rows.first().cloned().unwrap_or_default();
        let cell = 150.0 * 1.0 + 28.0;
        self.cols = ((ui.available_width() / cell).floor() as usize).max(1);
        egui::ScrollArea::vertical().auto_shrink([false, false]).show(ui, |ui| {
            ui.horizontal_wrapped(|ui| {
                for (c, &i) in row.iter().enumerate() {
                    let g = self.lib.games[i].clone();
                    self.card(ui, ctx, &g, c, act);
                }
            });
        });
        // Wrapped cards are ~UNIT wide on average; keep the arrow-key stride matching what was drawn.
        let w = media::size_for(looks::look("nes"), UNIT).x.max(120.0) + 8.0 + ui.spacing().item_spacing.x;
        self.cols = ((ui.available_width() / w).floor() as usize).max(1);
    }

    fn list(&mut self, ui: &mut egui::Ui, act: &mut Option<LibAct>) {
        let row = self.rows.first().cloned().unwrap_or_default();
        egui::ScrollArea::vertical().auto_shrink([false, false]).show(ui, |ui| {
            for (c, &i) in row.iter().enumerate() {
                let g = self.lib.games[i].clone();
                let (rect, resp) = ui.allocate_exact_size(vec2(ui.available_width(), 46.0), Sense::click());
                let focused = c == self.focus;
                if focused && std::mem::take(&mut self.scroll_to_focus) {
                    resp.scroll_to_me(None);
                }
                let p = ui.painter();
                let bg = if focused { BOOTH_HI } else if resp.hovered() { BOOTH } else { Color32::TRANSPARENT };
                p.rect_filled(rect, CornerRadius::same(10), bg);
                if focused {
                    p.rect_stroke(rect, CornerRadius::same(10), Stroke::new(2.0, CYAN), egui::StrokeKind::Inside);
                }
                let look = looks::look(&g.system_id);
                media::paint_icon(p, egui::pos2(rect.min.x + 28.0, rect.center().y), 28.0, look, look_tint(&g));
                p.text(egui::pos2(rect.min.x + 60.0, rect.center().y), Align2::LEFT_CENTER, &g.title, FontId::proportional(16.0), CREAM);
                let sys = parlor_import::systems::system(&g.system_id).map(|s| s.name.clone()).unwrap_or_else(|| crate::i18n::tr("Parlor Arcade").into());
                p.text(egui::pos2(rect.max.x - 260.0, rect.center().y), Align2::LEFT_CENTER, sys, FontId::proportional(14.0), TEXT_MUTED);
                let played = if g.play_seconds >= 60.0 { format!("{} min", (g.play_seconds / 60.0).round() as u64) } else { String::new() };
                p.text(egui::pos2(rect.max.x - 50.0, rect.center().y), Align2::RIGHT_CENTER, played, FontId::proportional(13.0), TEXT_FAINT);
                if g.is_favorite {
                    p.text(egui::pos2(rect.max.x - 20.0, rect.center().y), Align2::CENTER_CENTER, "\u{2665}", FontId::proportional(18.0), PINK);
                }
                if resp.clicked() {
                    self.focus = c;
                }
                if resp.double_clicked() {
                    *act = Some(LibAct::Play(g.id.clone()));
                }
                self.context_menu(resp, &g, act);
            }
        });
    }

    fn sheets(&mut self, ctx: &egui::Context, act: &mut Option<LibAct>) {
        match &mut self.sheet {
            Sheet::None => {}
            Sheet::Account => self.ra_sheet(ctx),
            Sheet::Room => self.room_sheet(ctx),
            Sheet::Starter(sel) => {
                let Some(cat) = &self.catalog else { return };
                let have = Catalog::installed_ids(&self.lib);
                let mut go = false;
                let mut skip = false;
                egui::Window::new(crate::i18n::tr("Starter pack")).collapsible(false).resizable(false).anchor(Align2::CENTER_CENTER, vec2(0.0, 0.0)).show(ctx, |ui| {
                    ui.set_width(520.0);
                    ui.label(RichText::new(crate::i18n::tr("Free and open games to start with, from their authors. Pick the ones you want.")).color(TEXT_MUTED));
                    ui.add_space(6.0);
                    egui::ScrollArea::vertical().max_height(340.0).show(ui, |ui| {
                        for (i, e) in cat.entries.iter().enumerate() {
                            let installed = have.contains(&e.id);
                            ui.horizontal(|ui| {
                                ui.add_enabled(!installed, egui::Checkbox::new(&mut sel[i], ""));
                                ui.label(RichText::new(&e.title).color(CREAM));
                                let sys = parlor_import::systems::system(&e.system_id).map(|s| s.short_name.clone()).unwrap_or_else(|| "Parlor".into());
                                ui.label(RichText::new(if installed { format!("{sys}  \u{b7}  {}", crate::i18n::tr("added")) } else { sys }).small().color(TEXT_FAINT));
                            });
                        }
                    });
                    ui.add_space(8.0);
                    ui.horizontal(|ui| {
                        let n = sel.iter().filter(|s| **s).count();
                        if ui.add_enabled(n > 0, primary_button(crate::i18n::fill("Add {n}", &[("n", &n.to_string())]))).clicked() {
                            go = true;
                        }
                        if ui.button(crate::i18n::tr("Not now")).clicked() {
                            skip = true;
                        }
                    });
                });
                let picked: Vec<_> = cat.entries.iter().zip(sel.iter()).filter(|(_, s)| **s).map(|(e, _)| e.clone()).collect();
                if go {
                    let n = cat.install(&picked, &self.paths, &mut self.lib);
                    self.covers.clear();
                    self.prefs.first_run_done = true;
                    self.save_prefs();
                    self.sheet = Sheet::None;
                    self.say(crate::i18n::fill("Added {n} games.", &[("n", &n.to_string())]));
                } else if skip {
                    self.prefs.first_run_done = true;
                    self.save_prefs();
                    self.sheet = Sheet::None;
                }
            }
            Sheet::Edit(e) => {
                let Some(g) = self.lib.get(&e.id).cloned() else {
                    self.sheet = Sheet::None;
                    return;
                };
                let mut save = false;
                let mut cancel = false;
                let mut del = false;
                let cores = parlor_import::systems::cores_for(&g.system_id);
                egui::Window::new(crate::i18n::tr("Edit game")).collapsible(false).resizable(false).anchor(Align2::CENTER_CENTER, vec2(0.0, 0.0)).show(ctx, |ui| {
                    ui.set_width(420.0);
                    label_caps(ui, crate::i18n::tr("Title"));
                    ui.add(egui::TextEdit::singleline(&mut e.title).desired_width(f32::INFINITY));
                    ui.add_space(6.0);
                    label_caps(ui, crate::i18n::tr("Cover"));
                    ui.horizontal(|ui| {
                        if ui.button(crate::i18n::tr("Choose a picture")).clicked() {
                            if let Some(p) = rfd::FileDialog::new().add_filter(crate::i18n::tr("Images"), &["png", "jpg", "jpeg"]).pick_file() {
                                e.cover = Some(p);
                                e.reset_cover = false;
                            }
                        }
                        if ui.button(crate::i18n::tr("Use the original art")).clicked() {
                            e.cover = None;
                            e.reset_cover = true;
                        }
                        let note = match (&e.cover, e.reset_cover) {
                            (Some(p), _) => p.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default(),
                            (None, true) => crate::i18n::tr("will use the original art").into(),
                            _ => String::new(),
                        };
                        ui.label(RichText::new(note).small().color(TEXT_MUTED));
                    });
                    if cores.len() > 1 && !g.is_native() {
                        ui.add_space(6.0);
                        label_caps(ui, crate::i18n::tr("Core"));
                        egui::ComboBox::from_id_salt("core").selected_text(if e.core.is_empty() { crate::i18n::tr("System default").to_string() } else { e.core.clone() }).show_ui(ui, |ui| {
                            ui.selectable_value(&mut e.core, String::new(), crate::i18n::tr("System default"));
                            for c in &cores {
                                ui.selectable_value(&mut e.core, c.id.clone(), c.name.clone());
                            }
                        });
                    }
                    ui.add_space(12.0);
                    ui.horizontal(|ui| {
                        if ui.add(primary_button(crate::i18n::tr("Save"))).clicked() {
                            save = true;
                        }
                        if ui.button(crate::i18n::tr("Cancel")).clicked() {
                            cancel = true;
                        }
                        ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                            if ui.add(egui::Button::new(RichText::new(crate::i18n::tr("Delete")).color(RED))).clicked() {
                                del = true;
                            }
                        });
                    });
                });
                if save {
                    let st = EditState { id: e.id.clone(), title: e.title.trim().to_string(), core: e.core.clone(), cover: e.cover.clone(), reset_cover: e.reset_cover };
                    self.apply_edit(st);
                    self.sheet = Sheet::None;
                } else if cancel {
                    self.sheet = Sheet::None;
                } else if del {
                    self.sheet = Sheet::Delete(g.id);
                }
            }
            Sheet::Delete(id) => {
                let id = id.clone();
                let title = self.lib.get(&id).map(|g| g.title.clone()).unwrap_or_default();
                let mut yes = false;
                let mut no = false;
                egui::Window::new(crate::i18n::tr("Delete game")).collapsible(false).resizable(false).anchor(Align2::CENTER_CENTER, vec2(0.0, 0.0)).show(ctx, |ui| {
                    ui.set_width(380.0);
                    ui.label(RichText::new(crate::i18n::fill("Delete {title} from this computer?", &[("title", &title)])).size(17.0).color(CREAM));
                    ui.label(RichText::new(crate::i18n::tr("Its file, saves and save states are removed. This cannot be undone.")).color(TEXT_MUTED));
                    ui.add_space(8.0);
                    ui.horizontal(|ui| {
                        if ui.add(egui::Button::new(RichText::new(crate::i18n::tr("Delete")).color(INK).strong()).fill(RED)).clicked() {
                            yes = true;
                        }
                        if ui.button(crate::i18n::tr("Keep it")).clicked() {
                            no = true;
                        }
                    });
                });
                if yes {
                    self.lib.delete(&id);
                    self.covers.clear();
                    self.sheet = Sheet::None;
                    self.say(crate::i18n::fill("Deleted {title}.", &[("title", &title)]));
                } else if no {
                    self.sheet = Sheet::None;
                }
            }
            Sheet::Info(sys) => {
                let sys = sys.clone();
                let mut close = false;
                let count = self.lib.games.iter().filter(|g| g.system_id == sys).count();
                egui::Window::new(crate::i18n::tr("About this system")).collapsible(false).resizable(false).anchor(Align2::CENTER_CENTER, vec2(0.0, 0.0)).show(ctx, |ui| {
                    ui.set_width(480.0);
                    if let Some(s) = parlor_import::systems::system(&sys) {
                        let look = looks::look(&sys);
                        ui.horizontal(|ui| {
                            let size = media::size_for(look, 96.0);
                            let (r, _) = ui.allocate_exact_size(vec2(size.x.max(80.0), 110.0), Sense::hover());
                            media::paint_media(ui.painter(), Rect::from_center_size(r.center(), size), look, None, &s.short_name);
                            ui.vertical(|ui| {
                                ui.label(RichText::new(&s.name).size(22.0).color(hex(&s.accent)));
                                ui.label(RichText::new(format!("{}  \u{b7}  {}", crate::i18n::tr(look.era.title()), look.years)).small().color(TEXT_MUTED));
                                ui.label(RichText::new(crate::i18n::fill("{n} in your library", &[("n", &count.to_string())])).small().color(TEXT_FAINT));
                            });
                        });
                        ui.add_space(6.0);
                        ui.label(RichText::new(&s.summary).color(CREAM));
                        ui.label(RichText::new(crate::i18n::tr(look.era.blurb())).small().color(TEXT_MUTED));
                        ui.add_space(4.0);
                        label_caps(ui, crate::i18n::tr("Plays files ending in"));
                        ui.label(RichText::new(s.extensions.iter().map(|e| format!(".{e}")).collect::<Vec<_>>().join("  ")).color(TEXT_MUTED));
                        if !s.bios.note.is_empty() {
                            ui.add_space(4.0);
                            label_caps(ui, crate::i18n::tr("System files"));
                            ui.label(RichText::new(&s.bios.note).color(TEXT_MUTED));
                        }
                        if !s.status_note.is_empty() {
                            ui.add_space(4.0);
                            ui.label(RichText::new(&s.status_note).small().color(LILAC));
                        }
                    }
                    ui.add_space(8.0);
                    if ui.add(primary_button(crate::i18n::tr("Done"))).clicked() {
                        close = true;
                    }
                });
                if close {
                    self.sheet = Sheet::None;
                }
            }
        }
        let _ = act;
    }

    fn apply_edit(&mut self, e: EditState) {
        let covers = self.paths.covers();
        let starter = self.lib.get(&e.id).map(|g| g.starter_id.clone()).unwrap_or_default();
        let mut new_cover = None;
        if let Some(src) = &e.cover {
            if let Ok(bytes) = std::fs::read(src) {
                let ext = src.extension().map(|x| x.to_string_lossy().to_lowercase()).filter(|x| ["png", "jpg", "jpeg"].contains(&x.as_str())).unwrap_or_else(|| "png".into());
                let name = format!("{}.{ext}", e.id);
                let _ = std::fs::create_dir_all(&covers);
                if parlor_import::library::write_atomic(&covers.join(&name), &bytes).is_ok() {
                    new_cover = Some((name, true));
                }
            }
        } else if e.reset_cover {
            let entry = self.catalog.as_ref().and_then(|c| c.entries.iter().find(|x| x.id == starter).map(|x| (c, x.clone())));
            new_cover = Some(match entry.and_then(|(c, x)| c.write_cover(&x, &self.paths)) {
                Some(n) => (n, false),
                None => (String::new(), false),
            });
        }
        if let Some(g) = self.lib.get_mut(&e.id) {
            if !e.title.is_empty() {
                g.title = e.title;
            }
            g.core_override = e.core;
            if let Some((n, custom)) = new_cover {
                g.cover_file_name = n;
                g.cover_is_custom = custom;
            }
        }
        let _ = self.lib.save();
        self.covers.clear();
    }

    fn apply(&mut self, a: LibAct, ctx: &egui::Context) {
        match a {
            LibAct::Play(id) => self.play(&id, ctx),
            LibAct::Friends(id) => self.host_friends(&id),
            LibAct::Seat(id) => self.host_seat(&id, ctx),
            LibAct::Fav(id) => {
                if let Some(g) = self.lib.get_mut(&id) {
                    g.is_favorite = !g.is_favorite;
                }
                let _ = self.lib.save();
            }
            LibAct::Edit(id) => self.open_edit(&id),
            LibAct::Delete(id) => self.sheet = Sheet::Delete(id),
            LibAct::Import(p) => self.start_import(p),
        }
    }
}

enum LibAct {
    Play(String),
    Friends(String),
    Seat(String),
    Fav(String),
    Edit(String),
    Delete(String),
    Import(Vec<std::path::PathBuf>),
}

fn shelf_head(ui: &mut egui::Ui, title: &str, sub: &str, accent: Color32) {
    ui.add_space(6.0);
    ui.horizontal(|ui| {
        let (r, _) = ui.allocate_exact_size(vec2(5.0, 22.0), Sense::hover());
        ui.painter().rect_filled(r, CornerRadius::same(2), accent);
        ui.label(RichText::new(title).size(20.0).color(CREAM).strong());
        ui.label(RichText::new(sub).small().color(TEXT_FAINT));
    });
    ui.add_space(6.0);
}

fn look_tint(g: &Game) -> Color32 {
    parlor_import::systems::system(&g.system_id).map(|s| hex(&s.accent)).unwrap_or(PINK)
}

fn ellipsize(s: &str, n: usize) -> String {
    if s.chars().count() <= n {
        s.to_string()
    } else {
        let t: String = s.chars().take(n - 1).collect();
        format!("{t}\u{2026}")
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn long_titles_are_cut_with_an_ellipsis() {
        assert_eq!(ellipsize("Short", 22), "Short");
        let t = ellipsize("A very very long game title indeed", 12);
        assert_eq!(t.chars().count(), 12);
        assert!(t.ends_with('\u{2026}'));
    }
}
