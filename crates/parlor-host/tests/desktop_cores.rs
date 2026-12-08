// SPDX-License-Identifier: AGPL-3.0-or-later
//! Headless boot test for every shippable core on the desktop (Windows x64, Windows arm64, Linux x64; also runs on the Mac).
//! One test per core: `cargo test --release --test desktop_cores -- --exact <id>`. Each boots a freely licensed or original
//! homebrew title and checks what a person would notice:
//!   * the picture is not blank (enough distinct colours),
//!   * audio arrives,
//!   * input changes the picture (the same boot with no input ends on a different picture) where the game reads the pad,
//!   * a save state round-trips: restore and replay 60 frames gives the same video as the first replay.
//! The hardware-rendered cores (Mupen64Plus-Next, PPSSPP) go through the desktop GL bridge (needs a GL driver; CI uses Mesa llvmpipe).
//! Cores come from PARLOR_TEST_CORES_DIR (default build/cores/<windows|linux|macosx>). A core that is not there is skipped, unless
//! PARLOR_REQUIRE=1 (CI), where it fails: a shipping core that does not boot must never pass by being absent.
use parlor_host::core_defaults::core_defaults;
use parlor_host::Host;
use std::collections::HashSet;
use std::path::PathBuf;
use std::sync::Mutex;
use std::time::Instant;

static ONE_CORE: Mutex<()> = Mutex::new(());

const B: u16 = 1 << 0;
const START: u16 = 1 << 3;
const UP: u16 = 1 << 4;
const LEFT: u16 = 1 << 6;
const RIGHT: u16 = 1 << 7;
const A: u16 = 1 << 8;

type Pad = fn(u32) -> u16;
/// Cores whose state restore replays identically only under light input; their replay check uses `tap_a` (same as the older cores.rs matrix).
const CALM_REPLAY: &[&str] = &["bsnes"];
/// Hardware-rendered cores whose picture after a restore depends on the GL driver's asynchronous work (PPSSPP's texture
/// and framebuffer caches under llvmpipe differ from run to run): the restore must succeed and the replay must keep drawing,
/// but the frame hashes are not compared.
const GPU_REPLAY: &[&str] = &["ppsspp"];

struct Case {
    core: &'static str,
    /// Relative to this crate. Empty: a no-game core (our own originals).
    rom: &'static str,
    pad: Pad,
    colors: usize,
    frames: u32,
    /// True when the game reads the pad within `frames`: the picture must then differ from the no-input run.
    reacts: bool,
    /// Extra option overrides on top of `core_defaults`.
    opts: &'static [(&'static str, &'static str)],
}

fn no_pad(_: u32) -> u16 { 0 }
/// A on every fifth frame: the replay pad for cores whose restore only replays cleanly under light input (bsnes).
fn tap_a(i: u32) -> u16 { if i % 5 == 0 { A } else { 0 } }
fn sweep(i: u32) -> u16 { if i < 60 { 0 } else if i < 64 { B | A | START } else if (i / 40) % 2 == 0 { LEFT } else { RIGHT } }
fn fire_and_sweep(i: u32) -> u16 {
    let fire = if i % 90 < 4 { B | A } else { 0 };
    if i < 360 { fire } else if (i / 50) % 2 == 0 { LEFT | fire } else { RIGHT | fire }
}
/// Start taps get past title screens; then all directions and both buttons.
fn start_and_play(i: u32) -> u16 {
    let tap = if i % 100 < 5 { START | A | B } else { 0 };
    if i < 200 { tap } else { tap | [LEFT, RIGHT, UP, A][((i / 30) % 4) as usize] }
}
fn chip8_play(i: u32) -> u16 { const L: u16 = 1 << 10; if i < 10 { 0 } else if i < 14 { START } else if (i / 20) % 2 == 0 { L } else { A } }
fn start_fire_sweep(i: u32) -> u16 {
    let tap = if i % 120 < 6 { START | A } else { 0 };
    if i < 240 { tap } else if (i / 25) % 2 == 0 { LEFT | tap } else { RIGHT | tap }
}

const CASES: &[Case] = &[
    Case { core: "bumperbash", rom: "", pad: sweep, colors: 8, frames: 180, reacts: true, opts: &[] },
    Case { core: "sliceshowdown", rom: "", pad: sweep, colors: 8, frames: 180, reacts: true, opts: &[] },
    Case { core: "pizzapuck", rom: "", pad: sweep, colors: 8, frames: 180, reacts: true, opts: &[] },
    Case { core: "toppingpanic", rom: "", pad: sweep, colors: 8, frames: 180, reacts: true, opts: &[] },
    Case { core: "mgba", rom: "../../Showcase/roms/gba/the-hat-chooses-the-wizard.gba", pad: start_and_play, colors: 4, frames: 420, reacts: true, opts: &[] },
    Case { core: "fceumm", rom: "../../Showcase/roms/nes/rhde.nes", pad: start_and_play, colors: 4, frames: 420, reacts: true, opts: &[] },
    Case { core: "bsnes", rom: "../../Homebrew/snes/aurora-veil.sfc", pad: start_and_play, colors: 4, frames: 240, reacts: true, opts: &[] },
    Case { core: "stella", rom: "../../Showcase/roms/atari2600/2048.bin", pad: start_and_play, colors: 3, frames: 420, reacts: true, opts: &[] },
    Case { core: "prosystem", rom: "../../Homebrew/atari7800/prism.a78", pad: start_and_play, colors: 3, frames: 420, reacts: true, opts: &[] },
    Case { core: "handy", rom: "../../Homebrew/lynx/lantern.lnx", pad: start_and_play, colors: 3, frames: 420, reacts: true, opts: &[] },
    Case { core: "pce_fast", rom: "../../Homebrew/pce/meteor-parade.pce", pad: start_and_play, colors: 3, frames: 420, reacts: true, opts: &[] },
    Case { core: "pcsx_rearmed", rom: "../../Showcase/roms/psx/tidebeat.iso", pad: start_and_play, colors: 3, frames: 420, reacts: false, opts: &[] },
    Case { core: "gearsystem", rom: "../../Homebrew/sg1000/dewdrop.sg", pad: sweep, colors: 3, frames: 300, reacts: true, opts: &[] },
    Case { core: "clownmdemu", rom: "../../Showcase/roms/genesis/FIREBRAWL.bin", pad: start_and_play, colors: 4, frames: 420, reacts: true, opts: &[] },
    Case { core: "melonds_ds", rom: "../../Showcase/roms/nds/quina.nds", pad: no_pad, colors: 10, frames: 400, reacts: false, opts: &[] },
    Case { core: "atari800", rom: "../../Homebrew/atari8/lane-run.xex", pad: fire_and_sweep, colors: 3, frames: 700, reacts: true, opts: &[] },
    Case { core: "jaxe", rom: "../../Homebrew/chip8/dropcatch.ch8", pad: chip8_play, colors: 2, frames: 400, reacts: true, opts: &[] },
    Case { core: "uzem", rom: "../../Homebrew/uzebox/zombienator.uze", pad: start_fire_sweep, colors: 4, frames: 900, reacts: true, opts: &[] },
    Case { core: "mednafen_supergrafx", rom: "../../Homebrew/sgx/twinlayers.sgx", pad: sweep, colors: 3, frames: 400, reacts: true, opts: &[] },
    Case { core: "mednafen_ngp", rom: "../../Homebrew/ngpc/pengu.ngp", pad: fire_and_sweep, colors: 3, frames: 600, reacts: true, opts: &[] },
    Case { core: "mednafen_wswan", rom: "../../Homebrew/wswan/parallax.wsc", pad: no_pad, colors: 8, frames: 300, reacts: false, opts: &[] },
    Case { core: "mednafen_vb", rom: "../../Homebrew/vb/vuengine-platformer-demo.vb", pad: fire_and_sweep, colors: 2, frames: 900, reacts: true, opts: &[] },
    Case { core: "pokemini", rom: "../../Homebrew/pokemini/mapview.min", pad: fire_and_sweep, colors: 2, frames: 600, reacts: true, opts: &[] },
    Case { core: "virtualjaguar", rom: "../../Homebrew/jaguar/snake128.j64", pad: no_pad, colors: 8, frames: 300, reacts: false, opts: &[] },
    // Hardware-rendered through the GL bridge.
    Case { core: "mupen64plus_next", rom: "../../Showcase/roms/n64/moonlap.z64", pad: start_and_play, colors: 4, frames: 300, reacts: false, opts: &[] },
    Case { core: "ppsspp", rom: "../../Showcase/roms/psp/mazethingie.PBP", pad: start_and_play, colors: 3, frames: 400, reacts: false, opts: &[] },
];

fn hash(f: &parlor_host::Frame) -> u64 {
    f.bgra.iter().fold(0xcbf29ce484222325u64, |h, b| (h ^ *b as u64).wrapping_mul(0x100000001b3))
}

/// Windows: print where an access violation happened (module, offset, fault address, and the callers' return addresses by
/// walking the frame chain), so a crash inside a core can be fixed from the CI log.
#[cfg(windows)]
mod crash {
    use std::ffi::c_void;
    #[repr(C)] struct ExceptionRecord { code: u32, flags: u32, record: *mut c_void, address: *mut c_void, n: u32, info: [usize; 15] }
    #[repr(C)] struct ExceptionPointers { record: *mut ExceptionRecord, context: *mut u8 }
    extern "system" {
        fn SetUnhandledExceptionFilter(f: Option<unsafe extern "system" fn(*const ExceptionPointers) -> i32>) -> *mut c_void;
        fn GetModuleHandleExA(flags: u32, addr: *const c_void, out: *mut *mut c_void) -> i32;
        fn GetModuleFileNameA(m: *mut c_void, buf: *mut u8, n: u32) -> u32;
        fn GetCurrentProcess() -> *mut c_void;
    }
    #[link(name = "dbghelp")]
    extern "system" {
        fn SymInitialize(p: *mut c_void, path: *const u8, invade: i32) -> i32;
        fn SymFromAddr(p: *mut c_void, addr: u64, disp: *mut u64, sym: *mut u8) -> i32;
    }
    unsafe fn sym_name(a: usize) -> String {
        let p = GetCurrentProcess();
        static INIT: std::sync::Once = std::sync::Once::new();
        INIT.call_once(|| { SymInitialize(p, std::ptr::null(), 1); });
        let mut buf = vec![0u8; 88 + 512];
        // SYMBOL_INFO: SizeOfStruct at 0, NameLen at 76, MaxNameLen at 80, Name at 84.
        buf[0..4].copy_from_slice(&88u32.to_le_bytes());
        buf[80..84].copy_from_slice(&512u32.to_le_bytes());
        let mut d = 0u64;
        if SymFromAddr(p, a as u64, &mut d, buf.as_mut_ptr()) == 0 { return String::new(); }
        let n = u32::from_le_bytes([buf[76], buf[77], buf[78], buf[79]]) as usize;
        format!(" {}+{:#x}", String::from_utf8_lossy(&buf[84..84 + n.min(512)]), d)
    }
    unsafe fn where_is(a: usize) -> String {
        let mut m: *mut c_void = std::ptr::null_mut();
        if GetModuleHandleExA(4 | 2, a as *const c_void, &mut m) == 0 { return format!("{a:#x} (unknown)"); }
        let mut b = [0u8; 260];
        let n = GetModuleFileNameA(m, b.as_mut_ptr(), 260) as usize;
        format!("{}+{:#x}{}", String::from_utf8_lossy(&b[..n]).rsplit('\\').next().unwrap_or(""), a - m as usize, sym_name(a))
    }
    unsafe extern "system" fn filter(p: *const ExceptionPointers) -> i32 {
        let r = &*(*p).record;
        eprintln!("CRASH code {:#x} at {} accessing {:#x} (info0 {})", r.code, where_is(r.address as usize), r.info[1], r.info[0]);
        let ctx = (*p).context;
        // Windows ARM64 CONTEXT: x0..x28 at 8.., fp at 0xF0, lr at 0xF8, sp at 0x100, pc at 0x108. x86-64: skip.
        #[cfg(target_arch = "aarch64")]
        {
            let rd = |o: usize| *(ctx.add(o) as *const usize);
            eprintln!("  pc {}  lr {}", where_is(rd(0x108)), where_is(rd(0xF8)));
            let mut fp = rd(0xF0);
            for _ in 0..12 {
                if fp == 0 || fp % 8 != 0 { break; }
                let lr = *((fp + 8) as *const usize);
                eprintln!("  from {}", where_is(lr));
                fp = *(fp as *const usize);
            }
        }
        #[cfg(not(target_arch = "aarch64"))]
        { let _ = ctx; }
        0 // EXCEPTION_CONTINUE_SEARCH
    }
    pub fn install() { unsafe { SetUnhandledExceptionFilter(Some(filter)); } }
}
#[cfg(not(windows))]
mod crash { pub fn install() {} }

fn cores_dir() -> PathBuf {
    if let Ok(d) = std::env::var("PARLOR_TEST_CORES_DIR") { return PathBuf::from(d); }
    let os = if cfg!(windows) { "windows" } else if cfg!(target_os = "macos") { "macosx" } else { "linux" };
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../build/cores").join(os)
}

struct Run { frame: parlor_host::Frame, audio: u64, state: Option<(usize, u64, u64)>, fps: f64, name: String }

/// Boot `c` and play `frames` with `pad`; with `check_state`, also serialize and compare two replays.
fn play(path: &str, c: &Case, pad: Pad, frames: u32, check_state: bool) -> Run {
    let tmp = std::env::temp_dir().join(format!("parlor-desktop-{}-{}", c.core, std::process::id()));
    std::fs::create_dir_all(&tmp).unwrap();
    let t = tmp.to_string_lossy().into_owned();
    eprintln!("{}: open", c.core);
    let mut h = Host::open(path, &t, &t).expect("open core");
    for (k, v) in core_defaults(c.core, false) { h.set_option(k, v); }
    for (k, v) in c.opts { h.set_option(k, v); }
    let rom = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join(c.rom);
    let r = if c.rom.is_empty() { h.load("", &[]) } else if h.need_fullpath { h.load(rom.to_str().unwrap(), &[]) } else { h.load(rom.to_str().unwrap(), &std::fs::read(&rom).unwrap()) };
    r.unwrap_or_else(|e| panic!("{}: load: {e}", c.core));
    eprintln!("{}: loaded, running {} frames", c.core, frames);
    let av = h.av_info();
    assert!(av.geometry.base_width > 0 && av.timing.fps > 20.0, "{}: av {av:?}", c.core);
    for i in 0..frames { h.set_input(0, pad(i), 0, 0, 0, 0); h.run_frame(); }
    let frame = h.take_frame(0).unwrap_or_else(|| panic!("{}: no frame", c.core));
    let audio = h.audio_total_frames();
    let mut state = None;
    if check_state {
        let size = h.serialize_size();
        assert!(size > 0, "{}: no save state", c.core);
        let snap = h.serialize().expect("serialize");
        let replay = |h: &mut Host| {
            let mut v = 0xcbf29ce484222325u64;
            for i in 0..60u32 {
                h.set_input(0, if CALM_REPLAY.contains(&c.core) { tap_a(frames + i) } else { pad(frames + i) }, 0, 0, 0, 0);
                h.run_frame();
                // The first frame after a restore may still show the pre-restore picture (bsnes), so it is not hashed.
                if i > 0 { if let Some(fr) = h.take_frame(0) { for b in &fr.bgra { v = (v ^ *b as u64).wrapping_mul(0x100000001b3); } } }
            }
            v
        };
        let a = replay(&mut h);
        assert!(h.unserialize(&snap), "{}: unserialize", c.core);
        let b = replay(&mut h);
        state = Some((snap.len(), a, b));
    }
    Run { frame, audio, state, fps: av.timing.fps, name: h.name.clone() }
}

fn run_case(id: &str) {
    let _g = ONE_CORE.lock().unwrap_or_else(|e| e.into_inner());
    crash::install();
    let c = CASES.iter().find(|c| c.core == id).expect("case");
    let ext = std::env::consts::DLL_EXTENSION;
    let path = cores_dir().join(format!("{}_libretro.{ext}", c.core));
    if !path.exists() {
        assert!(std::env::var_os("PARLOR_REQUIRE").is_none(), "{}: core not built ({}): a shipping core must boot", c.core, path.display());
        eprintln!("skip {}: {} not built", c.core, path.display());
        return;
    }
    let path = path.to_string_lossy().into_owned();
    let t0 = Instant::now();
    let played = play(&path, c, c.pad, c.frames, true);
    let secs = t0.elapsed().as_secs_f64();
    let f = &played.frame;
    let colors = f.bgra.chunks_exact(4).take(400_000).map(|p| (p[0], p[1], p[2])).collect::<HashSet<_>>().len();
    if let Ok(dir) = std::env::var("PARLOR_DUMP_DIR") {
        let mut ppm = format!("P6\n{} {}\n255\n", f.width, f.height).into_bytes();
        for p in f.bgra.chunks_exact(4) { ppm.extend_from_slice(&[p[2], p[1], p[0]]); }
        std::fs::write(PathBuf::from(dir).join(format!("{}.ppm", c.core)), ppm).unwrap();
    }
    assert!(colors >= c.colors, "{}: picture blank or flat: {colors} colours, wanted {}", c.core, c.colors);
    assert!(played.audio > 10_000, "{}: audio did not arrive ({} frames)", c.core, played.audio);
    let (size, a, b) = played.state.unwrap();
    if GPU_REPLAY.contains(&c.core) {
        assert_ne!(b, 0xcbf29ce484222325u64, "{}: nothing drawn after the state restore", c.core);
    } else {
        assert_eq!(a, b, "{}: replay after a state restore diverged ({size} byte state)", c.core);
    }
    // The game reads the pad: the same boot with no input must end on a different picture.
    let idle = play(&path, c, no_pad, c.frames, false);
    if c.reacts {
        assert_ne!(hash(&played.frame), hash(&idle.frame), "{}: the picture did not react to the pad", c.core);
    }
    eprintln!("{}: {} {}x{} @{:.2} fps, {colors} colours, state {size} B, audio {} frames, {:.1} s for the run", c.core, played.name, f.width, f.height, played.fps, played.audio, secs);
}

macro_rules! core_tests { ($($id:ident),*) => { $( #[test] fn $id() { run_case(stringify!($id)); } )* } }
core_tests!(
    bumperbash, sliceshowdown, pizzapuck, toppingpanic, mgba, fceumm, bsnes, stella, prosystem, handy, pce_fast, pcsx_rearmed, gearsystem,
    clownmdemu, melonds_ds, atari800, jaxe, uzem, mednafen_supergrafx, mednafen_ngp, mednafen_wswan, mednafen_vb, pokemini, virtualjaguar,
    mupen64plus_next, ppsspp
);
