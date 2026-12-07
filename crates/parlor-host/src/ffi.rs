// SPDX-License-Identifier: AGPL-3.0-or-later
//! C ABI over `Host`. See include/parlor_host.h. All functions are safe to call with NULL.
use crate::host::{Frame, Host};
use libc::{c_char, c_int, size_t};
use std::ffi::CStr;

pub struct PHCore {
    pub(crate) host: Host,
    scratch: Frame,
    pub(crate) cheats: crate::cheats::Engine,
    rewind: crate::rewind::Rewind,
    /// The app says rewind must not run (hardcore achievements, remote play): no capture, no steps.
    rewind_blocked: bool,
    rewind_audio_was_muted: bool,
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
        Ok(host) => Box::into_raw(Box::new(PHCore { host, scratch: Frame::default(), cheats: Default::default(), rewind: Default::default(), rewind_blocked: false, rewind_audio_was_muted: false })),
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
        if !c.rewind_blocked {
            let host = &c.host;
            c.rewind.after_frame(|buf| host.serialize_into(buf));
        }
    }
}
#[no_mangle]
pub extern "C" fn ph_reset(core: *mut PHCore) {
    if let Some(c) = unsafe { core.as_mut() } {
        c.host.reset();
        c.rewind.clear();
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

/// Motor strengths the core asked for on `port`: strong in the high 16 bits, weak in the low 16. 0 = still.
#[no_mangle]
pub extern "C" fn ph_rumble(core: *mut PHCore, port: u32) -> u32 {
    unsafe { core.as_ref() }.map(|c| c.host.rumble(port as usize)).map(|(s, w)| (s as u32) << 16 | w as u32).unwrap_or(0)
}

/// The core's controller types for `port` as JSON `[{"name":..,"id":..}]`; free with `ph_string_free`.
#[no_mangle]
pub extern "C" fn ph_controller_types(core: *mut PHCore, port: u32) -> *mut c_char {
    let Some(c) = (unsafe { core.as_ref() }) else { return std::ptr::null_mut() };
    let list: Vec<_> = c.host.controller_types(port as usize).into_iter().map(|(n, id)| serde_json::json!({ "name": n, "id": id })).collect();
    std::ffi::CString::new(serde_json::Value::Array(list).to_string()).map(|s| s.into_raw()).unwrap_or(std::ptr::null_mut())
}

/// Plug a controller type into a port, after `ph_load`. Returns 1 when the core took the call.
#[no_mangle]
pub extern "C" fn ph_set_port_device(core: *mut PHCore, port: u32, device: u32) -> c_int {
    unsafe { core.as_mut() }.map(|c| c.host.set_port_device(port, device) as c_int).unwrap_or(0)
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
        c.rewind_blocked = true;
        c.rewind.clear();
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
    c.rewind.clear(); // a loaded state is a new timeline
    c.host.quiet_motors();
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
    unsafe { core.as_mut() }.map_or(0, |c| {
        c.rewind.clear();
        c.host.set_disc(index) as c_int
    })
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

// ---- rewind (src/rewind.rs) ----

/// Turns the rewind history on (or off with a zero budget) and clears it. `fine_interval`: a state every N frames for hold-to-rewind (0 = none);
/// `coarse_interval`: a keyframe every N frames for jump-back (0 = none); `budget_bytes`: ceiling for both tiers together;
/// `fine_percent`: the fine tier's share of the budget (0 = default 35); `*_max_frames`: longest history per tier (0 = budget only). Call after `ph_load`.
#[no_mangle]
pub extern "C" fn ph_rewind_configure(core: *mut PHCore, fine_interval: u32, coarse_interval: u32, budget_bytes: size_t, fine_percent: u32, fine_max_frames: u64, coarse_max_frames: u64) {
    if let Some(c) = unsafe { core.as_mut() } {
        let pct = if fine_percent == 0 { 35 } else { fine_percent };
        c.rewind.configure(crate::rewind::RewindConfig { fine_interval, coarse_interval, budget_bytes, fine_percent: pct, fine_max_frames, coarse_max_frames });
    }
}

/// Block (1) or allow (0) rewind: hardcore achievements and remote play block it. Blocking drops the history.
#[no_mangle]
pub extern "C" fn ph_rewind_set_blocked(core: *mut PHCore, blocked: c_int) {
    if let Some(c) = unsafe { core.as_mut() } {
        c.rewind_blocked = blocked != 0;
        if c.rewind_blocked {
            c.rewind.clear();
        }
    }
}

/// Drops the history (memory pressure, state load). The configuration stays.
#[no_mangle]
pub extern "C" fn ph_rewind_clear(core: *mut PHCore) {
    if let Some(c) = unsafe { core.as_mut() } {
        c.rewind.clear();
    }
}

/// Seconds of history the jump-back tier (`*coarse_s`) and the hold-rewind tier (`*fine_s`) reach now; both may be NULL.
/// Returns the bytes in use.
#[no_mangle]
pub extern "C" fn ph_rewind_stats(core: *mut PHCore, coarse_s: *mut f64, fine_s: *mut f64) -> size_t {
    let Some(c) = (unsafe { core.as_ref() }) else { return 0 };
    let (co, fi) = c.rewind.reach_seconds(c.host.av_info().timing.fps);
    if let Some(p) = unsafe { coarse_s.as_mut() } {
        *p = co;
    }
    if let Some(p) = unsafe { fine_s.as_mut() } {
        *p = fi;
    }
    c.rewind.stats().bytes
}

/// 1 when hold-to-rewind has history to step through.
#[no_mangle]
pub extern "C" fn ph_rewind_available(core: *mut PHCore) -> c_int {
    unsafe { core.as_ref() }.map_or(0, |c| (!c.rewind_blocked && (c.rewind.can_rewind() || c.rewind.is_rewinding())) as c_int)
}

/// Hold-to-rewind, one tick: step `steps` captured states back (1 = real time at interval 1), load it and run one frame so the picture
/// updates (audio muted). Call instead of `ph_run` while the button is held. Returns 1 if the picture moved, 0 at the oldest point / nothing held.
#[no_mangle]
pub extern "C" fn ph_rewind_step(core: *mut PHCore, steps: u32) -> c_int {
    let Some(c) = (unsafe { core.as_mut() }) else { return 0 };
    if c.rewind_blocked {
        return 0;
    }
    let Some(state) = c.rewind.rewind_back(steps.max(1) as usize) else { return 0 };
    if !c.host.unserialize(state) {
        c.rewind.clear();
        return 0;
    }
    c.host.set_audio_muted(true);
    c.host.run_frame();
    c.host.set_audio_muted(c.rewind_audio_was_muted);
    1
}

/// Hold-to-rewind, let go: play resumes from where the rewind reached. Returns 1 if a rewind was in progress.
#[no_mangle]
pub extern "C" fn ph_rewind_end(core: *mut PHCore) -> c_int {
    let Some(c) = (unsafe { core.as_mut() }) else { return 0 };
    match c.rewind.rewind_commit() {
        Some(state) => {
            c.host.unserialize(&state);
            1
        }
        None => 0,
    }
}

/// Jump back about `frames` frames (the app converts seconds with the core's fps). Loads the nearest earlier stored state, or the oldest one
/// held when there is less history. Returns the frames actually jumped; 0 = nothing older, nothing changed. Runs one frame to refresh the picture.
#[no_mangle]
pub extern "C" fn ph_rewind_jump(core: *mut PHCore, frames: u64) -> u64 {
    let Some(c) = (unsafe { core.as_mut() }) else { return 0 };
    if c.rewind_blocked {
        return 0;
    }
    let Some((state, jumped)) = c.rewind.jump_back(frames) else { return 0 };
    if !c.host.unserialize(&state) {
        c.rewind.clear();
        return 0;
    }
    c.host.set_audio_muted(true);
    c.host.run_frame();
    c.host.set_audio_muted(c.rewind_audio_was_muted);
    c.host.unserialize(&state); // the refresh frame advanced the core; land exactly on the stored state
    jumped
}
