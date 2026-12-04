// SPDX-License-Identifier: AGPL-3.0-or-later
//! C ABI for netplay sessions (see include/parlor_host.h). The session is sans-IO: Swift owns
//! the relay socket, feeds messages in with `pn_handle`, and drains `pn_next_out`.
use crate::ffi::PHCore;
use crate::netplay::HostSim;
use libc::{c_char, c_int, size_t};
use parlor_netplay::session::{Config, Event, Outgoing, Role, Session, Tick};
use std::collections::VecDeque;
use std::ffi::CStr;

pub struct PNSession {
    sess: Session,
    out: VecDeque<Outgoing>,
    last_tick: i32,
}

fn parse_config(json: &str) -> Result<Config, String> {
    let v: serde_json::Value = serde_json::from_str(json).map_err(|e| e.to_string())?;
    let n = v["slots"].as_u64().unwrap_or(2) as u8;
    let local: Vec<u8> = v["local"].as_array().map(|a| a.iter().filter_map(|x| x.as_u64().map(|x| x as u8)).collect()).unwrap_or_default();
    let mut c = if v["spectator"].as_bool().unwrap_or(false) { Config::spectator(n) } else { Config::player(n, local) };
    c.host_slot = v["host"].as_u64().unwrap_or(0) as u8;
    if c.role == Role::Player {
        c.input_delay = v["delay"].as_u64().unwrap_or(2) as u8;
        c.max_prediction = v["maxpred"].as_u64().unwrap_or(12) as u8;
    }
    c.hash_interval = v["hash_interval"].as_u64().unwrap_or(30) as u32;
    c.join_in_progress = c.join_in_progress || v["join"].as_bool().unwrap_or(false);
    c.auto_resync = v["auto_resync"].as_bool().unwrap_or(true);
    if let Some(f) = v["frame_ms"].as_f64() {
        c.frame_ms = f;
    }
    Ok(c)
}

/// NULL on a bad config (see `ph_last_error`).
#[no_mangle]
pub extern "C" fn pn_new(config_json: *const c_char) -> *mut PNSession {
    if config_json.is_null() {
        return std::ptr::null_mut();
    }
    let text = unsafe { CStr::from_ptr(config_json) }.to_string_lossy().into_owned();
    match parse_config(&text).and_then(|c| Session::new(c).map_err(|e| e.to_string())) {
        Ok(sess) => Box::into_raw(Box::new(PNSession { sess, out: VecDeque::new(), last_tick: 2 })),
        Err(e) => {
            crate::ffi::set_err_pub(e);
            std::ptr::null_mut()
        }
    }
}

#[no_mangle]
pub extern "C" fn pn_free(s: *mut PNSession) {
    if !s.is_null() {
        drop(unsafe { Box::from_raw(s) });
    }
}

/// Run one network frame on `core`. Returns 1 advanced, 0 stalled, 2 waiting for the host's state, -1 failed.
/// `local` holds one joypad mask per local slot, in config order.
#[no_mangle]
pub extern "C" fn pn_tick(s: *mut PNSession, core: *mut PHCore, local: *const u16, n: size_t, now_ms: u64) -> c_int {
    if s.is_null() || core.is_null() {
        return -1;
    }
    let (s, core) = unsafe { (&mut *s, &mut *core) };
    let masks: &[u16] = if local.is_null() || n == 0 { &[] } else { unsafe { std::slice::from_raw_parts(local, n) } };
    core.host.enter_netplay_mode();
    let r = match s.sess.tick(&mut HostSim(&mut core.host), masks, now_ms) {
        Tick::Advanced { .. } => 1,
        Tick::Stalled => 0,
        Tick::WaitingForState => 2,
        Tick::Failed => -1,
    };
    s.out.extend(s.sess.drain_out(now_ms));
    s.last_tick = r;
    r
}

#[no_mangle]
pub extern "C" fn pn_handle(s: *mut PNSession, from: i64, text: *const c_char, len: size_t, now_ms: u64) {
    if s.is_null() || text.is_null() {
        return;
    }
    let s = unsafe { &mut *s };
    let bytes = unsafe { std::slice::from_raw_parts(text as *const u8, len) };
    if let Ok(t) = std::str::from_utf8(bytes) {
        s.sess.handle(from.max(0) as u32, t, now_ms);
    }
}

/// Pops the next outgoing message into `buf` (NUL-terminated). Returns its length, 0 if none, or the
/// required capacity (> cap) if `buf` is too small (the message stays queued). `*to` = peer id or -1 for broadcast.
#[no_mangle]
pub extern "C" fn pn_next_out(s: *mut PNSession, now_ms: u64, to: *mut i64, buf: *mut c_char, cap: size_t) -> size_t {
    if s.is_null() || buf.is_null() {
        return 0;
    }
    let s = unsafe { &mut *s };
    if s.out.is_empty() {
        s.out.extend(s.sess.drain_out(now_ms));
    }
    let Some(front) = s.out.front() else { return 0 };
    let need = front.text.len() + 1;
    if need > cap {
        return need;
    }
    let o = s.out.pop_front().unwrap();
    unsafe {
        std::ptr::copy_nonoverlapping(o.text.as_ptr(), buf as *mut u8, o.text.len());
        *buf.add(o.text.len()) = 0;
        if !to.is_null() {
            *to = o.to.map(|t| t as i64).unwrap_or(-1);
        }
    }
    need - 1
}

fn event_json(e: &Event) -> serde_json::Value {
    use serde_json::json;
    match e {
        Event::Desync { frame, mine, theirs, seat } => json!({"type":"desync","frame":frame,"mine":format!("{mine:016x}"),"theirs":format!("{theirs:016x}"),"seat":seat}),
        Event::Resynced { frame } => json!({"type":"resynced","frame":frame}),
        Event::Error(e) => json!({"type":"error","message":e.to_string()}),
    }
}

/// Writes status JSON (NUL-terminated) and drains pending events. Returns the JSON length (or needed size if too small).
#[no_mangle]
pub extern "C" fn pn_status(s: *mut PNSession, buf: *mut c_char, cap: size_t) -> size_t {
    if s.is_null() {
        return 0;
    }
    let s = unsafe { &mut *s };
    let ev: Vec<_> = s.sess.take_events().iter().map(event_json).collect();
    let st = &s.sess.stats;
    let v = serde_json::json!({
        "frame": s.sess.frame(), "confirmed": s.sess.confirmed(), "synced": s.sess.is_synced(), "failed": s.sess.is_failed(),
        "host": s.sess.is_host(), "rtt_ms": s.sess.rtt_ms(), "suggested_delay": s.sess.suggested_delay(),
        "time_scale": s.sess.time_scale(), "advantage": s.sess.frame_advantage(), "last_tick": s.last_tick,
        "rollbacks": st.rollbacks, "resim_frames": st.resim_frames, "max_rollback": st.max_rollback, "stall_ticks": st.stall_ticks,
        "msgs_out": st.msgs_out, "bytes_out": st.bytes_out, "msgs_in": st.msgs_in, "desyncs": st.desyncs, "resyncs": st.resyncs,
        "events": ev,
    })
    .to_string();
    if !buf.is_null() && cap > v.len() {
        unsafe {
            std::ptr::copy_nonoverlapping(v.as_ptr(), buf as *mut u8, v.len());
            *buf.add(v.len()) = 0;
        }
    }
    v.len() + 1
}

/// Frame-period multiplier (>= 1.0) so a peer that runs ahead eases off. Cheap enough to call every frame.
#[no_mangle]
pub extern "C" fn pn_time_scale(s: *mut PNSession) -> f64 {
    if s.is_null() {
        return 1.0;
    }
    unsafe { &*s }.sess.time_scale()
}

/// `pn_check_core` for a particular game: also refuses a system the core is not cleared for (`system_id` is the
/// library's id, e.g. "gba"; NULL/empty = core only).
#[no_mangle]
pub extern "C" fn pn_check_content(core_id: *const c_char, system_id: *const c_char, cross_platform: c_int, buf: *mut c_char, cap: size_t) -> c_int {
    let get = |p: *const c_char| if p.is_null() { String::new() } else { unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned() };
    let (id, sys) = (get(core_id), get(system_id));
    match parlor_netplay::Allowlist::embedded().check_content(&id, &sys, cross_platform != 0) {
        Ok(_) => 0,
        Err(e) => {
            let m = e.to_string();
            if !buf.is_null() && cap > m.len() {
                unsafe {
                    std::ptr::copy_nonoverlapping(m.as_ptr(), buf as *mut u8, m.len());
                    *buf.add(m.len()) = 0;
                }
            }
            1
        }
    }
}

/// `pn_check_content` for a table of mixed devices: `platforms_csv` lists every player's platform ("macos-arm64,ios-arm64,ios-arm64").
/// Same device kind for everyone is the plain check; a mix needs the core's proven cross-platform parity (see `Allowlist::check_peers`).
#[no_mangle]
pub extern "C" fn pn_check_peers(core_id: *const c_char, system_id: *const c_char, platforms_csv: *const c_char, buf: *mut c_char, cap: size_t) -> c_int {
    let get = |p: *const c_char| if p.is_null() { String::new() } else { unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned() };
    let (id, sys, csv) = (get(core_id), get(system_id), get(platforms_csv));
    let plats: Vec<&str> = csv.split(',').map(str::trim).collect();
    match parlor_netplay::Allowlist::embedded().check_peers(&id, &sys, &plats) {
        Ok(_) => 0,
        Err(e) => {
            let m = e.to_string();
            if !buf.is_null() && cap > m.len() {
                unsafe {
                    std::ptr::copy_nonoverlapping(m.as_ptr(), buf as *mut u8, m.len());
                    *buf.add(m.len()) = 0;
                }
            }
            1
        }
    }
}

/// Seats the core offers for remote play (1..=4); 4 for a core the list does not know.
#[no_mangle]
pub extern "C" fn pn_core_max_players(core_id: *const c_char) -> c_int {
    let id = if core_id.is_null() { String::new() } else { unsafe { CStr::from_ptr(core_id) }.to_string_lossy().into_owned() };
    parlor_netplay::Allowlist::embedded().get(&id).map(|e| e.max_players as c_int).unwrap_or(4)
}

/// Checks a core against the netplay allow-list. Returns 0 if allowed, otherwise 1 and a user-facing
/// reason in `buf` (NUL-terminated). `cross_platform` = a browser or other-architecture peer is present.
#[no_mangle]
pub extern "C" fn pn_check_core(core_id: *const c_char, cross_platform: c_int, buf: *mut c_char, cap: size_t) -> c_int {
    let id = if core_id.is_null() { String::new() } else { unsafe { CStr::from_ptr(core_id) }.to_string_lossy().into_owned() };
    match parlor_netplay::Allowlist::embedded().check(&id, cross_platform != 0) {
        Ok(_) => 0,
        Err(e) => {
            let m = e.to_string();
            if !buf.is_null() && cap > m.len() {
                unsafe {
                    std::ptr::copy_nonoverlapping(m.as_ptr(), buf as *mut u8, m.len());
                    *buf.add(m.len()) = 0;
                }
            }
            1
        }
    }
}
