// SPDX-License-Identifier: AGPL-3.0-or-later
use libc::{c_char, c_int, c_uint, c_void, size_t};
use std::collections::{BTreeMap, VecDeque};
use std::ffi::{CStr, CString};
use std::sync::Mutex;

use crate::options::{self, OptionDefinition, OptionsState, OptionsV2, Variable};

// ---- libretro constants (from libretro.h, MIT) ----
const ENV_SET_ROTATION: u32 = 1;
const ENV_SET_DISK_CONTROL_INTERFACE: u32 = 13;
const ENV_SET_DISK_CONTROL_EXT_INTERFACE: u32 = 58;
const ENV_GET_OVERSCAN: u32 = 2;
const ENV_GET_CAN_DUPE: u32 = 3;
const ENV_SET_MESSAGE: u32 = 6;
const ENV_SHUTDOWN: u32 = 7;
const ENV_SET_PERFORMANCE_LEVEL: u32 = 8;
const ENV_GET_SYSTEM_DIRECTORY: u32 = 9;
const ENV_SET_PIXEL_FORMAT: u32 = 10;
const ENV_SET_INPUT_DESCRIPTORS: u32 = 11;
const ENV_GET_VARIABLE: u32 = 15;
const ENV_SET_VARIABLES: u32 = 16;
const ENV_GET_VARIABLE_UPDATE: u32 = 17;
const ENV_SET_SUPPORT_NO_GAME: u32 = 18;
const ENV_GET_LIBRETRO_PATH: u32 = 19;
const ENV_GET_RUMBLE_INTERFACE: u32 = 23;
const ENV_GET_LOG_INTERFACE: u32 = 27;
const ENV_GET_PERF_INTERFACE: u32 = 28;
const ENV_GET_CORE_ASSETS_DIRECTORY: u32 = 30;
const ENV_GET_SAVE_DIRECTORY: u32 = 31;
const ENV_SET_HW_RENDER: u32 = 14;
const ENV_GET_PREFERRED_HW_RENDER: u32 = 56;
const ENV_GET_JIT_CAPABLE: u32 = 74;
const ENV_SET_SYSTEM_AV_INFO: u32 = 32;
const ENV_SET_CONTROLLER_INFO: u32 = 35;
const ENV_SET_MEMORY_MAPS: u32 = 36;
const ENV_SET_GEOMETRY: u32 = 37;
const ENV_GET_USERNAME: u32 = 38;
const ENV_GET_LANGUAGE: u32 = 39;
const ENV_GET_CORE_OPTIONS_VERSION: u32 = 52;
const ENV_SET_CORE_OPTIONS: u32 = 53;
const ENV_SET_CORE_OPTIONS_INTL: u32 = 54;
const ENV_SET_CORE_OPTIONS_DISPLAY: u32 = 55;
const ENV_SET_MINIMUM_AUDIO_LATENCY: u32 = 63;
const ENV_SET_CORE_OPTIONS_V2: u32 = 67;
const ENV_SET_CORE_OPTIONS_V2_INTL: u32 = 68;
const ENV_SET_CORE_OPTIONS_UPDATE_DISPLAY_CALLBACK: u32 = 69;

const PIXEL_0RGB1555: c_int = 0;
const PIXEL_XRGB8888: c_int = 1;
const PIXEL_RGB565: c_int = 2;

const DEVICE_JOYPAD: c_uint = 1;
const DEVICE_ANALOG: c_uint = 5;
const DEVICE_POINTER: c_uint = 6;
const POINTER_X: c_uint = 0;
const POINTER_Y: c_uint = 1;
const POINTER_PRESSED: c_uint = 2;
const POINTER_COUNT: c_uint = 3;

const MEMORY_SAVE_RAM: c_uint = 0;

/// `RETRO_HW_FRAME_BUFFER_VALID`: the core rendered into the FBO we handed out.
const HW_FRAME_BUFFER_VALID: usize = usize::MAX;

/// `struct retro_hw_render_callback` (libretro.h).
#[repr(C)]
struct HwRenderCallback {
    context_type: c_uint,
    context_reset: Option<unsafe extern "C" fn()>,
    get_current_framebuffer: Option<extern "C" fn() -> usize>,
    get_proc_address: Option<extern "C" fn(*const c_char) -> *const c_void>,
    depth: bool,
    stencil: bool,
    bottom_left_origin: bool,
    version_major: c_uint,
    version_minor: c_uint,
    cache_context: bool,
    context_destroy: Option<unsafe extern "C" fn()>,
    debug_context: bool,
}

/// What the core asked for with `SET_HW_RENDER`; the GL context itself lives in `csrc/parlor_gl.m` (Apple) or `csrc/parlor_gl_desktop.c` (Windows WGL, Linux EGL).
#[derive(Clone, Copy)]
struct HwState {
    reset: Option<unsafe extern "C" fn()>,
    destroy: Option<unsafe extern "C" fn()>,
    bottom_left: bool,
}

#[cfg(any(target_vendor = "apple", target_os = "windows", target_os = "linux"))]
mod gl {
    use super::*;
    extern "C" {
        pub fn parlor_gl_supports(kind: c_uint, major: c_uint, minor: c_uint) -> c_int;
        pub fn parlor_gl_create(kind: c_uint, major: c_uint, minor: c_uint, depth: c_int, stencil: c_int) -> c_int;
        pub fn parlor_gl_make_current();
        pub fn parlor_gl_release();
        pub fn parlor_gl_resize(w: c_uint, h: c_uint) -> c_int;
        pub fn parlor_gl_fbo() -> usize;
        pub fn parlor_gl_proc(name: *const c_char) -> *mut c_void;
        pub fn parlor_gl_read_bgra(w: c_uint, h: c_uint, bottom_left: c_int, dst: *mut u8) -> c_int;
        pub fn parlor_gl_renderer() -> *const c_char;
        pub fn parlor_gl_destroy();
    }
}
/// Hosts without a GL backend (Android) offer no hardware rendering.
#[cfg(not(any(target_vendor = "apple", target_os = "windows", target_os = "linux")))]
mod gl {
    use super::*;
    pub unsafe fn parlor_gl_supports(_: c_uint, _: c_uint, _: c_uint) -> c_int { 0 }
    pub unsafe fn parlor_gl_create(_: c_uint, _: c_uint, _: c_uint, _: c_int, _: c_int) -> c_int { 0 }
    pub unsafe fn parlor_gl_make_current() {}
    pub unsafe fn parlor_gl_release() {}
    pub unsafe fn parlor_gl_resize(_: c_uint, _: c_uint) -> c_int { 0 }
    pub unsafe fn parlor_gl_fbo() -> usize { 0 }
    pub unsafe fn parlor_gl_proc(_: *const c_char) -> *mut c_void { std::ptr::null_mut() }
    pub unsafe fn parlor_gl_read_bgra(_: c_uint, _: c_uint, _: c_int, _: *mut u8) -> c_int { 0 }
    pub unsafe fn parlor_gl_renderer() -> *const c_char { std::ptr::null() }
    pub unsafe fn parlor_gl_destroy() {}
}

extern "C" fn hw_get_fbo() -> usize {
    unsafe { gl::parlor_gl_fbo() }
}
extern "C" fn hw_get_proc(name: *const c_char) -> *const c_void {
    unsafe { gl::parlor_gl_proc(name) as *const c_void }
}

#[repr(C)]
#[derive(Clone, Copy, Default, Debug)]
pub struct GameGeometry {
    pub base_width: c_uint,
    pub base_height: c_uint,
    pub max_width: c_uint,
    pub max_height: c_uint,
    pub aspect_ratio: f32,
}
#[repr(C)]
#[derive(Clone, Copy, Default, Debug)]
pub struct SystemTiming {
    pub fps: f64,
    pub sample_rate: f64,
}
#[repr(C)]
#[derive(Clone, Copy, Default, Debug)]
pub struct SystemAvInfo {
    pub geometry: GameGeometry,
    pub timing: SystemTiming,
}
#[repr(C)]
struct SystemInfo {
    library_name: *const c_char,
    library_version: *const c_char,
    valid_extensions: *const c_char,
    need_fullpath: bool,
    block_extract: bool,
}
#[repr(C)]
struct GameInfo {
    path: *const c_char,
    data: *const c_void,
    size: size_t,
    meta: *const c_char,
}
#[repr(C)]
struct PerfCallbacks {
    get_time_usec: extern "C" fn() -> i64,
    get_cpu_features: extern "C" fn() -> u64,
    get_perf_counter: extern "C" fn() -> u64,
    perf_register: extern "C" fn(*mut c_void),
    perf_start: extern "C" fn(*mut c_void),
    perf_stop: extern "C" fn(*mut c_void),
    perf_log: extern "C" fn(),
}

/// The first five entries of `retro_disk_control_callback` (the EXT variant only appends to it).
#[repr(C)]
#[derive(Clone, Copy)]
struct DiskControl {
    set_eject_state: extern "C" fn(bool) -> bool,
    get_eject_state: extern "C" fn() -> bool,
    get_image_index: extern "C" fn() -> c_uint,
    set_image_index: extern "C" fn(c_uint) -> bool,
    get_num_images: extern "C" fn() -> c_uint,
}

/// `struct retro_rumble_interface` (libretro.h). The effect is `enum retro_rumble_effect`: 0 = strong (low frequency), 1 = weak.
#[repr(C)]
struct RumbleInterface {
    set_rumble_state: extern "C" fn(c_uint, c_int, u16) -> bool,
}
/// `struct retro_controller_description` / `struct retro_controller_info` (libretro.h).
#[repr(C)]
struct ControllerDescription {
    desc: *const c_char,
    id: c_uint,
}
#[repr(C)]
struct ControllerInfo {
    types: *const ControllerDescription,
    num_types: c_uint,
}

type EnvFn = extern "C" fn(c_uint, *mut c_void) -> bool;
type VideoFn = extern "C" fn(*const c_void, c_uint, c_uint, size_t);
type AudioFn = extern "C" fn(i16, i16);
type AudioBatchFn = extern "C" fn(*const i16, size_t) -> size_t;
type PollFn = extern "C" fn();
type InputFn = extern "C" fn(c_uint, c_uint, c_uint, c_uint) -> i16;

#[derive(Debug)]
pub enum HostError {
    Dlopen(String),
    MissingSymbol(&'static str),
    ApiVersion(u32),
    LoadFailed,
    AlreadyOpen,
}
impl std::fmt::Display for HostError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{self:?}")
    }
}

/// One decoded video frame, BGRA8 with straight alpha 255.
#[derive(Clone, Default)]
pub struct Frame {
    pub width: u32,
    pub height: u32,
    pub bgra: Vec<u8>,
    pub seq: u64,
}

struct Shared {
    pixel_format: c_int,
    av: SystemAvInfo,
    frame: Frame,
    audio: VecDeque<i16>,
    audio_cap: usize,
    audio_total: u64,
    input: [[i16; 6]; 16], // mask, lx, ly, rx, ry, spare
    /// Absolute pointer / touch: x, y in -0x7fff..=0x7fff across the whole video frame, pressed (0/1).
    pointer: [i16; 3],
    /// Motor strengths the core asked for, per port: [strong, weak]. Output only: never part of a save state.
    rumble: [[u16; 2]; 16],
    /// Controller types the core offers, per port (`SET_CONTROLLER_INFO`): (description, libretro device id).
    controller_types: Vec<Vec<(String, u32)>>,
    /// A frontend option changed since the core last asked (RETRO_ENVIRONMENT_GET_VARIABLE_UPDATE).
    vars_dirty: bool,
    opts: OptionsState,
    overrides: BTreeMap<String, String>,
    option_cstrings: BTreeMap<String, CString>,
    system_dir: CString,
    save_dir: CString,
    core_path: CString,
    /// Frontend user name for cores that ask (PPSSPP's Ad Hoc nickname). Only set when the app opted in to online play: see `nickname_from_env`.
    username: Option<CString>,
    support_no_game: bool,
    shutdown_requested: bool,
    audio_muted: bool,
    disk: Option<DiskControl>,
    hw: Option<HwState>,
}

static SHARED: Mutex<Option<Shared>> = Mutex::new(None);

fn with<R>(f: impl FnOnce(&mut Shared) -> R) -> Option<R> {
    let mut g = SHARED.lock().unwrap_or_else(|e| e.into_inner());
    g.as_mut().map(f)
}

pub(crate) struct Fns {
    pub(crate) handle: *mut c_void,
    pub(crate) run: unsafe extern "C" fn(),
    pub(crate) reset: unsafe extern "C" fn(),
    pub(crate) serialize_size: unsafe extern "C" fn() -> size_t,
    pub(crate) serialize: unsafe extern "C" fn(*mut c_void, size_t) -> bool,
    pub(crate) unserialize: unsafe extern "C" fn(*const c_void, size_t) -> bool,
    pub(crate) unload: unsafe extern "C" fn(),
    pub(crate) deinit: unsafe extern "C" fn(),
    pub(crate) get_memory_data: unsafe extern "C" fn(c_uint) -> *mut c_void,
    pub(crate) get_memory_size: unsafe extern "C" fn(c_uint) -> size_t,
    pub(crate) cheat_reset: Option<unsafe extern "C" fn()>,
    pub(crate) cheat_set: Option<unsafe extern "C" fn(c_uint, bool, *const c_char)>,
}

pub struct Host {
    pub(crate) fns: Fns,

    loaded: bool,
    pub name: String,
    pub version: String,
    pub extensions: String,
    pub need_fullpath: bool,
    rom: Vec<u8>,
    rom_path: CString,
    netplay_mode: bool,
}

// SAFETY: the core is only ever driven from one thread at a time by the caller (documented);
// the raw handle itself is a dlopen handle.
unsafe impl Send for Host {}

/// Loading a core library: dlopen on Unix, LoadLibrary on Windows (no extra dependency).
mod dl {
    use libc::{c_char, c_void};
    #[cfg(unix)]
    pub unsafe fn open(path: *const c_char) -> *mut c_void {
        libc::dlopen(path, libc::RTLD_NOW | libc::RTLD_LOCAL)
    }
    #[cfg(unix)]
    pub unsafe fn sym(h: *mut c_void, name: *const c_char) -> *mut c_void {
        libc::dlsym(h, name)
    }
    #[cfg(unix)]
    pub unsafe fn close(h: *mut c_void) {
        libc::dlclose(h);
    }
    #[cfg(unix)]
    pub unsafe fn error() -> String {
        super::cstr(libc::dlerror())
    }
    #[cfg(windows)]
    extern "system" {
        fn LoadLibraryA(name: *const c_char) -> *mut c_void;
        fn GetProcAddress(h: *mut c_void, name: *const c_char) -> *mut c_void;
        fn FreeLibrary(h: *mut c_void) -> i32;
        fn GetLastError() -> u32;
    }
    #[cfg(windows)]
    pub unsafe fn open(path: *const c_char) -> *mut c_void {
        LoadLibraryA(path)
    }
    #[cfg(windows)]
    pub unsafe fn sym(h: *mut c_void, name: *const c_char) -> *mut c_void {
        GetProcAddress(h, name)
    }
    #[cfg(windows)]
    pub unsafe fn close(h: *mut c_void) {
        FreeLibrary(h);
    }
    #[cfg(windows)]
    pub unsafe fn error() -> String {
        format!("LoadLibrary failed (Windows error {})", GetLastError())
    }
}

unsafe fn sym<T: Copy>(h: *mut c_void, name: &'static str) -> Result<T, HostError> {
    let c = CString::new(name).unwrap();
    let p = dl::sym(h, c.as_ptr());
    if p.is_null() {
        return Err(HostError::MissingSymbol(name));
    }
    Ok(std::mem::transmute_copy::<*mut c_void, T>(&p))
}

unsafe fn opt_sym<T: Copy>(h: *mut c_void, name: &'static str) -> Option<T> {
    sym(h, name).ok()
}

fn cstr(p: *const c_char) -> String {
    if p.is_null() {
        String::new()
    } else {
        unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned()
    }
}

/// The nickname the app passes through the `PARLOR_NICKNAME` environment variable: ASCII letters, digits, space, dash and
/// underscore, trimmed, at most 10 characters. Anything else is dropped, so a stray value can never reach a server verbatim.
pub fn sanitize_nickname(raw: &str) -> Option<String> {
    let cleaned: String = raw.chars().filter(|c| c.is_ascii_alphanumeric() || matches!(c, ' ' | '-' | '_')).collect();
    let t: String = cleaned.trim().chars().take(10).collect();
    let t = t.trim().to_string();
    (!t.is_empty()).then_some(t)
}

fn nickname_from_env() -> Option<String> {
    std::env::var("PARLOR_NICKNAME").ok().and_then(|v| sanitize_nickname(&v))
}

#[cfg(test)]
mod nickname_tests {
    use super::sanitize_nickname;

    #[test]
    fn keeps_a_plain_name_and_drops_everything_else() {
        assert_eq!(sanitize_nickname("Ada_01"), Some("Ada_01".into()));
        assert_eq!(sanitize_nickname("  two words  "), Some("two words".into()));
        assert_eq!(sanitize_nickname("a<script>b"), Some("ascriptb".into()));
        assert_eq!(sanitize_nickname("caf\u{e9}\u{1F600}x"), Some("cafx".into()));
    }

    #[test]
    fn is_limited_to_ten_characters_and_never_empty() {
        assert_eq!(sanitize_nickname("abcdefghijklmnop"), Some("abcdefghij".into()));
        assert_eq!(sanitize_nickname("   "), None);
        assert_eq!(sanitize_nickname("\u{1F600}"), None);
        assert_eq!(sanitize_nickname(""), None);
    }
}

// ---- callbacks ----
extern "C" fn cb_env(cmd: c_uint, data: *mut c_void) -> bool {
    let id = cmd & 0xFFFF;
    match id {
        ENV_SET_PIXEL_FORMAT => {
            if data.is_null() {
                return false;
            }
            let f = unsafe { *(data as *const c_int) };
            with(|s| s.pixel_format = f);
            true
        }
        ENV_GET_SYSTEM_DIRECTORY | ENV_GET_CORE_ASSETS_DIRECTORY => {
            with(|s| unsafe { *(data as *mut *const c_char) = s.system_dir.as_ptr() });
            true
        }
        ENV_GET_SAVE_DIRECTORY => {
            with(|s| unsafe { *(data as *mut *const c_char) = s.save_dir.as_ptr() });
            true
        }
        ENV_GET_LIBRETRO_PATH => {
            with(|s| unsafe { *(data as *mut *const c_char) = s.core_path.as_ptr() });
            true
        }
        ENV_GET_CAN_DUPE => {
            // Cores must always hand us a picture: after a state restore or when the renderer is
            // recreated there is no previous frame to repeat, so "duplicate frame" (NULL data) would show black.
            unsafe { *(data as *mut bool) = false };
            true
        }
        ENV_GET_OVERSCAN => {
            unsafe { *(data as *mut bool) = false };
            true
        }
        ENV_GET_VARIABLE_UPDATE => {
            let dirty = with(|s| {
                let d = std::mem::replace(&mut s.vars_dirty, false);
                if d {
                    s.opts.note_update_consumed();
                }
                d
            })
            .unwrap_or(false);
            unsafe { *(data as *mut bool) = dirty };
            true
        }
        ENV_GET_USERNAME => {
            // None unless the app set PARLOR_NICKNAME before opening the core (it does that only when the player turned online play on).
            with(|s| match &s.username {
                Some(u) => {
                    unsafe { *(data as *mut *const c_char) = u.as_ptr() };
                    true
                }
                None => false,
            })
            .unwrap_or(false)
        }
        ENV_GET_LANGUAGE => {
            unsafe { *(data as *mut c_uint) = 0 };
            true
        }
        ENV_GET_CORE_OPTIONS_VERSION => {
            unsafe { *(data as *mut c_uint) = 2 };
            true
        }
        ENV_SET_VARIABLES => {
            let decls = unsafe { options::read_v0(data as *const Variable) };
            with(|s| s.opts.set_catalog("v0", Vec::new(), decls));
            true
        }
        ENV_SET_CORE_OPTIONS | ENV_SET_CORE_OPTIONS_INTL => {
            // INTL passes { us, local }: the "us" table is the one with every key.
            let p = if id == ENV_SET_CORE_OPTIONS_INTL { unsafe { *(data as *const *const OptionDefinition) } } else { data as *const OptionDefinition };
            let decls = unsafe { options::read_v1(p) };
            with(|s| s.opts.set_catalog("v1", Vec::new(), decls));
            true
        }
        ENV_SET_CORE_OPTIONS_V2 | ENV_SET_CORE_OPTIONS_V2_INTL => {
            let p = if id == ENV_SET_CORE_OPTIONS_V2_INTL { unsafe { *(data as *const *const OptionsV2) } } else { data as *const OptionsV2 };
            let (cats, decls) = unsafe { options::read_v2(p) };
            with(|s| s.opts.set_catalog("v2", cats, decls));
            true
        }
        ENV_SET_CORE_OPTIONS_DISPLAY => {
            if !data.is_null() {
                let e = unsafe { &*(data as *const options::DisplayEntry) };
                let key = cstr(e.key);
                with(|s| s.opts.set_visible(&key, e.visible));
            }
            true
        }
        ENV_SET_CORE_OPTIONS_UPDATE_DISPLAY_CALLBACK => {
            if !data.is_null() {
                let cb = unsafe { (*(data as *const options::UpdateDisplayCallback)).callback };
                with(|s| s.opts.display_cb = cb);
            }
            true
        }
        ENV_GET_VARIABLE => {
            if data.is_null() {
                return false;
            }
            let var = data as *mut Variable;
            let key = unsafe { cstr((*var).key) };
            with(|s| {
                s.opts.note_read(&key);
                let val = s.overrides.get(&key).or_else(|| s.opts.default_of(&key)).cloned();
                match val {
                    Some(v) => {
                        let c = CString::new(v).unwrap_or_default();
                        let ptr = c.as_ptr();
                        s.option_cstrings.insert(key, c);
                        unsafe { (*var).value = ptr };
                        true
                    }
                    None => false,
                }
            })
            .unwrap_or(false)
        }
        ENV_SET_SUPPORT_NO_GAME => {
            let v = unsafe { *(data as *const bool) };
            with(|s| s.support_no_game = v);
            true
        }
        ENV_SET_HW_RENDER => {
            if data.is_null() {
                return false;
            }
            let hw = unsafe { &mut *(data as *mut HwRenderCallback) };
            let ok = unsafe {
                gl::parlor_gl_supports(hw.context_type, hw.version_major, hw.version_minor) != 0
                    && gl::parlor_gl_create(hw.context_type, hw.version_major, hw.version_minor, hw.depth as c_int, hw.stencil as c_int) != 0
            };
            if !ok {
                return false;
            }
            hw.get_current_framebuffer = Some(hw_get_fbo);
            hw.get_proc_address = Some(hw_get_proc);
            let st = HwState { reset: hw.context_reset, destroy: hw.context_destroy, bottom_left: hw.bottom_left_origin };
            with(|s| s.hw = Some(st));
            true
        }
        ENV_GET_JIT_CAPABLE => {
            // App Store builds cannot map executable memory: cores (PPSSPP) must use their interpreters.
            if data.is_null() {
                return false;
            }
            unsafe { *(data as *mut bool) = false };
            true
        }
        ENV_GET_PREFERRED_HW_RENDER => {
            // Desktop GL core on macOS, Windows and Linux, GLES 3 on iOS/tvOS (the only GPU APIs libretro cores can use there).
            let kind: c_uint = if cfg!(any(target_os = "macos", target_os = "windows", target_os = "linux")) { 3 } else { 4 };
            if data.is_null() || unsafe { gl::parlor_gl_supports(kind, 0, 0) } == 0 {
                return false;
            }
            unsafe { *(data as *mut c_uint) = kind };
            true
        }
        ENV_SET_SYSTEM_AV_INFO => {
            let av = unsafe { *(data as *const SystemAvInfo) };
            with(|s| {
                s.av = av;
                if s.hw.is_some() {
                    unsafe { gl::parlor_gl_resize(av.geometry.max_width.max(av.geometry.base_width), av.geometry.max_height.max(av.geometry.base_height)) };
                }
            });
            true
        }
        ENV_SET_GEOMETRY => {
            let g = unsafe { *(data as *const GameGeometry) };
            with(|s| {
                s.av.geometry = g;
                if s.hw.is_some() {
                    unsafe { gl::parlor_gl_resize(g.max_width.max(g.base_width), g.max_height.max(g.base_height)) };
                }
            });
            true
        }
        ENV_SHUTDOWN => {
            with(|s| s.shutdown_requested = true);
            true
        }
        ENV_GET_LOG_INTERFACE => {
            // retro_log_printf_t is variadic: implemented in C (csrc/parlor_log.c).
            extern "C" {
                fn parlor_log_printf(level: c_int, fmt: *const c_char, ...);
            }
            #[repr(C)]
            struct LogCallback {
                log: unsafe extern "C" fn(c_int, *const c_char, ...),
            }
            unsafe { *(data as *mut LogCallback) = LogCallback { log: parlor_log_printf } };
            true
        }
        ENV_GET_PERF_INTERFACE => {
            static PERF: PerfCallbacks = PerfCallbacks {
                get_time_usec: perf_time,
                get_cpu_features: perf_features,
                get_perf_counter: perf_counter,
                perf_register: perf_noop_ptr,
                perf_start: perf_noop_ptr,
                perf_stop: perf_noop_ptr,
                perf_log: perf_noop,
            };
            unsafe { std::ptr::copy_nonoverlapping(&PERF as *const PerfCallbacks, data as *mut PerfCallbacks, 1) };
            true
        }
        ENV_SET_DISK_CONTROL_INTERFACE | ENV_SET_DISK_CONTROL_EXT_INTERFACE => {
            if data.is_null() {
                return false;
            }
            let d = unsafe { *(data as *const DiskControl) };
            with(|s| s.disk = Some(d));
            true
        }
        ENV_GET_RUMBLE_INTERFACE => {
            if data.is_null() {
                return false;
            }
            unsafe { *(data as *mut RumbleInterface) = RumbleInterface { set_rumble_state: cb_rumble } };
            true
        }
        ENV_SET_CONTROLLER_INFO => {
            if data.is_null() {
                return false;
            }
            let types = unsafe { read_controller_info(data as *const ControllerInfo) };
            with(|s| s.controller_types = types);
            true
        }
        ENV_SET_MEMORY_MAPS => crate::hostmem::set_memory_map(data as *const crate::hostmem::MemoryMap),
        ENV_SET_ROTATION | ENV_SET_MESSAGE | ENV_SET_PERFORMANCE_LEVEL | ENV_SET_INPUT_DESCRIPTORS
        | ENV_SET_MINIMUM_AUDIO_LATENCY => true,
        _ => false, // VFS and the rest are not offered
    }
}
extern "C" fn cb_rumble(port: c_uint, effect: c_int, strength: u16) -> bool {
    if port >= 16 || !(0..=1).contains(&effect) {
        return false;
    }
    with(|s| s.rumble[port as usize][effect as usize] = strength).is_some()
}

/// The array ends with an entry whose `types` is null; both lengths are capped so a broken table cannot run away.
unsafe fn read_controller_info(mut p: *const ControllerInfo) -> Vec<Vec<(String, u32)>> {
    let mut ports = Vec::new();
    while !(*p).types.is_null() && ports.len() < 16 {
        let n = ((*p).num_types as usize).min(64);
        let list = std::slice::from_raw_parts((*p).types, n);
        ports.push(list.iter().filter(|d| !d.desc.is_null()).map(|d| (cstr(d.desc), d.id)).collect());
        p = p.add(1);
    }
    ports
}

extern "C" fn perf_time() -> i64 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_micros() as i64).unwrap_or(0)
}
extern "C" fn perf_features() -> u64 {
    0
}
extern "C" fn perf_counter() -> u64 {
    perf_time() as u64
}
extern "C" fn perf_noop_ptr(_: *mut c_void) {}
extern "C" fn perf_noop() {}

extern "C" fn cb_video(data: *const c_void, w: c_uint, h: c_uint, pitch: size_t) {
    if data.is_null() || w == 0 || h == 0 {
        return; // frame duplicated by the core
    }
    if data as usize == HW_FRAME_BUFFER_VALID {
        with(|s| {
            let Some(hw) = s.hw else { return };
            let f = &mut s.frame;
            f.bgra.resize(w as usize * h as usize * 4, 255);
            unsafe { gl::parlor_gl_resize(w, h) }; // grows the FBO when the core outgrew it (no-op otherwise)
            if unsafe { gl::parlor_gl_read_bgra(w, h, hw.bottom_left as c_int, f.bgra.as_mut_ptr()) } != 0 {
                f.width = w;
                f.height = h;
                f.seq += 1;
            }
        });
        return;
    }
    with(|s| {
        let (w, h) = (w as usize, h as usize);
        let f = &mut s.frame;
        f.bgra.resize(w * h * 4, 255);
        f.width = w as u32;
        f.height = h as u32;
        let base = data as *const u8;
        for y in 0..h {
            let row = unsafe { base.add(y * pitch) };
            let out = &mut f.bgra[y * w * 4..(y + 1) * w * 4];
            match s.pixel_format {
                PIXEL_XRGB8888 => {
                    let src = unsafe { std::slice::from_raw_parts(row, w * 4) };
                    out.copy_from_slice(src);
                    for px in out.chunks_exact_mut(4) {
                        px[3] = 255;
                    }
                }
                PIXEL_RGB565 => {
                    let src = unsafe { std::slice::from_raw_parts(row as *const u16, w) };
                    for (px, &p) in out.chunks_exact_mut(4).zip(src) {
                        let (r, g, b) = (((p >> 11) & 31) as u8, ((p >> 5) & 63) as u8, (p & 31) as u8);
                        px[0] = (b << 3) | (b >> 2);
                        px[1] = (g << 2) | (g >> 4);
                        px[2] = (r << 3) | (r >> 2);
                        px[3] = 255;
                    }
                }
                _ => {
                    let _ = PIXEL_0RGB1555;
                    let src = unsafe { std::slice::from_raw_parts(row as *const u16, w) };
                    for (px, &p) in out.chunks_exact_mut(4).zip(src) {
                        let (r, g, b) = (((p >> 10) & 31) as u8, ((p >> 5) & 31) as u8, (p & 31) as u8);
                        px[0] = (b << 3) | (b >> 2);
                        px[1] = (g << 3) | (g >> 2);
                        px[2] = (r << 3) | (r >> 2);
                        px[3] = 255;
                    }
                }
            }
        }
        f.seq += 1;
    });
}
fn push_audio(s: &mut Shared, samples: &[i16]) {
    if s.audio_muted {
        return;
    }
    s.audio_total += samples.len() as u64 / 2;
    for &v in samples {
        if s.audio.len() >= s.audio_cap {
            s.audio.pop_front();
        }
        s.audio.push_back(v);
    }
}
extern "C" fn cb_audio(l: i16, r: i16) {
    with(|s| push_audio(s, &[l, r]));
}
extern "C" fn cb_audio_batch(data: *const i16, frames: size_t) -> size_t {
    if !data.is_null() {
        let sl = unsafe { std::slice::from_raw_parts(data, frames * 2) };
        with(|s| push_audio(s, sl));
    }
    frames
}
extern "C" fn cb_poll() {}
extern "C" fn cb_input(port: c_uint, device: c_uint, index: c_uint, id: c_uint) -> i16 {
    with(|s| {
        let p = (port as usize).min(15);
        let st = s.input[p];
        match device {
            DEVICE_JOYPAD => {
                if id < 16 {
                    ((st[0] as u16 >> id) & 1) as i16
                } else {
                    0
                }
            }
            DEVICE_POINTER => {
                // Only the first pointer exists (index 0); a touch screen is one finger here.
                if index != 0 {
                    0
                } else {
                    match id {
                        POINTER_X => s.pointer[0],
                        POINTER_Y => s.pointer[1],
                        POINTER_PRESSED => s.pointer[2],
                        POINTER_COUNT => s.pointer[2],
                        _ => 0,
                    }
                }
            }
            DEVICE_ANALOG => match (index, id) {
                (0, 0) => st[1],
                (0, 1) => st[2],
                (1, 0) => st[3],
                (1, 1) => st[4],
                _ => 0,
            },
            _ => 0,
        }
    })
    .unwrap_or(0)
}

impl Host {
    /// Open a core dylib. Only one may be open per process.
    pub fn open(core_path: &str, system_dir: &str, save_dir: &str) -> Result<Host, HostError> {
        {
            let mut g = SHARED.lock().unwrap_or_else(|e| e.into_inner());
            if g.is_some() {
                return Err(HostError::AlreadyOpen);
            }
            *g = Some(Shared {
                pixel_format: PIXEL_0RGB1555,
                av: SystemAvInfo::default(),
                frame: Frame::default(),
                audio: VecDeque::new(),
                audio_cap: 48_000 * 2, // 1 s stereo
                audio_total: 0,
                input: [[0; 6]; 16],
                pointer: [0; 3],
                rumble: [[0; 2]; 16],
                controller_types: Vec::new(),
                vars_dirty: false,
                opts: OptionsState::default(),
                overrides: BTreeMap::new(),
                option_cstrings: BTreeMap::new(),
                system_dir: CString::new(system_dir).unwrap_or_default(),
                save_dir: CString::new(save_dir).unwrap_or_default(),
                core_path: CString::new(core_path).unwrap_or_default(),
                username: nickname_from_env().and_then(|n| CString::new(n).ok()),
                support_no_game: false,
                shutdown_requested: false,
                audio_muted: false,
                disk: None,
                hw: None,
            });
        }
        let fail = |e: HostError| {
            *SHARED.lock().unwrap_or_else(|x| x.into_inner()) = None;
            Err(e)
        };
        unsafe {
            let c = CString::new(core_path).unwrap();
            let h = dl::open(c.as_ptr());
            if h.is_null() {
                let err = dl::error();
                return fail(HostError::Dlopen(err));
            }
            macro_rules! s {
                ($n:literal) => {
                    match sym(h, $n) {
                        Ok(v) => v,
                        Err(e) => return fail(e),
                    }
                };
            }
            let api_version: unsafe extern "C" fn() -> c_uint = s!("retro_api_version");
            if api_version() != 1 {
                return fail(HostError::ApiVersion(api_version()));
            }
            let set_env: unsafe extern "C" fn(EnvFn) = s!("retro_set_environment");
            let set_video: unsafe extern "C" fn(VideoFn) = s!("retro_set_video_refresh");
            let set_audio: unsafe extern "C" fn(AudioFn) = s!("retro_set_audio_sample");
            let set_audio_batch: unsafe extern "C" fn(AudioBatchFn) = s!("retro_set_audio_sample_batch");
            let set_poll: unsafe extern "C" fn(PollFn) = s!("retro_set_input_poll");
            let set_input: unsafe extern "C" fn(InputFn) = s!("retro_set_input_state");
            let init: unsafe extern "C" fn() = s!("retro_init");
            let get_info: unsafe extern "C" fn(*mut SystemInfo) = s!("retro_get_system_info");
            let fns = Fns {
                handle: h,
                run: s!("retro_run"),
                reset: s!("retro_reset"),
                serialize_size: s!("retro_serialize_size"),
                serialize: s!("retro_serialize"),
                unserialize: s!("retro_unserialize"),
                unload: s!("retro_unload_game"),
                deinit: s!("retro_deinit"),
                get_memory_data: s!("retro_get_memory_data"),
                get_memory_size: s!("retro_get_memory_size"),
                cheat_reset: opt_sym(h, "retro_cheat_reset"),
                cheat_set: opt_sym(h, "retro_cheat_set"),
            };
            set_env(cb_env);
            init();
            set_video(cb_video);
            set_audio(cb_audio);
            set_audio_batch(cb_audio_batch);
            set_poll(cb_poll);
            set_input(cb_input);
            let mut info = std::mem::zeroed::<SystemInfo>();
            get_info(&mut info);
            Ok(Host {
                fns,
                loaded: false,
                name: cstr(info.library_name),
                version: cstr(info.library_version),
                extensions: cstr(info.valid_extensions),
                need_fullpath: info.need_fullpath,
                rom: Vec::new(),
                rom_path: CString::default(),
                netplay_mode: false,
            })
        }
    }

    /// Load content. `data` may be empty for cores that support no-game (and `path` is then ignored)
    /// or that need a full path.
    pub fn load(&mut self, path: &str, data: &[u8]) -> Result<(), HostError> {
        unsafe {
            let load: unsafe extern "C" fn(*const GameInfo) -> bool = sym(self.fns.handle, "retro_load_game")?;
            let get_av: unsafe extern "C" fn(*mut SystemAvInfo) = sym(self.fns.handle, "retro_get_system_av_info")?;
            self.rom_path = CString::new(path).unwrap_or_default();
            self.rom = data.to_vec();
            let ok = if data.is_empty() && path.is_empty() {
                load(std::ptr::null())
            } else {
                let gi = GameInfo {
                    path: self.rom_path.as_ptr(),
                    data: if self.need_fullpath || self.rom.is_empty() { std::ptr::null() } else { self.rom.as_ptr() as *const c_void },
                    size: if self.need_fullpath { 0 } else { self.rom.len() },
                    meta: std::ptr::null(),
                };
                load(&gi)
            };
            if !ok {
                return Err(HostError::LoadFailed);
            }
            if std::env::var_os("PARLOR_CORE_LOG").is_some() {
                eprintln!("[host] retro_load_game ok; hw={}", with(|s| s.hw.is_some()).unwrap_or(false));
            }
            // Some cores (Beetle PCE) ignore input until a device is chosen for each port.
            if let Ok(set_dev) = sym::<unsafe extern "C" fn(c_uint, c_uint)>(self.fns.handle, "retro_set_controller_port_device") {
                for port in 0..2 {
                    set_dev(port, DEVICE_JOYPAD);
                }
            }
            let mut av = SystemAvInfo::default();
            get_av(&mut av);
            with(|s| s.av = av);
            self.loaded = true;
            // Hardware-rendered core: allocate the FBO at the largest size it may use, then tell it the
            // context exists (libretro: context_reset follows retro_load_game).
            if let Some(hw) = with(|s| s.hw).flatten() {
                let g = av.geometry;
                // Some cores (PPSSPP boots asynchronously) report 0x0 here and announce the real size later.
                let (w, h) = (g.max_width.max(g.base_width).max(960), g.max_height.max(g.base_height).max(544));
                if gl::parlor_gl_resize(w, h) == 0 {
                    if std::env::var_os("PARLOR_CORE_LOG").is_some() {
                        eprintln!("[host] FBO allocation failed for {}x{}", g.max_width, g.max_height);
                    }
                    return Err(HostError::LoadFailed);
                }
                if let Some(reset) = hw.reset {
                    reset();
                }
                // The emulation thread takes the context over from here (a context is current on one thread at a time).
                gl::parlor_gl_release();
            }
            Ok(())
        }
    }

    fn disk(&self) -> Option<DiskControl> {
        with(|s| s.disk).flatten()
    }
    /// Number of discs the core knows about (0 when it has no disk-control interface).
    pub fn disc_count(&self) -> u32 {
        self.disk().map_or(0, |d| (d.get_num_images)())
    }
    pub fn disc_index(&self) -> u32 {
        self.disk().map_or(0, |d| (d.get_image_index)())
    }
    /// Swaps to disc `index`: open the tray, select, close the tray. Returns false if the core refuses.
    /// The callbacks are called without holding the host lock (cores call back into the environment).
    pub fn set_disc(&mut self, index: u32) -> bool {
        let Some(d) = self.disk() else { return false };
        if index >= (d.get_num_images)() {
            return false;
        }
        (d.set_eject_state)(true) && (d.set_image_index)(index) && (d.set_eject_state)(false)
    }

    /// GL renderer string when the core renders on the GPU, else None.
    pub fn gpu_renderer(&self) -> Option<String> {
        with(|s| s.hw).flatten().map(|_| cstr(unsafe { gl::parlor_gl_renderer() }))
    }
    pub fn av_info(&self) -> SystemAvInfo {
        with(|s| s.av).unwrap_or_default()
    }
    pub fn run_frame(&mut self) {
        if self.loaded {
            // A changed option may show or hide others: let the core say so, on this thread, before it runs.
            let cb = with(|s| if std::mem::replace(&mut s.opts.display_cb_due, false) { s.opts.display_cb } else { None }).flatten();
            unsafe {
                gl::parlor_gl_make_current();
                if let Some(cb) = cb {
                    cb();
                }
                (self.fns.run)();
                gl::parlor_gl_release();
            }
            with(|s| s.opts.after_frame());
        }
    }
    pub fn reset(&mut self) {
        self.quiet_motors();
        if self.loaded {
            unsafe {
                gl::parlor_gl_make_current();
                (self.fns.reset)();
                gl::parlor_gl_release();
            }
        }
    }
    /// Latest frame, if newer than `last_seq`.
    pub fn take_frame(&self, last_seq: u64) -> Option<Frame> {
        with(|s| if s.frame.seq > last_seq { Some(s.frame.clone()) } else { None }).flatten()
    }
    pub fn copy_frame_into(&self, last_seq: u64, out: &mut Frame) -> bool {
        with(|s| {
            if s.frame.seq > last_seq {
                out.width = s.frame.width;
                out.height = s.frame.height;
                out.seq = s.frame.seq;
                out.bgra.clear();
                out.bgra.extend_from_slice(&s.frame.bgra);
                true
            } else {
                false
            }
        })
        .unwrap_or(false)
    }
    /// Drain up to `frames` stereo frames into `out` (interleaved i16). Returns frames written.
    pub fn read_audio(&self, out: &mut [i16]) -> usize {
        with(|s| {
            let n = (out.len() / 2 * 2).min(s.audio.len() / 2 * 2);
            for o in out.iter_mut().take(n) {
                *o = s.audio.pop_front().unwrap_or(0);
            }
            n / 2
        })
        .unwrap_or(0)
    }
    pub fn audio_total_frames(&self) -> u64 {
        with(|s| s.audio_total).unwrap_or(0)
    }
    pub fn set_input(&self, port: usize, mask: u16, lx: i16, ly: i16, rx: i16, ry: i16) {
        with(|s| {
            if port < 16 {
                s.input[port] = [mask as i16, lx, ly, rx, ry, 0];
            }
        });
    }
    /// Switch the core into its deterministic remote-play configuration (see `netplay_cores::netplay_options`).
    /// Idempotent; call before the first netplay frame is stepped. Solo play never calls it.
    pub fn enter_netplay_mode(&mut self) {
        if self.netplay_mode {
            return;
        }
        self.netplay_mode = true;
        for (k, v) in crate::netplay_cores::netplay_options(&self.name) {
            self.set_option(k, v);
        }
    }
    pub fn set_option(&self, key: &str, value: &str) {
        let cb = with(|s| {
            let old = s.overrides.insert(key.to_string(), value.to_string());
            let changed = old.as_deref() != Some(value);
            if changed {
                s.vars_dirty = true;
                s.opts.note_changed(key, self.loaded);
            }
            // Not running yet (settings screen): the core can be asked to refresh its option visibility right away.
            if changed && !self.loaded { s.opts.display_cb } else { None }
        })
        .flatten();
        if let Some(cb) = cb {
            cb();
        }
    }
    /// The declared options as JSON (see options.rs), with each option's current value.
    pub fn options_json(&self) -> String {
        with(|s| s.opts.to_json(&s.overrides)).unwrap_or_else(|| "{}".into())
    }
    /// The catalog, visibility or a learned apply state changed since the last call.
    pub fn take_options_changed(&self) -> bool {
        with(|s| std::mem::replace(&mut s.opts.changed, false)).unwrap_or(false)
    }
    /// Current value of an option (the app's value, else the core's default).
    pub fn option_value(&self, key: &str) -> Option<String> {
        with(|s| s.overrides.get(key).or_else(|| s.opts.default_of(key)).cloned()).flatten()
    }
    /// Back to the core's own default. Returns false when the option was not set.
    pub fn reset_option(&self, key: &str) -> bool {
        with(|s| {
            let had = s.overrides.remove(key).is_some();
            if had {
                s.vars_dirty = true;
                s.opts.note_changed(key, self.loaded);
            }
            had
        })
        .unwrap_or(false)
    }
    /// Absolute pointer for touch-screen cores (Nintendo DS): `x`/`y` are libretro pointer coordinates
    /// (-0x7fff..=0x7fff across the whole video frame), `pressed` is the finger / button state.
    pub fn set_pointer(&self, x: i16, y: i16, pressed: bool) {
        with(|s| s.pointer = [x, y, pressed as i16]);
    }
    /// What the core wants the motors on `port` to do right now: (strong, weak), 0...0xffff.
    pub fn rumble(&self, port: usize) -> (u16, u16) {
        with(|s| s.rumble.get(port).map(|r| (r[0], r[1]))).flatten().unwrap_or((0, 0))
    }
    /// Forget motor state (a state the player loads, or a reset, starts quiet; the core sets it again when it wants it).
    /// Rollback and rewind restores do not call this.
    pub(crate) fn quiet_motors(&self) {
        with(|s| s.rumble = [[0; 2]; 16]);
    }
    /// Controller types the core declared for `port` as (description, device id). Empty when it declared none.
    pub fn controller_types(&self, port: usize) -> Vec<(String, u32)> {
        with(|s| s.controller_types.get(port).cloned()).flatten().unwrap_or_default()
    }
    /// Plugs a controller type into `port` (`retro_set_controller_port_device`). Only after the game has loaded.
    pub fn set_port_device(&mut self, port: u32, device: u32) -> bool {
        if !self.loaded || port >= 16 {
            return false;
        }
        match unsafe { sym::<unsafe extern "C" fn(c_uint, c_uint)>(self.fns.handle, "retro_set_controller_port_device") } {
            Ok(set) => {
                self.quiet_motors();
                unsafe { set(port, device) };
                true
            }
            Err(_) => false,
        }
    }
    /// Drop audio the core produces while muted (netplay resimulation).
    pub fn set_audio_muted(&self, muted: bool) {
        with(|s| s.audio_muted = muted);
    }
    pub fn shutdown_requested(&self) -> bool {
        with(|s| s.shutdown_requested).unwrap_or(false)
    }
    pub fn serialize_size(&self) -> usize {
        if !self.loaded {
            return 0;
        }
        unsafe {
            gl::parlor_gl_make_current();
            let n = (self.fns.serialize_size)();
            gl::parlor_gl_release();
            n
        }
    }
    /// Like `serialize` but into a reused buffer (no allocation once it has grown). False if the core cannot serialize.
    pub fn serialize_into(&self, v: &mut Vec<u8>) -> bool {
        let n = self.serialize_size();
        if n == 0 {
            return false;
        }
        v.resize(n, 0);
        unsafe {
            gl::parlor_gl_make_current();
            let ok = (self.fns.serialize)(v.as_mut_ptr() as *mut c_void, n);
            gl::parlor_gl_release();
            ok
        }
    }
    pub fn serialize(&self) -> Option<Vec<u8>> {
        let n = self.serialize_size();
        if n == 0 {
            return None;
        }
        let mut v = vec![0u8; n];
        let ok = unsafe {
            gl::parlor_gl_make_current();
            let ok = (self.fns.serialize)(v.as_mut_ptr() as *mut c_void, n);
            gl::parlor_gl_release();
            ok
        };
        if ok {
            Some(v)
        } else {
            None
        }
    }
    pub fn unserialize(&mut self, data: &[u8]) -> bool {
        self.loaded
            && unsafe {
                gl::parlor_gl_make_current();
                let ok = (self.fns.unserialize)(data.as_ptr() as *const c_void, data.len());
                gl::parlor_gl_release();
                ok
            }
    }
    pub fn sram(&self) -> Option<Vec<u8>> {
        if !self.loaded {
            return None;
        }
        unsafe {
            let n = (self.fns.get_memory_size)(MEMORY_SAVE_RAM);
            let p = (self.fns.get_memory_data)(MEMORY_SAVE_RAM);
            if n == 0 || p.is_null() {
                return None;
            }
            Some(std::slice::from_raw_parts(p as *const u8, n).to_vec())
        }
    }
    /// The core's main RAM (RETRO_MEMORY_SYSTEM_RAM), for debugging tools.
    pub fn system_ram(&self) -> Option<Vec<u8>> {
        if !self.loaded {
            return None;
        }
        unsafe {
            let n = (self.fns.get_memory_size)(2);
            let p = (self.fns.get_memory_data)(2);
            if n == 0 || p.is_null() {
                return None;
            }
            Some(std::slice::from_raw_parts(p as *const u8, n).to_vec())
        }
    }
    pub fn set_sram(&mut self, data: &[u8]) {
        if !self.loaded {
            return;
        }
        unsafe {
            let n = (self.fns.get_memory_size)(MEMORY_SAVE_RAM);
            let p = (self.fns.get_memory_data)(MEMORY_SAVE_RAM);
            if n == 0 || p.is_null() {
                return;
            }
            std::ptr::copy_nonoverlapping(data.as_ptr(), p as *mut u8, n.min(data.len()));
        }
    }
}

impl Drop for Host {
    fn drop(&mut self) {
        unsafe {
            let hw = with(|s| s.hw).flatten();
            if hw.is_some() {
                gl::parlor_gl_make_current();
            }
            // context_destroy first: some cores (PPSSPP) free the object it dispatches through in retro_unload_game.
            if let Some(destroy) = hw.and_then(|h| h.destroy) {
                destroy();
            }
            if self.loaded {
                (self.fns.unload)();
            }
            (self.fns.deinit)();
            if hw.is_some() {
                gl::parlor_gl_destroy();
            }
            dl::close(self.fns.handle);
        }
        *SHARED.lock().unwrap_or_else(|e| e.into_inner()) = None;
        crate::hostmem::clear_memory_map();
    }
}
