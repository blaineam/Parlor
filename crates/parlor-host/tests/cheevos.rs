// SPDX-License-Identifier: AGPL-3.0-or-later
//! Cheats and RetroAchievements against a real core (mGBA) and a scripted fake RA server.
//! Cores are process-global, so every scenario runs in this one #[test] (skipped when the core is not built).
use parlor_host::ffi::*;
use parlor_host::ffi_cheevos::*;
use std::ffi::{c_char, c_void, CStr, CString};
use std::path::PathBuf;
use std::sync::Mutex;

fn core(name: &str) -> Option<String> {
    let root = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../..");
    let mut dirs = vec![root.join("build/cores/macosx")];
    if let Ok(d) = std::env::var("PARLOR_CORES_DIR") {
        dirs.insert(0, PathBuf::from(d));
    }
    dirs.into_iter().map(|d| d.join(format!("{name}_libretro.dylib"))).find(|p| p.exists()).map(|p| p.to_string_lossy().into_owned())
}

#[repr(C)]
struct Ev {
    ty: u32,
    id: u32,
    points: u32,
    a: u32,
    b: u32,
    result: i32,
    title: [u8; 96],
    text: [u8; 192],
    url: [u8; 160],
}
#[repr(C)]
struct Game {
    id: u32,
    num_core: u32,
    num_unlocked: u32,
    num_unsupported: u32,
    points_core: u32,
    points_unlocked: u32,
    has_rp: i32,
    has_lb: i32,
    title: [u8; 128],
    badge: [u8; 160],
}
#[repr(C)]
struct Ach {
    id: u32,
    points: u32,
    state: u32,
    bucket: u32,
    unlocked: u32,
    ty: u32,
    rarity: f32,
    rarity_hc: f32,
    pct: f32,
    unlock_time: i64,
    title: [u8; 96],
    desc: [u8; 192],
    progress: [u8; 24],
    badge: [u8; 160],
}
enum Ra {}
type HttpFn = extern "C" fn(*mut c_void, u64, *const c_char, *const c_char);
extern "C" {
    fn phra_create(http: HttpFn, ud: *mut c_void) -> *mut Ra;
    fn phra_destroy(ra: *mut Ra);
    fn phra_http_complete(ra: *mut Ra, id: u64, status: i32, body: *const u8, len: usize);
    fn phra_poll_event(ra: *mut Ra, out: *mut Ev) -> i32;
    fn phra_login_password(ra: *mut Ra, u: *const c_char, p: *const c_char);
    fn phra_load_game(ra: *mut Ra, core: *mut c_void, console: u32, path: *const c_char, data: *const u8, len: usize);
    fn phra_game(ra: *mut Ra, out: *mut Game) -> i32;
    fn phra_do_frame(ra: *mut Ra);
    fn phra_set_hardcore(ra: *mut Ra, on: i32);
    fn phra_hardcore(ra: *mut Ra) -> i32;
    fn phra_snapshot_achievements(ra: *mut Ra) -> u32;
    fn phra_achievement_at(ra: *mut Ra, i: u32, out: *mut Ach) -> i32;
    fn phra_rich_presence(ra: *mut Ra, buf: *mut c_char, cap: usize) -> usize;
    fn phra_is_system_allowed(core_name: *const c_char, console: u32) -> i32;
}

fn text(b: &[u8]) -> String {
    let n = b.iter().position(|&c| c == 0).unwrap_or(b.len());
    String::from_utf8_lossy(&b[..n]).into_owned()
}

struct Server {
    ra: *mut Ra,
    offline: bool,
    log: Mutex<Vec<String>>,
}

extern "C" fn http(ud: *mut c_void, id: u64, url: *const c_char, post: *const c_char) {
    let srv = unsafe { &*(ud as *const Server) };
    let post = if post.is_null() { String::new() } else { unsafe { CStr::from_ptr(post) }.to_string_lossy().into_owned() };
    let _ = url;
    let req = post.split('&').find_map(|kv| kv.strip_prefix("r=")).unwrap_or("?").to_string();
    srv.log.lock().unwrap().push(format!("{req}: {post}"));
    if srv.offline {
        unsafe { phra_http_complete(srv.ra, id, 0, std::ptr::null(), 0) };
        return;
    }
    let body = match req.as_str() {
        "login2" => r#"{"Success":true,"User":"Tester","DisplayName":"Tester","Token":"SECRETTOKEN","Score":100,"SoftcoreScore":10,"Messages":0}"#.to_string(),
        "gameid" => r#"{"Success":true,"GameID":4242}"#.to_string(),
        "patch" => r#"{"Success":true,"PatchData":{"ID":4242,"Title":"Fixture Quest","ConsoleID":4,"ImageIcon":"/Images/000001.png","RichPresencePatch":"Format:Lives\nFormatType=VALUE\n\nDisplay:\nPlaying with @Lives(0xH00c000) lives","Achievements":[
            {"ID":1,"Title":"Ninety-nine","Description":"Reach 99 in the first byte","Flags":3,"Points":5,"MemAddr":"0xH00c000=99","Author":"a","BadgeName":"00001","Created":1,"Modified":1},
            {"ID":2,"Title":"Hundred","Description":"Reach 100","Flags":3,"Points":10,"MemAddr":"0xH00c000=100","Author":"a","BadgeName":"00002","Created":1,"Modified":1}],
            "Leaderboards":[]}}"#.to_string(),
        "startsession" => r#"{"Success":true,"Unlocks":[],"HardcoreUnlocks":[],"ServerNow":1700000000}"#.to_string(),
        "awardachievement" => r#"{"Success":true,"Score":115,"SoftcoreScore":15,"AchievementID":1,"AchievementsRemaining":1}"#.to_string(),
        _ => r#"{"Success":true}"#.to_string(),
    };
    unsafe { phra_http_complete(srv.ra, id, 200, body.as_ptr(), body.len()) };
}

fn drain(ra: *mut Ra) -> Vec<Ev> {
    let mut v = Vec::new();
    loop {
        let mut e: Ev = unsafe { std::mem::zeroed() };
        if unsafe { phra_poll_event(ra, &mut e) } == 0 {
            return v;
        }
        v.push(e);
    }
}

#[test]
fn cheats_and_achievements_on_a_real_core() {
    let Some(path) = core("mgba") else { eprintln!("skip: mgba not built (set PARLOR_CORES_DIR)"); return };
    let rom_path = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../Showcase/roms/gb/tobu.gb");
    let Ok(rom) = std::fs::read(&rom_path) else { eprintln!("skip: no ROM"); return };

    let c_path = CString::new(path).unwrap();
    let c_tmp = CString::new("/tmp").unwrap();
    let c_rom = CString::new(rom_path.to_str().unwrap()).unwrap();
    let core = ph_open(c_path.as_ptr(), c_tmp.as_ptr(), c_tmp.as_ptr());
    assert!(!core.is_null());
    assert_eq!(ph_load(core, c_rom.as_ptr(), rom.as_ptr(), rom.len()), 0);
    for _ in 0..120 {
        ph_run(core);
    }

    let gb = CString::new("gb").unwrap();
    let peek = |addr: usize| -> u8 {
        let (mut p, mut n) = (std::ptr::null_mut(), 0usize);
        ph_core_memory(core, 2, &mut p, &mut n);
        assert!(n >= 0x2000, "system ram exposed");
        unsafe { *p.add(addr - 0xC000) }
    };

    // ---- cheats: native path (mGBA's retro_cheat_set understands GameShark) ----
    let analyze = |code: &str| {
        let c = CString::new(code).unwrap();
        let p = ph_cheat_analyze(core, gb.as_ptr(), c.as_ptr());
        let s = unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned();
        ph_string_free(p);
        s
    };
    assert!(analyze("0142A0C0").contains("\"mode\":\"core\""), "{}", analyze("0142A0C0"));
    let code = CString::new("0142A0C0").unwrap(); // write 0x42 to 0xC0A0
    assert_eq!(ph_cheat_set(core, 0, 1, gb.as_ptr(), code.as_ptr()), 1);
    for _ in 0..3 {
        ph_run(core);
    }
    assert_eq!(peek(0xC0A0), 0x42, "native GameShark applied by mGBA");
    ph_cheat_clear(core);

    // ---- cheats: memory-poke fallback (we decode and write every frame; no retro_cheat_set involved) ----
    let c2 = CString::new("0177A1C0").unwrap(); // write 0x77 to 0xC0A1
    assert_eq!(ph_cheat_set_poke(core, 0, 1, gb.as_ptr(), c2.as_ptr()), 2);
    ph_run(core);
    assert_eq!(peek(0xC0A1), 0x77, "poked after the frame");
    ph_cheat_set_poke(core, 0, 0, gb.as_ptr(), c2.as_ptr());
    ph_cheat_clear(core);

    // ---- RetroAchievements against the scripted server ----
    let mut srv = Box::new(Server { ra: std::ptr::null_mut(), offline: false, log: Mutex::new(Vec::new()) });
    let ra = unsafe { phra_create(http, &mut *srv as *mut Server as *mut c_void) };
    srv.ra = ra;
    assert!(!ra.is_null());
    let (u, p) = (CString::new("Tester").unwrap(), CString::new("hunter2").unwrap());
    unsafe { phra_login_password(ra, u.as_ptr(), p.as_ptr()) };
    let evs = drain(ra);
    let login = evs.iter().find(|e| e.ty == 1).expect("login event");
    assert_eq!(login.result, 0);
    assert_eq!(text(&login.text), "SECRETTOKEN", "token comes back for the Keychain; password is never kept");

    unsafe { phra_load_game(ra, core as *mut c_void, 4, c_rom.as_ptr(), rom.as_ptr(), rom.len()) };
    let evs = drain(ra);
    let load = evs.iter().find(|e| e.ty == 2).unwrap_or_else(|| panic!("load event; server saw {:?}", srv.log.lock().unwrap()));
    assert_eq!(load.result, 0, "{}", text(&load.text));
    assert_eq!(load.id, 4242);
    let mut g: Game = unsafe { std::mem::zeroed() };
    assert_eq!(unsafe { phra_game(ra, &mut g) }, 1);
    assert_eq!((text(&g.title).as_str(), g.num_core, g.points_core), ("Fixture Quest", 2, 15));
    assert_eq!(unsafe { phra_snapshot_achievements(ra) }, 2);
    let mut a: Ach = unsafe { std::mem::zeroed() };
    assert_eq!(unsafe { phra_achievement_at(ra, 0, &mut a) }, 1);
    assert!(text(&a.badge).starts_with("https://"), "badge url {}", text(&a.badge));
    let hash_req = srv.log.lock().unwrap().iter().find(|l| l.starts_with("gameid")).cloned().unwrap();
    assert!(hash_req.contains("m="), "ROM was hashed: {hash_req}");
    assert_eq!(unsafe { phra_is_system_allowed(c"mGBA".as_ptr(), 4) }, 1);

    // Game Boy RA addresses are the console's own: 0xC000 is work RAM. Write 99 there with a cheat and let rcheevos see it.
    for _ in 0..5 {
        ph_run(core);
        unsafe { phra_do_frame(ra) };
    }
    assert!(drain(ra).iter().all(|e| e.ty != 3), "nothing unlocks before the value is reached");
    let c99 = CString::new("016300C0").unwrap();
    assert_eq!(ph_cheat_set(core, 1, 1, gb.as_ptr(), c99.as_ptr()), 1);
    for _ in 0..10 {
        ph_run(core);
        unsafe { phra_do_frame(ra) };
    }
    let evs = drain(ra);
    let ach = evs.iter().find(|e| e.ty == 3).expect("achievement unlocked from emulated memory");
    assert_eq!((ach.id, ach.points, text(&ach.title).as_str()), (1, 5, "Ninety-nine"));
    assert!(srv.log.lock().unwrap().iter().any(|l| l.starts_with("awardachievement") && l.contains("a=1")), "unlock submitted");
    let mut rp = vec![0 as c_char; 128];
    unsafe { phra_rich_presence(ra, rp.as_mut_ptr(), rp.len()) };
    let rp = unsafe { CStr::from_ptr(rp.as_ptr()) }.to_string_lossy().into_owned();
    assert!(rp.starts_with("Playing with "), "rich presence: {rp}");

    // ---- offline: the unlock queues, play never blocks ----
    srv.offline = true;
    let c100 = CString::new("016400C0").unwrap();
    ph_cheat_set(core, 1, 1, gb.as_ptr(), c100.as_ptr());
    let t = std::time::Instant::now();
    for _ in 0..10 {
        ph_run(core);
        unsafe { phra_do_frame(ra) };
    }
    assert!(t.elapsed().as_secs() < 2, "offline must not stall frames");
    let evs = drain(ra);
    assert!(evs.iter().any(|e| e.ty == 3 && e.id == 2), "unlock still shown locally while offline");
    assert!(evs.iter().any(|e| e.ty == 19), "disconnected event raised: {:?}", evs.iter().map(|e| e.ty).collect::<Vec<_>>());

    // ---- hardcore flag ----
    unsafe { phra_set_hardcore(ra, 1) };
    assert_eq!(unsafe { phra_hardcore(ra) }, 1);
    unsafe { phra_set_hardcore(ra, 0) };

    unsafe { phra_destroy(ra) };
    ph_cheat_clear(core);
    ph_close(core);
}
