// SPDX-License-Identifier: AGPL-3.0-or-later
//! Browser guest for Parlor remote play: the Bumper Bash libretro core (C, compiled to wasm32) driven by
//! a tiny single-core libretro frontend, and the same `parlor-netplay` Session the apps use. JavaScript
//! owns the WebSocket, keyboard, canvas and audio; this module owns everything deterministic.
#![cfg(target_arch = "wasm32")]
use parlor_netplay::session::{Config, Event, Role, Session, Tick};
use parlor_netplay::{fnv1a64, Sim};
use std::cell::RefCell;
use wasm_bindgen::prelude::*;

#[no_mangle]
pub unsafe extern "C" fn strlen(s: *const std::ffi::c_char) -> usize {
    let mut n = 0;
    while *s.add(n) != 0 {
        n += 1;
    }
    n
}

#[repr(C)]
struct GameInfo {
    path: *const u8,
    data: *const u8,
    size: usize,
    meta: *const u8,
}
extern "C" {
    fn retro_set_environment(cb: extern "C" fn(u32, *mut u8) -> bool);
    fn retro_set_video_refresh(cb: extern "C" fn(*const u8, u32, u32, usize));
    fn retro_set_audio_sample(cb: extern "C" fn(i16, i16));
    fn retro_set_audio_sample_batch(cb: extern "C" fn(*const i16, usize) -> usize);
    fn retro_set_input_poll(cb: extern "C" fn());
    fn retro_set_input_state(cb: extern "C" fn(u32, u32, u32, u32) -> i16);
    fn retro_init();
    fn retro_load_game(g: *const GameInfo) -> bool;
    fn retro_run();
    fn retro_serialize_size() -> usize;
    fn retro_serialize(d: *mut u8, n: usize) -> bool;
    fn retro_unserialize(d: *const u8, n: usize) -> bool;
}

struct Io {
    masks: [u16; 4],
    rgba: Vec<u8>,
    w: u32,
    h: u32,
    audio: Vec<i16>,
    muted: bool,
}
thread_local! {
    static IO: RefCell<Io> = const { RefCell::new(Io { masks: [0; 4], rgba: Vec::new(), w: 0, h: 0, audio: Vec::new(), muted: false }) };
}

extern "C" fn env_cb(cmd: u32, _data: *mut u8) -> bool {
    matches!(cmd, 10 | 11 | 18) // pixel format (RGB565 only), input descriptors, no-game support
}
extern "C" fn video_cb(data: *const u8, w: u32, h: u32, pitch: usize) {
    if data.is_null() {
        return;
    }
    IO.with(|io| {
        let mut io = io.borrow_mut();
        io.w = w;
        io.h = h;
        io.rgba.resize((w * h * 4) as usize, 255);
        for y in 0..h as usize {
            for x in 0..w as usize {
                let p = unsafe { (data.add(y * pitch + x * 2) as *const u16).read_unaligned() };
                let (r, g, b) = (((p >> 11) & 31) as u8, ((p >> 5) & 63) as u8, (p & 31) as u8);
                let o = (y * w as usize + x) * 4;
                io.rgba[o] = (r << 3) | (r >> 2);
                io.rgba[o + 1] = (g << 2) | (g >> 4);
                io.rgba[o + 2] = (b << 3) | (b >> 2);
            }
        }
    });
}
extern "C" fn audio_cb(_l: i16, _r: i16) {}
extern "C" fn audio_batch_cb(data: *const i16, frames: usize) -> usize {
    IO.with(|io| {
        let mut io = io.borrow_mut();
        if !io.muted {
            let s = unsafe { std::slice::from_raw_parts(data, frames * 2) };
            io.audio.extend_from_slice(s);
            if io.audio.len() > 48_000 * 2 {
                let cut = io.audio.len() - 48_000 * 2;
                io.audio.drain(..cut);
            }
        }
    });
    frames
}
extern "C" fn poll_cb() {}
extern "C" fn input_cb(port: u32, device: u32, _idx: u32, id: u32) -> i16 {
    if device != 1 || port > 3 || id > 15 {
        return 0;
    }
    IO.with(|io| ((io.borrow().masks[port as usize] >> id) & 1) as i16)
}

/// The statically linked core as a netcode `Sim`.
pub struct WebSim;
impl WebSim {
    fn boot() -> WebSim {
        unsafe {
            retro_set_environment(env_cb);
            retro_set_video_refresh(video_cb);
            retro_set_audio_sample(audio_cb);
            retro_set_audio_sample_batch(audio_batch_cb);
            retro_set_input_poll(poll_cb);
            retro_set_input_state(input_cb);
            retro_init();
            let g = GameInfo { path: std::ptr::null(), data: std::ptr::null(), size: 0, meta: std::ptr::null() };
            assert!(retro_load_game(&g), "bumperbash refused to load");
        }
        WebSim
    }
}
impl Sim for WebSim {
    fn step(&mut self, inputs: &[u16], resim: bool) {
        IO.with(|io| {
            let mut io = io.borrow_mut();
            for (i, &m) in inputs.iter().enumerate().take(4) {
                io.masks[i] = m;
            }
            io.muted = resim;
        });
        unsafe { retro_run() };
        IO.with(|io| io.borrow_mut().muted = false);
    }
    fn save(&self, out: &mut Vec<u8>) -> bool {
        let n = unsafe { retro_serialize_size() };
        let at = out.len();
        out.resize(at + n, 0);
        unsafe { retro_serialize(out[at..].as_mut_ptr(), n) }
    }
    fn load(&mut self, d: &[u8]) -> bool {
        unsafe { retro_unserialize(d.as_ptr(), d.len()) }
    }
}

#[wasm_bindgen]
pub struct Guest {
    sess: Session,
    sim: WebSim,
}

#[wasm_bindgen]
impl Guest {
    /// config: {"slots":2,"local":[1],"host":0,"spectator":false,"delay":2,"maxpred":12,"join":false}
    #[wasm_bindgen(constructor)]
    pub fn new(config_json: &str) -> Result<Guest, JsError> {
        let v: serde_json::Value = serde_json::from_str(config_json).map_err(|e| JsError::new(&e.to_string()))?;
        let n = v["slots"].as_u64().unwrap_or(2) as u8;
        let local: Vec<u8> = v["local"].as_array().map(|a| a.iter().filter_map(|x| x.as_u64().map(|x| x as u8)).collect()).unwrap_or_default();
        let mut c = if v["spectator"].as_bool().unwrap_or(false) { Config::spectator(n) } else { Config::player(n, local) };
        c.host_slot = v["host"].as_u64().unwrap_or(0) as u8;
        if c.role == Role::Player {
            c.input_delay = v["delay"].as_u64().unwrap_or(2) as u8;
            c.max_prediction = v["maxpred"].as_u64().unwrap_or(12) as u8;
        }
        c.join_in_progress |= v["join"].as_bool().unwrap_or(false);
        let sess = Session::new(c).map_err(|e| JsError::new(&e.to_string()))?;
        Ok(Guest { sess, sim: WebSim::boot() })
    }

    /// One network frame. Returns 1 advanced, 0 stalled, 2 waiting for host state, -1 failed.
    pub fn tick(&mut self, masks: &[u16], now_ms: f64) -> i32 {
        match self.sess.tick(&mut self.sim, masks, now_ms as u64) {
            Tick::Advanced { .. } => 1,
            Tick::Stalled => 0,
            Tick::WaitingForState => 2,
            Tick::Failed => -1,
        }
    }
    pub fn handle(&mut self, from: u32, text: &str, now_ms: f64) {
        self.sess.handle(from, text, now_ms as u64);
    }
    /// JSON array of {"to": number|null, "text": string}.
    pub fn drain(&mut self, now_ms: f64) -> String {
        let v: Vec<serde_json::Value> = self.sess.drain_out(now_ms as u64).into_iter().map(|o| serde_json::json!({"to": o.to, "text": o.text})).collect();
        serde_json::Value::Array(v).to_string()
    }
    pub fn frame_rgba(&self) -> Vec<u8> { IO.with(|io| io.borrow().rgba.clone()) }
    pub fn frame_width(&self) -> u32 { IO.with(|io| io.borrow().w) }
    pub fn frame_height(&self) -> u32 { IO.with(|io| io.borrow().h) }
    /// Interleaved stereo i16 produced since the last call (44.1 kHz).
    pub fn take_audio(&mut self) -> Vec<i16> { IO.with(|io| std::mem::take(&mut io.borrow_mut().audio)) }
    pub fn time_scale(&self) -> f64 { self.sess.time_scale() }
    pub fn frame(&self) -> u32 { self.sess.frame() }
    /// JSON {frame: hex} of confirmed-frame state hashes (cross-peer comparison in e2e tests).
    pub fn hashes(&self) -> String {
        let m: std::collections::BTreeMap<String, String> = self.sess.hash_log().iter().map(|(f, h)| (f.to_string(), format!("{h:016x}"))).collect();
        serde_json::to_string(&m).unwrap()
    }
    pub fn status(&mut self) -> String {
        let ev: Vec<serde_json::Value> = self.sess.take_events().iter().map(|e| match e {
            Event::Desync { frame, .. } => serde_json::json!({"type":"desync","frame":frame}),
            Event::Resynced { frame } => serde_json::json!({"type":"resynced","frame":frame}),
            Event::Error(e) => serde_json::json!({"type":"error","message":e.to_string()}),
        }).collect();
        let st = &self.sess.stats;
        serde_json::json!({"frame":self.sess.frame(),"confirmed":self.sess.confirmed(),"synced":self.sess.is_synced(),"failed":self.sess.is_failed(),
            "rtt_ms":self.sess.rtt_ms(),"rollbacks":st.rollbacks,"stall_ticks":st.stall_ticks,"events":ev}).to_string()
    }
}

/// Golden-vector parity: run the core with the shared scripted inputs and hash the state every 60 frames.
/// Native and wasm must produce identical vectors (see golden/ and web/parity.mjs).
#[wasm_bindgen]
pub fn golden(frames: u32) -> String {
    let mut sim = WebSim::boot();
    let mut out = Vec::new();
    let mut buf = Vec::new();
    for f in 0..frames {
        let inp = parlor_netplay::golden_inputs(f, 4);
        sim.step(&inp, false);
        if f % 60 == 59 {
            buf.clear();
            sim.save(&mut buf);
            out.push(format!("{:016x}", fnv1a64(&buf)));
        }
    }
    serde_json::to_string(&out).unwrap()
}
