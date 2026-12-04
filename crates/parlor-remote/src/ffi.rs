// SPDX-License-Identifier: AGPL-3.0-or-later
//! C ABI (`pr_*`, see include/parlor_host.h). Strings returned by `pr_*` are freed with `pr_string_free`.
use crate::{Config, Remote};
use libc::{c_char, size_t};
use std::ffi::{CStr, CString};

fn cstr(p: *const c_char) -> Option<String> {
    if p.is_null() { return None; }
    unsafe { CStr::from_ptr(p) }.to_str().ok().map(|s| s.to_string())
}

/// `config_json`: {"port":0,"loopback":false,"start_kbps":2000,"stun":["host:port"]} (all optional). NULL on failure.
#[no_mangle]
pub extern "C" fn pr_new(config_json: *const c_char) -> *mut Remote {
    let mut cfg = Config::default();
    if let Some(v) = cstr(config_json).and_then(|s| serde_json::from_str::<serde_json::Value>(&s).ok()) {
        if let Some(p) = v["port"].as_u64() { cfg.port = p as u16; }
        if let Some(l) = v["loopback"].as_bool() { cfg.loopback = l; }
        if let Some(k) = v["start_kbps"].as_u64() { cfg.start_kbps = k; }
        if let Some(a) = v["stun"].as_array() { cfg.stun = a.iter().filter_map(|x| x.as_str().map(String::from)).collect(); }
    }
    match Remote::new(cfg) { Ok(r) => Box::into_raw(Box::new(r)), Err(_) => std::ptr::null_mut() }
}

#[no_mangle]
pub extern "C" fn pr_free(r: *mut Remote) { if !r.is_null() { drop(unsafe { Box::from_raw(r) }); } }

/// Answer SDP (malloc'd), or NULL; on NULL `error_out` (if non-NULL, cap bytes) holds the reason.
#[no_mangle]
pub extern "C" fn pr_accept(r: *mut Remote, guest: u32, offer_sdp: *const c_char, error_out: *mut c_char, cap: size_t) -> *mut c_char {
    let Some(r) = (unsafe { r.as_ref() }) else { return std::ptr::null_mut() };
    let Some(offer) = cstr(offer_sdp) else { return std::ptr::null_mut() };
    match r.accept(guest, &offer) {
        Ok(a) => CString::new(a).map(|c| c.into_raw()).unwrap_or(std::ptr::null_mut()),
        Err(e) => {
            if !error_out.is_null() && cap > 0 {
                let b = e.as_bytes(); let n = b.len().min(cap - 1);
                unsafe { std::ptr::copy_nonoverlapping(b.as_ptr(), error_out as *mut u8, n); *error_out.add(n) = 0; }
            }
            std::ptr::null_mut()
        }
    }
}

#[no_mangle]
pub extern "C" fn pr_remove(r: *mut Remote, guest: u32) { if let Some(r) = unsafe { r.as_ref() } { r.remove(guest); } }

#[no_mangle]
pub extern "C" fn pr_push_video(r: *mut Remote, annexb: *const u8, len: size_t, pts_us: u64) {
    if let (Some(r), false) = (unsafe { r.as_ref() }, annexb.is_null()) { r.push_video(unsafe { std::slice::from_raw_parts(annexb, len) }, pts_us); }
}

#[no_mangle]
pub extern "C" fn pr_push_audio(r: *mut Remote, opus: *const u8, len: size_t, pts_us: u64) {
    if let (Some(r), false) = (unsafe { r.as_ref() }, opus.is_null()) { r.push_audio(unsafe { std::slice::from_raw_parts(opus, len) }, pts_us); }
}

/// `guest` = UINT32_MAX for everyone.
#[no_mangle]
pub extern "C" fn pr_send_text(r: *mut Remote, guest: u32, chan: *const c_char, text: *const c_char) {
    if let (Some(r), Some(c), Some(t)) = (unsafe { r.as_ref() }, cstr(chan), cstr(text)) { r.send_text(if guest == u32::MAX { None } else { Some(guest) }, &c, &t); }
}

/// Copies the next event JSON into `buf` (NUL terminated); returns its length, 0 if none.
#[no_mangle]
pub extern "C" fn pr_poll_event(r: *mut Remote, buf: *mut c_char, cap: size_t) -> size_t {
    let Some(r) = (unsafe { r.as_ref() }) else { return 0 };
    let Some(e) = r.poll_event() else { return 0 };
    let b = e.as_bytes();
    if buf.is_null() || cap == 0 { return 0; }
    let n = b.len().min(cap - 1);
    unsafe { std::ptr::copy_nonoverlapping(b.as_ptr(), buf as *mut u8, n); *buf.add(n) = 0; }
    n
}

/// UDP port and local candidates as JSON {"port":N,"candidates":["ip:port",...]}.
#[no_mangle]
pub extern "C" fn pr_info(r: *mut Remote) -> *mut c_char {
    let Some(r) = (unsafe { r.as_ref() }) else { return std::ptr::null_mut() };
    let j = serde_json::json!({"port": r.port, "candidates": *r.candidates.lock().unwrap()});
    CString::new(j.to_string()).map(|c| c.into_raw()).unwrap_or(std::ptr::null_mut())
}

#[no_mangle]
pub extern "C" fn pr_string_free(s: *mut c_char) { if !s.is_null() { drop(unsafe { CString::from_raw(s) }); } }
