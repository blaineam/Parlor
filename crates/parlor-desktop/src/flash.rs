// SPDX-License-Identifier: AGPL-3.0-or-later
//! Flash movies (.swf) on Windows and Linux: the Ruffle desktop player, run as its own window by Parlor (docs/FLASH.md section 13).
//!
//! The Apple and Android apps embed Ruffle's web build in a sealed web view. On the desktop the equivalent is Ruffle's own desktop
//! player: a pinned release (`scripts/ruffle-pin.txt`), fetched by hash at build time (`scripts/fetch-ruffle-desktop.sh`), shipped beside
//! `parlor(.exe)` in `ruffle/`, and re-checked against the pinned SHA-256 each time a movie starts. It is started with the network off
//! (no URL, socket or file access for the movie, a proxy that goes nowhere) and with the movie, the stage size, a save folder inside
//! Parlor's data folder and the controller map on its command line. Parlor keeps its own window on a "playing" screen, takes the player
//! down when the movie's window closes, Esc is pressed in it, or the controller's Menu button is pressed, and books the time played.
use sha2::{Digest, Sha256};
use std::ffi::OsString;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::OnceLock;
use std::time::{Duration, Instant};

/// The pin file, compiled in so the program and the build script can never disagree about which player is the right one.
const PIN: &str = include_str!("../../../scripts/ruffle-pin.txt");

/// A proxy that nothing listens on. Ruffle sends every HTTP and HTTPS request of a movie through a proxy when given one, so with this
/// one set a movie's `loadMovie`, `URLLoader` and friends fail at connect time instead of reaching the internet.
pub const DEAD_PROXY: &str = "http://127.0.0.1:9";

/// Which build of Parlor this is, as the pin file names targets.
pub fn target() -> &'static str {
    if cfg!(all(windows, target_arch = "aarch64")) {
        "win-arm64"
    } else if cfg!(windows) {
        "win-x64"
    } else {
        "linux-x64"
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Pin {
    pub version: String,
    pub exe_name: String,
    pub exe_sha256: String,
}

/// The pin for one target out of the pin file's text.
pub fn pin_for(text: &str, target: &str) -> Option<Pin> {
    let mut version = None;
    let mut found = None;
    for line in text.lines().map(str::trim).filter(|l| !l.is_empty() && !l.starts_with('#')) {
        let f: Vec<&str> = line.split_whitespace().collect();
        match f.as_slice() {
            ["version", v] => version = Some(v.to_string()),
            [t, _archive, _archive_sha, exe, exe_sha] if *t == target => found = Some((exe.to_string(), exe_sha.to_string())),
            _ => {}
        }
    }
    let (exe_name, exe_sha256) = found?;
    Some(Pin { version: version?, exe_name, exe_sha256 })
}

pub fn pin() -> Option<Pin> {
    pin_for(PIN, target())
}

/// Where the player is looked for, in order: the folder (or file) `PARLOR_RUFFLE` names, `ruffle/` beside the program and one folder up
/// (`<install>/bin/parlor.exe` with `<install>/ruffle`), and in a debug build `build/ruffle` under the working directory. A release
/// build never searches the working directory (the same rule as the cores), and the hash check below still applies to whatever is found.
pub fn candidates(env: Option<PathBuf>, exe_dir: Option<PathBuf>, dev: bool, exe_name: &str) -> Vec<PathBuf> {
    let mut v = vec![];
    if let Some(e) = env {
        v.push(if e.is_dir() { e.join(exe_name) } else { e });
    }
    if let Some(d) = exe_dir {
        v.push(d.join("ruffle").join(exe_name));
        if let Some(up) = d.parent() {
            v.push(up.join("ruffle").join(exe_name));
        }
    }
    if dev {
        v.push(PathBuf::from("build/ruffle").join(exe_name));
    }
    v
}

pub fn locate() -> Option<PathBuf> {
    let p = pin()?;
    let exe_dir = std::env::current_exe().ok().and_then(|e| e.parent().map(|d| d.to_path_buf()));
    candidates(std::env::var_os("PARLOR_RUFFLE").map(PathBuf::from), exe_dir, cfg!(debug_assertions), &p.exe_name).into_iter().find(|c| c.is_file())
}

pub fn sha256_file(path: &Path) -> std::io::Result<String> {
    use std::io::Read;
    let mut f = std::fs::File::open(path)?;
    let mut h = Sha256::new();
    let mut buf = vec![0u8; 1 << 20];
    loop {
        let n = f.read(&mut buf)?;
        if n == 0 {
            break;
        }
        h.update(&buf[..n]);
    }
    Ok(h.finalize().iter().map(|b| format!("{b:02x}")).collect())
}

/// Checks the player at `path` against the pinned hash. Cached per path for the life of the process: a run of one game does not hash
/// 30 MB again for the next.
pub fn verify(path: &Path) -> Result<(), String> {
    static OK: OnceLock<std::sync::Mutex<Vec<PathBuf>>> = OnceLock::new();
    let ok = OK.get_or_init(Default::default);
    if ok.lock().unwrap().iter().any(|p| p == path) {
        return Ok(());
    }
    let pin = pin().ok_or_else(|| "no Flash player is pinned for this build".to_string())?;
    let got = sha256_file(path).map_err(|e| e.to_string())?;
    if got != pin.exe_sha256 {
        return Err(format!("the Flash player's hash is {got}, not the pinned {}", pin.exe_sha256));
    }
    ok.lock().unwrap().push(path.to_path_buf());
    Ok(())
}

/// The ways the player may draw, in the order they are tried (Ruffle's `--graphics`); `None` is its own choice. Ruffle takes the first
/// graphics API that names a device and ends when that device then refuses it, so a broken Vulkan driver would end every movie at once.
/// The same idea as `RENDERERS` in the web page the other apps use (`player.html`), with a fresh process where the page loads itself afresh.
pub const WAYS: &[Option<&str>] = if cfg!(windows) { &[None, Some("dx12"), Some("gl")] } else { &[None, Some("gl")] };

/// A player that fails this soon after its start never got to play the movie (`SETTLED_MS` in `player.html`).
const SETTLED: Duration = Duration::from_secs(20);

/// What to do about a player that ended by itself.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Ended {
    /// Its window was closed: back to the library.
    Closed,
    /// It failed while starting: start it again with this entry of `WAYS`.
    TryWay(usize),
    /// It failed while starting, and no way is left.
    NeverStarted,
    /// It failed in the middle of the movie. Not started again: the person may have been about to leave, and the movie's saves are on disk.
    Crashed,
}

pub fn after_end(code: i32, ran: Duration, way: usize) -> Ended {
    match code {
        0 => Ended::Closed,
        _ if ran >= SETTLED => Ended::Crashed,
        _ if way + 1 < WAYS.len() => Ended::TryWay(way + 1),
        _ => Ended::NeverStarted,
    }
}

/// What `start` needs to know about one movie.
#[derive(Debug, Clone)]
pub struct Spec {
    pub swf: PathBuf,
    /// The movie's stage in pixels when its header says (plain and zlib movies), else the Flash default 550 x 400.
    pub stage: (u32, u32),
    /// Where the movie's own saves (`SharedObject`) go: one folder per game, inside Parlor's data folder.
    pub save_dir: PathBuf,
    /// Ruffle's own settings folder, inside Parlor's data folder so a Ruffle the person installed themselves is never touched.
    pub config_dir: PathBuf,
    /// Which of `WAYS` to draw with.
    pub way: usize,
}

/// The window size for a stage: the stage itself, scaled to fit a laptop screen (never below 320 wide) with the shape kept.
pub fn window_size(stage: (u32, u32)) -> (u32, u32) {
    let (w, h) = (stage.0.max(1) as f64, stage.1.max(1) as f64);
    let k = (1280.0 / w).min(800.0 / h).min(1.0).max(320.0 / w).min(8.0);
    (((w * k).round() as u32).max(1), ((h * k).round() as u32).max(1))
}

/// The command line: sealed from the network, no menu bar (Parlor's own screen is the chrome), the controller mapped to the keys a
/// Flash game reads, saves under Parlor's data folder. Pure, so the tests can read it.
pub fn args(spec: &Spec) -> Vec<OsString> {
    let (w, h) = window_size(spec.stage);
    let mut a: Vec<OsString> = vec![];
    let mut put = |s: &str| a.push(OsString::from(s));
    put("--no-gui");
    put("--width");
    put(&w.to_string());
    put("--height");
    put(&h.to_string());
    // Sealed: no sockets, no links out, no files outside the saves, and HTTP goes to a dead proxy.
    put("--tcp-connections");
    put("deny");
    put("--open-url-mode");
    put("deny");
    put("--filesystem-access-mode");
    put("deny");
    put("--proxy");
    put(DEAD_PROXY);
    put("--storage");
    put("disk");
    // Controller: D-pad is the arrow keys, A is Space, B is X, X is Z, Y is C, Select is Enter (Start and Guide are Parlor's Menu).
    for (button, key) in [("d-pad-up", "up"), ("d-pad-down", "down"), ("d-pad-left", "left"), ("d-pad-right", "right"), ("south", "space"), ("east", "x"), ("west", "z"), ("north", "c"), ("select", "return")] {
        put("-B");
        put(&format!("{button}={key}"));
    }
    if let Some(api) = WAYS.get(spec.way).copied().flatten() {
        a.push("--graphics".into());
        a.push(api.into());
    }
    a.push("--save-directory".into());
    a.push(spec.save_dir.clone().into_os_string());
    a.push("--config".into());
    a.push(spec.config_dir.clone().into_os_string());
    a.push("--cache-directory".into());
    a.push(spec.config_dir.join("cache").into_os_string());
    a.push(spec.swf.clone().into_os_string());
    a
}

/// `parlor --flash-check`: where the player is, whether it is the pinned one. For install problems and CI. Exit code 0 when it would run.
pub fn check() -> i32 {
    let Some(pin) = pin() else {
        println!("FAIL no Flash player is pinned for {}", target());
        return 1;
    };
    let Some(exe) = locate() else {
        println!("FAIL no Flash player found (looked for {} in ruffle/ beside the program, or PARLOR_RUFFLE)", pin.exe_name);
        return 1;
    };
    match verify(&exe) {
        Ok(()) => {
            println!("PASS Ruffle {} at {} matches the pinned SHA-256 {}", pin.version, exe.display(), pin.exe_sha256);
            0
        }
        Err(e) => {
            println!("FAIL {}: {e}", exe.display());
            1
        }
    }
}

/// `parlor --flash-args <movie>`: the command line Parlor would give the player, one argument per line. CI uses it to run the same sealed
/// player on a movie served from a local web server and to prove that nothing reaches the server.
pub fn print_args(swf: &Path, data: &Path) -> i32 {
    let stage = std::fs::read(swf).ok().and_then(|d| parlor_import::flash::stage_size(&d)).unwrap_or((550, 400));
    let spec = Spec { swf: swf.to_path_buf(), stage, save_dir: data.join("Saves").join("flash").join("check"), config_dir: data.join("Flash"), way: 0 };
    for a in args(&spec) {
        println!("{}", a.to_string_lossy());
    }
    0
}

/// A running player.
pub struct Run {
    child: Child,
    pub started: Instant,
    keys: keys::EscWatch,
}

impl Run {
    /// Starts the player on a movie. The hash is checked first; a player that does not match is never run.
    pub fn start(exe: &Path, spec: &Spec) -> Result<Run, String> {
        verify(exe)?;
        std::fs::create_dir_all(&spec.save_dir).map_err(|e| e.to_string())?;
        std::fs::create_dir_all(spec.config_dir.join("cache")).map_err(|e| e.to_string())?;
        let mut cmd = Command::new(exe);
        cmd.args(args(spec)).stdin(Stdio::null());
        // The movie's own proxy setting is the one on its command line; nothing from the environment may route around it.
        for k in ["NO_PROXY", "no_proxy", "ALL_PROXY", "all_proxy", "HTTP_PROXY", "http_proxy", "HTTPS_PROXY", "https_proxy"] {
            cmd.env_remove(k);
        }
        if std::env::var_os("PARLOR_FLASH_DEBUG").is_none() {
            cmd.stdout(Stdio::null()).stderr(Stdio::null());
        }
        // Ruffle follows the OS's own windowing; on Linux it is held to X11 (XWayland on a Wayland desktop) so that Parlor can see
        // Esc in the movie's window, which Wayland does not allow.
        #[cfg(target_os = "linux")]
        if std::env::var_os("DISPLAY").is_some() {
            cmd.env("WINIT_UNIX_BACKEND", "x11").env_remove("WAYLAND_DISPLAY");
        }
        let child = cmd.spawn().map_err(|e| e.to_string())?;
        let keys = keys::EscWatch::new(child.id());
        Ok(Run { child, started: Instant::now(), keys })
    }

    /// Some(code) once the player has ended (the window was closed, or it crashed).
    pub fn exited(&mut self) -> Option<i32> {
        self.child.try_wait().ok().flatten().map(|s| s.code().unwrap_or(-1))
    }

    /// True once per tap of Esc while the movie's window has the keyboard.
    pub fn esc_tapped(&mut self) -> bool {
        self.keys.tapped()
    }

    /// Ends the player and waits for it, so a movie's save is on disk before Parlor goes on.
    pub fn stop(&mut self) {
        if self.child.try_wait().ok().flatten().is_some() {
            return;
        }
        let _ = self.child.kill();
        let t = Instant::now();
        while t.elapsed() < Duration::from_secs(3) {
            if self.child.try_wait().ok().flatten().is_some() {
                return;
            }
            std::thread::sleep(Duration::from_millis(20));
        }
        let _ = self.child.wait();
    }
}

impl Drop for Run {
    fn drop(&mut self) {
        self.stop();
    }
}

/// Esc in the movie's window. Ruffle does not tell its parent about keys, so Parlor asks the OS: is Esc down, and does the process that
/// owns the window with the keyboard focus belong to the player? (A tap of Esc in any other program is none of Parlor's business.)
mod keys {
    #[cfg(windows)]
    pub struct EscWatch {
        pid: u32,
        was_down: bool,
    }
    #[cfg(windows)]
    impl EscWatch {
        pub fn new(pid: u32) -> EscWatch {
            EscWatch { pid, was_down: false }
        }
        pub fn tapped(&mut self) -> bool {
            use windows::Win32::UI::Input::KeyboardAndMouse::{GetAsyncKeyState, VK_ESCAPE};
            use windows::Win32::UI::WindowsAndMessaging::{GetForegroundWindow, GetWindowThreadProcessId};
            // SAFETY: plain queries of the OS's input state; no pointers are kept.
            let (down, recent, owner) = unsafe {
                let state = GetAsyncKeyState(VK_ESCAPE.0 as i32) as u16;
                let mut pid = 0u32;
                GetWindowThreadProcessId(GetForegroundWindow(), Some(&mut pid as *mut u32));
                // Bit 15: down now. Bit 0: pressed since the last look, which catches a tap shorter than the interval between looks.
                (state & 0x8000 != 0, state & 1 != 0, pid)
            };
            let tap = ((down && !self.was_down) || recent) && owner == self.pid;
            self.was_down = down;
            tap
        }
    }

    #[cfg(target_os = "linux")]
    pub struct EscWatch {
        pid: u32,
        was_down: bool,
        x: Option<X>,
    }
    #[cfg(target_os = "linux")]
    struct X {
        lib: x11_dl::xlib::Xlib,
        dpy: *mut x11_dl::xlib::Display,
        keycode: u8,
        pid_atom: std::os::raw::c_ulong,
    }
    #[cfg(target_os = "linux")]
    impl EscWatch {
        pub fn new(pid: u32) -> EscWatch {
            EscWatch { pid, was_down: false, x: X::open() }
        }
        pub fn tapped(&mut self) -> bool {
            let Some(x) = &self.x else { return false };
            let down = x.escape_down();
            let tap = down && !self.was_down && x.focus_pid() == Some(self.pid);
            self.was_down = down;
            tap
        }
    }
    #[cfg(target_os = "linux")]
    impl X {
        fn open() -> Option<X> {
            use std::ffi::CString;
            let lib = x11_dl::xlib::Xlib::open().ok()?;
            // SAFETY: Xlib is called from one thread (the UI's) and the display is closed in Drop.
            unsafe {
                let dpy = (lib.XOpenDisplay)(std::ptr::null());
                if dpy.is_null() {
                    return None;
                }
                let keycode = (lib.XKeysymToKeycode)(dpy, 0xff1b) as u8; // XK_Escape
                let name = CString::new("_NET_WM_PID").ok()?;
                let pid_atom = (lib.XInternAtom)(dpy, name.as_ptr(), 1);
                Some(X { lib, dpy, keycode, pid_atom })
            }
        }
        fn escape_down(&self) -> bool {
            let mut keys = [0 as std::os::raw::c_char; 32];
            // SAFETY: the buffer is the 32 bytes XQueryKeymap writes.
            unsafe { (self.lib.XQueryKeymap)(self.dpy, keys.as_mut_ptr()) };
            ((keys[(self.keycode / 8) as usize] as u8) >> (self.keycode % 8)) & 1 == 1
        }
        /// The process that owns the window with the keyboard focus: its `_NET_WM_PID`, looked for up the window tree.
        fn focus_pid(&self) -> Option<u32> {
            if self.pid_atom == 0 {
                return None;
            }
            // SAFETY: every pointer Xlib fills in is read before it is freed; the display outlives the calls.
            unsafe {
                let (mut w, mut revert) = (0 as std::os::raw::c_ulong, 0);
                (self.lib.XGetInputFocus)(self.dpy, &mut w, &mut revert);
                for _ in 0..8 {
                    if w <= 1 {
                        return None; // None or PointerRoot
                    }
                    let (mut actual, mut format, mut n, mut after) = (0 as std::os::raw::c_ulong, 0, 0 as std::os::raw::c_ulong, 0 as std::os::raw::c_ulong);
                    let mut data: *mut u8 = std::ptr::null_mut();
                    let rc = (self.lib.XGetWindowProperty)(self.dpy, w, self.pid_atom, 0, 1, 0, 6 /* XA_CARDINAL */, &mut actual, &mut format, &mut n, &mut after, &mut data);
                    if rc == 0 && !data.is_null() {
                        // Xlib hands back `n` items of `format` bits (32-bit items are C longs) in a buffer it owns until XFree.
                        let items: &[std::os::raw::c_ulong] = if format == 32 && n >= 1 && actual == 6 { std::slice::from_raw_parts(data as *const std::os::raw::c_ulong, 1) } else { &[] };
                        let pid = items.first().map(|v| *v as u32);
                        (self.lib.XFree)(data as *mut _);
                        if pid.is_some() {
                            return pid;
                        }
                    }
                    let (mut root, mut parent) = (0 as std::os::raw::c_ulong, 0 as std::os::raw::c_ulong);
                    let mut children: *mut std::os::raw::c_ulong = std::ptr::null_mut();
                    let mut count = 0u32;
                    if (self.lib.XQueryTree)(self.dpy, w, &mut root, &mut parent, &mut children, &mut count) == 0 {
                        return None;
                    }
                    if !children.is_null() {
                        (self.lib.XFree)(children as *mut _);
                    }
                    if parent == 0 || parent == root {
                        return None;
                    }
                    w = parent;
                }
                None
            }
        }
    }
    #[cfg(target_os = "linux")]
    impl Drop for X {
        fn drop(&mut self) {
            // SAFETY: opened in `open`, closed once.
            unsafe { (self.lib.XCloseDisplay)(self.dpy) };
        }
    }

    #[cfg(not(any(windows, target_os = "linux")))]
    pub struct EscWatch;
    #[cfg(not(any(windows, target_os = "linux")))]
    impl EscWatch {
        pub fn new(_pid: u32) -> EscWatch {
            EscWatch
        }
        pub fn tapped(&mut self) -> bool {
            false
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_pin_file_names_a_player_for_every_target() {
        for t in ["win-x64", "win-arm64", "linux-x64"] {
            let p = pin_for(PIN, t).unwrap_or_else(|| panic!("a pin for {t}"));
            assert_eq!(p.exe_sha256.len(), 64, "{t}: a SHA-256");
            assert!(p.exe_sha256.chars().all(|c| c.is_ascii_hexdigit() && !c.is_ascii_uppercase()), "{t}: lower-case hex");
            assert_eq!(p.exe_name, if t == "linux-x64" { "ruffle" } else { "ruffle.exe" });
            assert!(p.version.split('.').count() == 3, "a version number");
        }
        assert!(pin_for(PIN, "plan9").is_none());
        assert!(pin().is_some(), "the target this test runs on is pinned");
    }

    #[test]
    fn the_pin_file_is_the_one_the_fetch_script_reads() {
        // Both sides read the same lines: every target row has archive, archive hash, file name and file hash, and the script's
        // archive URL is built from the version.
        let sh = include_str!("../../../scripts/fetch-ruffle-desktop.sh");
        assert!(sh.contains("ruffle-pin.txt") && sh.contains("sha256") && sh.contains("v$version/$archive"));
        for line in PIN.lines().map(str::trim).filter(|l| !l.is_empty() && !l.starts_with('#') && !l.starts_with("version")) {
            let f: Vec<&str> = line.split_whitespace().collect();
            assert_eq!(f.len(), 5, "{line}");
            assert_eq!(f[2].len(), 64, "archive hash in {line}");
            assert!(f[1].contains(pin().unwrap().version.as_str()), "archive name carries the version: {line}");
        }
    }

    #[test]
    fn the_player_is_searched_beside_the_program_and_a_release_never_looks_in_the_working_directory() {
        let rel = candidates(Some("/env".into()), Some("/opt/parlor/bin".into()), false, "ruffle");
        assert_eq!(rel, vec![PathBuf::from("/env"), PathBuf::from("/opt/parlor/bin/ruffle/ruffle"), PathBuf::from("/opt/parlor/ruffle/ruffle")]);
        assert!(!rel.iter().any(|p| p.starts_with("build")));
        let dev = candidates(None, None, true, "ruffle.exe");
        assert_eq!(dev, vec![PathBuf::from("build/ruffle/ruffle.exe")]);
    }

    fn spec() -> Spec {
        Spec { swf: "/lib/ROMs/a.swf".into(), stage: (550, 400), save_dir: "/data/Saves/flash/id1".into(), config_dir: "/data/Flash".into(), way: 0 }
    }

    #[test]
    fn the_player_is_started_sealed_from_the_network() {
        let a: Vec<String> = args(&spec()).iter().map(|s| s.to_string_lossy().into_owned()).collect();
        let after = |flag: &str| a.iter().position(|x| x == flag).map(|i| a[i + 1].clone());
        assert_eq!(after("--tcp-connections").as_deref(), Some("deny"));
        assert_eq!(after("--open-url-mode").as_deref(), Some("deny"));
        assert_eq!(after("--filesystem-access-mode").as_deref(), Some("deny"));
        assert_eq!(after("--proxy").as_deref(), Some(DEAD_PROXY));
        assert!(DEAD_PROXY.starts_with("http://127.0.0.1:"), "the proxy is on this computer, on the discard port");
        assert!(!a.iter().any(|x| x == "--socket-allow" || x == "--upgrade-to-https" || x.starts_with("http") && x != DEAD_PROXY));
        assert_eq!(a.last().unwrap(), "/lib/ROMs/a.swf", "the movie is the last argument and a file path, never a URL");
    }

    #[test]
    fn saves_and_settings_stay_in_parlors_data_folder() {
        let a: Vec<String> = args(&spec()).iter().map(|s| s.to_string_lossy().into_owned()).collect();
        let after = |flag: &str| a.iter().position(|x| x == flag).map(|i| a[i + 1].clone());
        assert_eq!(after("--save-directory").as_deref(), Some("/data/Saves/flash/id1"));
        assert_eq!(after("--config").as_deref(), Some("/data/Flash"));
        assert!(after("--cache-directory").unwrap().starts_with("/data/Flash"));
        assert_eq!(after("--storage").as_deref(), Some("disk"));
    }

    #[test]
    fn the_controller_is_mapped_to_the_keys_a_flash_game_reads() {
        let a: Vec<String> = args(&spec()).iter().map(|s| s.to_string_lossy().into_owned()).collect();
        let maps: Vec<&str> = a.iter().enumerate().filter(|(_, x)| *x == "-B").map(|(i, _)| a[i + 1].as_str()).collect();
        for want in ["d-pad-up=up", "d-pad-left=left", "south=space", "east=x", "west=z", "north=c", "select=return"] {
            assert!(maps.contains(&want), "{want}");
        }
        assert!(!maps.iter().any(|m| m.starts_with("start=") || m.starts_with("mode=")), "Start and Guide belong to Parlor's Menu");
    }

    #[test]
    fn a_player_that_cannot_draw_is_started_again_another_way_until_none_is_left() {
        let early = Duration::from_secs(1);
        let mut way = 0;
        let mut asked = vec![];
        loop {
            let a: Vec<String> = args(&Spec { way, ..spec() }).iter().map(|s| s.to_string_lossy().into_owned()).collect();
            asked.push(a.iter().position(|x| x == "--graphics").map(|i| a[i + 1].clone()));
            assert_eq!(a.last().unwrap(), "/lib/ROMs/a.swf", "the movie stays the last argument");
            match after_end(1, early, way) {
                Ended::TryWay(next) => way = next,
                end => {
                    assert_eq!(end, Ended::NeverStarted);
                    break;
                }
            }
        }
        assert_eq!(asked[0], None, "Ruffle's own choice first");
        assert_eq!(asked.last().unwrap().as_deref(), Some("gl"), "OpenGL last");
        assert_eq!(asked.len(), WAYS.len(), "each way once");
        // A panic (101) and a signal (-1) are failures like any other.
        assert_eq!(after_end(101, early, 0), Ended::TryWay(1));
        assert_eq!(after_end(-1, early, 0), Ended::TryWay(1));
    }

    #[test]
    fn closing_the_window_never_starts_the_movie_again() {
        assert_eq!(after_end(0, Duration::from_secs(1), 0), Ended::Closed);
        assert_eq!(after_end(0, Duration::from_secs(900), 0), Ended::Closed);
        assert_eq!(after_end(101, Duration::from_secs(900), 0), Ended::Crashed, "a crash in the middle is said, not repeated");
    }

    #[test]
    fn the_window_follows_the_stage_and_fits_a_screen() {
        assert_eq!(window_size((550, 400)), (550, 400));
        assert_eq!(window_size((1920, 1080)), (1280, 720));
        let (w, h) = window_size((100, 80));
        assert_eq!((w, h), (320, 256), "a tiny stage is enlarged to a usable window, shape kept");
        assert_eq!(window_size((0, 0)).0 >= 1, true);
    }

    #[test]
    fn a_player_that_is_not_the_pinned_one_is_never_run() {
        let d = std::env::temp_dir().join(format!("parlor-flash-verify-{}", std::process::id()));
        std::fs::create_dir_all(&d).unwrap();
        let fake = d.join("ruffle");
        std::fs::write(&fake, b"#!/bin/sh\necho not ruffle\n").unwrap();
        let e = verify(&fake).unwrap_err();
        assert!(e.contains("not the pinned"), "{e}");
        let r = Run::start(&fake, &Spec { swf: d.join("a.swf"), stage: (550, 400), save_dir: d.join("s"), config_dir: d.join("c"), way: 0 });
        assert!(r.is_err(), "start refuses it before anything runs");
        assert!(!d.join("s").exists(), "and creates nothing");
        assert!(verify(&d.join("missing")).is_err());
        let _ = std::fs::remove_dir_all(&d);
    }

    /// A run around any child process, for the lifecycle tests (the hash check is what keeps `Run::start` off arbitrary programs).
    #[cfg(unix)]
    fn run_of(mut cmd: Command) -> Run {
        let child = cmd.stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null()).spawn().expect("spawn");
        let keys = keys::EscWatch::new(child.id());
        Run { child, started: Instant::now(), keys }
    }

    #[cfg(unix)]
    #[test]
    fn a_player_that_ends_by_itself_is_noticed_and_one_that_runs_is_stopped_and_waited_for() {
        let mut quick = run_of(Command::new("true"));
        let t = Instant::now();
        while quick.exited().is_none() && t.elapsed() < Duration::from_secs(5) {
            std::thread::sleep(Duration::from_millis(10));
        }
        assert_eq!(quick.exited(), Some(0));
        let mut long = run_of({
            let mut c = Command::new("sleep");
            c.arg("60");
            c
        });
        assert!(long.exited().is_none(), "still running");
        let t = Instant::now();
        long.stop();
        assert!(t.elapsed() < Duration::from_secs(5), "stop does not wait for the movie to finish");
        assert!(long.exited().is_some(), "and the process is gone");
        long.stop(); // twice is harmless
    }

    #[test]
    fn the_hash_of_a_file_is_a_sha256() {
        let d = std::env::temp_dir().join(format!("parlor-flash-sha-{}", std::process::id()));
        std::fs::create_dir_all(&d).unwrap();
        std::fs::write(d.join("abc"), b"abc").unwrap();
        assert_eq!(sha256_file(&d.join("abc")).unwrap(), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
        let _ = std::fs::remove_dir_all(&d);
    }
}
