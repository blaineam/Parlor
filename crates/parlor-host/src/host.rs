// SPDX-License-Identifier: AGPL-3.0-or-later
use libc::{c_char, c_int, c_uint, c_void, size_t};
use std::collections::{BTreeMap, VecDeque};
use std::ffi::{CStr, CString};
use std::sync::Mutex;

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
const ENV_GET_LOG_INTERFACE: u32 = 27;
const ENV_GET_PERF_INTERFACE: u32 = 28;
const ENV_GET_CORE_ASSETS_DIRECTORY: u32 = 30;
const ENV_GET_SAVE_DIRECTORY: u32 = 31;
const ENV_SET_SYSTEM_AV_INFO: u32 = 32;
const ENV_SET_CONTROLLER_INFO: u32 = 35;
const ENV_SET_MEMORY_MAPS: u32 = 36;
const ENV_SET_GEOMETRY: u32 = 37;
const ENV_GET_LANGUAGE: u32 = 39;
const ENV_GET_CORE_OPTIONS_VERSION: u32 = 52;
const ENV_SET_CORE_OPTIONS: u32 = 53;
const ENV_SET_CORE_OPTIONS_DISPLAY: u32 = 55;
const ENV_SET_MINIMUM_AUDIO_LATENCY: u32 = 63;

const PIXEL_0RGB1555: c_int = 0;
const PIXEL_XRGB8888: c_int = 1;
const PIXEL_RGB565: c_int = 2;

const DEVICE_JOYPAD: c_uint = 1;
const DEVICE_ANALOG: c_uint = 5;

const MEMORY_SAVE_RAM: c_uint = 0;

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
struct Variable {
    key: *const c_char,
    value: *const c_char,
}
#[repr(C)]
struct OptionValue {
    value: *const c_char,
    label: *const c_char,
}
#[repr(C)]
struct OptionDefinition {
    key: *const c_char,
    desc: *const c_char,
    info: *const c_char,
    values: [OptionValue; 128],
    default_value: *const c_char,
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
    options: BTreeMap<String, String>,
    overrides: BTreeMap<String, String>,
    option_cstrings: BTreeMap<String, CString>,
    system_dir: CString,
    save_dir: CString,
    core_path: CString,
    support_no_game: bool,
    shutdown_requested: bool,
    audio_muted: bool,
    disk: Option<DiskControl>,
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
}

// SAFETY: the core is only ever driven from one thread at a time by the caller (documented);
// the raw handle itself is a dlopen handle.
unsafe impl Send for Host {}

unsafe fn sym<T: Copy>(h: *mut c_void, name: &'static str) -> Result<T, HostError> {
    let c = CString::new(name).unwrap();
    let p = libc::dlsym(h, c.as_ptr());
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
            unsafe { *(data as *mut bool) = false };
            true
        }
        ENV_GET_LANGUAGE => {
            unsafe { *(data as *mut c_uint) = 0 };
            true
        }
        ENV_GET_CORE_OPTIONS_VERSION => {
            unsafe { *(data as *mut c_uint) = 1 };
            true
        }
        ENV_SET_VARIABLES => {
            let mut p = data as *const Variable;
            while !p.is_null() && unsafe { !(*p).key.is_null() } {
                let (k, v) = unsafe { (cstr((*p).key), cstr((*p).value)) };
                // "Description; opt1|opt2|opt3"; the first option is the default.
                let default = v.split(';').nth(1).map(|s| s.trim().split('|').next().unwrap_or("").to_string());
                with(|s| {
                    if let Some(d) = default {
                        s.options.insert(k, d);
                    }
                });
                p = unsafe { p.add(1) };
            }
            true
        }
        ENV_SET_CORE_OPTIONS => {
            let mut p = data as *const OptionDefinition;
            while !p.is_null() && unsafe { !(*p).key.is_null() } {
                let (k, d) = unsafe { (cstr((*p).key), cstr((*p).default_value)) };
                let first = unsafe { cstr((*p).values[0].value) };
                with(|s| {
                    s.options.insert(k, if d.is_empty() { first } else { d });
                });
                p = unsafe { p.add(1) };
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
                let val = s.overrides.get(&key).or_else(|| s.options.get(&key)).cloned();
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
        ENV_SET_SYSTEM_AV_INFO => {
            let av = unsafe { *(data as *const SystemAvInfo) };
            with(|s| s.av = av);
            true
        }
        ENV_SET_GEOMETRY => {
            let g = unsafe { *(data as *const GameGeometry) };
            with(|s| s.av.geometry = g);
            true
        }
        ENV_SHUTDOWN => {
            with(|s| s.shutdown_requested = true);
            true
        }
        ENV_GET_LOG_INTERFACE => {
            // retro_log_printf_t is variadic and stable Rust cannot define variadic functions. On arm64
            // variadic arguments are passed on the stack and the caller cleans up, so a callee that only
            // declares the fixed (level, fmt) parameters is ABI-safe. Messages are dropped.
            #[repr(C)]
            struct LogCallback {
                log: extern "C" fn(c_int, *const c_char),
            }
            extern "C" fn log_sink(_level: c_int, _fmt: *const c_char) {}
            unsafe { *(data as *mut LogCallback) = LogCallback { log: log_sink } };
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
        ENV_SET_MEMORY_MAPS => crate::hostmem::set_memory_map(data as *const crate::hostmem::MemoryMap),
        ENV_SET_ROTATION | ENV_SET_MESSAGE | ENV_SET_PERFORMANCE_LEVEL | ENV_SET_INPUT_DESCRIPTORS | ENV_SET_CONTROLLER_INFO
        | ENV_SET_CORE_OPTIONS_DISPLAY | ENV_SET_MINIMUM_AUDIO_LATENCY => true,
        _ => false, // log interface (variadic), VFS, HW render, rumble, ... not offered
    }
}
extern "C" fn perf_time() -> i64 {
    let mut tv = libc::timeval { tv_sec: 0, tv_usec: 0 };
    unsafe { libc::gettimeofday(&mut tv, std::ptr::null_mut()) };
    tv.tv_sec as i64 * 1_000_000 + tv.tv_usec as i64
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
                options: BTreeMap::new(),
                overrides: BTreeMap::new(),
                option_cstrings: BTreeMap::new(),
                system_dir: CString::new(system_dir).unwrap_or_default(),
                save_dir: CString::new(save_dir).unwrap_or_default(),
                core_path: CString::new(core_path).unwrap_or_default(),
                support_no_game: false,
                shutdown_requested: false,
                audio_muted: false,
                disk: None,
            });
        }
        let fail = |e: HostError| {
            *SHARED.lock().unwrap_or_else(|x| x.into_inner()) = None;
            Err(e)
        };
        unsafe {
            let c = CString::new(core_path).unwrap();
            let h = libc::dlopen(c.as_ptr(), libc::RTLD_NOW | libc::RTLD_LOCAL);
            if h.is_null() {
                let err = cstr(libc::dlerror());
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

    pub fn av_info(&self) -> SystemAvInfo {
        with(|s| s.av).unwrap_or_default()
    }
    pub fn run_frame(&mut self) {
        if self.loaded {
            unsafe { (self.fns.run)() }
        }
    }
    pub fn reset(&mut self) {
        if self.loaded {
            unsafe { (self.fns.reset)() }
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
    pub fn set_option(&self, key: &str, value: &str) {
        with(|s| {
            s.overrides.insert(key.to_string(), value.to_string());
        });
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
        unsafe { (self.fns.serialize_size)() }
    }
    pub fn serialize(&self) -> Option<Vec<u8>> {
        let n = self.serialize_size();
        if n == 0 {
            return None;
        }
        let mut v = vec![0u8; n];
        if unsafe { (self.fns.serialize)(v.as_mut_ptr() as *mut c_void, n) } {
            Some(v)
        } else {
            None
        }
    }
    pub fn unserialize(&mut self, data: &[u8]) -> bool {
        self.loaded && unsafe { (self.fns.unserialize)(data.as_ptr() as *const c_void, data.len()) }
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
            if self.loaded {
                (self.fns.unload)();
            }
            (self.fns.deinit)();
            libc::dlclose(self.fns.handle);
        }
        *SHARED.lock().unwrap_or_else(|e| e.into_inner()) = None;
        crate::hostmem::clear_memory_map();
    }
}
