// SPDX-License-Identifier: AGPL-3.0-or-later
//! C ABI (JSON in/out) for Swift (via parlor-host's static library), Kotlin/JNI and desktop hosts.
//! Every function is panic-safe. Strings returned must be freed with `pm_free_string`, byte buffers with `pm_free_bytes`.
use crate::mirror::{Config, Mirror, Outcome, Put, WriteOp};
use crate::storage::FsStorage;
use crate::types::{Op, Policy};
use serde::Deserialize;
use std::cell::RefCell;
use std::ffi::{c_char, CStr, CString};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::sync::{Arc, Mutex};

pub struct Handle { m: Mutex<Mirror> }
/// C name for `Handle` (see parlor_host.h `PMHandle`).
pub type PMHandle = Handle;

thread_local! { static LAST_ERR: RefCell<CString> = RefCell::new(CString::default()); }
fn set_err(e: impl ToString) { LAST_ERR.with(|l| *l.borrow_mut() = CString::new(e.to_string().replace('\0', " ")).unwrap_or_default()); }

unsafe fn s<'a>(p: *const c_char) -> Option<&'a str> { if p.is_null() { None } else { CStr::from_ptr(p).to_str().ok() } }
fn out(v: impl AsRef<str>) -> *mut c_char { CString::new(v.as_ref().replace('\0', " ")).unwrap().into_raw() }

fn guard<T>(null: T, f: impl FnOnce() -> Result<T, String>) -> T {
    match catch_unwind(AssertUnwindSafe(f)) { Ok(Ok(v)) => v, Ok(Err(e)) => { set_err(e); null } Err(_) => { set_err("internal panic"); null } }
}

#[derive(Deserialize)]
struct OpenCfg {
    device_id: String, device_name: String, platform: String,
    #[serde(default)] passphrase: Option<String>,
    #[serde(default)] policy: Option<Policy>,
    #[serde(default = "yes")] create: bool,
    /// Test/dev only: tiny Argon2 cost.
    #[serde(default)] fast_kdf: bool,
}
fn yes() -> bool { true }

#[no_mangle] pub extern "C" fn pm_last_error() -> *mut c_char { LAST_ERR.with(|l| out(l.borrow().to_string_lossy())) }
#[no_mangle] pub unsafe extern "C" fn pm_free_string(p: *mut c_char) { if !p.is_null() { drop(CString::from_raw(p)) } }
#[no_mangle] pub unsafe extern "C" fn pm_free_bytes(p: *mut u8, len: usize) { if !p.is_null() { drop(Vec::from_raw_parts(p, len, len)) } }

/// Opens (creating, if allowed) the mirror at `root`. `cfg_json` = {device_id, device_name, platform, passphrase?, policy?, create?}. Null on error.
#[no_mangle] pub unsafe extern "C" fn pm_open(root: *const c_char, cfg_json: *const c_char) -> *mut Handle {
    guard(std::ptr::null_mut(), || {
        let root = s(root).ok_or("root")?; let cfg: OpenCfg = serde_json::from_str(s(cfg_json).ok_or("cfg")?).map_err(|e| e.to_string())?;
        let mut c = Config::new(&cfg.device_id, &cfg.device_name, &cfg.platform);
        c.passphrase = cfg.passphrase.filter(|p| !p.is_empty()); c.create_if_missing = cfg.create;
        if let Some(p) = cfg.policy { c.policy = p }
        if cfg.fast_kdf { c.kdf = crate::crypto::KdfParams::insecure_fast() }
        let m = Mirror::open(Arc::new(FsStorage::new(root)), c).map_err(|e| e.to_string())?;
        Ok(Box::into_raw(Box::new(Handle { m: Mutex::new(m) })))
    })
}
#[no_mangle] pub unsafe extern "C" fn pm_close(h: *mut Handle) { if !h.is_null() { drop(Box::from_raw(h)) } }

fn with<T>(h: *mut Handle, null: T, f: impl FnOnce(&mut Mirror) -> Result<T, String>) -> T {
    guard(null, || { let h = unsafe { h.as_ref() }.ok_or("null handle")?; let mut m = h.m.lock().map_err(|_| "poisoned")?; f(&mut m) })
}

fn rec_json(r: &crate::types::Record) -> serde_json::Value { serde_json::to_value(r).unwrap() }

/// Rescans the folder. Returns {segments_read,new_records,truncated[],not_materialized[],no_key[],conflicted_copies[],manifests}.
#[no_mangle] pub unsafe extern "C" fn pm_refresh(h: *mut Handle) -> *mut c_char {
    with(h, std::ptr::null_mut(), |m| { let r = m.refresh().map_err(|e| e.to_string())?;
        Ok(out(serde_json::json!({"segments_read":r.segments_read,"new_records":r.new_records,"truncated":r.truncated,"not_materialized":r.not_materialized,"no_key":r.no_key,"conflicted_copies":r.conflicted_copies,"manifests":r.manifests}).to_string())) })
}
/// All heads (puts and tombstones) as a JSON array of records. Call `pm_refresh` first.
#[no_mangle] pub unsafe extern "C" fn pm_heads(h: *mut Handle) -> *mut c_char {
    with(h, std::ptr::null_mut(), |m| Ok(out(serde_json::Value::Array(m.heads().into_iter().map(rec_json).collect()).to_string())))
}
/// `meta_json` = {item, modified_ms, core_tag?, game_title?, system_id?, play_seconds?, thumb_b64?, origin?, expect_head?: string|null (omit = any)}.
/// Returns {"outcome":"written"|"unchanged"|"skipped","record":{...}|null,"reason":"..."}; conflict -> null + last error "head changed".
#[no_mangle] pub unsafe extern "C" fn pm_put(h: *mut Handle, meta_json: *const c_char, data: *const u8, len: usize) -> *mut c_char {
    with(h, std::ptr::null_mut(), |m| {
        #[derive(Deserialize)] struct P { item: String, modified_ms: i64, #[serde(default)] core_tag: String, #[serde(default)] game_title: String, #[serde(default)] system_id: String,
            #[serde(default)] play_seconds: f64, #[serde(default)] thumb_b64: Option<String>, #[serde(default)] origin: Option<String>,
            #[serde(default, deserialize_with = "opt_opt")] expect_head: Option<Option<String>> }
        let p: P = serde_json::from_str(unsafe { s(meta_json) }.ok_or("meta")?).map_err(|e| e.to_string())?;
        let bytes = if data.is_null() { vec![] } else { unsafe { std::slice::from_raw_parts(data, len) }.to_vec() };
        let mut put = Put::new(&p.item, bytes, p.modified_ms);
        put.core_tag = p.core_tag; put.game_title = p.game_title; put.system_id = p.system_id; put.play_seconds = p.play_seconds; put.origin = p.origin; put.expect_head = p.expect_head;
        if let Some(t) = p.thumb_b64 { use base64::Engine; put.thumb = base64::engine::general_purpose::STANDARD.decode(t).ok(); }
        let o = m.publish(vec![WriteOp::Put(put)]).map_err(|e| e.to_string())?.remove(0);
        Ok(out(outcome_json(o).to_string()))
    })
}
fn opt_opt<'de, D: serde::Deserializer<'de>>(d: D) -> Result<Option<Option<String>>, D::Error> { Ok(Some(Option::<String>::deserialize(d)?)) }
fn outcome_json(o: Outcome) -> serde_json::Value {
    match o { Outcome::Written(r) => serde_json::json!({"outcome":"written","record":rec_json(&r)}), Outcome::Unchanged(r) => serde_json::json!({"outcome":"unchanged","record":rec_json(&r)}), Outcome::Skipped(w) => serde_json::json!({"outcome":"skipped","reason":w}) }
}
#[no_mangle] pub unsafe extern "C" fn pm_delete(h: *mut Handle, item: *const c_char) -> *mut c_char {
    with(h, std::ptr::null_mut(), |m| { let it = unsafe { s(item) }.ok_or("item")?.to_string();
        Ok(out(outcome_json(m.publish(vec![WriteOp::Delete { item: it, expect_head: None }]).map_err(|e| e.to_string())?.remove(0)).to_string())) })
}
/// Reads the verified bytes of a head item. Returns 0 on success (caller frees with `pm_free_bytes`), nonzero on error (see `pm_last_error`; 2 = not downloaded yet).
#[no_mangle] pub unsafe extern "C" fn pm_read(h: *mut Handle, item: *const c_char, out_ptr: *mut *mut u8, out_len: *mut usize) -> i32 {
    let mut code = 1;
    let r = with(h, None, |m| { let it = unsafe { s(item) }.ok_or("item")?;
        let rec = m.head(it).ok_or("no such item")?.clone();
        match m.read_blob(&rec) { Ok(b) => Ok(Some(b)), Err(crate::MirrorError::NotMaterialized(p)) => { code = 2; Err(format!("not downloaded yet: {p}")) } Err(e) => Err(e.to_string()) } });
    match r { Some(mut b) => { b.shrink_to_fit(); unsafe { *out_len = b.len(); *out_ptr = b.as_mut_ptr(); } std::mem::forget(b); 0 } None => code }
}
#[no_mangle] pub unsafe extern "C" fn pm_part_has(h: *mut Handle, name: *const c_char) -> i32 { with(h, 0, |m| Ok(m.has_part(unsafe { s(name) }.ok_or("name")?) as i32)) }
#[no_mangle] pub unsafe extern "C" fn pm_part_put(h: *mut Handle, name: *const c_char, data: *const u8, len: usize) -> i32 {
    with(h, 1, |m| { m.put_part(unsafe { s(name) }.ok_or("name")?, unsafe { std::slice::from_raw_parts(data, len) }).map_err(|e| e.to_string())?; Ok(0) })
}
#[no_mangle] pub unsafe extern "C" fn pm_part_get(h: *mut Handle, name: *const c_char, out_ptr: *mut *mut u8, out_len: *mut usize) -> i32 {
    let r = with(h, None, |m| m.get_part(unsafe { s(name) }.ok_or("name")?).map(Some).map_err(|e| e.to_string()));
    match r { Some(mut b) => { b.shrink_to_fit(); unsafe { *out_len = b.len(); *out_ptr = b.as_mut_ptr(); } std::mem::forget(b); 0 } None => 1 }
}
#[no_mangle] pub unsafe extern "C" fn pm_compact(h: *mut Handle) -> i32 { with(h, -1, |m| m.compact().map(|n| n as i32).map_err(|e| e.to_string())) }
#[no_mangle] pub unsafe extern "C" fn pm_gc(h: *mut Handle, grace_ms: i64) -> i32 { with(h, -1, |m| m.gc_blobs(grace_ms).map(|n| n as i32).map_err(|e| e.to_string())) }
#[no_mangle] pub unsafe extern "C" fn pm_verify(h: *mut Handle) -> *mut c_char {
    with(h, std::ptr::null_mut(), |m| { let v = m.verify().map_err(|e| e.to_string())?;
        Ok(out(serde_json::json!({"healthy":v.healthy(),"manifests":v.manifests,"segments_ok":v.segments_ok,"segments_bad":v.segments_bad,"not_materialized":v.not_materialized,"conflicted_copies":v.conflicted_copies,
            "records":v.records,"items":v.items,"tombstones":v.tombstones,"missing_blobs":v.missing_blobs,"corrupt_blobs":v.corrupt_blobs,"orphan_blobs":v.orphan_blobs,
            "devices":v.devices.iter().map(|(k,d)|(k.clone(),serde_json::json!({"name":d.name,"platform":d.platform,"records":d.records,"last_written_ms":d.last_written_ms}))).collect::<serde_json::Map<_,_>>()}).to_string())) })
}
#[allow(dead_code)] fn _unused(_: Op) {}
