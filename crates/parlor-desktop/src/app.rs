// SPDX-License-Identifier: AGPL-3.0-or-later
//! The application: owns the library, the settings, the controllers and at most one running game, and decides which screen shows.
//! The library screen is `library.rs`; the player's picture and pause menu are `player.rs`.
use crate::club_policy as policy;
use crate::emu::{Failure, Handle, Launch};
use crate::pad::{Nav, Pads};
use crate::prefs::Prefs;
use crate::strings::Lang;
use crate::theme;
use eframe::egui::{self, Key, TextureHandle};
use parlor_import::library::{Game, Library, Paths};
use parlor_import::starter::Catalog;
use parlor_import::{import_paths, Progress, Report};
use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::time::{Duration, Instant};

pub struct Options {
    pub lang: Lang,
    /// Development: play this core + file directly, with no library involved.
    pub core: String,
    pub rom: String,
    /// Save a PNG of the rendered window after this many frames (emulated, or UI ticks when nothing plays), then exit.
    pub shot: Option<(String, u64)>,
    /// Library folder (default: the platform's data folder, or PARLOR_DATA_ROOT).
    pub data: Option<PathBuf>,
    /// Install the whole starter pack before the first frame (CI screenshots, demos).
    pub seed: bool,
    /// Start this library game (title or starter id) on launch.
    pub play: Option<String>,
    /// Open this sheet or panel on launch, for screenshots: info, edit, starter, menu, options, controls, display.
    pub open: Option<String>,
    /// A `neonparlor://` link the program was started with.
    pub link: Option<String>,
    /// Start with this picture filter (sharp, crt, lcd) for this run, for screenshots.
    pub filter: Option<String>,
    /// Screenshots: start with this layout (wall, grid, list, shelf), scope (a system id, favorites, recent, arcade) or era (bit8, bit16, bit3d, handheld).
    pub layout: Option<String>,
    pub scope: Option<String>,
    pub era: Option<String>,
    /// Game files or folders passed on the command line (Open with, drag onto the icon): added to the library.
    pub files: Vec<PathBuf>,
}

#[derive(PartialEq, Clone)]
pub enum Scope {
    All,
    Favorites,
    Recent,
    Arcade,
    System(String),
}

pub enum Sheet {
    None,
    Starter(Vec<bool>),
    Edit(EditState),
    Info(String),
    Delete(String),
    Account,
    Settings(crate::settings::Page),
    /// The join entry, or the room once there is one.
    Room,
    /// The owner's own RomM server: connect, browse, download (docs/ROMM.md).
    Romm,
}

pub struct EditState {
    pub id: String,
    pub title: String,
    pub core: String,
    pub cover: Option<PathBuf>,
    pub reset_cover: bool,
    pub publisher: String,
    /// Typed as text so a half-typed year does not jump around; parsed on save.
    pub year: String,
    pub notes: String,
    pub favorite: bool,
    /// Use the saved last frame as the cover (Apple's "Use the last screenshot").
    pub last_frame_cover: bool,
}

pub struct ImportJob {
    pub progress: Progress,
    pub join: Option<std::thread::JoinHandle<Report>>,
    pub report: Option<Report>,
}

#[derive(PartialEq, Clone, Copy)]
pub enum Panel {
    Main,
    Options,
    Controllers,
    Display,
    Remap,
    Cheats,
    Discs,
    Achievements,
}

pub struct Menu {
    pub open: bool,
    pub panel: Panel,
    pub idx: usize,
    pub remap_bit: Option<u16>,
}

pub struct Playing {
    pub handle: Handle,
    pub game_id: String,
    pub title: String,
    pub system_id: String,
    pub started: Instant,
    pub ff_held: bool,
    pub rw_held: bool,
    pub ff_toggle: bool,
    pub last_notice: u64,
    pub tex: Option<TextureHandle>,
    pub tex_filter: crate::prefs::Filter,
    pub opts: Vec<OptRow>,
    pub opts_rev: u64,
}

#[derive(Clone)]
pub struct OptRow {
    pub key: String,
    pub desc: String,
    pub value: String,
    pub values: Vec<(String, String)>,
}

/// The open game's cheat list and the sheets and jobs around it.
pub struct CheatUi {
    pub store: crate::cheat::Store,
    pub system: String,
    /// Names to look for in the community database (the identified title, then the shown one).
    pub names: Vec<String>,
    pub job: Option<std::sync::mpsc::Receiver<Result<(String, Vec<parlor_host::cheats::ChtEntry>), String>>>,
    /// The add-a-code sheet: description, code, last error.
    pub add: Option<(String, String, String)>,
    pub status: String,
}

pub struct App {
    pub opts: Options,
    pub paths: Paths,
    pub lib: Library,
    pub prefs: Prefs,
    pub pads: Pads,
    pub catalog: Option<Catalog>,
    pub playing: Option<Playing>,
    /// A Flash movie running in the Ruffle player's own window (flash_play.rs).
    pub flash: Option<crate::flash_play::FlashPlay>,
    pub cheats: Option<CheatUi>,
    pub ra: crate::achievements::RaState,
    pub room: Option<crate::room::Room>,
    /// The library as a room sees it, rebuilt only when `room_games_sig` changes (friends.rs).
    pub room_games: Vec<crate::room::GameInfo>,
    pub room_games_sig: u64,
    pub room_games_ready: bool,
    /// The running game is one this computer runs for the whole room (friends.rs).
    pub room_stream: bool,
    /// A remote-seat session (a friend's browser or phone takes a controller), and the tap the game threads feed it through.
    pub seat: Option<crate::seat::SeatHost>,
    pub seat_tap: Arc<crate::seat::Tap>,
    pub seat_ui: crate::seat_ui::SeatUi,
    pub shader: crate::shader::Chain,
    pub friends: crate::friends::FriendsUi,
    pub menu: Menu,
    pub covers: HashMap<String, Option<TextureHandle>>,
    pub query: String,
    pub scope: Scope,
    /// The era strip's choice (None = all eras).
    pub era: Option<crate::looks::Era>,
    pub focus: usize,
    pub scroll_to_focus: bool,
    pub cols: usize,
    pub rows: Vec<Vec<usize>>,
    pub sheet: Sheet,
    pub import: Option<ImportJob>,
    pub toast: Option<(String, Instant)>,
    pub ticks: u64,
    pub shot_requested: bool,
    pub shot_done: Arc<AtomicBool>,
    pub full: bool,
    /// The first-launch screen is showing.
    pub onboarding: bool,
    /// A running Identify / Fetch artwork lookup.
    pub ident: Option<crate::identify::Job>,
    /// The RomM sheet's state (romm_ui.rs).
    pub romm: crate::romm_ui::RommUi,
    pub mirror: crate::mirror_sync::State,
    /// Neon Club (docs/NEON-CLUB.md, "Desktop licence"): the saved license, the club sheet and who is a member; while
    /// `licence::RELEASE_OPEN` is false nobody is and the club's features are not there.
    pub club: crate::club::ClubUi,
    /// A clip being recorded (GIF).
    pub recorder: Option<crate::capture::Recorder>,
    /// The system whose picture page is open in Settings, and the preview's test card texture.
    pub settings_system: String,
    pub card_tex: Option<(String, TextureHandle)>,
}

pub fn core_dirs() -> Vec<PathBuf> {
    dirs_for(std::env::var_os("PARLOR_CORES").map(PathBuf::from), std::env::current_exe().ok().and_then(|e| e.parent().map(|d| d.to_path_buf())), cfg!(debug_assertions))
}

/// Where cores are looked for, in order: the folder `PARLOR_CORES` names, the places beside the program, and (only in a debug build, for
/// development from a source checkout) `build/cores` under the working directory. A release build never searches the working directory:
/// a folder the player happens to be in must not be able to supply a library the program loads and runs.
fn dirs_for(env: Option<PathBuf>, exe_dir: Option<PathBuf>, dev: bool) -> Vec<PathBuf> {
    let mut v = vec![];
    if let Some(d) = env {
        v.push(d);
    }
    if let Some(exe) = exe_dir {
        v.push(exe.join("cores"));
        if let Some(up) = exe.parent() {
            v.push(up.join("cores")); // <install>/bin/parlor.exe with <install>/cores
        }
        v.push(exe.clone());
    }
    if dev {
        let os = if cfg!(windows) { "windows" } else if cfg!(target_os = "macos") { "macos" } else { "linux" };
        v.push(PathBuf::from("build/cores").join(os));
        v.push(PathBuf::from("build/cores"));
    }
    v
}

/// The target ids of `scripts/desktop-plan.py` and `scripts/desktop-known-failures.txt`.
pub fn target_id() -> &'static str {
    match (cfg!(windows), cfg!(target_os = "macos"), cfg!(target_arch = "aarch64")) {
        (true, _, true) => "win-arm64",
        (true, _, false) => "win-x64",
        (_, true, _) => "macos-arm64",
        (_, _, true) => "linux-arm64",
        _ => "linux-x64",
    }
}

fn platform_name(target: &str) -> &'static str {
    match target {
        "win-arm64" => "Windows on Arm",
        "win-x64" => "Windows",
        "linux-x64" | "linux-arm64" => "Linux",
        _ => "this computer",
    }
}

/// Cores the packaging leaves out of a target because their boot test fails there (the same file the release jobs read), so a game that
/// needs one gets an explanation instead of a core that "is not installed".
pub fn not_shipped(list: &str, target: &str, core_id: &str) -> bool {
    list.lines().filter(|l| !l.trim_start().starts_with('#')).any(|l| {
        let mut it = l.split_whitespace();
        it.next() == Some(target) && it.next() == Some(core_id)
    })
}

/// The plain-language reason a library entry cannot start on this build, when its core is one this architecture does not ship.
pub fn core_not_shipped_text(core_id: &str, name: &str, game: &str) -> Option<String> {
    let target = target_id();
    not_shipped(include_str!("../../../scripts/desktop-known-failures.txt"), target, core_id)
        .then(|| crate::i18n::fill("{game} needs the {name} core, which Parlor for {platform} does not include yet.", &[("game", game), ("name", name), ("platform", platform_name(target))]))
}

pub fn core_file(core_id: &str) -> Option<PathBuf> {
    let ext = if cfg!(windows) { "dll" } else if cfg!(target_os = "macos") { "dylib" } else { "so" };
    let name = format!("{core_id}_libretro.{ext}");
    core_dirs().into_iter().map(|d| d.join(&name)).find(|p| p.exists())
}

impl App {
    pub fn new(cc: &eframe::CreationContext<'_>, opts: Options) -> App {
        let lang = opts.lang;
        crate::i18n::set_lang(lang);
        let (fonts, used) = crate::fonts::definitions(lang);
        if let Some(font) = used {
            eprintln!("parlor: {} text uses {}", lang.tag(), font.display());
        }
        theme::install(&cc.egui_ctx, Some(fonts));
        let root = opts.data.clone().unwrap_or_else(Paths::default_root);
        let paths = Paths::new(root);
        let mut lib = Library::load(paths.clone());
        let mut prefs = Prefs::load(&paths);
        if let Some(f) = opts.filter.as_deref() {
            match f {
                "crt" => prefs.filter = crate::prefs::Filter::Crt,
                "lcd" => prefs.filter = crate::prefs::Filter::Lcd,
                _ => prefs.filter = crate::prefs::Filter::Sharp,
            }
        }
        match opts.layout.as_deref() {
            Some("wall") => prefs.layout = crate::prefs::Layout::Wall,
            Some("grid") => prefs.layout = crate::prefs::Layout::Grid,
            Some("list") => prefs.layout = crate::prefs::Layout::List,
            Some("shelf") => prefs.layout = crate::prefs::Layout::Shelf,
            _ => {}
        }
        let net_name = if prefs.net_name.is_empty() { crate::i18n::tr("Player").to_string() } else { prefs.net_name.clone() };
        let catalog = Catalog::locate();
        if opts.seed {
            if let Some(c) = &catalog {
                c.install(&c.entries.clone(), &paths, &mut lib);
                prefs.first_run_done = true;
            }
        } else if let Some(c) = &catalog {
            c.repair_covers(&paths, &mut lib);
        }
        let mut pads = Pads::new();
        pads.profiles = prefs.pad_profiles.clone();
        let club = crate::club::ClubUi::load(&paths.root);
        let mut a = App {
            paths,
            lib,
            prefs,
            pads,
            catalog,
            playing: None,
            flash: None,
            cheats: None,
            ra: crate::achievements::RaState::new(),
            room: None,
            room_games: vec![],
            room_games_sig: 0,
            room_games_ready: false,
            room_stream: false,
            seat: None,
            seat_tap: crate::seat::Tap::new(),
            seat_ui: Default::default(),
            shader: Default::default(),
            friends: crate::friends::FriendsUi::new(&net_name),
            menu: Menu { open: false, panel: Panel::Main, idx: 0, remap_bit: None },
            covers: HashMap::new(),
            query: String::new(),
            scope: Scope::All,
            era: None,
            focus: 0,
            scroll_to_focus: false,
            cols: 4,
            rows: vec![],
            sheet: Sheet::None,
            import: None,
            toast: None,
            ticks: 0,
            shot_requested: false,
            shot_done: Arc::new(AtomicBool::new(false)),
            full: false,
            onboarding: false,
            ident: None,
            romm: crate::romm_ui::RommUi::new(),
            mirror: Default::default(),
            club,
            recorder: None,
            settings_system: String::new(),
            card_tex: None,
            opts,
        };
        a.scope = match a.opts.scope.as_deref() {
            None => Scope::All,
            Some("favorites") => Scope::Favorites,
            Some("recent") => Scope::Recent,
            Some("arcade") => Scope::Arcade,
            Some(s) => Scope::System(s.to_string()),
        };
        a.era = match a.opts.era.as_deref() {
            Some("bit8") => Some(crate::looks::Era::Bit8),
            Some("bit16") => Some(crate::looks::Era::Bit16),
            Some("bit3d") => Some(crate::looks::Era::Bit3d),
            Some("handheld") => Some(crate::looks::Era::Handheld),
            _ => None,
        };
        a.apply_prefs(&cc.egui_ctx);
        a.ra_startup();
        if !a.opts.core.is_empty() {
            let l = Launch::bare(&a.opts.core, &a.opts.rom, a.paths.clone());
            a.begin(l, String::new(), String::new(), String::new(), &cc.egui_ctx);
        } else if let Some(q) = a.opts.play.clone() {
            let id = a.lib.games.iter().find(|g| g.starter_id == q || g.title.eq_ignore_ascii_case(&q)).map(|g| g.id.clone());
            if let Some(id) = id {
                a.play(&id, &cc.egui_ctx);
            }
        }
        match a.opts.open.clone().as_deref() {
            Some("starter") => a.open_starter(),
            Some("account") => a.sheet = Sheet::Account,
            Some("club") => a.club.sheet = true,
            Some("settings") => a.sheet = Sheet::Settings(crate::settings::Page::Main),
            Some("controllers") => a.sheet = Sheet::Settings(crate::settings::Page::Controllers),
            Some("systems") => a.sheet = Sheet::Settings(crate::settings::Page::Systems),
            Some("about") => a.sheet = Sheet::Settings(crate::settings::Page::About),
            Some("join") => a.sheet = Sheet::Room,
            Some("room") => {
                if let Some(id) = a.lib.games.iter().find(|g| g.core_id() == "bumperbash").map(|g| g.id.clone()) {
                    a.host_friends(&id);
                }
            }
            Some("info") => a.sheet = Sheet::Info(match &a.scope { Scope::System(s) => s.clone(), _ => "nes".into() }),
            Some("empty") => {
                a.prefs.onboarded = true;
                a.prefs.first_run_done = true;
            }
            Some("edit") => {
                if let Some(g) = a.lib.games.first().cloned() {
                    a.open_edit(&g.id);
                }
            }
            Some(p @ ("menu" | "options" | "controls" | "display")) if a.playing.is_some() => {
                a.menu.open = true;
                a.menu.panel = match p {
                    "options" => Panel::Options,
                    "controls" => Panel::Controllers,
                    "display" => Panel::Display,
                    _ => Panel::Main,
                };
            }
            _ => {}
        }
        if let Some(l) = a.opts.link.clone() {
            match crate::link::parse(&l) {
                Some(crate::link::Link::Seat(url)) => {
                    crate::link::open_in_browser(&url);
                    a.say(crate::i18n::tr("Opening the seat in your browser."));
                }
                Some(crate::link::Link::Room(code)) => a.join_friends(&code),
                Some(crate::link::Link::Unsupported) => a.say(crate::i18n::tr("This link is not one this version of Parlor understands.")),
                None => {}
            }
        }
        if !a.opts.files.is_empty() {
            let f = a.opts.files.clone();
            a.start_import(f);
        }
        if !a.lib.games.is_empty() && !a.prefs.onboarded {
            a.prefs.onboarded = true;
            a.save_prefs();
        }
        let fresh = a.playing.is_none() && a.sheet_is_none() && a.opts.files.is_empty();
        if a.opts.open.as_deref() == Some("onboarding") {
            a.onboarding = true;
        } else if fresh && a.needs_onboarding() {
            a.onboarding = true;
        } else if fresh && a.lib.games.is_empty() && !a.prefs.first_run_done {
            a.open_starter();
        }
        a
    }

    pub fn sheet_is_none(&self) -> bool {
        matches!(self.sheet, Sheet::None)
    }

    pub fn open_starter(&mut self) {
        if let Some(c) = &self.catalog {
            let have = Catalog::installed_ids(&self.lib);
            self.sheet = Sheet::Starter(c.entries.iter().map(|e| !have.contains(&e.id)).collect());
        }
    }

    pub fn open_edit(&mut self, id: &str) {
        if let Some(g) = self.lib.get(id) {
            self.sheet = Sheet::Edit(EditState { id: g.id.clone(), title: g.title.clone(), core: g.core_override.clone(), cover: None, reset_cover: false, publisher: g.publisher.clone(), year: g.release_year.map(|y| y.to_string()).unwrap_or_default(), notes: g.notes.clone(), favorite: g.is_favorite, last_frame_cover: false });
        }
    }

    pub fn say(&mut self, text: impl Into<String>) {
        self.toast = Some((text.into(), Instant::now()));
    }

    /// The picture this player gets for a system: their choice as a member, sharp pixels otherwise.
    pub fn filter_for(&self, system: &str) -> crate::prefs::Filter {
        policy::filter(self.prefs.filter_for(system), self.club_open())
    }

    pub fn jump_secs(&self) -> u32 {
        policy::jump_secs(self.prefs.jump_secs, self.club_open())
    }

    pub fn save_prefs(&mut self) {
        self.prefs.pad_profiles = self.pads.profiles.clone();
        self.prefs.save(&self.paths);
    }

    /// Starts a library game: picks the core the system (or the game) names, and says so plainly when it is not installed.
    pub fn play(&mut self, id: &str, ctx: &egui::Context) {
        self.play_with(id, ctx, None);
    }

    /// `play`, or a remote-play match when `net` is given: the netcode steps the core, and nothing is read from or written to the
    /// player's saves (a shared match starts from the same empty state on every device).
    pub fn play_with(&mut self, id: &str, ctx: &egui::Context, net: Option<std::sync::Arc<crate::netcode::NetShared>>) {
        let Some(g) = self.lib.get(id).cloned() else { return };
        let core_id = g.core_id();
        // Flash is not a libretro core: it plays in the Ruffle player's own window.
        if parlor_import::systems::core(&core_id).map(|c| c.is_external()).unwrap_or(false) {
            if net.is_some() {
                self.say(crate::i18n::tr("Flash movies cannot be played in a remote-play room."));
            } else {
                self.play_flash(&g, ctx);
            }
            return;
        }
        let Some(core) = core_file(&core_id) else {
            let name = parlor_import::systems::core(&core_id).map(|c| c.name.clone()).unwrap_or(core_id.clone());
            if let Some(why) = core_not_shipped_text(&core_id, &name, &g.title) {
                self.say(why);
                return;
            }
            self.say(crate::i18n::fill("The {name} core is not installed, so {game} cannot start yet.", &[("name", &name), ("game", &g.title)]));
            return;
        };
        let rom = g.rom_path(&self.paths).map(|p| p.to_string_lossy().into_owned()).unwrap_or_default();
        let can_resume = parlor_import::systems::core(&core_id).map(|c| c.auto_resume).unwrap_or(false);
        let launch = Launch {
            core: core.to_string_lossy().into_owned(),
            rom,
            game_id: if net.is_some() { String::new() } else { g.id.clone() },
            system_id: g.system_id.clone(),
            core_id,
            title: g.title.clone(),
            paths: self.paths.clone(),
            resume: self.prefs.resume && !self.ra_hardcore_likely() && net.is_none(),
            core_can_resume: can_resume,
            rewind: if self.ra_hardcore_likely() || net.is_some() { crate::emu::RewindLevel::Off } else { policy::rewind_level(self.prefs.rewind_level(), self.club_open()) },
            ra_console: if self.ra_wanted() && net.is_none() { crate::ra::console_id(&g.system_id) } else { None },
            net,
            seat: Some(self.seat_tap.clone()),
        };
        self.begin(launch, g.id.clone(), g.title.clone(), g.system_id.clone(), ctx);
    }

    fn begin(&mut self, launch: Launch, id: String, title: String, system: String, ctx: &egui::Context) {
        self.finish_play();
        let c = ctx.clone();
        let cheat_system = launch.system_id.clone();
        let handle = Handle::start(launch, move || c.request_repaint());
        self.cheats = None;
        if !id.is_empty() && crate::cheat::folder_for(&cheat_system).is_some() {
            let store = crate::cheat::Store::load(&self.paths, &id);
            // Saved codes are kept, and used only by a member.
            if store.any_enabled() && self.club_open() {
                handle.send(crate::emu::Cmd::Cheats(store.slots()));
            }
            let names: Vec<String> = self.lib.get(&id).map(|g| vec![g.database_title.clone(), g.title.clone()]).unwrap_or_default();
            self.cheats = Some(CheatUi { store, system: cheat_system, names, job: None, add: None, status: String::new() });
        }
        self.menu = Menu { open: false, panel: Panel::Main, idx: 0, remap_bit: None };
        let f0 = self.filter_for(&system);
        self.playing = Some(Playing {
            handle,
            game_id: id,
            title,
            system_id: system,
            started: Instant::now(),
            ff_held: false,
            rw_held: false,
            ff_toggle: false,
            last_notice: 0,
            tex: None,
            tex_filter: f0,
            opts: vec![],
            opts_rev: 0,
        });
    }

    /// Stops the running game (the session saves its battery file and state on the way out) and books the time played.
    pub fn finish_play(&mut self) {
        self.finish_flash();
        self.stop_recording();
        self.mirror.due = true;
        let Some(p) = self.playing.take() else { return };
        self.seat = None; // a seat session lasts as long as its game: guests are told and the table closes
        self.seat_ui.open = false;
        if std::mem::take(&mut self.room_stream) {
            if let Some(r) = &mut self.room {
                r.stream_over(); // everyone goes back to picking; the room stays
            }
            self.sheet = Sheet::Room;
        }
        if p.handle.launch.net.is_some() {
            if let Some(r) = &mut self.room {
                r.leave(); // leaving the match leaves the room
            }
            self.room = None;
        }
        self.cheats = None;
        self.pads.stop_rumble();
        let secs = p.started.elapsed().as_secs_f64();
        let id = p.game_id.clone();
        drop(p); // joins the emulation thread, which writes the saves
        if !id.is_empty() {
            if let Some(g) = self.lib.get_mut(&id) {
                g.play_seconds += secs;
                g.last_played_at = Some(parlor_import::library::now_ms());
            }
            let _ = self.lib.save();
        }
    }

    pub fn start_import(&mut self, inputs: Vec<PathBuf>) {
        if inputs.is_empty() || self.import.as_ref().map(|j| j.report.is_none()).unwrap_or(false) {
            return;
        }
        let progress = Progress::new();
        let (paths, p2) = (self.paths.clone(), progress.clone());
        let join = std::thread::spawn(move || {
            let mut lib = Library::load(paths.clone());
            import_paths(&paths, &mut lib, &inputs, &p2)
        });
        self.import = Some(ImportJob { progress, join: Some(join), report: None });
    }

    fn poll_import(&mut self) {
        let Some(j) = &mut self.import else { return };
        if j.report.is_some() {
            return;
        }
        if j.join.as_ref().map(|h| h.is_finished()).unwrap_or(false) {
            if let Some(h) = j.join.take() {
                j.report = h.join().ok();
            }
            self.lib = Library::load(self.paths.clone());
            if let Some(c) = &self.catalog {
                c.repair_covers(&self.paths, &mut self.lib);
            }
            self.covers.clear();
        }
    }

    /// Loads a cover (or the generated art falls back to the label) once per file.
    pub fn cover(&mut self, ctx: &egui::Context, g: &Game) -> Option<(egui::TextureId, [f32; 2])> {
        let last = self.prefs.cover_last_frame && self.paths.last_frame(&g.id).exists();
        let key = format!("{}|{}|{}", g.id, g.cover_file_name, last);
        if !self.covers.contains_key(&key) {
            let file = if last { Some(self.paths.last_frame(&g.id)) } else { g.cover_path(&self.paths) };
            let tex = file.and_then(|p| image::open(p).ok()).map(|img| {
                let img = img.thumbnail(360, 360).to_rgba8();
                let size = [img.width() as usize, img.height() as usize];
                ctx.load_texture(&key, egui::ColorImage::from_rgba_unmultiplied(size, img.as_raw()), egui::TextureOptions::LINEAR)
            });
            self.covers.insert(key.clone(), tex);
        }
        self.covers.get(&key).and_then(|t| t.as_ref()).map(|t| (t.id(), [t.size()[0] as f32, t.size()[1] as f32]))
    }

    fn handle_nav_global(&mut self, ctx: &egui::Context, navs: &[Nav]) {
        if self.playing.is_none() {
            return;
        }
        if navs.contains(&Nav::Menu) && !self.menu.open {
            self.open_menu();
            ctx.request_repaint();
        }
    }
}

impl Drop for App {
    fn drop(&mut self) {
        self.finish_play();
        self.prefs.pad_profiles = self.pads.profiles.clone();
        self.prefs.save(&self.paths);
    }
}

pub fn failure_text(f: &Failure) -> String {
    let t = Lang::En.strings();
    match f {
        Failure::Core(d) => crate::strings::fill(t.err_core, &[("detail", d)]),
        Failure::File(p, d) => crate::strings::fill(t.err_file, &[("path", p), ("detail", d)]),
        Failure::Load(d) => crate::strings::fill(t.err_load, &[("detail", d)]),
    }
}

impl eframe::App for App {
    fn clear_color(&self, _v: &egui::Visuals) -> [f32; 4] {
        [0.03, 0.035, 0.047, 1.0]
    }

    fn ui(&mut self, ui: &mut egui::Ui, _frame: &mut eframe::Frame) {
        let ctx = ui.ctx().clone();
        self.ticks += 1;
        self.pads.poll();
        let mut navs = self.pads.take_nav();
        self.club_tick();
        if self.club.sheet {
            // The club sheet has the controller and Esc to itself.
            if navs.contains(&Nav::Back) || ctx.input_mut(|i| i.consume_key(egui::Modifiers::NONE, Key::Escape)) {
                self.club.sheet = false;
            }
            navs.clear();
        }
        self.poll_import();
        self.romm_poll(&ctx);
        self.ra_poll(&ctx);
        self.room_poll(&ctx);
        self.seat_poll(&ctx);
        if ui.input(|i| i.key_pressed(Key::F11)) {
            self.full = !self.full;
            ctx.send_viewport_cmd(egui::ViewportCommand::Fullscreen(self.full));
        }
        let dropped: Vec<PathBuf> = ui.input(|i| i.raw.dropped_files.iter().map(|f| f.path().to_path_buf()).collect());
        if !dropped.is_empty() && self.playing.is_none() && self.flash.is_none() {
            self.start_import(dropped);
        }
        self.handle_nav_global(&ctx, &navs);

        if self.flash.is_some() {
            self.flash_ui(ui, &ctx, &navs);
        } else if self.playing.is_some() {
            self.player_ui(ui, &ctx, &navs);
        } else if self.onboarding {
            self.onboarding_ui(ui, &ctx);
        } else {
            self.library_ui(ui, &ctx, &navs);
        }
        self.club_sheet(&ctx);
        self.overlays(&ctx);
        self.shots(&ctx);
        if self.import.as_ref().map(|j| j.report.is_none()).unwrap_or(false) || self.toast.is_some() {
            ctx.request_repaint_after(Duration::from_millis(100));
        }
        // Controllers do not wake egui by themselves: poll at 60 Hz while a pad is plugged in.
        if self.pads.connected() > 0 || self.playing.is_some() {
            ctx.request_repaint_after(Duration::from_millis(16));
        }
    }
}

impl App {
    /// Toast + import sheet, over whichever screen is showing.
    fn overlays(&mut self, ctx: &egui::Context) {
        if let Some((t, at)) = &self.toast {
            if at.elapsed() > Duration::from_millis(3600) {
                self.toast = None;
            } else {
                let text = t.clone();
                // Fades in and out, like Apple's capsule toast.
                let age = at.elapsed().as_secs_f32();
                let fade = (age / 0.18).min(1.0).min(((3.6 - age) / 0.35).clamp(0.0, 1.0));
                egui::Area::new(egui::Id::NULL.with("toast")).anchor(egui::Align2::CENTER_BOTTOM, egui::vec2(0.0, -28.0 + 8.0 * (1.0 - fade))).order(egui::Order::Tooltip).show(ctx, |ui| {
                    ui.set_opacity(fade);
                    let r = egui::Frame::new()
                        .fill(theme::alpha(theme::BOOTH, 0.96))
                        .stroke(egui::Stroke::new(1.0, theme::alpha(theme::LINE, 0.9)))
                        .corner_radius(egui::CornerRadius::same(24))
                        .shadow(egui::Shadow { offset: [0, 6], blur: 18, spread: 0, color: egui::Color32::from_black_alpha(120) })
                        .inner_margin(egui::Margin { left: 30, right: 20, top: 10, bottom: 10 })
                        .show(ui, |ui| ui.label(egui::RichText::new(text).color(theme::CREAM)));
                    ui.painter().circle_filled(egui::pos2(r.response.rect.left() + 15.0, r.response.rect.center().y), 4.0, theme::alpha(theme::PINK, fade));
                });
            }
        }
        self.poll_identify();
        self.poll_mirror();
        if self.mirror.job.is_some() {
            ctx.request_repaint_after(Duration::from_millis(250));
        }
        if self.ident.is_some() {
            ctx.request_repaint_after(Duration::from_millis(100));
        }
        self.ra_toasts_ui(ctx);
        self.room_hud(ctx);
        self.seat_badge(ctx);
        self.seat_panel(ctx);
        self.import_sheet(ctx);
    }

    fn import_sheet(&mut self, ctx: &egui::Context) {
        let Some(job) = &self.import else { return };
        let snap = job.progress.snapshot();
        let finished = job.report.is_some();
        let mut close = false;
        let mut cancel = false;
        egui::Window::new(crate::i18n::tr("Adding games")).collapsible(false).resizable(false).anchor(egui::Align2::CENTER_CENTER, egui::vec2(0.0, 0.0)).show(ctx, |ui| {
            ui.set_width(420.0);
            if !finished {
                ui.label(egui::RichText::new(if snap.phase.is_empty() { crate::i18n::tr("Reading files").to_string() } else { snap.phase.clone() }).color(theme::CREAM));
                ui.add(egui::ProgressBar::new(snap.fraction()).fill(theme::PINK).desired_height(10.0));
                ui.label(egui::RichText::new(&snap.current).small().color(theme::TEXT_MUTED));
                if ui.button(crate::i18n::tr("Cancel")).clicked() {
                    cancel = true;
                }
            } else {
                let added = job.report.as_ref().map(|r| r.added.len()).unwrap_or(0);
                let dup = job.report.as_ref().map(|r| r.duplicates).unwrap_or(0);
                ui.label(egui::RichText::new(crate::i18n::fill("{n} added", &[("n", &added.to_string())])).size(18.0).color(theme::MINT));
                if dup > 0 {
                    ui.label(egui::RichText::new(crate::i18n::fill("{n} already in the library", &[("n", &dup.to_string())])).color(theme::TEXT_MUTED));
                }
                if let Some(r) = &job.report {
                    for (name, why) in r.unsupported.iter().take(8) {
                        ui.label(egui::RichText::new(format!("{name}: {why}")).small().color(theme::LILAC));
                    }
                }
                for it in snap.problems().into_iter().take(8) {
                    ui.label(egui::RichText::new(format!("{}: {}", it.name, status_text(&it.status))).small().color(theme::LILAC));
                }
                if ui.add(theme::primary_button(crate::i18n::tr("Done"))).clicked() {
                    close = true;
                }
            }
        });
        if cancel {
            job.progress.cancel();
        }
        if close {
            self.import = None;
        }
    }

    fn shots(&mut self, ctx: &egui::Context) {
        let Some((path, after)) = self.opts.shot.clone() else { return };
        let frames = self.playing.as_ref().map(|p| p.handle.shared.lock().unwrap().frames_run).unwrap_or(self.ticks);
        if !self.shot_requested && frames >= after {
            self.shot_requested = true;
            let done = self.shot_done.clone();
            ctx.request_screenshot(move |img| {
                let f = parlor_host::Frame {
                    width: img.size[0] as u32,
                    height: img.size[1] as u32,
                    bgra: img.pixels.iter().flat_map(|c| [c.b(), c.g(), c.r(), 255]).collect(),
                    seq: 0,
                };
                crate::smoke::write_png(&path, &f);
                done.store(true, Ordering::SeqCst);
            });
            ctx.request_repaint();
        }
        if self.shot_done.load(Ordering::SeqCst) {
            ctx.send_viewport_cmd(egui::ViewportCommand::Close);
        }
        ctx.request_repaint_after(Duration::from_millis(50));
    }
}

fn status_text(s: &parlor_import::Status) -> String {
    use parlor_import::Status::*;
    match s {
        Unsupported(w) | Failed(w) => w.clone(),
        Duplicate => crate::i18n::tr("already in the library").into(),
        _ => String::new(),
    }
}

#[cfg(test)]
mod core_tests {
    use super::*;

    #[test]
    fn a_release_build_never_searches_the_working_directory() {
        let release = dirs_for(Some("/env".into()), Some("/opt/parlor/bin".into()), false);
        assert_eq!(release, vec![PathBuf::from("/env"), PathBuf::from("/opt/parlor/bin/cores"), PathBuf::from("/opt/parlor/cores"), PathBuf::from("/opt/parlor/bin")]);
        assert!(!release.iter().any(|d| d.starts_with("build")), "no relative (working directory) search in a release build");
        let dev = dirs_for(None, Some("/x/target/debug".into()), true);
        assert!(dev.contains(&PathBuf::from("build/cores")), "a debug build keeps the source-checkout search");
    }

    #[test]
    fn the_cores_an_architecture_does_not_ship_are_named() {
        let list = include_str!("../../../scripts/desktop-known-failures.txt");
        assert!(not_shipped(list, "win-arm64", "bsnes") && not_shipped(list, "win-arm64", "ppsspp"));
        assert!(not_shipped(list, "linux-x64", "mednafen_supergrafx") && not_shipped(list, "linux-x64", "uzem"));
        assert!(!not_shipped(list, "win-x64", "bsnes"), "Windows x64 ships bsnes");
        assert!(!not_shipped(list, "linux-x64", "bsnes") && !not_shipped(list, "win-arm64", "uzem"));
        assert!(!not_shipped("# win-arm64 bsnes commented out\n", "win-arm64", "bsnes"));
        assert_eq!(platform_name("win-arm64"), "Windows on Arm");
    }

    #[test]
    fn the_message_names_the_game_the_core_and_the_platform() {
        let t = crate::i18n::fill("{game} needs the {name} core, which Parlor for {platform} does not include yet.", &[("game", "Super Game"), ("name", "bsnes"), ("platform", platform_name("win-arm64"))]);
        assert_eq!(t, "Super Game needs the bsnes core, which Parlor for Windows on Arm does not include yet.");
    }
}
