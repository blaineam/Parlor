// SPDX-License-Identifier: AGPL-3.0-or-later
//! The one encode a remote seat shares between every guest: the core's BGRA picture to Constrained Baseline H.264 (Annex-B access
//! units, SPS and PPS in front of every keyframe, no B-frames: what `parlor-remote` packetises and a browser decodes), and the core's
//! audio to 20 ms Opus packets at 48 kHz stereo. Runs on its own thread, fed through a bounded queue by the emulation thread, so a slow
//! encode drops pictures instead of slowing the game.
use crate::audio::Resampler;
use openh264::encoder::{BitRate, Complexity, Encoder, EncoderConfig, FrameRate, FrameType, IntraFramePeriod, Profile, RateControlMode, UsageType};
use openh264::formats::YUVSource;
use std::sync::atomic::{AtomicBool, AtomicI64, Ordering};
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
}

impl EncCtl {
    pub fn new(kbps: i64, height: i64, fps: i64) -> Arc<EncCtl> {
        Arc::new(EncCtl { kbps: kbps.into(), height: height.into(), fps: fps.into(), key: AtomicBool::new(true), dropped: 0.into(), seen: 0.into() })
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

impl YUVSource for I420 {
    fn dimensions(&self) -> (usize, usize) {
        (self.w, self.h)
    }
    fn strides(&self) -> (usize, usize, usize) {
        (self.w, self.w / 2, self.w / 2)
    }
    fn y(&self) -> &[u8] {
        &self.y
    }
    fn u(&self) -> &[u8] {
        &self.u
    }
    fn v(&self) -> &[u8] {
        &self.v
    }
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

pub struct Video {
    enc: Encoder,
    w: usize,
    h: usize,
    kbps: i64,
    fps: i64,
}

impl Video {
    pub fn new(w: usize, h: usize, kbps: i64, fps: i64) -> Result<Video, String> {
        // Constrained Baseline, real-time, bitrate rate control, a keyframe only on request or every 10 s: the settings the Apple
        // pipeline uses (low latency, no B-frames), on the software encoder every PC has.
        let cfg = EncoderConfig::new()
            .bitrate(BitRate::from_bps((kbps.max(100) * 1000) as u32))
            .max_frame_rate(FrameRate::from_hz(fps.max(1) as f32))
            .usage_type(UsageType::ScreenContentRealTime)
            .rate_control_mode(RateControlMode::Bitrate)
            .profile(Profile::Baseline)
            .complexity(Complexity::Low)
            .skip_frames(false)
            .intra_frame_period(IntraFramePeriod::from_num_frames((fps.max(1) * 10) as u32));
        let enc = Encoder::with_api_config(openh264::OpenH264API::from_source(), cfg).map_err(|e| e.to_string())?;
        Ok(Video { enc, w, h, kbps, fps })
    }
    pub fn size(&self) -> (usize, usize) {
        (self.w, self.h)
    }
    pub fn settings(&self) -> (i64, i64) {
        (self.kbps, self.fps)
    }
    pub fn force_key(&mut self) {
        self.enc.force_intra_frame();
    }
    /// One Annex-B access unit, or None when the encoder skipped the picture.
    pub fn encode(&mut self, yuv: &I420) -> Option<(Vec<u8>, bool)> {
        let bs = self.enc.encode(yuv).ok()?;
        match bs.frame_type() {
            FrameType::Skip | FrameType::Invalid => None,
            t => Some((bs.to_vec(), matches!(t, FrameType::IDR | FrameType::I))),
        }
    }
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

pub fn run(rx: Receiver<Media>, sink: impl Sink, ctl: Arc<EncCtl>, stop: Arc<AtomicBool>) {
    let start = Instant::now();
    let mut video: Option<Video> = None;
    let mut audio = Audio::new(64).ok();
    let mut audio_pts: Option<u64> = None;
    let mut last_video = Instant::now() - Duration::from_secs(1);
    while !stop.load(Ordering::Relaxed) {
        let m = match rx.recv_timeout(Duration::from_millis(100)) {
            Ok(m) => m,
            Err(RecvTimeoutError::Timeout) => continue,
            Err(RecvTimeoutError::Disconnected) => return,
        };
        match m {
            Media::Video { w, h, bgra } => {
                ctl.seen.fetch_add(1, Ordering::Relaxed);
                let (kbps, fps, max_h) = (ctl.kbps.load(Ordering::Relaxed), ctl.fps.load(Ordering::Relaxed).max(1), ctl.height.load(Ordering::Relaxed).max(2));
                // 30 fps from a 60 fps core: every other picture. The check leaves a little slack for jitter.
                if last_video.elapsed() < Duration::from_secs_f64(0.85 / fps as f64) {
                    continue;
                }
                last_video = Instant::now();
                if bgra.len() < (w * h * 4) as usize || w == 0 || h == 0 {
                    continue;
                }
                let (tw, th) = target_size(w, h, max_h as u32);
                let rebuild = match &video {
                    None => true,
                    Some(v) => v.size() != (tw, th) || (v.settings().0 - kbps).abs() * 100 > v.settings().0 * 15 || v.settings().1 != fps,
                };
                if rebuild {
                    match Video::new(tw, th, kbps, fps) {
                        Ok(v) => {
                            video = Some(v);
                            ctl.key.store(true, Ordering::Relaxed);
                        }
                        Err(_) => {
                            ctl.dropped.fetch_add(1, Ordering::Relaxed);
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
    use openh264::decoder::Decoder;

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

    /// The Apple test of the same name, for this encoder: Annex-B, the first unit a keyframe that starts with an SPS NAL.
    #[test]
    fn the_encoder_makes_annexb_that_starts_with_an_sps_and_decodes() {
        let (w, h) = (320usize, 240usize);
        let mut v = Video::new(w, h, 1500, 60).unwrap();
        let mut dec = Decoder::new().unwrap();
        let mut keys = 0;
        let mut decoded = 0;
        for i in 0..30 {
            let yuv = bgra_to_i420(&gradient(w, h, i * 3), w, h, w, h);
            let (au, key) = v.encode(&yuv).expect("a picture");
            assert_eq!(&au[..4], &[0, 0, 0, 1], "Annex-B start code");
            if i == 0 {
                assert!(key);
                assert_eq!(au[4] & 0x1f, 7, "the first unit starts with an SPS NAL");
                assert!(au.windows(5).any(|x| x[..4] == [0, 0, 0, 1] && x[4] & 0x1f == 8), "and carries the PPS");
            }
            if key {
                keys += 1;
            }
            if let Ok(Some(d)) = dec.decode(&au) {
                assert_eq!(d.dimensions(), (w, h));
                decoded += 1;
            }
        }
        assert_eq!(keys, 1, "only the first picture is a keyframe");
        assert!(decoded >= 25, "decoded {decoded} of 30");
        v.force_key();
        let (_, key) = v.encode(&bgra_to_i420(&gradient(w, h, 99), w, h, w, h)).unwrap();
        assert!(key, "a requested keyframe comes out as one");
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
