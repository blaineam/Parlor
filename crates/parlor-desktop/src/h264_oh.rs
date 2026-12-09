// SPDX-License-Identifier: AGPL-3.0-or-later
//! H.264 for remote seats on Linux (and any non-Windows build): Cisco's prebuilt OpenH264 binary, loaded at run time, only when it is
//! present. Parlor never builds OpenH264 from source and never ships a copy: Cisco's patent grant covers the binary Cisco distributes
//! and nothing else, so the library has to be Cisco's own file. `OpenH264API::from_blob_path` enforces that: it hashes the file and
//! refuses anything that is not a known Cisco release (a distro's source build, a different version, a renamed file), so a wrong
//! library can never be loaded by accident. Without it, video seats are unavailable (the host is told why, once) and the controller
//! path of a seat keeps working. docs/DESKTOP.md, "H.264 and its licence".
use crate::encode::I420;
use openh264::encoder::{BitRate, Complexity, Encoder, EncoderConfig, FrameRate, FrameType, IntraFramePeriod, Profile, RateControlMode, UsageType};
use openh264::formats::YUVSource;
use openh264::OpenH264API;
use std::path::{Path, PathBuf};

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

/// Where Cisco's library is looked for: `PARLOR_OPENH264` (a file or a folder), then beside the program, the per-user data folder
/// and the usual system library folders (Fedora and others package Cisco's binary there). Any file whose name starts with
/// `libopenh264` is tried; the hash check decides.
fn search_dirs() -> Vec<PathBuf> {
    let mut v = Vec::new();
    if let Some(p) = std::env::var_os("PARLOR_OPENH264") {
        v.push(PathBuf::from(p));
    }
    if let Ok(exe) = std::env::current_exe() {
        if let Some(d) = exe.parent() {
            v.push(d.to_path_buf());
            v.push(d.join("lib"));
        }
    }
    if let Some(d) = user_dir() {
        v.push(d);
    }
    for d in ["/usr/local/lib", "/usr/lib64", "/usr/lib", "/usr/lib/x86_64-linux-gnu", "/usr/lib/aarch64-linux-gnu", "/opt/homebrew/lib"] {
        v.push(PathBuf::from(d));
    }
    v
}

/// `~/.local/share/parlor/` (or `$XDG_DATA_HOME/parlor/`): where the message tells the user to put the file.
pub fn user_dir() -> Option<PathBuf> {
    let base = std::env::var_os("XDG_DATA_HOME").map(PathBuf::from).or_else(|| std::env::var_os("HOME").map(|h| Path::new(&h).join(".local/share")))?;
    Some(base.join("parlor"))
}

fn candidates(dir: &Path) -> Vec<PathBuf> {
    if dir.is_file() {
        return vec![dir.to_path_buf()];
    }
    let Ok(rd) = std::fs::read_dir(dir) else { return vec![] };
    let mut v: Vec<PathBuf> = rd
        .flatten()
        .map(|e| e.path())
        .filter(|p| p.file_name().and_then(|n| n.to_str()).map(|n| n.starts_with("libopenh264") && !n.ends_with(".bz2")).unwrap_or(false) && p.is_file())
        .collect();
    v.sort();
    v
}

/// Cisco's library, verified, or the reason there is none.
fn load() -> Result<OpenH264API, String> {
    let mut last = None;
    for d in search_dirs() {
        for p in candidates(&d) {
            match OpenH264API::from_blob_path(&p) {
                Ok(api) => return Ok(api),
                Err(e) => last = Some(format!("{} is not usable ({e})", p.display())),
            }
        }
    }
    Err(match last {
        Some(why) => format!("{} {}", why, hint()),
        None => hint(),
    })
}

pub fn hint() -> String {
    "Video for friends in a browser needs Cisco's OpenH264 library, which Parlor does not ship (Cisco's patent licence covers only the binary Cisco distributes). \
     Download libopenh264-2.7.0-linux64.8.so.bz2 (arm64: linux-arm64) from ciscobinary.openh264.org, unpack it into ~/.local/share/parlor/ and restart the game. \
     Controller seats work without it."
        .to_string()
}

pub fn available() -> bool {
    load().is_ok()
}

pub fn unavailable_message() -> String {
    load().err().unwrap_or_default()
}

pub struct Enc {
    enc: Encoder,
}

impl Enc {
    pub fn new(_w: usize, _h: usize, kbps: i64, fps: i64) -> Result<Enc, String> {
        // Constrained Baseline, real-time, bitrate rate control, a keyframe only on request or every 10 s: the settings the Apple
        // pipeline uses (low latency, no B-frames).
        let cfg = EncoderConfig::new()
            .bitrate(BitRate::from_bps((kbps.max(100) * 1000) as u32))
            .max_frame_rate(FrameRate::from_hz(fps.max(1) as f32))
            .usage_type(UsageType::ScreenContentRealTime)
            .rate_control_mode(RateControlMode::Bitrate)
            .profile(Profile::Baseline)
            .complexity(Complexity::Low)
            .skip_frames(false)
            .intra_frame_period(IntraFramePeriod::from_num_frames((fps.max(1) * 10) as u32));
        let enc = Encoder::with_api_config(load()?, cfg).map_err(|e| e.to_string())?;
        Ok(Enc { enc })
    }
    pub fn force_keyframe(&mut self) {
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

/// Decodes with the same Cisco library (tests only).
#[cfg(test)]
pub fn decode_all(aus: &[Vec<u8>]) -> Vec<(usize, usize)> {
    use openh264::decoder::{Decoder, DecoderConfig};
    let mut dec = Decoder::with_api_config(load().unwrap(), DecoderConfig::default()).unwrap();
    aus.iter().filter_map(|au| dec.decode(au).ok().flatten().map(|d| d.dimensions())).collect()
}
