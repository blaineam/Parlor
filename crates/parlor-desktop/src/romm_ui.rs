// SPDX-License-Identifier: AGPL-3.0-or-later
//! The RomM sheet (docs/ROMM.md): connect to a RomM server you run yourself, browse its platforms and games with RomM's own covers, and
//! download one when you open it, then it plays like any local game. A game not on this computer is "cloud-only": it lives on the server
//! until opened. Every network call goes from this computer to the address the owner typed; nothing goes through any Parlor server.
use crate::app::{App, Sheet};
use crate::i18n::{fill, tr};
use crate::romm::{self, Address, AddressError, Client, Platform, Rom, RommError};
use crate::theme::*;
use crate::ui_kit;
use eframe::egui::{self, pos2, vec2, Align2, Color32, CornerRadius, FontId, Rect, RichText, Sense, TextureHandle};
use parlor_import::import::{import_paths, Progress};
use parlor_import::library::{Game, Library};
use std::collections::HashMap;
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};
use std::sync::mpsc::{channel, Receiver, Sender};
use std::sync::Arc;
use std::time::{Duration, Instant};

const CARD_W: f32 = 124.0;
const COVER_H: f32 = 150.0;
const MAX_COVER_THREADS: usize = 4;

type Connected = Result<(Client, Vec<Platform>, String), RommError>;
type Listed = (u64, bool, Result<romm::Page, RommError>);

enum Cover {
    Loading,
    Missing,
    Tex(TextureHandle),
}

struct Download {
    progress: Arc<AtomicU32>,
    cancel: Arc<AtomicBool>,
    rx: Receiver<Result<(parlor_import::import::Report, Option<Vec<u8>>), RommError>>,
    rom: Rom,
}

pub struct RommUi {
    pub address: String,
    pub user: String,
    pub pass: String,
    error: Option<String>,
    confirm_disconnect: bool,
    client: Option<Client>,
    version: String,
    connecting: Option<Receiver<Connected>>,
    platforms: Vec<Platform>,
    selected: Option<i64>,
    search: String,
    sent_search: String,
    search_edited: Option<Instant>,
    items: Vec<Rom>,
    total: i64,
    consumed: u32,
    generation: u64,
    listing: Option<Receiver<Listed>>,
    covers: HashMap<i64, Cover>,
    cover_tx: Sender<(i64, Option<Vec<u8>>)>,
    cover_rx: Receiver<(i64, Option<Vec<u8>>)>,
    cover_threads: usize,
    downloads: HashMap<i64, Download>,
    failures: HashMap<i64, String>,
    message: Option<(String, Instant)>,
}

impl Default for RommUi {
    fn default() -> Self {
        RommUi::new()
    }
}

pub fn error_text(e: &RommError) -> String {
    match e {
        RommError::NotRomm => tr("That address answered, but it doesn't look like a RomM server.").into(),
        RommError::Unreachable(d) => fill("Couldn't reach the server: {detail}", &[("detail", d)]),
        RommError::BadCredentials => tr("The user name or password isn't right. If your RomM only signs in with SSO, create a local user for Parlor in RomM.").into(),
        RommError::AccountDisabled => tr("That RomM account is disabled.").into(),
        RommError::Forbidden => tr("That RomM account can't view games (it needs the View ROMs and View platforms permissions).").into(),
        RommError::NoFile => tr("RomM has no file for this game.").into(),
        RommError::Server(c) => fill("The server answered with an error ({code}).", &[("code", &c.to_string())]),
        RommError::BadResponse => tr("The server's answer wasn't what RomM sends. Check the address (and the path, if RomM is behind a proxy).").into(),
        RommError::Cancelled => tr("Cancelled.").into(),
    }
}

pub fn address_error_text(e: &AddressError) -> String {
    match e {
        AddressError::Empty => tr("Type the address of your RomM server.").into(),
        AddressError::Invalid => tr("That doesn't look like a web address.").into(),
        AddressError::UnsupportedScheme => tr("Use an http:// or https:// address.").into(),
        AddressError::CredentialsInUrl => tr("Leave the user name and password out of the address; type them in their own fields.").into(),
        AddressError::PlainHttp(h) => fill("{host} is not on your local network, so Parlor needs https:// to protect your password.", &[("host", h)]),
    }
}

fn cut(s: &str, n: usize) -> String {
    if s.chars().count() <= n {
        s.to_string()
    } else {
        format!("{}\u{2026}", s.chars().take(n - 1).collect::<String>().trim_end())
    }
}

impl RommUi {
    pub fn new() -> RommUi {
        let (cover_tx, cover_rx) = channel();
        RommUi {
            address: String::new(),
            user: String::new(),
            pass: String::new(),
            error: None,
            confirm_disconnect: false,
            client: None,
            version: String::new(),
            connecting: None,
            platforms: vec![],
            selected: None,
            search: String::new(),
            sent_search: String::new(),
            search_edited: None,
            items: vec![],
            total: 0,
            consumed: 0,
            generation: 0,
            listing: None,
            covers: HashMap::new(),
            cover_tx,
            cover_rx,
            cover_threads: 0,
            downloads: HashMap::new(),
            failures: HashMap::new(),
            message: None,
        }
    }

    fn reset_list(&mut self) {
        self.items.clear();
        self.total = 0;
        self.consumed = 0;
        self.generation += 1;
        self.listing = None;
    }

    fn visible(roms: Vec<Rom>) -> Vec<Rom> {
        roms.into_iter().filter(|r| r.is_downloadable() && romm::system_id(&r.platform_slug).is_some()).collect()
    }

    fn request_list(&mut self, append: bool) {
        let Some(c) = self.client.clone() else { return };
        if self.listing.is_some() {
            return;
        }
        if !append {
            self.reset_list();
        }
        self.sent_search = self.search.clone();
        let (platform, search, offset, gen) = (self.selected, self.search.clone(), self.consumed, self.generation);
        let (tx, rx) = channel();
        self.listing = Some(rx);
        std::thread::spawn(move || {
            let _ = tx.send((gen, append, c.roms(platform, &search, offset)));
        });
    }

    fn connect(&mut self) {
        self.error = None;
        let addr = match Address::parse(&self.address) {
            Ok(a) => a,
            Err(e) => {
                self.error = Some(address_error_text(&e));
                return;
            }
        };
        let (user, pass) = (self.user.trim().to_string(), self.pass.clone());
        if user.is_empty() || pass.is_empty() {
            self.error = Some(tr("Type your RomM user name and password.").into());
            return;
        }
        self.start_connect(Client::new(addr, &user, &pass));
    }

    fn start_connect(&mut self, c: Client) {
        let (tx, rx) = channel();
        self.connecting = Some(rx);
        std::thread::spawn(move || {
            let r = c.heartbeat().and_then(|v| {
                c.sign_in()?;
                Ok((v, c.platforms()?))
            });
            let _ = tx.send(r.map(|(v, p)| (c, p, v)));
        });
    }

    fn drop_connection(&mut self) {
        self.client = None;
        self.platforms.clear();
        self.covers.clear();
        self.failures.clear();
        self.selected = None;
        self.search.clear();
        self.reset_list();
    }
}

impl App {
    /// Opens the RomM sheet; when a server is saved, signs in again with the password from the system credential store.
    pub fn open_romm(&mut self) {
        self.sheet = Sheet::Romm;
        let r = &mut self.romm;
        if r.client.is_none() && r.connecting.is_none() && !self.prefs.romm_address.is_empty() {
            if let Ok(a) = Address::parse(&self.prefs.romm_address) {
                match romm::load_password(&a.base()) {
                    Some(p) => {
                        r.address = self.prefs.romm_address.clone();
                        r.user = self.prefs.romm_user.clone();
                        r.start_connect(Client::new(a, &self.prefs.romm_user, &p));
                    }
                    None => r.error = Some(tr("Type your RomM user name and password.").into()),
                }
            }
        }
        if r.address.is_empty() {
            r.address = self.prefs.romm_address.clone();
            r.user = self.prefs.romm_user.clone();
        }
    }

    /// Every frame: collect finished connects, pages, covers and downloads.
    pub fn romm_poll(&mut self, ctx: &egui::Context) {
        // connect
        if let Some(rx) = &self.romm.connecting {
            if let Ok(res) = rx.try_recv() {
                self.romm.connecting = None;
                match res {
                    Ok((client, platforms, version)) => {
                        let base = client.address.base();
                        let first_time = self.prefs.romm_address != base;
                        if !self.romm.pass.is_empty() {
                            if romm::save_password(&base, &self.romm.pass).is_err() {
                                self.say(tr("The sign-in could not be saved to the system's credential store."));
                            }
                            self.romm.pass.clear();
                        }
                        if first_time {
                            if let Ok(old) = Address::parse(&self.prefs.romm_address) {
                                romm::delete_password(&old.base());
                            }
                        }
                        self.prefs.romm_address = base;
                        if !self.romm.user.trim().is_empty() {
                            self.prefs.romm_user = self.romm.user.trim().to_string();
                        }
                        self.save_prefs();
                        self.romm.platforms = romm::runnable(&platforms);
                        self.romm.version = version;
                        self.romm.client = Some(client);
                        self.romm.error = None;
                        self.romm.request_list(false);
                    }
                    Err(e) => self.romm.error = Some(error_text(&e)),
                }
            }
            ctx.request_repaint_after(Duration::from_millis(100));
        }
        // a page of games
        if let Some(rx) = &self.romm.listing {
            if let Ok((gen, append, res)) = rx.try_recv() {
                self.romm.listing = None;
                if gen == self.romm.generation {
                    match res {
                        Ok(page) => {
                            if !append {
                                self.romm.items.clear();
                            }
                            self.romm.consumed += page.items.len() as u32;
                            if let Some(t) = page.total {
                                self.romm.total = t;
                            }
                            let more = RommUi::visible(page.items);
                            self.romm.items.extend(more);
                            self.romm.error = None;
                        }
                        Err(e) => self.romm.error = Some(error_text(&e)),
                    }
                }
            }
            ctx.request_repaint_after(Duration::from_millis(100));
        }
        // a typed search, once the typing settles
        if self.romm.client.is_some() && self.romm.search != self.romm.sent_search {
            match self.romm.search_edited {
                Some(t) if t.elapsed() >= Duration::from_millis(350) && self.romm.listing.is_none() => self.romm.request_list(false),
                _ => ctx.request_repaint_after(Duration::from_millis(120)),
            }
        }
        // covers
        while let Ok((id, bytes)) = self.romm.cover_rx.try_recv() {
            self.romm.cover_threads = self.romm.cover_threads.saturating_sub(1);
            let tex = bytes.and_then(|b| image::load_from_memory(&b).ok()).map(|img| {
                let img = img.thumbnail(280, 280).to_rgba8();
                let size = [img.width() as usize, img.height() as usize];
                ctx.load_texture(format!("romm-cover-{id}"), egui::ColorImage::from_rgba_unmultiplied(size, img.as_raw()), egui::TextureOptions::LINEAR)
            });
            self.romm.covers.insert(id, tex.map(Cover::Tex).unwrap_or(Cover::Missing));
            ctx.request_repaint();
        }
        // downloads
        let ids: Vec<i64> = self.romm.downloads.keys().copied().collect();
        for id in ids {
            let finished = self.romm.downloads.get(&id).and_then(|d| d.rx.try_recv().ok());
            match finished {
                None => ctx.request_repaint_after(Duration::from_millis(100)),
                Some(res) => {
                    let Some(d) = self.romm.downloads.remove(&id) else { continue };
                    self.romm_finished(ctx, d.rom, res);
                }
            }
        }
        if self.romm.message.as_ref().map(|(_, t)| t.elapsed() > Duration::from_secs(5)).unwrap_or(false) {
            self.romm.message = None;
        }
    }

    fn romm_finished(&mut self, ctx: &egui::Context, rom: Rom, res: Result<(parlor_import::import::Report, Option<Vec<u8>>), RommError>) {
        match res {
            Err(RommError::Cancelled) => {}
            Err(e) => {
                let t = error_text(&e);
                self.romm.failures.insert(rom.id, t.clone());
                self.romm.message = Some((format!("{}: {t}", rom.title()), Instant::now()));
            }
            Ok((report, cover)) => {
                let tag = self.romm.client.as_ref().map(|c| c.tag()).unwrap_or_default();
                let key = rom.library_key(&tag);
                self.lib = Library::load(self.paths.clone());
                self.covers.clear();
                let Some(added) = report.added.first().map(|g| g.id.clone()) else {
                    let why = match report.unsupported.first() {
                        Some((_, r)) => r.clone(),
                        None if report.duplicates > 0 => tr("This game is already in your library.").into(),
                        None => tr("Parlor couldn't read this game.").into(),
                    };
                    self.romm.message = Some((format!("{}: {why}", rom.title()), Instant::now()));
                    return;
                };
                let covers = self.paths.covers();
                let mut cover_name = None;
                if let Some(b) = cover {
                    let name = format!("{added}.webp");
                    if parlor_import::library::write_atomic(&covers.join(&name), &b).is_ok() {
                        cover_name = Some(name);
                    }
                }
                if let Some(g) = self.lib.get_mut(&added) {
                    g.source_url = key;
                    if let Some(n) = cover_name {
                        g.cover_file_name = n;
                        g.cover_is_custom = true;
                    }
                    if g.release_year.is_none() {
                        g.release_year = rom.release_year();
                    }
                    if g.publisher.is_empty() {
                        g.publisher = rom.companies.first().cloned().unwrap_or_default();
                    }
                    if g.genre.is_empty() {
                        g.genre = rom.genres.first().cloned().unwrap_or_default();
                    }
                    if !rom.title().is_empty() {
                        g.title = rom.title();
                    }
                }
                let _ = self.lib.save();
                self.romm.failures.remove(&rom.id);
                self.sheet = Sheet::None;
                self.play(&added, ctx);
            }
        }
    }

    fn romm_local(&self, rom: &Rom) -> Option<&Game> {
        let tag = self.romm.client.as_ref().map(|c| c.tag())?;
        let key = rom.library_key(&tag);
        self.lib.games.iter().find(|g| g.source_url == key)
    }

    /// Tap on a game: play the copy already on this computer, or download it first.
    fn romm_open(&mut self, ctx: &egui::Context, rom: &Rom) {
        if self.romm.downloads.contains_key(&rom.id) {
            return;
        }
        if let Some(id) = self.romm_local(rom).map(|g| g.id.clone()) {
            self.sheet = Sheet::None;
            self.play(&id, ctx);
            return;
        }
        let Some(client) = self.romm.client.clone() else { return };
        self.romm.failures.remove(&rom.id);
        self.romm.message = Some((fill("Downloading {name} from your RomM…", &[("name", &rom.title())]), Instant::now()));
        let (progress, cancel) = (Arc::new(AtomicU32::new(0f32.to_bits())), Arc::new(AtomicBool::new(false)));
        let (tx, rx) = channel();
        let (paths, r2, pr, ca) = (self.paths.clone(), rom.clone(), progress.clone(), cancel.clone());
        std::thread::spawn(move || {
            let dir = paths.dir("RommDownloads").join(r2.id.to_string());
            let res = client.download(&r2, &dir, &ca, &|p| pr.store(p.to_bits(), Ordering::Relaxed));
            let out = res.map(|file| {
                // The existing importer handles zips, cue/bin and multi-disc sets.
                let mut lib = Library::load(paths.clone());
                let report = import_paths(&paths, &mut lib, &[file], &Progress::new());
                let cover = Some(r2.cover_large.as_str()).filter(|s| !s.is_empty()).or(Some(r2.cover_small.as_str()).filter(|s| !s.is_empty())).and_then(|p| client.cover(p));
                let _ = std::fs::remove_dir_all(&dir);
                (report, cover)
            });
            let _ = tx.send(out);
        });
        self.romm.downloads.insert(rom.id, Download { progress, cancel, rx, rom: rom.clone() });
    }

    pub fn romm_sheet(&mut self, ctx: &egui::Context) {
        let mut close = false;
        let mut connect = false;
        let mut disconnect = false;
        let mut open: Option<Rom> = None;
        let mut want_more = false;
        let connected = self.romm.client.is_some();
        let connecting = self.romm.connecting.is_some();
        let screen = ctx.content_rect();
        let width = (screen.width() - 60.0).clamp(300.0, 720.0);
        let height = (screen.height() - 220.0).clamp(160.0, 640.0);
        ui_kit::sheet_window(ctx, "RomM").show(ctx, |ui| {
            ui.set_width(width);
            ui.horizontal(|ui| {
                ui.vertical(|ui| {
                    ui_kit::sheet_title(ui, "RomM");
                    if let Some(c) = &self.romm.client {
                        ui.label(RichText::new(format!("{}  \u{b7}  RomM {}", c.address.display(), self.romm.version)).small().color(TEXT_FAINT));
                    }
                });
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    if ui.add(primary_button(tr("Done"))).clicked() {
                        close = true;
                    }
                    if connected && !self.romm.confirm_disconnect && ui.button(tr("Disconnect")).clicked() {
                        self.romm.confirm_disconnect = true;
                    }
                });
            });
            ui.add_space(6.0);
            if !connected {
                ui.label(RichText::new(tr("Connect to a RomM server you run yourself to see its games here and download the ones you want to play. Parlor talks only to the address you type, straight from this device. Nothing goes through Parlor, and nothing about your games, your server or your password is sent to us. The password stays in this device's secure storage. Parlor does not host or provide games.")).small().color(TEXT_MUTED));
                ui.add_space(8.0);
                label_caps(ui, tr("Server address (https://romm.example.com)"));
                let a = ui.add(egui::TextEdit::singleline(&mut self.romm.address).desired_width(f32::INFINITY));
                label_caps(ui, tr("User name"));
                let u = ui.add(egui::TextEdit::singleline(&mut self.romm.user).desired_width(f32::INFINITY));
                label_caps(ui, tr("Password"));
                let p = ui.add(egui::TextEdit::singleline(&mut self.romm.pass).password(true).desired_width(f32::INFINITY));
                ui.add_space(6.0);
                if let Some(e) = &self.romm.error {
                    ui.label(RichText::new(e.as_str()).color(RED));
                }
                let enter = (a.lost_focus() || u.lost_focus() || p.lost_focus()) && ui.input(|i| i.key_pressed(egui::Key::Enter));
                let label = if connecting { tr("Connecting\u{2026}") } else { tr("Connect") };
                if ui.add_enabled(!connecting, primary_button(label)).clicked() || (enter && !connecting) {
                    connect = true;
                }
                return;
            }
            if self.romm.confirm_disconnect {
                ui.label(RichText::new(tr("Disconnect RomM?")).strong().color(CREAM));
                ui.label(RichText::new(tr("Games you already downloaded stay in your library. Nothing is changed on your server.")).small().color(TEXT_MUTED));
                ui.horizontal(|ui| {
                    if ui.button(tr("Disconnect")).clicked() {
                        disconnect = true;
                    }
                    if ui.button(tr("Not now")).clicked() {
                        self.romm.confirm_disconnect = false;
                    }
                });
                return;
            }
            let r = ui.add(egui::TextEdit::singleline(&mut self.romm.search).hint_text(tr("Search RomM")).desired_width(f32::INFINITY));
            if r.changed() {
                self.romm.search_edited = Some(Instant::now());
            }
            ui.add_space(4.0);
            ui.horizontal_wrapped(|ui| {
                if ui.selectable_label(self.romm.selected.is_none(), tr("All")).clicked() && self.romm.selected.is_some() {
                    self.romm.selected = None;
                    self.romm.request_list(false);
                }
                let list: Vec<(i64, String)> = self.romm.platforms.iter().map(|p| (p.id, p.display_name().to_string())).collect();
                for (id, name) in list {
                    if ui.selectable_label(self.romm.selected == Some(id), name).clicked() && self.romm.selected != Some(id) {
                        self.romm.selected = Some(id);
                        self.romm.request_list(false);
                    }
                }
            });
            if let Some((m, _)) = &self.romm.message {
                ui.label(RichText::new(m.as_str()).small().color(PINK));
            } else if let Some(e) = &self.romm.error {
                ui.label(RichText::new(e.as_str()).small().color(RED));
            }
            ui.add_space(4.0);
            if self.romm.items.is_empty() {
                let text = if self.romm.listing.is_some() || connecting {
                    tr("Connecting\u{2026}")
                } else if self.romm.search.is_empty() {
                    tr("This server has no games for the systems Parlor can play.")
                } else {
                    tr("No games match your search.")
                };
                ui.label(RichText::new(text).color(TEXT_MUTED));
                return;
            }
            let items = self.romm.items.clone();
            let out = egui::ScrollArea::vertical().max_height(height).auto_shrink([false, false]).show(ui, |ui| {
                ui.horizontal_wrapped(|ui| {
                    ui.spacing_mut().item_spacing = vec2(10.0, 12.0);
                    for rom in &items {
                        if let Some(r) = self.romm_card(ui, ctx, rom) {
                            open = Some(r);
                        }
                    }
                });
                ui.add_space(8.0);
                ui.label(RichText::new(tr("Your server's games stay on your server. Parlor only copies the ones you open.")).small().color(TEXT_FAINT));
            });
            let near_end = out.state.clamped_offset().y + out.inner_rect.height() >= out.content_size.y - 240.0;
            want_more = near_end && (self.romm.consumed as i64) < self.romm.total;
        });
        if want_more {
            self.romm.request_list(true);
        }
        if connect {
            self.romm.connect();
        }
        if disconnect {
            if let Ok(a) = Address::parse(&self.prefs.romm_address) {
                romm::delete_password(&a.base());
            }
            self.prefs.romm_address.clear();
            self.prefs.romm_user.clear();
            self.save_prefs();
            for d in self.romm.downloads.values() {
                d.cancel.store(true, Ordering::Relaxed);
            }
            self.romm.drop_connection();
            self.romm.confirm_disconnect = false;
            self.romm.address.clear();
            self.romm.user.clear();
        }
        if let Some(r) = open {
            self.romm_open(ctx, &r);
        }
        if close {
            self.sheet = Sheet::None;
        }
    }

    /// One game: its RomM cover, the title, and whether it is on this computer or still on the server. Returns the game when clicked.
    fn romm_card(&mut self, ui: &mut egui::Ui, _ctx: &egui::Context, rom: &Rom) -> Option<Rom> {
        let (rect, resp) = ui.allocate_exact_size(vec2(CARD_W, COVER_H + 44.0), Sense::click());
        resp.widget_info(|| egui::WidgetInfo::labeled(egui::Role::Button, true, rom.title()));
        if !ui.is_rect_visible(rect) {
            return None;
        }
        if !self.romm.covers.contains_key(&rom.id) {
            let path = if rom.cover_small.is_empty() { rom.cover_large.clone() } else { rom.cover_small.clone() };
            match (self.romm.client.clone(), path.is_empty()) {
                (_, true) | (None, _) => {
                    self.romm.covers.insert(rom.id, Cover::Missing);
                }
                (Some(c), false) if self.romm.cover_threads < MAX_COVER_THREADS => {
                    self.romm.covers.insert(rom.id, Cover::Loading);
                    self.romm.cover_threads += 1;
                    let (tx, id) = (self.romm.cover_tx.clone(), rom.id);
                    std::thread::spawn(move || {
                        let _ = tx.send((id, c.cover(&path)));
                    });
                }
                _ => {}
            }
        }
        let local = self.romm_local(rom).is_some();
        let progress = self.romm.downloads.get(&rom.id).map(|d| f32::from_bits(d.progress.load(Ordering::Relaxed)));
        let failed = self.romm.failures.contains_key(&rom.id);
        let p = ui.painter();
        let cover_rect = Rect::from_min_size(rect.min, vec2(CARD_W, COVER_H));
        p.rect_filled(cover_rect, CornerRadius::same(R_SMALL), BOOTH);
        match self.romm.covers.get(&rom.id) {
            Some(Cover::Tex(t)) => {
                let s = t.size_vec2();
                let k = (CARD_W / s.x).min(COVER_H / s.y);
                let r = Rect::from_center_size(cover_rect.center(), s * k);
                p.image(t.id(), r, Rect::from_min_max(pos2(0.0, 0.0), pos2(1.0, 1.0)), Color32::WHITE);
            }
            _ => {
                let mut job = egui::text::LayoutJob::simple(rom.title(), FontId::proportional(13.0), CREAM, CARD_W - 16.0);
                job.wrap.max_rows = 4;
                job.halign = egui::Align::Center;
                let g = p.layout_job(job);
                p.galley(pos2(cover_rect.center().x, cover_rect.center().y - g.size().y * 0.5), g, CREAM);
            }
        }
        if let Some(pr) = progress {
            p.rect_filled(cover_rect, CornerRadius::same(R_SMALL), alpha(Color32::BLACK, 0.6));
            let text = if pr >= 0.0 { format!("{} {}%", tr("Downloading\u{2026}"), (pr * 100.0) as u32) } else { tr("Downloading\u{2026}").to_string() };
            p.text(cover_rect.center(), Align2::CENTER_CENTER, text, FontId::proportional(12.5), CREAM);
        }
        p.text(pos2(rect.left(), rect.top() + COVER_H + 6.0), Align2::LEFT_TOP, cut(&rom.title(), 20), FontId::proportional(13.0), CREAM);
        let (line, color) = if failed {
            (format!("\u{26a0} {}", tr("On your RomM server")), PINK)
        } else if local {
            (tr("On this device").to_string(), MINT)
        } else {
            (tr("On your RomM server").to_string(), TEXT_MUTED)
        };
        p.text(pos2(rect.left(), rect.top() + COVER_H + 24.0), Align2::LEFT_TOP, cut(&line, 24), FontId::proportional(11.5), color);
        let mut resp = resp.on_hover_cursor(egui::CursorIcon::PointingHand);
        let mut tip = vec![rom.platform_name.clone()];
        if let Some(y) = rom.release_year() {
            tip.push(y.to_string());
        }
        if !rom.summary.is_empty() {
            tip.push(rom.summary.clone());
        }
        resp = resp.on_hover_text(tip.join("\n"));
        if resp.clicked() {
            return Some(rom.clone());
        }
        None
    }
}
