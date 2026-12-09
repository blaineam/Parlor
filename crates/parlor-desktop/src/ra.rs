// SPDX-License-Identifier: AGPL-3.0-or-later
//! RetroAchievements. rcheevos (MIT, vendored and already built into parlor-host) does the hashing, rules and unlock logic; its
//! thin C shim `parlor_ra.c` has no networking. This module is the other half, as `RAService`/`RANetwork` are on Apple: it answers
//! the shim's HTTP requests on worker threads, turns its events into toasts, keeps the sign-in token in the OS credential store
//! (Windows Credential Manager, the Secret Service on Linux) and exposes the hardcore rules. The password goes to rcheevos once
//! and is never stored or logged.
use std::ffi::{c_char, c_void, CStr, CString};
use std::sync::atomic::{AtomicPtr, Ordering};

#[repr(C)]
pub struct Phra {
    _p: [u8; 0],
}

#[repr(C)]
#[derive(Clone)]
pub struct RawEvent {
    ty: u32,
    id: u32,
    points: u32,
    a: u32,
    b: u32,
    result: i32,
    title: [c_char; 96],
    text: [c_char; 192],
    url: [c_char; 160],
}

#[repr(C)]
#[derive(Clone)]
pub struct RawAchievement {
    id: u32,
    points: u32,
    state: u32,
    bucket: u32,
    unlocked: u32,
    ty: u32,
    rarity: f32,
    rarity_hardcore: f32,
    measured_percent: f32,
    unlock_time: i64,
    title: [c_char; 96],
    description: [c_char; 192],
    progress: [c_char; 24],
    badge_url: [c_char; 160],
}

#[repr(C)]
#[derive(Clone)]
pub struct RawGame {
    id: u32,
    num_core: u32,
    num_unlocked: u32,
    num_unsupported: u32,
    points_core: u32,
    points_unlocked: u32,
    has_rich_presence: i32,
    has_leaderboards: i32,
    title: [c_char; 128],
    badge_url: [c_char; 160],
}

type HttpFn = extern "C" fn(*mut c_void, u64, *const c_char, *const c_char);

extern "C" {
    fn phra_create(http: HttpFn, userdata: *mut c_void) -> *mut Phra;
    fn phra_user_agent_clause(p: *mut Phra, buf: *mut c_char, cap: usize) -> usize;
    fn phra_http_complete(p: *mut Phra, req: u64, status: i32, body: *const u8, len: usize);
    fn phra_poll_event(p: *mut Phra, out: *mut RawEvent) -> i32;
    fn phra_login_password(p: *mut Phra, user: *const c_char, password: *const c_char);
    fn phra_login_token(p: *mut Phra, user: *const c_char, token: *const c_char);
    fn phra_logout(p: *mut Phra);
    fn phra_load_game(p: *mut Phra, core: *mut c_void, console: u32, path: *const c_char, data: *const u8, len: usize);
    fn phra_unload_game(p: *mut Phra);
    fn phra_game(p: *mut Phra, out: *mut RawGame) -> i32;
    fn phra_set_hardcore(p: *mut Phra, on: i32);
    fn phra_hardcore(p: *mut Phra) -> i32;
    fn phra_do_frame(p: *mut Phra);
    fn phra_idle(p: *mut Phra);
    fn phra_reset(p: *mut Phra);
    fn phra_snapshot_achievements(p: *mut Phra) -> u32;
    fn phra_achievement_at(p: *mut Phra, i: u32, out: *mut RawAchievement) -> i32;
    fn phra_rich_presence(p: *mut Phra, buf: *mut c_char, cap: usize) -> usize;
    fn phra_is_system_allowed(core_name: *const c_char, console: u32) -> i32;
}

const SERVICE: &str = "Parlor RetroAchievements";
/// The process-wide client (libretro cores are one per process, so is this).
static CLIENT: AtomicPtr<Phra> = AtomicPtr::new(std::ptr::null_mut());
static AGENT: std::sync::OnceLock<String> = std::sync::OnceLock::new();

fn cs(a: &[c_char]) -> String {
    unsafe { CStr::from_ptr(a.as_ptr()) }.to_string_lossy().into_owned()
}

extern "C" fn on_request(_ud: *mut c_void, id: u64, url: *const c_char, post: *const c_char) {
    let url = unsafe { CStr::from_ptr(url) }.to_string_lossy().into_owned();
    let post = if post.is_null() { None } else { Some(unsafe { CStr::from_ptr(post) }.to_string_lossy().into_owned()) };
    std::thread::spawn(move || {
        let ua = AGENT.get().cloned().unwrap_or_else(|| "Parlor".into());
        let r = match &post {
            Some(b) => crate::http::post_raw(&url, &ua, b),
            None => crate::http::get(&url, &ua),
        };
        let p = CLIENT.load(Ordering::SeqCst);
        if p.is_null() {
            return;
        }
        match r {
            // 0 tells rcheevos the server is unreachable: it queues unlocks and retries.
            Err(_) => unsafe { phra_http_complete(p, id, 0, std::ptr::null(), 0) },
            Ok((status, body)) => unsafe { phra_http_complete(p, id, status as i32, body.as_ptr(), body.len()) },
        }
    });
}

/// What the app shows.
#[derive(Debug, Clone, PartialEq)]
pub enum Event {
    Login { ok: bool, name: String, token: String, error: String },
    Game { ok: bool, title: String, error: String },
    Unlock { title: String, description: String, points: u32, badge: String },
    LeaderboardSubmitted { title: String },
    Completed { title: String },
    Reset,
    Disconnected,
    Reconnected,
    ServerError(String),
}

#[derive(Debug, Clone, Default)]
pub struct Row {
    pub title: String,
    pub description: String,
    pub points: u32,
    pub unlocked: bool,
    pub progress: String,
}

#[derive(Debug, Clone, Default)]
pub struct Summary {
    pub title: String,
    pub unlocked: u32,
    pub total: u32,
    pub points: u32,
    pub points_total: u32,
}

/// A copyable handle to the shared client for the emulation thread.
#[derive(Clone, Copy)]
pub struct Handle(*mut Phra);
unsafe impl Send for Handle {}
unsafe impl Sync for Handle {}

pub fn client() -> Option<Handle> {
    let p = CLIENT.load(Ordering::SeqCst);
    (!p.is_null()).then_some(Handle(p))
}

/// Creates the client on first use (never destroyed: it lives as long as the process).
pub fn ensure(version: &str) -> Handle {
    if let Some(h) = client() {
        return h;
    }
    let p = unsafe { phra_create(on_request, std::ptr::null_mut()) };
    let mut buf = [0 as c_char; 64];
    let n = unsafe { phra_user_agent_clause(p, buf.as_mut_ptr(), buf.len()) };
    let clause = if n > 0 { cs(&buf) } else { String::new() };
    let _ = AGENT.set(format!("Parlor/{version} {clause}").trim().to_string());
    CLIENT.store(p, Ordering::SeqCst);
    Handle(p)
}

/// RetroAchievements' console id for a system, if it has a set here (the table the Apple app uses).
pub fn console_id(system: &str) -> Option<u32> {
    Some(match system {
        "nes" => 7,
        "snes" => 3,
        "gb" => 4,
        "gbc" => 6,
        "gba" => 5,
        "atari2600" => 25,
        "atari7800" => 51,
        "atari5200" => 50,
        "lynx" => 13,
        "pce" | "supergrafx" => 8,
        "ngpc" => 14,
        "wswan" => 53,
        "vb" => 28,
        "pokemini" => 24,
        "jaguar" => 17,
        "uzebox" => 80,
        "psx" => 12,
        "genesis" => 1,
        "sg1000" => 33,
        "n64" => 2,
        "ds" => 18,
        "psp" => 41,
        _ => return None,
    })
}

impl Handle {
    pub fn set_hardcore(self, on: bool) {
        unsafe { phra_set_hardcore(self.0, on as i32) }
    }
    pub fn hardcore(self) -> bool {
        unsafe { phra_hardcore(self.0) != 0 }
    }
    /// True while a game with a set is loaded and hardcore is on: no state loads, cheats or rewind.
    pub fn hardcore_active(self) -> bool {
        self.hardcore() && self.summary().is_some()
    }
    pub fn do_frame(self) {
        unsafe { phra_do_frame(self.0) }
    }
    pub fn idle(self) {
        unsafe { phra_idle(self.0) }
    }
    pub fn reset(self) {
        unsafe { phra_reset(self.0) }
    }
    pub fn login_password(self, user: &str, password: &str) {
        if let (Ok(u), Ok(p)) = (CString::new(user), CString::new(password)) {
            unsafe { phra_login_password(self.0, u.as_ptr(), p.as_ptr()) }
        }
    }
    pub fn login_token(self, user: &str, token: &str) {
        if let (Ok(u), Ok(t)) = (CString::new(user), CString::new(token)) {
            unsafe { phra_login_token(self.0, u.as_ptr(), t.as_ptr()) }
        }
    }
    pub fn logout(self) {
        unsafe { phra_logout(self.0) }
    }
    pub fn system_allowed(self, core_name: &str, console: u32) -> bool {
        CString::new(core_name).map(|c| unsafe { phra_is_system_allowed(c.as_ptr(), console) } == 1).unwrap_or(false)
    }
    /// Hashes and identifies the game and starts the session; the answer arrives as an `Event::Game`. Call from the emulation thread
    /// once the core has the game loaded and `parlor_host::ffi_cheevos::attach_desktop_host` has been given the host.
    pub fn load_game(self, console: u32, path: &str, data: Option<&[u8]>) {
        let Ok(p) = CString::new(path) else { return };
        let core = parlor_host::ffi_cheevos::DESKTOP_CORE as *mut c_void;
        match data {
            Some(d) => unsafe { phra_load_game(self.0, core, console, p.as_ptr(), d.as_ptr(), d.len()) },
            None => unsafe { phra_load_game(self.0, core, console, p.as_ptr(), std::ptr::null(), 0) },
        }
    }
    pub fn unload_game(self) {
        unsafe { phra_unload_game(self.0) }
    }
    pub fn summary(self) -> Option<Summary> {
        let mut g = std::mem::MaybeUninit::<RawGame>::zeroed();
        if unsafe { phra_game(self.0, g.as_mut_ptr()) } == 0 {
            return None;
        }
        let g = unsafe { g.assume_init() };
        Some(Summary { title: cs(&g.title), unlocked: g.num_unlocked, total: g.num_core, points: g.points_unlocked, points_total: g.points_core })
    }
    pub fn achievements(self) -> Vec<Row> {
        let n = unsafe { phra_snapshot_achievements(self.0) };
        (0..n)
            .filter_map(|i| {
                let mut a = std::mem::MaybeUninit::<RawAchievement>::zeroed();
                if unsafe { phra_achievement_at(self.0, i, a.as_mut_ptr()) } == 0 {
                    return None;
                }
                let a = unsafe { a.assume_init() };
                Some(Row { title: cs(&a.title), description: cs(&a.description), points: a.points, unlocked: a.unlocked != 0, progress: cs(&a.progress) })
            })
            .collect()
    }
    pub fn rich_presence(self) -> String {
        let mut buf = [0 as c_char; 256];
        let n = unsafe { phra_rich_presence(self.0, buf.as_mut_ptr(), buf.len()) };
        if n == 0 { String::new() } else { cs(&buf) }
    }
    /// Everything rcheevos has to say since the last call.
    pub fn poll(self) -> Vec<Event> {
        let mut out = vec![];
        loop {
            let mut e = std::mem::MaybeUninit::<RawEvent>::zeroed();
            if unsafe { phra_poll_event(self.0, e.as_mut_ptr()) } == 0 {
                break;
            }
            let e = unsafe { e.assume_init() };
            let ev = match e.ty {
                1 => Event::Login { ok: e.result == 0, name: cs(&e.title), token: if e.result == 0 { cs(&e.text) } else { String::new() }, error: if e.result == 0 { String::new() } else { cs(&e.text) } },
                2 => Event::Game { ok: e.result == 0, title: cs(&e.title), error: cs(&e.text) },
                3 => Event::Unlock { title: cs(&e.title), description: cs(&e.text), points: e.points, badge: cs(&e.url) },
                6 => Event::LeaderboardSubmitted { title: cs(&e.title) },
                15 => Event::Reset,
                16 => Event::Completed { title: cs(&e.title) },
                17 => Event::ServerError(cs(&e.text)),
                18 => Event::Disconnected,
                19 => Event::Reconnected,
                _ => continue,
            };
            out.push(ev);
        }
        out
    }
}

// ---- the token, in the OS credential store ----

pub fn save_token(user: &str, token: &str) -> Result<(), String> {
    keyring::Entry::new(SERVICE, user).and_then(|e| e.set_password(token)).map_err(|e| e.to_string())
}
pub fn load_token(user: &str) -> Option<String> {
    keyring::Entry::new(SERVICE, user).ok()?.get_password().ok()
}
pub fn delete_token(user: &str) {
    if let Ok(e) = keyring::Entry::new(SERVICE, user) {
        let _ = e.delete_credential();
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn console_ids_match_the_apple_table() {
        assert_eq!(console_id("nes"), Some(7));
        assert_eq!(console_id("supergrafx"), Some(8));
        assert_eq!(console_id("psx"), Some(12));
        assert_eq!(console_id("chip8"), None);
    }
    #[test]
    fn raw_layouts_match_the_c_header() {
        // uint32 x5 + int32 + 96 + 192 + 160 chars
        assert_eq!(std::mem::size_of::<RawEvent>(), 24 + 96 + 192 + 160);
        assert_eq!(std::mem::size_of::<RawGame>(), 32 + 128 + 160);
        assert_eq!(std::mem::size_of::<RawAchievement>() % 8, 0);
    }
    #[test]
    fn the_fake_server_round_trip_is_not_needed_to_start_a_client() {
        let h = ensure("test");
        h.set_hardcore(false);
        assert!(!h.hardcore());
        assert!(h.summary().is_none());
        assert!(h.poll().is_empty());
    }
}
