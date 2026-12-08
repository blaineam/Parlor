// SPDX-License-Identifier: AGPL-3.0-or-later
//! C ABI additions: memory access for rcheevos, and the cheat manager. Declared in include/parlor_host.h.
use crate::cheats;
use crate::ffi::PHCore;
use libc::{c_char, c_int, c_uint, c_void, size_t};
use std::ffi::{CStr, CString};

fn s(p: *const c_char) -> String {
    if p.is_null() {
        String::new()
    } else {
        unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned()
    }
}

fn into_c(v: String) -> *mut c_char {
    CString::new(v.replace('\0', "")).map(|c| c.into_raw()).unwrap_or(std::ptr::null_mut())
}

/// Frees a string returned by `ph_cht_parse` / `ph_cheat_analyze`.
#[no_mangle]
pub extern "C" fn ph_string_free(p: *mut c_char) {
    if !p.is_null() {
        drop(unsafe { CString::from_raw(p) });
    }
}

// ---- memory, used by the RetroAchievements shim (csrc/parlor_ra.c) ----

/// `struct retro_memory_map *` retained from the core, or NULL.
#[no_mangle]
pub extern "C" fn ph_core_memory_map(_core: *mut PHCore) -> *const c_void {
    crate::hostmem::memory_map_ptr() as *const c_void
}

/// The core handle the desktop app passes to `phra_load_game` (it has a `Host`, not a `PHCore`): memory reads are served from the
/// host registered with `attach_desktop_host`.
pub const DESKTOP_CORE: usize = 1;
static DESKTOP_HOST: std::sync::atomic::AtomicPtr<crate::host::Host> = std::sync::atomic::AtomicPtr::new(std::ptr::null_mut());

/// Registers the open host for RetroAchievements memory reads (null to detach). The host must stay at this address until detached.
pub fn attach_desktop_host(host: *const crate::host::Host) {
    DESKTOP_HOST.store(host as *mut _, std::sync::atomic::Ordering::SeqCst);
}

/// `retro_get_memory_data/size` for a RETRO_MEMORY_* id. Outputs NULL/0 when absent.
#[no_mangle]
pub extern "C" fn ph_core_memory(core: *mut PHCore, id: c_uint, data: *mut *mut u8, size: *mut size_t) {
    let (mut p, mut n) = (std::ptr::null_mut(), 0usize);
    let desktop = if core as usize == DESKTOP_CORE { unsafe { DESKTOP_HOST.load(std::sync::atomic::Ordering::SeqCst).as_ref() } } else { None };
    if let Some(h) = desktop {
        if let Some((pp, nn)) = h.memory_region(id) {
            p = pp;
            n = nn;
        }
    } else if let Some(c) = unsafe { core.as_ref() } {
        if let Some((pp, nn)) = c.host.memory_region(id) {
            p = pp;
            n = nn;
        }
    }
    unsafe {
        if !data.is_null() {
            *data = p;
        }
        if !size.is_null() {
            *size = n;
        }
    }
}

// ---- cheats ----

/// Parses a libretro `.cht` file into a JSON array `[{"desc","code","enabled"}]`. Free with `ph_string_free`.
#[no_mangle]
pub extern "C" fn ph_cht_parse(text: *const c_char) -> *mut c_char {
    into_c(cheats::cht_to_json(&cheats::parse_cht(&s(text))))
}

/// `{"valid","format","mode":"core|poke|none","error"}` describing how a code would be applied by the
/// currently open core. `core` may be NULL (then only format validity is meaningful). Free with `ph_string_free`.
#[no_mangle]
pub extern "C" fn ph_cheat_analyze(core: *mut PHCore, system: *const c_char, code: *const c_char) -> *mut c_char {
    let name = unsafe { core.as_ref() }.map(|c| c.host.name.clone()).unwrap_or_default();
    into_c(cheats::analyze_json(&name, &s(system), &s(code)))
}

fn cheat_set_impl(core: *mut PHCore, index: c_uint, enabled: c_int, system: *const c_char, code: *const c_char, force_poke: bool) -> c_int {
    let Some(c) = (unsafe { core.as_mut() }) else { return 0 };
    c_int::from(cheats::set_slot(&mut c.cheats, &c.host, index, enabled != 0, &s(system), &s(code), force_poke))
}

/// Enables/disables cheat slot `index`. Returns 1 if the core applies it, 2 if we poke memory every
/// frame, 0 if it cannot be applied (unsupported code/system) or when disabling.
#[no_mangle]
pub extern "C" fn ph_cheat_set(core: *mut PHCore, index: c_uint, enabled: c_int, system: *const c_char, code: *const c_char) -> c_int {
    cheat_set_impl(core, index, enabled, system, code, false)
}

/// Like `ph_cheat_set` but never uses the core's own cheat interface (for cores whose
/// `retro_cheat_set` misbehaves, and for tests). Returns 2 on success, else 0.
#[no_mangle]
pub extern "C" fn ph_cheat_set_poke(core: *mut PHCore, index: c_uint, enabled: c_int, system: *const c_char, code: *const c_char) -> c_int {
    cheat_set_impl(core, index, enabled, system, code, true)
}

/// Removes every cheat (native and poked). Call before applying a fresh set.
#[no_mangle]
pub extern "C" fn ph_cheat_clear(core: *mut PHCore) {
    if let Some(c) = unsafe { core.as_mut() } {
        cheats::clear_all(&mut c.cheats, &c.host);
    }
}
