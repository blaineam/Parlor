// SPDX-License-Identifier: AGPL-3.0-or-later
//! Audio out. The core makes 16-bit stereo at its own rate; the device wants f32 at its rate.
//! `Resampler` (linear, stateful) feeds a ring that the cpal callback drains. The emulation thread
//! paces itself on the ring fill, so the audio clock is the master clock.
use std::collections::VecDeque;
use std::sync::{Arc, Mutex};

pub type Ring = Arc<Mutex<VecDeque<f32>>>;

/// Linear resampler from interleaved i16 stereo to interleaved f32 with `channels` channels.
pub struct Resampler {
    step: f64, // source frames consumed per output frame
    pos: f64,
    last: [f32; 2],
    channels: usize,
}

impl Resampler {
    pub fn new(src_rate: f64, dst_rate: f64, channels: usize) -> Resampler {
        Resampler {
            step: src_rate / dst_rate,
            pos: 0.0,
            last: [0.0; 2],
            channels: channels.max(1),
        }
    }
    pub fn process(&mut self, input: &[i16], out: &mut Vec<f32>) {
        let n = input.len() / 2;
        let at = |i: usize, c: usize| input[i * 2 + c] as f32 / 32768.0;
        // `pos` is relative to the start of this block; the previous block's last frame sits at -1.
        while self.pos < n as f64 {
            let i = self.pos.floor() as isize;
            let frac = (self.pos - i as f64) as f32;
            for c in 0..2 {
                let a = if i < 0 {
                    self.last[c]
                } else {
                    at(i as usize, c)
                };
                let b = if i + 1 < n as isize {
                    at((i + 1) as usize, c)
                } else {
                    a
                };
                let v = a + (b - a) * frac;
                if c < self.channels {
                    out.push(v);
                }
            }
            for _ in 2..self.channels {
                out.push(0.0);
            }
            self.pos += self.step;
        }
        self.pos -= n as f64;
        if n > 0 {
            self.last = [at(n - 1, 0), at(n - 1, 1)];
        }
    }
}

pub struct Output {
    pub ring: Ring,
    pub rate: f64,
    pub channels: usize,
    _stream: Option<cpal::Stream>,
    pub status: String,
}

impl Output {
    /// Open the default output device; with none (CI runners, headless boxes) the ring still works and nothing plays.
    pub fn open() -> Output {
        use cpal::traits::{DeviceTrait, HostTrait, StreamTrait};
        let ring: Ring = Arc::new(Mutex::new(VecDeque::new()));
        let none = |why: String, ring: Ring| Output {
            ring,
            rate: 48_000.0,
            channels: 2,
            _stream: None,
            status: why,
        };
        let Some(dev) = cpal::default_host().default_output_device() else {
            return none("no audio output device".into(), ring);
        };
        let cfg = match dev.default_output_config() {
            Ok(c) => c,
            Err(e) => return none(format!("audio config: {e}"), ring),
        };
        let (rate, channels) = (cfg.sample_rate() as f64, cfg.channels() as usize);
        let r2 = ring.clone();
        let err = |e| eprintln!("audio stream error: {e}");
        let stream = match cfg.sample_format() {
            cpal::SampleFormat::F32 => dev.build_output_stream(
                cfg.into(),
                move |d: &mut [f32], _| fill(&r2, d, |v| v),
                err,
                None,
            ),
            cpal::SampleFormat::I16 => dev.build_output_stream(
                cfg.into(),
                move |d: &mut [i16], _| fill(&r2, d, |v| (v.clamp(-1.0, 1.0) * 32767.0) as i16),
                err,
                None,
            ),
            f => return none(format!("unsupported sample format {f:?}"), ring),
        };
        match stream
            .map_err(|e| e.to_string())
            .and_then(|s| s.play().map(|_| s).map_err(|e| e.to_string()))
        {
            Ok(s) => Output {
                ring,
                rate,
                channels,
                _stream: Some(s),
                status: format!(
                    "{} Hz, {} ch, {}",
                    rate,
                    channels,
                    dev.description().map(|d| d.name().to_string()).unwrap_or_default()
                ),
            },
            Err(e) => none(format!("audio stream: {e}"), ring),
        }
    }
    pub fn live(&self) -> bool {
        self._stream.is_some()
    }
}

fn fill<T: Copy + Default>(ring: &Ring, out: &mut [T], conv: impl Fn(f32) -> T) {
    let mut g = ring.lock().unwrap_or_else(|e| e.into_inner());
    for o in out.iter_mut() {
        *o = conv(g.pop_front().unwrap_or(0.0));
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn rate_ratio_holds_across_blocks() {
        // 32040 Hz -> 48000 Hz over one second in uneven blocks: output count within a frame of 48000.
        let mut r = Resampler::new(32_040.0, 48_000.0, 2);
        let mut out = Vec::new();
        let mut left = 32_040usize;
        let mut blk = 533;
        while left > 0 {
            let n = blk.min(left);
            r.process(&vec![1000i16; n * 2], &mut out);
            left -= n;
            blk = 400 + (blk * 7) % 300;
        }
        let frames = out.len() / 2;
        assert!((47_990..=48_010).contains(&frames), "{frames}");
    }
    #[test]
    fn dc_stays_dc_and_extra_channels_are_silent() {
        let mut r = Resampler::new(44_100.0, 48_000.0, 6);
        let mut out = Vec::new();
        r.process(&[16384i16; 2000], &mut out);
        r.process(&[16384i16; 2000], &mut out);
        assert!(out.chunks(6).skip(1).all(|f| (f[0] - 0.5).abs() < 1e-3
            && (f[1] - 0.5).abs() < 1e-3
            && f[2..].iter().all(|v| *v == 0.0)));
    }
}
