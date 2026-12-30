// SPDX-License-Identifier: AGPL-3.0-or-later
//! The library screen, the same screen as Apple's `LibraryView.swift`: the room's backdrop, a header with round icon buttons and a capsule
//! search, system chips (narrow windows) or the sidebar (wide windows), the era strip, a Continue row of resume cards, and the games as
//! media shelves, a wall of cabinets, a cover grid or a list. Controller-first: every action has a pad button, a key and a click.
use crate::app::{App, EditState, Scope, Sheet};
use crate::cabinet;
use crate::console;
use crate::handheld;
use crate::looks::{self, Era};
use crate::media;
use crate::pad::Nav;
use crate::prefs::{Layout, Sort};
use crate::theme::*;
use crate::ui_kit::{self, ChipIcon, Glyph, SideIcon};
use eframe::egui::{self, pos2, vec2, Align, Align2, Color32, CornerRadius, FontId, Key, Rect, RichText, Sense, Stroke};
use parlor_import::library::Game;
use parlor_import::starter::Catalog;

const UNIT: f32 = 168.0;
/// Windows at least this wide get the sidebar (Mac and iPad); narrower ones get the chip row (iPhone).
const SIDEBAR_MIN_WIDTH: f32 = 860.0;
const ERAS: [Era; 5] = [Era::Bit8, Era::Bit16, Era::Bit3d, Era::Handheld, Era::Web];

/// One line or two of text, ellipsised at `max_rows`, drawn at `pos` (left aligned) or centred on `pos.x`. Returns its height.
fn title_text(p: &egui::Painter, pos: egui::Pos2, text: &str, width: f32, size: f32, color: Color32, center: bool, max_rows: usize) -> f32 {
    let mut job = egui::text::LayoutJob::simple(text.to_string(), FontId::proportional(size), color, width);
    job.wrap.max_rows = max_rows;
    if center {
        job.halign = Align::Center;
    }
    let galley = p.layout_job(job);
    let h = galley.size().y;
    p.galley(pos, galley, color);
    h
}

impl App {
    /// The games the current scope, search, era and sort show, grouped into rows (shelves) in reading order.
    fn visible(&self) -> Vec<Vec<usize>> {
        let q = self.query.trim().to_lowercase();
        let mut idx: Vec<usize> = (0..self.lib.games.len())
            .filter(|&i| {
                let g = &self.lib.games[i];
                (q.is_empty() || g.title.to_lowercase().contains(&q) || g.publisher.to_lowercase().contains(&q) || g.system_id.contains(&q))
                    && match &self.scope {
                        Scope::All => true,
                        Scope::Favorites => g.is_favorite,
                        Scope::Recent => g.last_played_at.is_some(),
                        Scope::Arcade => g.is_arcade() || g.is_native(),
                        Scope::System(s) => &g.system_id == s,
                    }
                    && self.era.map(|e| !g.is_native() && looks::look(&g.system_id).era == e).unwrap_or(true)
            })
            .collect();
        let g = &self.lib.games;
        match (self.prefs.sort, &self.scope) {
            (_, Scope::Recent) | (Sort::Recent, _) => idx.sort_by_key(|&i| std::cmp::Reverse(g[i].last_played_at.unwrap_or(0))),
            (Sort::Added, _) => idx.sort_by_key(|&i| std::cmp::Reverse(g[i].added_at)),
            (Sort::Played, _) => idx.sort_by(|&a, &b| g[b].play_seconds.partial_cmp(&g[a].play_seconds).unwrap_or(std::cmp::Ordering::Equal)),
            _ => idx.sort_by_key(|&i| g[i].sort_title()),
        }
        if self.prefs.layout != Layout::Shelf || self.scope == Scope::Recent {
            return vec![idx];
        }
        // Shelves: Parlor's own arcade first, then one shelf per system, oldest era first, systems in registry order.
        let mut rows: Vec<Vec<usize>> = vec![];
        let arcade: Vec<usize> = idx.iter().copied().filter(|&i| g[i].is_native()).collect();
        if !arcade.is_empty() {
            rows.push(arcade);
        }
        for era in Era::ALL.into_iter().chain([Era::Web]) {
            for s in parlor_import::systems::systems() {
                if looks::look(&s.id).era != era {
                    continue;
                }
                let r: Vec<usize> = idx.iter().copied().filter(|&i| g[i].system_id == s.id && !g[i].is_native()).collect();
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
        let shelf = self.prefs.layout == Layout::Shelf && rows.len() > 1;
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

    /// The scope's name, the title over the games in the wide layout (the sidebar's choice).
    fn scope_title(&self) -> String {
        match &self.scope {
            Scope::All => crate::i18n::tr("Library").to_string(),
            Scope::Favorites => crate::i18n::tr("Favorites").to_string(),
            Scope::Recent => crate::i18n::tr("Recently played").to_string(),
            Scope::Arcade => crate::i18n::tr("Parlor Arcade").to_string(),
            Scope::System(s) => parlor_import::systems::system(s).map(|x| x.name.clone()).unwrap_or_else(|| crate::i18n::tr("Library").to_string()),
        }
    }

    pub fn library_ui(&mut self, ui: &mut egui::Ui, ctx: &egui::Context, navs: &[Nav]) {
        let modal = !self.sheet_is_none() || self.import.is_some() || self.club.sheet;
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

        let full = ui.max_rect();
        ui_kit::paint_backdrop(ui.painter(), full, PINK);
        let side = self.prefs.sidebar && full.width() >= SIDEBAR_MIN_WIDTH && !self.lib.games.is_empty();
        let narrow_hints = full.width() < 720.0;
        egui::Panel::bottom("hints").frame(egui::Frame::new().inner_margin(egui::Margin::symmetric(18, 6))).show(ui, |ui| {
            ui.horizontal(|ui| {
                let hint = if self.pads.connected() > 0 {
                    crate::i18n::tr("A play    X edit    Y favorite    LB / RB switch shelf")
                } else {
                    crate::i18n::tr("Enter play    F2 edit    Space favorite    Esc back    drop files to add")
                };
                if !narrow_hints {
                    ui.label(RichText::new(hint).small().color(TEXT_FAINT));
                }
                ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
                    ui.label(RichText::new(crate::i18n::fill("{n} games", &[("n", &self.lib.games.len().to_string())])).small().color(TEXT_FAINT));
                });
            });
        });
        if side {
            egui::Panel::left("side")
                .frame(egui::Frame::new().inner_margin(egui::Margin { left: 14, right: 12, top: 8, bottom: 8 }).fill(alpha(INK, 0.55)))
                .exact_size(236.0)
                .resizable(false)
                .show(ui, |ui| self.sidebar(ui));
        }
        egui::Panel::top("top").frame(egui::Frame::new().inner_margin(egui::Margin::symmetric(18, 10))).show(ui, |ui| self.top_bar(ui, &mut act, side));
        egui::CentralPanel::default().frame(egui::Frame::new().inner_margin(egui::Margin { left: 18, right: 28, top: 8, bottom: 8 })).show(ui, |ui| {
            if self.lib.games.is_empty() {
                self.empty_state(ui, &mut act);
            } else if order.is_empty() {
                self.nothing_here(ui);
            } else {
                match self.prefs.layout {
                    Layout::Shelf if self.scope != Scope::Recent => self.shelves(ui, ctx, &mut act),
                    Layout::Wall => self.tile_grid(ui, ctx, &mut act, true),
                    Layout::List => self.list(ui, ctx, &mut act),
                    _ => self.tile_grid(ui, ctx, &mut act, false),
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

    fn pick_games(act: &mut Option<LibAct>) {
        let exts = parlor_import::systems::importable_extensions();
        let ext: Vec<&str> = exts.iter().map(|s| s.as_str()).chain(["zip"]).collect();
        if let Some(f) = rfd::FileDialog::new().set_title(crate::i18n::tr("Add games")).add_filter(crate::i18n::tr("Games and archives"), &ext).pick_files() {
            *act = Some(LibAct::Import(f));
        }
    }

    fn pick_folder(act: &mut Option<LibAct>) {
        if let Some(f) = rfd::FileDialog::new().set_title(crate::i18n::tr("Add a folder of games")).pick_folder() {
            *act = Some(LibAct::Import(vec![f]));
        }
    }

    /// The capsule search field (a clear button appears once there is text).
    fn search_field(&mut self, ui: &mut egui::Ui, width: f32) {
        let (rect, _) = ui.allocate_exact_size(vec2(width, 38.0), Sense::hover());
        let clear_w = if self.query.is_empty() { 0.0 } else { 30.0 };
        let inner = Rect::from_min_max(pos2(rect.left() + 40.0, rect.top() + 3.0), pos2(rect.right() - 12.0 - clear_w, rect.bottom() - 3.0));
        ui.painter().rect_filled(rect, CornerRadius::same(19), BOOTH);
        let te = egui::TextEdit::singleline(&mut self.query).frame(egui::Frame::new()).hint_text(crate::i18n::tr("Search your games")).desired_width(inner.width()).min_size(inner.size()).align(Align2::LEFT_CENTER);
        let r = ui.put(inner, te);
        if r.changed() {
            self.focus = 0;
        }
        let p = ui.painter();
        let ring = if r.has_focus() { Stroke::new(1.5, CYAN) } else { Stroke::new(1.0, alpha(LINE, 0.9)) };
        p.rect_stroke(rect, CornerRadius::same(19), ring, egui::StrokeKind::Inside);
        ui_kit::paint_glyph(p, pos2(rect.left() + 22.0, rect.center().y), 17.0, Glyph::Search, TEXT_MUTED);
        if !self.query.is_empty() {
            let cr = Rect::from_center_size(pos2(rect.right() - 22.0, rect.center().y), vec2(28.0, 28.0));
            let resp = ui.interact(cr, ui.scope_id().with("clear-search"), Sense::click());
            resp.widget_info(|| egui::WidgetInfo::labeled(egui::Role::Button, true, crate::i18n::tr("Clear search")));
            ui_kit::paint_glyph(ui.painter(), cr.center(), 17.0, Glyph::Clear, if resp.hovered() { CREAM } else { TEXT_MUTED });
            if resp.on_hover_cursor(egui::CursorIcon::PointingHand).clicked() {
                self.query.clear();
                self.focus = 0;
            }
        }
    }

    /// The round buttons, laid out right to left: layout and sort, add games, the starter games, and (narrow windows) join and settings.
    /// A phone-narrow window leaves the starter games to the add menu, so the buttons stay clear of the wordmark.
    fn header_buttons(&mut self, ui: &mut egui::Ui, act: &mut Option<LibAct>, side: bool) {
        let t = crate::i18n::tr;
        if !side {
            if ui_kit::icon_button(ui, Glyph::Gear, t("Settings"), false).clicked() {
                self.sheet = Sheet::Settings(Default::default());
            }
            if ui_kit::icon_button(ui, Glyph::PersonPlus, t("Join a friend's game"), false).clicked() {
                self.sheet = Sheet::Room;
            }
            if ui_kit::icon_button(ui, Glyph::Play, t("Start a lobby"), false).clicked() {
                self.start_lobby();
            }
        }
        if self.catalog.is_some() && (side || ui.available_width() > 260.0) && ui_kit::icon_button(ui, Glyph::Gift, t("Starter games"), false).clicked() {
            self.open_starter();
        }
        let add = ui_kit::icon_button(ui, Glyph::Plus, t("Add games"), false);
        egui::Popup::menu(&add).show(|ui| {
            if ui.button(t("Game files")).clicked() {
                Self::pick_games(act);
                ui.close();
            }
            if ui.button(t("A folder of games")).clicked() {
                Self::pick_folder(act);
                ui.close();
            }
            if self.catalog.is_some() && ui.button(t("Starter pack")).clicked() {
                self.open_starter();
                ui.close();
            }
            if ui.button(t("From RomM server")).clicked() {
                self.open_romm();
                ui.close();
            }
        });
        let g = match self.prefs.layout {
            Layout::Wall => Glyph::Wall,
            Layout::Grid => Glyph::Grid,
            Layout::List => Glyph::List,
            Layout::Shelf => Glyph::Shelf,
        };
        let lay = ui_kit::icon_button(ui, g, t("Layout and sort"), false);
        egui::Popup::menu(&lay).show(|ui| {
            label_caps(ui, t("Layout"));
            for (l, name) in [(Layout::Wall, t("Wall")), (Layout::Grid, t("Grid")), (Layout::List, t("List")), (Layout::Shelf, t("Shelf"))] {
                if ui.selectable_label(self.prefs.layout == l, name).clicked() {
                    self.prefs.layout = l;
                    self.focus = 0;
                    self.save_prefs();
                }
            }
            ui.separator();
            label_caps(ui, t("Sort"));
            for s in Sort::ALL {
                if ui.selectable_label(self.prefs.sort == s, s.label()).clicked() {
                    self.prefs.sort = s;
                    self.save_prefs();
                }
            }
            ui.separator();
            if ui.checkbox(&mut self.prefs.sidebar, t("Show sidebar")).changed() {
                self.save_prefs();
            }
        });
    }

    fn top_bar(&mut self, ui: &mut egui::Ui, act: &mut Option<LibAct>, side: bool) {
        let present = self.present_systems();
        let eras: Vec<Era> = ERAS.into_iter().filter(|e| present.iter().any(|s| looks::look(s).era == *e)).collect();
        let has_games = !self.lib.games.is_empty();
        if side {
            ui.horizontal(|ui| {
                ui.label(RichText::new(self.scope_title()).size(26.0).strong().color(CREAM));
                ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
                    self.header_buttons(ui, act, true);
                    self.search_field(ui, 300.0);
                });
            });
        } else {
            ui.horizontal(|ui| {
                neon_text(ui, "Parlor", 44.0, PINK);
                ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| self.header_buttons(ui, act, false));
            });
            if has_games {
                let w = ui.available_width();
                self.search_field(ui, w);
            }
            if has_games && self.shows_chips() {
                ui.add_space(2.0);
                self.chips(ui);
            }
        }
        if has_games && eras.len() > 1 {
            ui.add_space(2.0);
            let mut sel = self.era;
            if ui_kit::era_strip(ui, &mut sel, &eras) {
                self.era = sel;
                self.focus = 0;
            }
        }
    }

    /// Chips are worth showing once there is something to filter by.
    fn shows_chips(&self) -> bool {
        self.present_systems().len() > 1 || self.lib.games.iter().any(|g| g.is_native() || g.is_favorite)
    }

    fn chips(&mut self, ui: &mut egui::Ui) {
        let t = crate::i18n::tr;
        let has_played = self.lib.games.iter().any(|g| g.last_played_at.is_some());
        let has_fav = self.lib.games.iter().any(|g| g.is_favorite);
        let has_arcade = self.lib.games.iter().any(|g| g.is_native());
        let systems = self.present_systems();
        let out = egui::ScrollArea::horizontal().id_salt("chips").scroll_bar_visibility(egui::scroll_area::ScrollBarVisibility::AlwaysHidden).auto_shrink([false, true]).show(ui, |ui| {
            ui.horizontal(|ui| {
                let mut pick: Option<Scope> = None;
                if ui_kit::chip(ui, t("All"), ChipIcon::None, self.scope == Scope::All).clicked() {
                    pick = Some(Scope::All);
                }
                if has_played && ui_kit::chip(ui, t("Recent"), ChipIcon::None, self.scope == Scope::Recent).clicked() {
                    pick = Some(Scope::Recent);
                }
                if has_fav && ui_kit::chip(ui, t("Favorites"), ChipIcon::None, self.scope == Scope::Favorites).clicked() {
                    pick = Some(Scope::Favorites);
                }
                if has_arcade && ui_kit::chip(ui, t("Parlor Arcade"), ChipIcon::Dot(PINK), self.scope == Scope::Arcade).clicked() {
                    pick = Some(Scope::Arcade);
                }
                for id in &systems {
                    let Some(s) = parlor_import::systems::system(id) else { continue };
                    let look = looks::look(id);
                    if ui_kit::chip(ui, &s.short_name, ChipIcon::Media(look, hex(&s.accent)), self.scope == Scope::System(id.clone())).on_hover_text(s.name.as_str()).clicked() {
                        pick = Some(Scope::System(id.clone()));
                    }
                }
                if let Some(s) = pick {
                    self.scope = s;
                    self.focus = 0;
                }
            });
        });
        // A fade at the right edge says the row scrolls.
        let more = out.state.clamped_offset().x + out.inner_rect.width() < out.content_size.x - 1.0;
        if more {
            let r = Rect::from_min_max(pos2(out.inner_rect.right() - 48.0, out.inner_rect.top()), out.inner_rect.right_bottom());
            ui_kit::hgradient(ui.painter(), r, alpha(NAVY, 0.0), NAVY);
        }
    }

    /// The Mac and iPad sidebar: all games, recently played, favorites, the systems with counts, join and settings.
    fn sidebar(&mut self, ui: &mut egui::Ui) {
        let t = crate::i18n::tr;
        let games = &self.lib.games;
        let n_all = games.len();
        let n_recent = games.iter().filter(|g| g.last_played_at.is_some()).count();
        let n_fav = games.iter().filter(|g| g.is_favorite).count();
        let n_arcade = games.iter().filter(|g| g.is_native()).count();
        let systems = self.present_systems();
        let counts: Vec<usize> = systems.iter().map(|id| games.iter().filter(|g| &g.system_id == id).count()).collect();
        let mut pick: Option<Scope> = None;
        let mut sheet: Option<Sheet> = None;
        let mut start_lobby = false;
        ui.with_layout(egui::Layout::bottom_up(Align::Min), |ui| {
            ui.label(RichText::new(t("Free and open source")).small().color(TEXT_FAINT));
            if ui_kit::side_row(ui, SideIcon::Glyph(Glyph::Gear, VIOLET), t("Settings"), None, false).clicked() {
                sheet = Some(Sheet::Settings(Default::default()));
            }
            if ui_kit::side_row(ui, SideIcon::Glyph(Glyph::Play, CYAN), t("Start a lobby"), None, false).clicked() {
                start_lobby = true;
            }
            if ui_kit::side_row(ui, SideIcon::Glyph(Glyph::PersonPlus, CYAN), t("Join a friend"), None, false).clicked() {
                sheet = Some(Sheet::Room);
            }
            ui.separator();
            ui.with_layout(egui::Layout::top_down(Align::Min), |ui| {
                neon_text(ui, "Parlor", 40.0, PINK);
                ui.add_space(6.0);
                egui::ScrollArea::vertical().id_salt("side-scroll").auto_shrink([false, false]).show(ui, |ui| {
                    ui.spacing_mut().item_spacing.y = 2.0;
                    if ui_kit::side_row(ui, SideIcon::Glyph(Glyph::Library, PINK), t("All games"), Some(n_all), self.scope == Scope::All).clicked() {
                        pick = Some(Scope::All);
                    }
                    if ui_kit::side_row(ui, SideIcon::Glyph(Glyph::Clock, CYAN), t("Recently played"), Some(n_recent), self.scope == Scope::Recent).clicked() {
                        pick = Some(Scope::Recent);
                    }
                    if ui_kit::side_row(ui, SideIcon::Glyph(Glyph::Heart, RED), t("Favorites"), Some(n_fav), self.scope == Scope::Favorites).clicked() {
                        pick = Some(Scope::Favorites);
                    }
                    ui.add_space(10.0);
                    label_caps(ui, t("Systems"));
                    ui.add_space(2.0);
                    if n_arcade > 0 && ui_kit::side_row(ui, SideIcon::Dot(PINK), t("Parlor Arcade"), Some(n_arcade), self.scope == Scope::Arcade).clicked() {
                        pick = Some(Scope::Arcade);
                    }
                    for (id, n) in systems.iter().zip(&counts) {
                        let Some(s) = parlor_import::systems::system(id) else { continue };
                        let r = ui_kit::side_row(ui, SideIcon::Media(looks::look(id), hex(&s.accent)), &s.name, Some(*n), self.scope == Scope::System(id.clone()));
                        if r.clicked() {
                            pick = Some(Scope::System(id.clone()));
                        }
                        r.context_menu(|ui| {
                            if ui.button(crate::i18n::fill("About {name}", &[("name", &s.name)])).clicked() {
                                sheet = Some(Sheet::Info(id.clone()));
                                ui.close();
                            }
                        });
                    }
                });
            });
        });
        if let Some(s) = pick {
            self.scope = s;
            self.focus = 0;
        }
        if let Some(s) = sheet {
            self.sheet = s;
        }
        if start_lobby {
            self.start_lobby();
        }
    }

    fn empty_state(&mut self, ui: &mut egui::Ui, act: &mut Option<LibAct>) {
        let t = crate::i18n::tr;
        ui.add_space((ui.available_height() * 0.12).min(90.0));
        ui.vertical_centered(|ui| {
            // The empty wall's glyph: one dark cabinet, the way the wall will look.
            let (rect, _) = ui.allocate_exact_size(vec2(96.0 * cabinet::ASPECT * 1.7, 96.0 * 1.7), Sense::hover());
            cabinet::paint_cabinet(ui.painter(), rect, VIOLET, "", None, "", false);
            ui.add_space(10.0);
            ui.label(RichText::new(t("The wall is empty")).size(26.0).strong().color(CREAM));
            ui.label(RichText::new(t("Add games you own, or free homebrew. Drop files here or press Add.")).size(16.0).color(TEXT_MUTED));
            ui.add_space(14.0);
            ui.horizontal(|ui| {
                let want = if self.catalog.is_some() { 470.0 } else { 250.0 };
                ui.add_space((ui.available_width() - want).max(0.0) / 2.0);
                if ui.add(primary_button(t("Add games"))).clicked() {
                    Self::pick_games(act);
                }
                if ui.button(t("Add a folder")).clicked() {
                    Self::pick_folder(act);
                }
                if self.catalog.is_some() && ui.button(t("Add the starter games")).clicked() {
                    self.open_starter();
                }
            });
            ui.add_space(10.0);
            ui.label(RichText::new(t("You can also drop files or folders onto this window.")).small().color(TEXT_FAINT));
        });
    }

    fn nothing_here(&mut self, ui: &mut egui::Ui) {
        let t = crate::i18n::tr;
        ui.add_space(70.0);
        ui.vertical_centered(|ui| {
            ui.label(RichText::new(t("Nothing on this wall")).size(24.0).strong().color(CREAM));
            let msg = if self.query.trim().is_empty() { t("No games match this filter yet.").to_string() } else { crate::i18n::fill("No games match \u{201c}{q}\u{201d}.", &[("q", self.query.trim())]) };
            ui.label(RichText::new(msg).size(16.0).color(TEXT_MUTED));
        });
    }

    /// The icon, name, years, count and the About button above a system's shelf.
    fn system_head(&mut self, ui: &mut egui::Ui, sys: Option<&str>, count: usize) {
        ui.add_space(4.0);
        ui.horizontal(|ui| {
            match sys.and_then(|id| parlor_import::systems::system(id).map(|s| (id, s))) {
                Some((id, s)) => {
                    let look = looks::look(id);
                    let accent = hex(&s.accent);
                    let (r, _) = ui.allocate_exact_size(vec2(28.0, 28.0), Sense::hover());
                    media::paint_icon(ui.painter(), r.center(), 26.0, look, accent);
                    if look.voice == "bitmap" {
                        // Pixel-era systems: the short name lettered in capitals, the full name plain beside it.
                        ui.label(RichText::new(s.short_name.to_uppercase()).monospace().size(17.0).strong().color(CREAM));
                        head_note(ui, RichText::new(&s.name).size(13.0).color(TEXT_MUTED));
                    } else {
                        ui.label(RichText::new(&s.name).size(18.0).strong().color(CREAM));
                        ui.label(RichText::new(look.years.as_str()).monospace().size(12.5).color(TEXT_FAINT));
                    }
                    ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
                        ui.add_space(12.0);
                        if ui_kit::flat_icon(ui, Glyph::Info, &crate::i18n::fill("About {name}", &[("name", &s.name)]), 18.0).clicked() {
                            self.sheet = Sheet::Info(id.to_string());
                        }
                        ui.label(RichText::new(count.to_string()).monospace().size(12.5).color(TEXT_MUTED));
                    });
                }
                None => {
                    let (r, _) = ui.allocate_exact_size(vec2(28.0, 28.0), Sense::hover());
                    ui.painter().circle_filled(r.center(), 5.0, PINK);
                    ui.label(RichText::new(crate::i18n::tr("Parlor Arcade")).size(18.0).strong().color(CREAM));
                    head_note(ui, RichText::new(crate::i18n::tr("Original games that ship with Parlor.")).size(12.5).color(TEXT_FAINT));
                    ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
                        ui.add_space(12.0);
                        ui.label(RichText::new(count.to_string()).monospace().size(12.5).color(TEXT_MUTED));
                    });
                }
            }
        });
        ui.add_space(4.0);
    }

    fn shelves(&mut self, ui: &mut egui::Ui, ctx: &egui::Context, act: &mut Option<LibAct>) {
        let rows = self.rows.clone();
        let mut base = 0;
        egui::ScrollArea::vertical().auto_shrink([false, false]).show(ui, |ui| {
            // Continue: what was played last, across systems, when nothing narrows the view.
            let mut cont: Vec<usize> = (0..self.lib.games.len()).filter(|&i| self.lib.games[i].last_played_at.is_some()).collect();
            cont.sort_by_key(|&i| std::cmp::Reverse(self.lib.games[i].last_played_at));
            cont.truncate(8);
            if self.scope == Scope::All && self.query.is_empty() && self.era.is_none() && !cont.is_empty() {
                shelf_head(ui, crate::i18n::tr("Continue playing"), "", PINK);
                egui::ScrollArea::horizontal().id_salt("continue").auto_shrink([false, true]).scroll_bar_visibility(egui::scroll_area::ScrollBarVisibility::AlwaysHidden).show(ui, |ui| {
                    ui.horizontal(|ui| {
                        for &i in &cont {
                            let g = self.lib.games[i].clone();
                            self.continue_card(ui, ctx, &g, act);
                        }
                    });
                });
                ui.add_space(14.0);
            }
            for row in &rows {
                let first = &self.lib.games[row[0]];
                let native = first.is_native();
                let sys = first.system_id.clone();
                self.system_head(ui, if native { None } else { Some(sys.as_str()) }, row.len());
                egui::ScrollArea::horizontal().id_salt(format!("shelf-{sys}-{native}")).auto_shrink([false, true]).show(ui, |ui| {
                    ui.horizontal_top(|ui| {
                        for (c, &i) in row.iter().enumerate() {
                            let g = self.lib.games[i].clone();
                            if native {
                                self.arcade_tile(ui, ctx, &g, base + c, act);
                            } else {
                                self.card(ui, ctx, &g, base + c, act);
                            }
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

    /// A resume card: the cover, the title, "Resume" (ContinueCard).
    fn continue_card(&mut self, ui: &mut egui::Ui, ctx: &egui::Context, g: &Game, act: &mut Option<LibAct>) {
        let (rect, resp) = ui.allocate_exact_size(vec2(224.0, 84.0), Sense::click());
        resp.widget_info(|| egui::WidgetInfo::labeled(egui::Role::Button, true, crate::i18n::fill("Resume {title}", &[("title", &g.title)])));
        if ui.is_rect_visible(rect) {
            let cover = self.cover(ctx, g);
            let p = ui.painter();
            let hot = resp.hovered();
            let r = CornerRadius::same(R_CARD);
            p.rect_filled(rect, r, if hot { BOOTH_HI } else { BOOTH });
            p.rect_stroke(rect, r, Stroke::new(1.0, if hot { alpha(CYAN, 0.8) } else { alpha(LINE, 0.8) }), egui::StrokeKind::Inside);
            let art = Rect::from_min_size(rect.min + vec2(10.0, 10.0), vec2(64.0, 64.0));
            ui_kit::cover_tile(p, art, cover, &g.title, look_tint(g), 12.0, false);
            let x = art.right() + 12.0;
            let h = title_text(p, pos2(x, rect.top() + 14.0), &g.title, rect.right() - x - 10.0, 14.5, CREAM, false, 2);
            let y = rect.top() + 14.0 + h + 6.0;
            ui_kit::paint_glyph(p, pos2(x + 6.0, y + 7.0), 13.0, Glyph::Play, PINK);
            p.text(pos2(x + 18.0, y + 7.0), Align2::LEFT_CENTER, crate::i18n::tr("Resume"), FontId::proportional(12.5), PINK);
        }
        if resp.clone().on_hover_cursor(egui::CursorIcon::PointingHand).clicked() {
            *act = Some(LibAct::Play(g.id.clone()));
        }
        self.context_menu(resp, g, act);
    }

    /// Parlor Arcade games are a collection, not a console: plain cover tiles, not cartridges.
    fn arcade_tile(&mut self, ui: &mut egui::Ui, ctx: &egui::Context, g: &Game, flat: usize, act: &mut Option<LibAct>) {
        let (rect, resp) = ui.allocate_exact_size(vec2(134.0, 124.0 + 52.0), Sense::click());
        resp.widget_info(|| egui::WidgetInfo::labeled(egui::Role::Button, true, g.title.clone()));
        let focused = flat == self.focus;
        if focused && std::mem::take(&mut self.scroll_to_focus) {
            resp.scroll_to_me(None);
        }
        if ui.is_rect_visible(rect) {
            let cover = self.cover(ctx, g);
            let p = ui.painter();
            let lift = if resp.hovered() || focused { -4.0 } else { 0.0 };
            let art = Rect::from_min_size(rect.min + vec2(5.0, 6.0 + lift), vec2(124.0, 124.0));
            ui_kit::cover_tile(p, art, cover, &g.title, PINK, 12.0, false);
            if focused {
                p.rect_stroke(rect.shrink(1.0), CornerRadius::same(14), Stroke::new(2.5, CYAN), egui::StrokeKind::Inside);
            }
            title_text(p, pos2(art.left(), rect.top() + 6.0 + 124.0 + 8.0), &g.title, 124.0, 13.5, Color32::from_rgb(0xE6, 0xE1, 0xF4), false, 2);
            if g.is_favorite {
                ui_kit::paint_glyph(p, art.right_top() + vec2(-14.0, 14.0), 18.0, Glyph::Heart, PINK);
            }
        }
        if resp.clicked() {
            self.focus = flat;
        }
        if resp.double_clicked() {
            *act = Some(LibAct::Play(g.id.clone()));
        }
        self.context_menu(resp, g, act);
    }

    fn card(&mut self, ui: &mut egui::Ui, ctx: &egui::Context, g: &Game, flat: usize, act: &mut Option<LibAct>) {
        let look = looks::look(&g.system_id);
        let size = media::size_for(look, UNIT);
        let slot = vec2(size.x.max(120.0) + 8.0, UNIT * 1.12 + 52.0);
        let (rect, resp) = ui.allocate_exact_size(slot, Sense::click());
        resp.widget_info(|| egui::WidgetInfo::labeled(egui::Role::Button, true, g.title.clone()));
        let art = Rect::from_center_size(pos2(rect.center().x, rect.min.y + UNIT * 0.58), size);
        let focused = flat == self.focus;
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
            title_text(p, pos2(rect.center().x, art.max.y + 8.0), &g.title, rect.width() - 6.0, 13.5, if focused { CREAM } else { Color32::from_rgb(0xE6, 0xE1, 0xF4) }, true, 2);
            if g.is_favorite {
                ui_kit::paint_glyph(p, art.right_top() + vec2(-10.0, 10.0), 18.0, Glyph::Heart, PINK);
            }
        }
        if resp.clicked() {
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
            if self.prefs.remote_seat && ui.button(crate::i18n::tr("A friend in a web browser")).clicked() {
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

    /// The wall of cabinets (`wall`) or the cover grid, in rows of as many cells as fit the width.
    fn tile_grid(&mut self, ui: &mut egui::Ui, ctx: &egui::Context, act: &mut Option<LibAct>, wall: bool) {
        let row = self.rows.first().cloned().unwrap_or_default();
        let avail = ui.available_width() - 8.0;
        let gap = if wall { 18.0 } else { 16.0 };
        let (min_w, max_w) = if wall { (128.0f32, 190.0f32) } else { (150.0, 210.0) };
        let cols = (((avail + gap) / (min_w + gap)).floor() as usize).max(1);
        let cw = ((avail - gap * (cols as f32 - 1.0)) / cols as f32).clamp(min_w.min(avail), max_w);
        self.cols = cols;
        egui::ScrollArea::vertical().auto_shrink([false, false]).show(ui, |ui| {
            ui.add_space(4.0); // room for the first row's focus ring
            ui.spacing_mut().item_spacing = vec2(gap, if wall { 22.0 } else { 20.0 });
            for (ri, chunk) in row.chunks(cols).enumerate() {
                // A row of small machines is only as tall as its tallest one.
                let top = chunk.iter().map(|&i| handheld::headroom(&self.lib.games[i].system_id)).fold(f32::MAX, f32::min);
                ui.horizontal_top(|ui| {
                    for (ci, &i) in chunk.iter().enumerate() {
                        let g = self.lib.games[i].clone();
                        let flat = ri * cols + ci;
                        if wall {
                            self.wall_cell(ui, ctx, &g, flat, cw, top, act);
                        } else {
                            self.grid_cell(ui, ctx, &g, flat, cw, act);
                        }
                    }
                });
            }
            ui.add_space(12.0);
        });
    }

    fn cell_input(&mut self, resp: &egui::Response, g: &Game, flat: usize, act: &mut Option<LibAct>) {
        if resp.clicked() {
            self.focus = flat;
        }
        if resp.double_clicked() {
            *act = Some(LibAct::Play(g.id.clone()));
        }
    }

    /// A cabinet on the wall: the cover on its screen, the title under it (WallCell). `top` is the empty space cut off the cell, in grid units.
    #[allow(clippy::too_many_arguments)]
    fn wall_cell(&mut self, ui: &mut egui::Ui, ctx: &egui::Context, g: &Game, flat: usize, cw: f32, top: f32, act: &mut Option<LibAct>) {
        let cab_h = cw / cabinet::ASPECT - top * cw / 100.0;
        let (rect, resp) = ui.allocate_exact_size(vec2(cw, cab_h + 8.0 + 36.0), Sense::click());
        resp.widget_info(|| egui::WidgetInfo::labeled(egui::Role::Button, true, g.title.clone()));
        let focused = flat == self.focus;
        if focused && std::mem::take(&mut self.scroll_to_focus) {
            resp.scroll_to_me(None);
        }
        if ui.is_rect_visible(rect) {
            let cover = self.cover(ctx, g);
            let p = ui.painter();
            let lit = resp.hovered() || focused;
            let sys = parlor_import::systems::system(&g.system_id);
            let color = sys.map(|s| hex(&s.accent)).unwrap_or(PINK);
            let label = sys.map(|s| s.short_name.clone()).unwrap_or_else(|| crate::i18n::tr("Arcade").to_string());
            // Every piece fills the cabinet's cell, so a handheld in a row of cabinets lines up with them.
            let cab = Rect::from_min_max(pos2(rect.left(), rect.top() + cab_h - cw / cabinet::ASPECT), pos2(rect.left() + cw, rect.top() + cab_h));
            let kind = handheld::piece_for(&g.system_id);
            let shadow_w = if let handheld::Piece::Handheld(f) = kind { cw * console::art(f.art_id()).width() / 100.0 } else { cw };
            cabinet::floor_shadow(p, pos2(cab.center().x, cab.bottom() + 1.0), shadow_w);
            // Handhelds and console sets (TV, console, pad) stand in the cabinet's cell; only the Arcade shelf keeps the cabinet.
            let piece = match kind {
                handheld::Piece::Cabinet => {
                    cabinet::paint_cabinet(p, cab, color, &label, cover, &g.title, lit);
                    cab
                }
                handheld::Piece::Handheld(form) => console::paint_art(p, cab, console::art(form.art_id()), color, cover, &g.title, lit),
                handheld::Piece::Console(form) => console::paint_art(p, cab, console::art(form.art_id()), color, cover, &g.title, lit),
            };
            if focused {
                p.rect_stroke(piece.expand(3.0), CornerRadius::same(10), Stroke::new(2.5, CYAN), egui::StrokeKind::Outside);
            }
            title_text(p, pos2(rect.center().x, cab.bottom() + 8.0), &g.title, cw - 4.0, 13.5, if lit { CREAM } else { Color32::from_rgb(0xE6, 0xE1, 0xF4) }, true, 2);
            if g.is_favorite {
                ui_kit::paint_glyph(p, rect.right_top() + vec2(-10.0, 10.0), 16.0, Glyph::Heart, PINK);
            }
        }
        self.cell_input(&resp, g, flat, act);
        self.context_menu(resp, g, act);
    }

    /// A cover card: the cover, the title, the system dot and name (CoverCard).
    fn grid_cell(&mut self, ui: &mut egui::Ui, ctx: &egui::Context, g: &Game, flat: usize, cw: f32, act: &mut Option<LibAct>) {
        let (rect, resp) = ui.allocate_exact_size(vec2(cw, cw + 8.0 + 38.0 + 18.0), Sense::click());
        resp.widget_info(|| egui::WidgetInfo::labeled(egui::Role::Button, true, g.title.clone()));
        let focused = flat == self.focus;
        if focused && std::mem::take(&mut self.scroll_to_focus) {
            resp.scroll_to_me(None);
        }
        if ui.is_rect_visible(rect) {
            let cover = self.cover(ctx, g);
            let p = ui.painter();
            let lift = if resp.hovered() || focused { -4.0 } else { 0.0 };
            let art = Rect::from_min_size(rect.min + vec2(0.0, lift), vec2(cw, cw));
            ui_kit::cover_tile(p, art, cover, &g.title, look_tint(g), R_CARD as f32, true);
            if focused {
                p.rect_stroke(rect.expand(3.0), CornerRadius::same(18), Stroke::new(2.5, CYAN), egui::StrokeKind::Outside);
            }
            let y = rect.top() + cw + 8.0;
            title_text(p, pos2(rect.left() + 2.0, y), &g.title, cw - 4.0, 14.0, CREAM, false, 2);
            let sys = parlor_import::systems::system(&g.system_id);
            let short = sys.map(|s| s.short_name.clone()).unwrap_or_else(|| crate::i18n::tr("Arcade").to_string());
            p.circle_filled(pos2(rect.left() + 5.0, y + 46.0), 3.0, look_tint(g));
            p.text(pos2(rect.left() + 13.0, y + 46.0), Align2::LEFT_CENTER, short, FontId::proportional(12.0), TEXT_MUTED);
            if g.is_favorite {
                ui_kit::paint_glyph(p, art.right_top() + vec2(-14.0, 14.0), 18.0, Glyph::Heart, PINK);
            }
        }
        self.cell_input(&resp, g, flat, act);
        self.context_menu(resp, g, act);
    }

    /// The list: cover, title, system dot and name, year and publisher, favorite heart, chevron (GameRow).
    fn list(&mut self, ui: &mut egui::Ui, ctx: &egui::Context, act: &mut Option<LibAct>) {
        let row = self.rows.first().cloned().unwrap_or_default();
        egui::ScrollArea::vertical().auto_shrink([false, false]).show(ui, |ui| {
            ui.spacing_mut().item_spacing.y = 0.0;
            for (c, &i) in row.iter().enumerate() {
                let g = self.lib.games[i].clone();
                let (rect, resp) = ui.allocate_exact_size(vec2(ui.available_width(), 66.0), Sense::click());
                resp.widget_info(|| egui::WidgetInfo::labeled(egui::Role::Button, true, g.title.clone()));
                let focused = c == self.focus;
                if focused && std::mem::take(&mut self.scroll_to_focus) {
                    resp.scroll_to_me(None);
                }
                if ui.is_rect_visible(rect) {
                    let cover = self.cover(ctx, &g);
                    let p = ui.painter();
                    let bg = if focused { BOOTH_HI } else if resp.hovered() { alpha(BOOTH, 0.9) } else { Color32::TRANSPARENT };
                    p.rect_filled(rect.shrink2(vec2(0.0, 2.0)), CornerRadius::same(R_SMALL), bg);
                    if focused {
                        p.rect_stroke(rect.shrink2(vec2(0.0, 2.0)), CornerRadius::same(R_SMALL), Stroke::new(2.0, CYAN), egui::StrokeKind::Inside);
                    }
                    let art = Rect::from_min_size(pos2(rect.left() + 8.0, rect.center().y - 27.0), vec2(54.0, 54.0));
                    ui_kit::cover_tile(p, art, cover, &g.title, look_tint(&g), 10.0, false);
                    let x = art.right() + 14.0;
                    let right_pad = 70.0;
                    title_text(p, pos2(x, rect.center().y - 19.0), &g.title, rect.right() - x - right_pad, 15.0, CREAM, false, 1);
                    let sys = parlor_import::systems::system(&g.system_id);
                    let short = sys.map(|s| s.short_name.clone()).unwrap_or_else(|| crate::i18n::tr("Arcade").to_string());
                    p.circle_filled(pos2(x + 3.5, rect.center().y + 12.0), 3.5, look_tint(&g));
                    let meta = [g.release_year.map(|y| y.to_string()), (!g.publisher.is_empty()).then(|| g.publisher.clone())].into_iter().flatten().collect::<Vec<_>>().join(" \u{b7} ");
                    let line = if meta.is_empty() { short } else { format!("{short}   {meta}") };
                    p.with_clip_rect(Rect::from_min_max(pos2(x, rect.top()), pos2(rect.right() - right_pad, rect.bottom()))).text(pos2(x + 12.0, rect.center().y + 12.0), Align2::LEFT_CENTER, line, FontId::proportional(12.5), TEXT_MUTED);
                    if g.is_favorite {
                        ui_kit::paint_glyph(p, pos2(rect.right() - 46.0, rect.center().y), 17.0, Glyph::Heart, PINK);
                    }
                    ui_kit::paint_glyph(p, pos2(rect.right() - 18.0, rect.center().y), 18.0, Glyph::Chevron, TEXT_FAINT);
                    p.line_segment([pos2(art.right() + 14.0, rect.bottom() - 0.5), pos2(rect.right(), rect.bottom() - 0.5)], Stroke::new(0.5, alpha(LINE, 0.5)));
                }
                self.cell_input(&resp, &g, c, act);
                self.context_menu(resp, &g, act);
            }
        });
    }

    fn sheets(&mut self, ctx: &egui::Context, act: &mut Option<LibAct>) {
        match &mut self.sheet {
            Sheet::None => {}
            Sheet::Account => self.ra_sheet(ctx),
            Sheet::Settings(_) => self.settings_sheet(ctx),
            Sheet::Room => self.room_sheet(ctx),
            Sheet::Romm => self.romm_sheet(ctx),
            Sheet::Starter(sel) => {
                let Some(cat) = &self.catalog else { return };
                let have = Catalog::installed_ids(&self.lib);
                let mut go = false;
                let mut skip = false;
                ui_kit::sheet_window(ctx, crate::i18n::tr("Starter pack")).show(ctx, |ui| {
                    ui_kit::sheet_title(ui, crate::i18n::tr("Starter pack"));
                    ui.set_width(520.0);
                    ui.label(RichText::new(crate::i18n::tr("Free and open games to start with, from their authors. Pick the ones you want.")).color(TEXT_MUTED));
                    ui.add_space(6.0);
                    egui::ScrollArea::vertical().max_height((ctx.content_rect().height() - 330.0).max(200.0)).show(ui, |ui| {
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
                let mut identify: Option<bool> = None;
                let cores = parlor_import::systems::cores_for(&g.system_id);
                let has_last_frame = self.paths.last_frame(&g.id).exists();
                ui_kit::sheet_window(ctx, crate::i18n::tr("Edit game")).show(ctx, |ui| {
                    ui_kit::sheet_title(ui, crate::i18n::tr("Edit game"));
                    ui.set_width(460.0);
                    label_caps(ui, crate::i18n::tr("Title"));
                    ui.add(egui::TextEdit::singleline(&mut e.title).desired_width(f32::INFINITY));
                    ui.add_space(6.0);
                    ui.columns(2, |cols| {
                        label_caps(&mut cols[0], crate::i18n::tr("Publisher"));
                        cols[0].add(egui::TextEdit::singleline(&mut e.publisher).desired_width(f32::INFINITY));
                        label_caps(&mut cols[1], crate::i18n::tr("Year"));
                        cols[1].add(egui::TextEdit::singleline(&mut e.year).char_limit(4).desired_width(f32::INFINITY));
                    });
                    ui.add_space(6.0);
                    label_caps(ui, crate::i18n::tr("Notes"));
                    ui.add(egui::TextEdit::multiline(&mut e.notes).desired_rows(3).desired_width(f32::INFINITY));
                    ui.add_space(6.0);
                    ui.checkbox(&mut e.favorite, crate::i18n::tr("Favorite"));
                    ui.add_space(6.0);
                    label_caps(ui, crate::i18n::tr("Game database"));
                    let busy = self.ident.is_some();
                    ui.horizontal_wrapped(|ui| {
                        if !g.is_native() && g.starter_id.is_empty() {
                            if ui.add_enabled(!busy, egui::Button::new(crate::i18n::tr("Identify"))).clicked() {
                                identify = Some(false);
                            }
                            if ui.add_enabled(!busy && !g.database_title.is_empty(), egui::Button::new(crate::i18n::tr("Fetch artwork"))).clicked() {
                                identify = Some(true);
                            }
                        }
                        let line = if g.identified && !g.database_title.is_empty() { crate::i18n::fill("Identified as {name}", &[("name", &g.database_title)]) } else { crate::i18n::tr("Not identified yet").to_string() };
                        ui.label(RichText::new(line).small().color(TEXT_MUTED));
                    });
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
                            e.last_frame_cover = false;
                        }
                        if has_last_frame && ui.button(crate::i18n::tr("Use the last frame")).clicked() {
                            e.cover = None;
                            e.reset_cover = false;
                            e.last_frame_cover = true;
                        }
                        let note = match (&e.cover, e.reset_cover) {
                            _ if e.last_frame_cover => crate::i18n::tr("will use the last frame").into(),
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
                    let st = EditState { id: e.id.clone(), title: e.title.trim().to_string(), core: e.core.clone(), cover: e.cover.clone(), reset_cover: e.reset_cover, publisher: e.publisher.trim().to_string(), year: e.year.trim().to_string(), notes: e.notes.clone(), favorite: e.favorite, last_frame_cover: e.last_frame_cover };
                    self.apply_edit(st);
                    self.sheet = Sheet::None;
                } else if cancel {
                    self.sheet = Sheet::None;
                } else if del {
                    self.sheet = Sheet::Delete(g.id.clone());
                }
                if let Some(art_only) = identify {
                    self.start_identify(&g.id, art_only);
                }
            }
            Sheet::Delete(id) => {
                let id = id.clone();
                let title = self.lib.get(&id).map(|g| g.title.clone()).unwrap_or_default();
                let mut yes = false;
                let mut no = false;
                ui_kit::sheet_window(ctx, crate::i18n::tr("Delete game")).show(ctx, |ui| {
                    ui_kit::sheet_title(ui, crate::i18n::tr("Delete game"));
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
                ui_kit::sheet_window(ctx, crate::i18n::tr("About this system")).show(ctx, |ui| {
                    ui_kit::sheet_title(ui, crate::i18n::tr("About this system"));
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
        } else if e.last_frame_cover {
            let src = self.paths.last_frame(&e.id);
            if let Ok(bytes) = std::fs::read(&src) {
                let name = format!("{}.jpg", e.id);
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
            g.publisher = e.publisher;
            g.release_year = e.year.parse::<i32>().ok().filter(|y| (1950..=2100).contains(y));
            g.notes = e.notes;
            g.is_favorite = e.favorite;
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

/// The quiet note beside a shelf's name, cut short so it never runs under the count and the info button.
fn head_note(ui: &mut egui::Ui, text: RichText) {
    let w = (ui.available_width() - 76.0).max(0.0);
    ui.scope(|ui| {
        ui.set_max_width(w);
        ui.add(egui::Label::new(text).truncate());
    });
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
