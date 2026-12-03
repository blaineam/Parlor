// SPDX-License-Identifier: AGPL-3.0-or-later
//! C ABI over `Host`. See include/parlor_host.h. All functions are safe to call with NULL.
use crate::host::{Frame, Host};
use libc::{c_char, c_int, size_t};
use std::ffi::CStr;

pub struct PHCore {
    pub(crate) host: Host,
    scratch: Frame,
    pub(crate) cheats: crate::cheats::Engine,
}

#[repr(C)]
pub struct PHAvInfo {
    pub base_w: u32,
    pub base_h: u32,
    pub max_w: u32,
    pub max_h: u32,
    pub aspect: f32,
    pub fps: f64,
    pub sample_rate: f64,
}

#[repr(C)]
pub struct PHFrame {
    pub bgra: *const u8,
    pub width: u32,
    pub height: u32,
    pub stride: u32,
    pub seq: u64,
}

fn s(p: *const c_char) -> String {
    if p.is_null() {
        String::new()
    } else {
        unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned()
    }
}

/// Returns NULL on failure (see `ph_last_error`).
#[no_mangle]
pub extern "C" fn ph_open(core_path: *const c_char, system_dir: *const c_char, save_dir: *const c_char) -> *mut PHCore {
    match Host::open(&s(core_path), &s(system_dir), &s(save_dir)) {
        Ok(host) => Box::into_raw(Box::new(PHCore { host, scratch: Frame::default(), cheats: Default::default() })),
        Err(e) => {
            set_err(format!("{e}"));
            std::ptr::null_mut()
        }
    }
}

static LAST_ERR: std::sync::Mutex<String> = std::sync::Mutex::new(String::new());
pub(crate) fn set_err_pub(m: String) {
    set_err(m)
}
fn set_err(m: String) {
    *LAST_ERR.lock().unwrap_or_else(|e| e.into_inner()) = m;
}
/// Copies the last error text (NUL-terminated) into `buf`; returns its full length.
#[no_mangle]
pub extern "C" fn ph_last_error(buf: *mut c_char, cap: size_t) -> size_t {
    let m = LAST_ERR.lock().unwrap_or_else(|e| e.into_inner()).clone();
    if !buf.is_null() && cap > 0 {
        let n = m.len().min(cap - 1);
        unsafe {
            std::ptr::copy_nonoverlapping(m.as_ptr(), buf as *mut u8, n);
            *buf.add(n) = 0;
        }
    }
    m.len()
}

/// `data` may be NULL/0 for no-game cores or cores that need a full path. Returns 0 on success.
#[no_mangle]
pub extern "C" fn ph_load(core: *mut PHCore, path: *const c_char, data: *const u8, len: size_t) -> c_int {
    let Some(c) = (unsafe { core.as_mut() }) else { return -1 };
    let slice: &[u8] = if data.is_null() || len == 0 { &[] } else { unsafe { std::slice::from_raw_parts(data, len) } };
    match c.host.load(&s(path), slice) {
        Ok(()) => 0,
        Err(e) => {
            set_err(format!("{e}"));
            -1
        }
    }
}

#[no_mangle]
pub extern "C" fn ph_close(core: *mut PHCore) {
    if !core.is_null() {
        drop(unsafe { Box::from_raw(core) });
    }
}

#[no_mangle]
pub extern "C" fn ph_av_info(core: *mut PHCore, out: *mut PHAvInfo) {
    let (Some(c), Some(o)) = (unsafe { core.as_ref() }, unsafe { out.as_mut() }) else { return };
    let av = c.host.av_info();
    o.base_w = av.geometry.base_width;
    o.base_h = av.geometry.base_height;
    o.max_w = av.geometry.max_width;
    o.max_h = av.geometry.max_height;
    o.aspect = av.geometry.aspect_ratio;
    o.fps = av.timing.fps;
    o.sample_rate = av.timing.sample_rate;
}

#[no_mangle]
pub extern "C" fn ph_run(core: *mut PHCore) {
    if let Some(c) = unsafe { core.as_mut() } {
        c.host.run_frame();
        if !c.cheats.is_empty() {
            c.cheats.apply(&c.host);
        }
    }
}
#[no_mangle]
pub extern "C" fn ph_reset(core: *mut PHCore) {
    if let Some(c) = unsafe { core.as_mut() } {
        c.host.reset();
    }
}

/// Fills `out` with the newest frame if its seq > `last_seq`. The pixel pointer stays valid
/// until the next call to this function on the same core. Returns 1 when a new frame is returned.
#[no_mangle]
pub extern "C" fn ph_get_frame(core: *mut PHCore, last_seq: u64, out: *mut PHFrame) -> c_int {
    let (Some(c), Some(o)) = (unsafe { core.as_mut() }, unsafe { out.as_mut() }) else { return 0 };
    if c.host.copy_frame_into(last_seq, &mut c.scratch) {
        o.bgra = c.scratch.bgra.as_ptr();
        o.width = c.scratch.width;
        o.height = c.scratch.height;
        o.stride = c.scratch.width * 4;
        o.seq = c.scratch.seq;
        1
    } else {
        0
    }
}

/// Reads up to `frames` interleaved stereo frames; returns frames written.
#[no_mangle]
pub extern "C" fn ph_audio_read(core: *mut PHCore, out: *mut i16, frames: size_t) -> size_t {
    let Some(c) = (unsafe { core.as_ref() }) else { return 0 };
    if out.is_null() {
        return 0;
    }
    c.host.read_audio(unsafe { std::slice::from_raw_parts_mut(out, frames * 2) })
}

#[no_mangle]
pub extern "C" fn ph_audio_total(core: *mut PHCore) -> u64 {
    unsafe { core.as_ref() }.map(|c| c.host.audio_total_frames()).unwrap_or(0)
}

#[no_mangle]
pub extern "C" fn ph_set_input(core: *mut PHCore, port: u32, mask: u16, lx: i16, ly: i16, rx: i16, ry: i16) {
    if let Some(c) = unsafe { core.as_ref() } {
        c.host.set_input(port as usize, mask, lx, ly, rx, ry);
    }
}

/// Absolute pointer/touch: x, y in -32767..=32767 across the whole video frame; pressed 0/1.
#[no_mangle]
pub extern "C" fn ph_set_pointer(core: *mut PHCore, x: i16, y: i16, pressed: i32) {
    if let Some(c) = unsafe { core.as_ref() } {
        c.host.set_pointer(x, y, pressed != 0);
    }
}

#[no_mangle]
pub extern "C" fn ph_set_option(core: *mut PHCore, key: *const c_char, value: *const c_char) {
    if let Some(c) = unsafe { core.as_ref() } {
        c.host.set_option(&s(key), &s(value));
    }
}

/// Remote play: put the core into its deterministic configuration (see `netplay_cores`). Call before `ph_load`.
#[no_mangle]
pub extern "C" fn ph_enter_netplay_mode(core: *mut PHCore) {
    if let Some(c) = unsafe { core.as_mut() } {
        c.host.enter_netplay_mode();
    }
}

#[no_mangle]
pub extern "C" fn ph_serialize_size(core: *mut PHCore) -> size_t {
    unsafe { core.as_ref() }.map(|c| c.host.serialize_size()).unwrap_or(0)
}

/// Writes the state into `buf` (capacity `cap` >= ph_serialize_size). Returns bytes written or 0.
#[no_mangle]
pub extern "C" fn ph_serialize(core: *mut PHCore, buf: *mut u8, cap: size_t) -> size_t {
    let Some(c) = (unsafe { core.as_ref() }) else { return 0 };
    match c.host.serialize() {
        Some(v) if !buf.is_null() && v.len() <= cap => {
            unsafe { std::ptr::copy_nonoverlapping(v.as_ptr(), buf, v.len()) };
            v.len()
        }
        _ => 0,
    }
}

#[no_mangle]
pub extern "C" fn ph_unserialize(core: *mut PHCore, buf: *const u8, len: size_t) -> c_int {
    let Some(c) = (unsafe { core.as_mut() }) else { return 0 };
    if buf.is_null() {
        return 0;
    }
    c.host.unserialize(unsafe { std::slice::from_raw_parts(buf, len) }) as c_int
}

/// Battery RAM. `ph_sram_size` is 0 if the core has none.
#[no_mangle]
pub extern "C" fn ph_sram_size(core: *mut PHCore) -> size_t {
    unsafe { core.as_ref() }.and_then(|c| c.host.sram()).map(|v| v.len()).unwrap_or(0)
}
#[no_mangle]
pub extern "C" fn ph_sram_read(core: *mut PHCore, buf: *mut u8, cap: size_t) -> size_t {
    let Some(c) = (unsafe { core.as_ref() }) else { return 0 };
    match c.host.sram() {
        Some(v) if !buf.is_null() && v.len() <= cap => {
            unsafe { std::ptr::copy_nonoverlapping(v.as_ptr(), buf, v.len()) };
            v.len()
        }
        _ => 0,
    }
}
#[no_mangle]
pub extern "C" fn ph_sram_write(core: *mut PHCore, buf: *const u8, len: size_t) {
    if let (Some(c), false) = (unsafe { core.as_mut() }, buf.is_null()) {
        c.host.set_sram(unsafe { std::slice::from_raw_parts(buf, len) });
    }
}

/// Core identity strings (valid until `ph_close`). Extensions are "|"-separated.
#[no_mangle]
pub extern "C" fn ph_core_info(core: *mut PHCore, name: *mut c_char, name_cap: size_t, exts: *mut c_char, exts_cap: size_t) {
    let Some(c) = (unsafe { core.as_ref() }) else { return };
    fn put(dst: *mut c_char, cap: size_t, v: &str) {
        if dst.is_null() || cap == 0 {
            return;
        }
        let n = v.len().min(cap - 1);
        unsafe {
            std::ptr::copy_nonoverlapping(v.as_ptr(), dst as *mut u8, n);
            *dst.add(n) = 0;
        }
    }
    put(name, name_cap, &c.host.name);
    put(exts, exts_cap, &c.host.extensions);
}

#[no_mangle]
pub extern "C" fn ph_shutdown_requested(core: *mut PHCore) -> c_int {
    unsafe { core.as_ref() }.map(|c| c.host.shutdown_requested() as c_int).unwrap_or(0)
}

/// 1 if the core wants a file path rather than a memory buffer (large disc images).
#[no_mangle]
pub extern "C" fn ph_core_need_fullpath(core: *mut PHCore) -> c_int {
    unsafe { core.as_ref() }.map(|c| c.host.need_fullpath as c_int).unwrap_or(0)
}

/// Discs known to the core (0 = no disk-control interface, e.g. cartridge systems).
#[no_mangle]
pub extern "C" fn ph_disc_count(core: *mut PHCore) -> u32 {
    unsafe { core.as_ref() }.map_or(0, |c| c.host.disc_count())
}
#[no_mangle]
pub extern "C" fn ph_disc_index(core: *mut PHCore) -> u32 {
    unsafe { core.as_ref() }.map_or(0, |c| c.host.disc_index())
}
/// Swap to disc `index` (eject, select, insert). Returns 1 on success.
#[no_mangle]
pub extern "C" fn ph_disc_set(core: *mut PHCore, index: u32) -> c_int {
    unsafe { core.as_mut() }.map_or(0, |c| c.host.set_disc(index) as c_int)
}

// ---- core options (src/options.rs) ----

/// The core's declared options as JSON, with current values. Free with `ph_string_free`.
#[no_mangle]
pub extern "C" fn ph_options_json(core: *mut PHCore) -> *mut c_char {
    let Some(c) = (unsafe { core.as_ref() }) else { return std::ptr::null_mut() };
    std::ffi::CString::new(c.host.options_json()).map(|c| c.into_raw()).unwrap_or(std::ptr::null_mut())
}

/// 1 once after the catalog, an option's visibility or its learned apply state changed.
#[no_mangle]
pub extern "C" fn ph_options_changed(core: *mut PHCore) -> c_int {
    unsafe { core.as_ref() }.map(|c| c.host.take_options_changed() as c_int).unwrap_or(0)
}

/// Current value of one option, or NULL if the core does not know it. Free with `ph_string_free`.
#[no_mangle]
pub extern "C" fn ph_option_get(core: *mut PHCore, key: *const c_char) -> *mut c_char {
    let Some(c) = (unsafe { core.as_ref() }) else { return std::ptr::null_mut() };
    match c.host.option_value(&s(key)) {
        Some(v) => std::ffi::CString::new(v).map(|c| c.into_raw()).unwrap_or(std::ptr::null_mut()),
        None => std::ptr::null_mut(),
    }
}

/// Drops the value the app set so the option returns to the core's own default. 1 if there was one.
#[no_mangle]
pub extern "C" fn ph_option_reset(core: *mut PHCore, key: *const c_char) -> c_int {
    unsafe { core.as_ref() }.map(|c| c.host.reset_option(&s(key)) as c_int).unwrap_or(0)
}
