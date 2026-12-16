// SPDX-License-Identifier: AGPL-3.0-or-later
//! The one encode a remote seat shares between every guest: the core's BGRA picture to Constrained Baseline H.264 (Annex-B access
//! units, SPS and PPS in front of every keyframe, no B-frames: what `parlor-remote` packetises and a browser decodes), and the core's
//! audio to 20 ms Opus packets at 48 kHz stereo. Runs on its own thread, fed through a bounded queue by the emulation thread, so a slow
//! encode drops pictures instead of slowing the game.
//!
//! The H.264 encoder is the platform's own, never one built into Parlor: on Windows the Media Foundation H.264 encoder (`h264_mf.rs`,
//! the GPU's encoder when the machine has one, Microsoft's software encoder otherwise; both licensed with the OS); elsewhere Cisco's
//! prebuilt OpenH264 binary loaded at run time when it is present (`h264_oh.rs`). Without an encoder the seat's controller path still
//! works and the host is told why video is off.
use crate::audio::Resampler;
#[cfg(windows)]
use crate::h264_mf as backend;
#[cfg(not(windows))]
use crate::h264_oh as backend;
use std::sync::atomic::{AtomicBool, AtomicI64, Ordering};
use std::sync::Mutex;
use std::sync::mpsc::{Receiver, RecvTimeoutError};
use std::sync::Arc;
use std::time::{Duration, Instant};

pub enum Media {
    /// The core's picture, 4 bytes per pixel, blue first.
    Video { w: u32, h: u32, bgra: Vec<u8> },
    /// Interleaved 16-bit stereo at the core's own rate.
    Audio { rate: f64, pcm: Vec<i16> },
}

/// What the table's link tells the encoder (set by the host, read by the encode thread).
pub struct EncCtl {
    pub kbps: AtomicI64,
    pub height: AtomicI64,
    pub fps: AtomicI64,
    /// A guest joined or lost a frame: the next picture is a keyframe.
    pub key: AtomicBool,
    pub dropped: AtomicI64,
    pub seen: AtomicI64,
    /// Why there is no video (no H.264 encoder on this machine), for the host's notice; taken once by `SeatHost::poll`.
    pub error: Mutex<Option<String>>,
}

impl EncCtl {
    pub fn new(kbps: i64, height: i64, fps: i64) -> Arc<EncCtl> {
        Arc::new(EncCtl { kbps: kbps.into(), height: height.into(), fps: fps.into(), key: AtomicBool::new(true), dropped: 0.into(), seen: 0.into(), error: Mutex::new(None) })
    }
    pub fn take_error(&self) -> Option<String> {
        self.error.lock().ok().and_then(|mut e| e.take())
    }
}

/// An I420 picture the encoder reads in place.
pub struct I420 {
    pub w: usize,
    pub h: usize,
    pub y: Vec<u8>,
    pub u: Vec<u8>,
    pub v: Vec<u8>,
}

/// The size to encode: the source's own size when it is no taller than `max_h`, else scaled down to `max_h` keeping the aspect;
/// both sides even (H.264 4:2:0).
pub fn target_size(sw: u32, sh: u32, max_h: u32) -> (usize, usize) {
    let (sw, sh) = (sw.max(2), sh.max(2));
    let h = sh.min(max_h.max(2));
    let w = (sw as u64 * h as u64 / sh as u64) as u32;
    ((w & !1).max(2) as usize, (h & !1).max(2) as usize)
}

/// BGRA to I420 (BT.601, limited range) at `w` x `h`, nearest-neighbour when the size differs (the game's pixels stay crisp).
pub fn bgra_to_i420(bgra: &[u8], sw: usize, sh: usize, w: usize, h: usize) -> I420 {
    let mut out = I420 { w, h, y: vec![0; w * h], u: vec![0; w * h / 4], v: vec![0; w * h / 4] };
    let src = |x: usize, y: usize| -> (i32, i32, i32) {
        let sx = (x * sw / w).min(sw - 1);
        let sy = (y * sh / h).min(sh - 1);
        let o = (sy * sw + sx) * 4;
        (bgra[o + 2] as i32, bgra[o + 1] as i32, bgra[o] as i32)
    };
    for y in 0..h {
        for x in 0..w {
            let (r, g, b) = src(x, y);
            out.y[y * w + x] = (((66 * r + 129 * g + 25 * b + 128) >> 8) + 16).clamp(0, 255) as u8;
        }
    }
    for y in 0..h / 2 {
        for x in 0..w / 2 {
            let (r, g, b) = src(x * 2, y * 2);
            out.u[y * (w / 2) + x] = (((-38 * r - 74 * g + 112 * b + 128) >> 8) + 128).clamp(0, 255) as u8;
            out.v[y * (w / 2) + x] = (((112 * r - 94 * g - 18 * b + 128) >> 8) + 128).clamp(0, 255) as u8;
        }
    }
    out
}

/// Whether this machine can encode H.264 for a seat (a Windows PC always can; elsewhere Cisco's library must be installed).
pub fn video_available() -> bool {
    backend::available()
}

pub struct Video {
    enc: backend::Enc,
    w: usize,
    h: usize,
    kbps: i64,
    fps: i64,
}

impl Video {
    pub fn new(w: usize, h: usize, kbps: i64, fps: i64) -> Result<Video, String> {
        let enc = backend::Enc::new(w, h, kbps, fps)?;
        Ok(Video { enc, w, h, kbps, fps })
    }
    pub fn size(&self) -> (usize, usize) {
        (self.w, self.h)
    }
    pub fn settings(&self) -> (i64, i64) {
        (self.kbps, self.fps)
    }
    pub fn force_key(&mut self) {
        self.enc.force_keyframe();
    }
    /// One Annex-B access unit and whether it is a keyframe, or None when the encoder gave nothing for this picture.
    pub fn encode(&mut self, yuv: &I420) -> Option<(Vec<u8>, bool)> {
        self.enc.encode(yuv)
    }
}

/// The NAL units of an Annex-B stream (start codes removed).
pub fn annexb_nals(data: &[u8]) -> Vec<&[u8]> {
    let mut starts = Vec::new(); // (start of the NAL payload, start of its start code)
    let mut i = 0;
    while i + 3 <= data.len() {
        if data[i] == 0 && data[i + 1] == 0 && data[i + 2] == 1 {
            let sc = if i > 0 && data[i - 1] == 0 { i - 1 } else { i };
            starts.push((i + 3, sc));
            i += 3;
        } else {
            i += 1;
        }
    }
    let mut out = Vec::new();
    for (n, &(p, _)) in starts.iter().enumerate() {
        let end = starts.get(n + 1).map(|&(_, sc)| sc).unwrap_or(data.len());
        if p < end {
            out.push(&data[p..end]);
        }
    }
    out
}

/// NAL types of an Annex-B access unit, in order.
pub fn nal_types(au: &[u8]) -> Vec<u8> {
    annexb_nals(au).iter().map(|n| n[0] & 0x1f).collect()
}

/// A browser can start decoding only at a keyframe that carries its own SPS and PPS: when `au` has an IDR slice but no parameter sets,
/// puts `header` (Annex-B SPS and PPS) in front. Returns whether `au` is a keyframe.
pub fn with_parameter_sets(au: Vec<u8>, header: &[u8]) -> (Vec<u8>, bool) {
    let t = nal_types(&au);
    let idr = t.contains(&5);
    if idr && !(t.contains(&7) && t.contains(&8)) && !header.is_empty() {
        let mut v = Vec::with_capacity(header.len() + au.len());
        v.extend_from_slice(header);
        v.extend_from_slice(&au);
        return (v, true);
    }
    (au, idr)
}

/// I420 to NV12 (the layout Media Foundation encoders take): the Y plane, then U and V interleaved.
pub fn i420_to_nv12(p: &I420) -> Vec<u8> {
    let mut out = Vec::with_capacity(p.w * p.h * 3 / 2);
    out.extend_from_slice(&p.y);
    for (u, v) in p.u.iter().zip(p.v.iter()) {
        out.push(*u);
        out.push(*v);
    }
    out
}

pub struct Audio {
    enc: opus::Encoder,
    resampler: Option<(f64, Resampler)>,
    pending: Vec<f32>,
    scratch: Vec<f32>,
}

/// Opus packets are 20 ms: 960 frames of stereo at 48 kHz.
pub const OPUS_FRAME: usize = 960;

impl Audio {
    pub fn new(kbps: i32) -> Result<Audio, String> {
        let mut enc = opus::Encoder::new(48_000, opus::Channels::Stereo, opus::Application::LowDelay).map_err(|e| e.to_string())?;
        let _ = enc.set_bitrate(opus::Bitrate::Bits(kbps * 1000));
        Ok(Audio { enc, resampler: None, pending: Vec::new(), scratch: Vec::new() })
    }
    /// Feeds float stereo at 48 kHz; calls `out` with each finished 20 ms packet.
    pub fn push_48k(&mut self, pcm: &[f32], mut out: impl FnMut(&[u8])) {
        self.pending.extend_from_slice(pcm);
        let mut buf = [0u8; 1400];
        while self.pending.len() >= OPUS_FRAME * 2 {
            let chunk: Vec<f32> = self.pending.drain(..OPUS_FRAME * 2).collect();
            if let Ok(n) = self.enc.encode_float(&chunk, &mut buf) {
                if n > 0 {
                    out(&buf[..n]);
                }
            }
        }
    }
    /// Feeds the core's 16-bit stereo at `rate`.
    pub fn push(&mut self, rate: f64, pcm: &[i16], out: impl FnMut(&[u8])) {
        if self.resampler.as_ref().map(|(r, _)| (*r - rate).abs() > 0.5).unwrap_or(true) {
            self.resampler = Some((rate, Resampler::new(rate, 48_000.0, 2)));
        }
        self.scratch.clear();
        let mut s = std::mem::take(&mut self.scratch);
        if let Some((_, r)) = self.resampler.as_mut() {
            r.process(pcm, &mut s);
        }
        self.push_48k(&s, out);
        self.scratch = s;
    }
}

/// The encode thread: pictures and sound in, access units and packets out through `sink`.
pub trait Sink: Send + 'static {
    fn video(&self, annexb: &[u8], pts_us: u64);
    fn audio(&self, opus: &[u8], pts_us: u64);
}

/// How long a picture may sit still before it is sent again, and how soon a wanted keyframe is cut from the last picture. A game that
/// gives no new frame (a still screen, a paused game) used to leave the guest's page with nothing to show until a button was pressed.
pub const HEARTBEAT: Duration = Duration::from_millis(500);

/// True when the last picture should be encoded again now: a keyframe is wanted and nothing new is coming, or the picture has been
/// static for `HEARTBEAT`.
pub fn heartbeat_due(idle: Duration, key_wanted: bool, have_picture: bool) -> bool {
    have_picture && (key_wanted || idle >= HEARTBEAT)
}

pub fn run(rx: Receiver<Media>, sink: impl Sink, ctl: Arc<EncCtl>, stop: Arc<AtomicBool>) {
    let start = Instant::now();
    let mut video: Option<Video> = None;
    let mut audio = Audio::new(64).ok();
    let mut audio_pts: Option<u64> = None;
    let mut last_video = Instant::now() - Duration::from_secs(1);
    // No encoder on this machine: say so once, and look again every few seconds (the player may have just installed it).
    let mut retry_at = Instant::now();
    let mut told = false;
    let mut last_pic: Option<(u32, u32, Vec<u8>)> = None;
    let mut last_rebuild = Instant::now();
    while !stop.load(Ordering::Relaxed) {
        let mut replay = false;
        let m = match rx.recv_timeout(Duration::from_millis(100)) {
            Ok(m) => m,
            Err(RecvTimeoutError::Timeout) => {
                if !heartbeat_due(last_video.elapsed(), ctl.key.load(Ordering::Relaxed), last_pic.is_some()) {
                    continue;
                }
                let (w, h, bgra) = last_pic.take().unwrap();
                replay = true;
                Media::Video { w, h, bgra }
            }
            Err(RecvTimeoutError::Disconnected) => return,
        };
        match m {
            Media::Video { w, h, bgra } => {
                if !replay { ctl.seen.fetch_add(1, Ordering::Relaxed); }
                let (kbps, fps, max_h) = (ctl.kbps.load(Ordering::Relaxed), ctl.fps.load(Ordering::Relaxed).max(1), ctl.height.load(Ordering::Relaxed).max(2));
                // 30 fps from a 60 fps core: every other picture. The check leaves a little slack for jitter.
                if last_video.elapsed() < Duration::from_secs_f64(0.85 / fps as f64) {
                    continue;
                }
                last_video = Instant::now();
                if bgra.len() < (w * h * 4) as usize || w == 0 || h == 0 {
                    continue;
                }
                if video.is_none() && Instant::now() < retry_at {
                    continue;
                }
                let (tw, th) = target_size(w, h, max_h as u32);
                let rebuild = match &video {
                    None => true,
                    Some(v) => v.size() != (tw, th) || (crate::seat_policy::bitrate_rebuild(v.settings().0, kbps, last_rebuild.elapsed().as_secs_f64())) || v.settings().1 != fps,
                };
                if rebuild {
                    match Video::new(tw, th, kbps, fps) {
                        Ok(v) => {
                            video = Some(v);
                            last_rebuild = Instant::now();
                            ctl.key.store(true, Ordering::Relaxed);
                        }
                        Err(e) => {
                            // Not counted as drops: the link policy would take them for loss and shrink the picture for nothing.
                            if !told {
                                told = true;
                                eprintln!("parlor: remote seat video is off: {e}");
                                if let Ok(mut slot) = ctl.error.lock() {
                                    *slot = Some(format!("Video is off for guests: {e}"));
                                }
                            }
                            video = None;
                            retry_at = Instant::now() + Duration::from_secs(5);
                            continue;
                        }
                    }
                }
                let v = video.as_mut().unwrap();
                if ctl.key.swap(false, Ordering::Relaxed) {
                    v.force_key();
                }
                let yuv = bgra_to_i420(&bgra, w as usize, h as usize, tw, th);
                match v.encode(&yuv) {
                    Some((au, _)) => sink.video(&au, start.elapsed().as_micros() as u64),
                    None => {
                        ctl.dropped.fetch_add(1, Ordering::Relaxed);
                    }
                }
                last_pic = Some((w, h, bgra));
            }
            Media::Audio { rate, pcm } => {
                let Some(a) = audio.as_mut() else { continue };
                let base = *audio_pts.get_or_insert(start.elapsed().as_micros() as u64);
                let mut packets: Vec<Vec<u8>> = Vec::new();
                a.push(rate, &pcm, |p| packets.push(p.to_vec()));
                for (i, p) in packets.iter().enumerate() {
                    sink.audio(p, base + i as u64 * 20_000);
                }
                audio_pts = Some(base + packets.len() as u64 * 20_000);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn gradient(w: usize, h: usize, shift: usize) -> Vec<u8> {
        let mut v = vec![255u8; w * h * 4];
        for y in 0..h {
            for x in 0..w {
                let o = (y * w + x) * 4;
                v[o] = ((x + shift) & 255) as u8;
                v[o + 1] = (y & 255) as u8;
                v[o + 2] = 128;
            }
        }
        v
    }

    #[test]
    fn a_static_picture_is_sent_again_and_a_wanted_keyframe_is_not_left_waiting() {
        let ms = Duration::from_millis;
        // The old loop waited for the next picture whatever happened: with a still screen the guest saw nothing, and a keyframe it asked
        // for after a lost packet waited for the game to move.
        assert!(!heartbeat_due(ms(100), false, true), "a picture that just went out is not repeated");
        assert!(heartbeat_due(ms(500), false, true), "static for half a second: send it again");
        assert!(heartbeat_due(ms(30), true, true), "a wanted keyframe is cut from the last picture at once");
        assert!(!heartbeat_due(ms(900), true, false), "nothing to repeat before the first picture");
    }

    #[test]
    fn target_sizes_never_upscale_and_stay_even() {
        assert_eq!(target_size(256, 240, 720), (256, 240));
        assert_eq!(target_size(1280, 960, 720), (960, 720));
        assert_eq!(target_size(1920, 1080, 480), (852, 480));
        assert_eq!(target_size(641, 479, 240), (320, 240));
        assert_eq!(target_size(641, 239, 240), (640, 238));
        assert_eq!(target_size(1, 1, 720), (2, 2));
    }

    #[test]
    fn colours_convert_to_limited_range_bt601() {
        let px = |b: u8, g: u8, r: u8| bgra_to_i420(&[b, g, r, 255, b, g, r, 255, b, g, r, 255, b, g, r, 255], 2, 2, 2, 2);
        let black = px(0, 0, 0);
        assert_eq!((black.y[0], black.u[0], black.v[0]), (16, 128, 128));
        let white = px(255, 255, 255);
        assert_eq!((white.y[0], white.u[0], white.v[0]), (235, 128, 128));
        let red = px(0, 0, 255);
        assert!(red.v[0] > 200 && red.u[0] < 120);
    }

    /// The Apple test of the same name, for this encoder: Annex-B, the first unit a keyframe that starts with (or carries) an SPS and
    /// a PPS, Baseline profile, no B-frames, a keyframe on request, and every unit decodable by the platform's own decoder.
    #[test]
    fn the_encoder_makes_annexb_with_sps_pps_and_an_idr_and_it_decodes() {
        if !video_available() {
            eprintln!("no H.264 encoder here: {}", backend::unavailable_message());
            return;
        }
        let (w, h) = (320usize, 240usize);
        let mut v = Video::new(w, h, 1500, 30).unwrap();
        let mut aus: Vec<Vec<u8>> = Vec::new();
        let mut keys = 0;
        for i in 0..30 {
            let yuv = bgra_to_i420(&gradient(w, h, i * 3), w, h, w, h);
            if let Some((au, key)) = v.encode(&yuv) {
                assert!(au.starts_with(&[0, 0, 0, 1]) || au.starts_with(&[0, 0, 1]), "Annex-B start code");
                let t = nal_types(&au);
                if aus.is_empty() {
                    assert!(key, "the first unit is a keyframe");
                    assert!(t.contains(&7) && t.contains(&8) && t.contains(&5), "SPS, PPS and an IDR slice in the first unit: {t:?}");
                    let sps = annexb_nals(&au).into_iter().find(|n| n[0] & 0x1f == 7).unwrap();
                    assert_eq!(sps[1], 66, "Baseline profile (profile_idc 66)");
                }
                if key {
                    keys += 1;
                }
                aus.push(au);
            }
        }
        assert!(aus.len() >= 25, "{} units from 30 pictures", aus.len());
        assert_eq!(keys, 1, "only the first picture is a keyframe");
        v.force_key();
        let mut forced = false;
        for i in 0..5 {
            if let Some((au, key)) = v.encode(&bgra_to_i420(&gradient(w, h, 99 + i), w, h, w, h)) {
                if key {
                    assert!(nal_types(&au).contains(&7), "a requested keyframe carries its parameter sets");
                    forced = true;
                    aus.push(au);
                    break;
                }
                aus.push(au);
            }
        }
        assert!(forced, "a requested keyframe comes out as one");
        let decoded = backend::decode_all(&aus);
        assert!(decoded.len() >= 25, "decoded {} of {}", decoded.len(), aus.len());
        assert!(decoded.iter().all(|&d| d == (w, h)), "{decoded:?}");
    }

    #[test]
    fn annexb_helpers_find_nals_and_add_missing_parameter_sets() {
        let idr = vec![0, 0, 0, 1, 0x65, 1, 2, 3];
        let hdr = vec![0, 0, 0, 1, 0x67, 66, 0, 30, 0, 0, 0, 1, 0x68, 0xce];
        assert_eq!(nal_types(&idr), vec![5]);
        let (au, key) = with_parameter_sets(idr.clone(), &hdr);
        assert!(key);
        assert_eq!(nal_types(&au), vec![7, 8, 5]);
        let (same, key) = with_parameter_sets(au.clone(), &hdr);
        assert!(key && same == au, "units that already carry the sets are left alone");
        let p = vec![0, 0, 1, 0x41, 9, 9];
        assert_eq!(with_parameter_sets(p.clone(), &hdr), (p, false));
        let nv = i420_to_nv12(&I420 { w: 2, h: 2, y: vec![1, 2, 3, 4], u: vec![10], v: vec![20] });
        assert_eq!(nv, vec![1, 2, 3, 4, 10, 20]);
    }

    /// Apple: testOpusEncoderProducesTwentyMillisecondPackets (0.5 s of tone gives 25 packets, each a plausible size).
    #[test]
    fn opus_makes_twenty_millisecond_packets() {
        let mut a = Audio::new(96).unwrap();
        let tone: Vec<f32> = (0..24_000).flat_map(|i| { let v = (i as f32 * 0.12).sin() * 0.3; [v, v] }).collect();
        let mut sizes = Vec::new();
        a.push_48k(&tone, |p| sizes.push(p.len()));
        assert_eq!(sizes.len(), 25);
        assert!(sizes.iter().all(|&n| n > 8 && n < 1300), "{sizes:?}");
    }

    #[test]
    fn core_rate_audio_is_resampled_to_48k_packets() {
        let mut a = Audio::new(64).unwrap();
        let mut n = 0;
        // One second at the Game Boy's 32768 Hz.
        let pcm: Vec<i16> = (0..32_768).flat_map(|i| { let v = ((i as f32 * 0.05).sin() * 8000.0) as i16; [v, v] }).collect();
        a.push(32_768.0, &pcm, |_| n += 1);
        assert!((45..=50).contains(&n), "{n} packets for one second");
    }
}
