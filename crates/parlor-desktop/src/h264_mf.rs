// SPDX-License-Identifier: AGPL-3.0-or-later
//! H.264 for remote seats on Windows: the Media Foundation H.264 encoder that ships with the OS (a hardware MFT when the machine has a
//! GPU encoder, else Microsoft's software MFT), so Parlor carries no encoder of its own and no encoder patent licence question: the OS
//! licenses its codec. Settings are the Apple pipeline's: Baseline, low-latency mode, constant bitrate, no B-frames, one keyframe every
//! ten seconds plus a forced IDR on demand, Annex-B output (SPS and PPS in front of every keyframe: put there from the encoder's
//! sequence header when the MFT leaves them out). A hardware MFT that refuses the settings, errors or stays silent is replaced by the
//! software one on the spot; `PARLOR_H264=software` skips the hardware try.
use crate::encode::{i420_to_nv12, with_parameter_sets, I420};
use std::collections::VecDeque;
use std::time::{Duration, Instant};
use windows::core::{Interface, GUID};
use windows::Win32::Foundation::VARIANT_TRUE;
use windows::Win32::Media::MediaFoundation::*;
use windows::Win32::System::Com::*;
use windows::Win32::System::Variant::*;

pub fn available() -> bool {
    true
}

pub fn unavailable_message() -> String {
    "Windows' H.264 encoder could not be started (Media Foundation is missing or disabled on this PC).".to_string()
}

/// COM and Media Foundation for this thread's encoder; released after it.
struct Mf {
    com: bool,
}

impl Mf {
    fn start() -> Result<Mf, String> {
        unsafe {
            // The thread may already be in a COM apartment (a test harness, the shell's file dialogs): that is fine.
            let hr = CoInitializeEx(None, COINIT_MULTITHREADED);
            MFStartup(MF_VERSION, MFSTARTUP_FULL).map_err(|e| format!("MFStartup: {e}"))?;
            Ok(Mf { com: hr.is_ok() })
        }
    }
}

impl Drop for Mf {
    fn drop(&mut self) {
        unsafe {
            let _ = MFShutdown();
            if self.com {
                CoUninitialize();
            }
        }
    }
}

fn pack(hi: u32, lo: u32) -> u64 {
    ((hi as u64) << 32) | lo as u64
}

fn variant_u32(v: u32) -> VARIANT {
    let mut x = VARIANT::default();
    unsafe {
        let a = &mut *x.Anonymous.Anonymous;
        a.vt = VT_UI4;
        a.Anonymous.ulVal = v;
    }
    x
}

fn variant_bool(v: bool) -> VARIANT {
    let mut x = VARIANT::default();
    unsafe {
        let a = &mut *x.Anonymous.Anonymous;
        a.vt = VT_BOOL;
        a.Anonymous.boolVal = if v { VARIANT_TRUE } else { Default::default() };
    }
    x
}

fn media_type(sub: GUID, w: u32, h: u32, fps: u32, bps: u32, h264: bool) -> windows::core::Result<IMFMediaType> {
    unsafe {
        let t = MFCreateMediaType()?;
        t.SetGUID(&MF_MT_MAJOR_TYPE, &MFMediaType_Video)?;
        t.SetGUID(&MF_MT_SUBTYPE, &sub)?;
        t.SetUINT64(&MF_MT_FRAME_SIZE, pack(w, h))?;
        t.SetUINT64(&MF_MT_FRAME_RATE, pack(fps, 1))?;
        t.SetUINT64(&MF_MT_PIXEL_ASPECT_RATIO, pack(1, 1))?;
        t.SetUINT32(&MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive.0 as u32)?;
        if h264 {
            t.SetUINT32(&MF_MT_AVG_BITRATE, bps)?;
            t.SetUINT32(&MF_MT_MPEG2_PROFILE, eAVEncH264VProfile_Base.0 as u32)?;
        }
        Ok(t)
    }
}

/// One configured encoder MFT.
struct Mft {
    mft: IMFTransform,
    codec: Option<ICodecAPI>,
    events: Option<IMFMediaEventGenerator>,
    hardware: bool,
    provides_samples: bool,
    out_size: u32,
    header: Vec<u8>,
    pending: VecDeque<Vec<u8>>,
    need_input: u32,
    frame: u64,
    fps: u32,
    force_key: bool,
}

fn activate_hardware() -> Vec<IMFTransform> {
    let mut found = Vec::new();
    unsafe {
        let input = MFT_REGISTER_TYPE_INFO { guidMajorType: MFMediaType_Video, guidSubtype: MFVideoFormat_NV12 };
        let output = MFT_REGISTER_TYPE_INFO { guidMajorType: MFMediaType_Video, guidSubtype: MFVideoFormat_H264 };
        let mut list: *mut Option<IMFActivate> = std::ptr::null_mut();
        let mut n = 0u32;
        if MFTEnumEx(MFT_CATEGORY_VIDEO_ENCODER, MFT_ENUM_FLAG_HARDWARE | MFT_ENUM_FLAG_SORTANDFILTER, Some(&input), Some(&output), &mut list, &mut n).is_err() || list.is_null() {
            return found;
        }
        for a in std::slice::from_raw_parts_mut(list, n as usize).iter_mut() {
            if let Some(act) = a.take() {
                if let Ok(t) = act.ActivateObject::<IMFTransform>() {
                    found.push(t);
                }
            }
        }
        CoTaskMemFree(Some(list as *const _));
    }
    found
}

fn software() -> Result<IMFTransform, String> {
    unsafe { CoCreateInstance(&CLSID_MSH264EncoderMFT, None, CLSCTX_INPROC_SERVER).map_err(|e| format!("Microsoft's H.264 encoder: {e}")) }
}

impl Mft {
    fn configure(mft: IMFTransform, hardware: bool, w: u32, h: u32, fps: u32, kbps: u32) -> Result<Mft, String> {
        let bps = kbps.max(100) * 1000;
        unsafe {
            let e = |what: &'static str| move |er: windows::core::Error| format!("{what}: {er}");
            let attrs = mft.GetAttributes().ok();
            let mut is_async = false;
            if let Some(a) = &attrs {
                if a.GetUINT32(&MF_TRANSFORM_ASYNC).unwrap_or(0) == 1 {
                    is_async = true;
                    a.SetUINT32(&MF_TRANSFORM_ASYNC_UNLOCK, 1).map_err(e("async unlock"))?;
                }
                let _ = a.SetUINT32(&MF_LOW_LATENCY, 1);
            }
            let codec = mft.cast::<ICodecAPI>().ok();
            if let Some(c) = &codec {
                // Each is best effort: an encoder that lacks one still works, the settings it takes are what matter.
                let _ = c.SetValue(&CODECAPI_AVLowLatencyMode, &variant_bool(true));
                let _ = c.SetValue(&CODECAPI_AVEncCommonRateControlMode, &variant_u32(eAVEncCommonRateControlMode_CBR.0 as u32));
                let _ = c.SetValue(&CODECAPI_AVEncCommonMeanBitRate, &variant_u32(bps));
                let _ = c.SetValue(&CODECAPI_AVEncMPVDefaultBPictureCount, &variant_u32(0));
                let _ = c.SetValue(&CODECAPI_AVEncMPVGOPSize, &variant_u32(fps.max(1) * 10));
            }
            mft.SetOutputType(0, &media_type(MFVideoFormat_H264, w, h, fps, bps, true).map_err(e("output type"))?, 0).map_err(e("SetOutputType"))?;
            mft.SetInputType(0, &media_type(MFVideoFormat_NV12, w, h, fps, bps, false).map_err(e("input type"))?, 0).map_err(e("SetInputType"))?;
            let info = mft.GetOutputStreamInfo(0).map_err(e("stream info"))?;
            let header = read_header(&mft);
            mft.ProcessMessage(MFT_MESSAGE_NOTIFY_BEGIN_STREAMING, 0).map_err(e("begin streaming"))?;
            let _ = mft.ProcessMessage(MFT_MESSAGE_NOTIFY_START_OF_STREAM, 0);
            let events = if is_async { mft.cast::<IMFMediaEventGenerator>().ok() } else { None };
            if is_async && events.is_none() {
                return Err("asynchronous encoder without events".into());
            }
            Ok(Mft {
                mft,
                codec,
                events,
                hardware,
                provides_samples: info.dwFlags & MFT_OUTPUT_STREAM_PROVIDES_SAMPLES.0 as u32 != 0,
                out_size: info.cbSize.max(1 << 16),
                header,
                pending: VecDeque::new(),
                need_input: 0,
                frame: 0,
                fps: fps.max(1),
                force_key: false,
            })
        }
    }

    fn force_keyframe(&mut self) {
        self.force_key = true;
    }

    fn sample(&mut self, nv12: &[u8]) -> windows::core::Result<IMFSample> {
        unsafe {
            let buf = MFCreateMemoryBuffer(nv12.len() as u32)?;
            let mut p = std::ptr::null_mut();
            buf.Lock(&mut p, None, None)?;
            std::ptr::copy_nonoverlapping(nv12.as_ptr(), p, nv12.len());
            buf.Unlock()?;
            buf.SetCurrentLength(nv12.len() as u32)?;
            let s = MFCreateSample()?;
            s.AddBuffer(&buf)?;
            let dur = 10_000_000i64 / self.fps as i64;
            s.SetSampleTime(self.frame as i64 * dur)?;
            s.SetSampleDuration(dur)?;
            self.frame += 1;
            Ok(s)
        }
    }

    /// Pulls one finished access unit out of the MFT, if there is one.
    fn take_output(&mut self) -> Result<bool, String> {
        unsafe {
            for _ in 0..3 {
                let own = if self.provides_samples {
                    None
                } else {
                    let buf = MFCreateMemoryBuffer(self.out_size).map_err(|e| e.to_string())?;
                    let s = MFCreateSample().map_err(|e| e.to_string())?;
                    s.AddBuffer(&buf).map_err(|e| e.to_string())?;
                    Some(s)
                };
                let mut out = [MFT_OUTPUT_DATA_BUFFER { dwStreamID: 0, pSample: std::mem::ManuallyDrop::new(own), dwStatus: 0, pEvents: std::mem::ManuallyDrop::new(None) }];
                let mut status = 0u32;
                let r = self.mft.ProcessOutput(0, &mut out, &mut status);
                let sample = std::mem::ManuallyDrop::take(&mut out[0].pSample);
                drop(std::mem::ManuallyDrop::take(&mut out[0].pEvents));
                match r {
                    Ok(()) => {
                        let Some(s) = sample else { return Ok(false) };
                        let b = s.ConvertToContiguousBuffer().map_err(|e| e.to_string())?;
                        let (mut p, mut len) = (std::ptr::null_mut(), 0u32);
                        b.Lock(&mut p, None, Some(&mut len)).map_err(|e| e.to_string())?;
                        let data = std::slice::from_raw_parts(p, len as usize).to_vec();
                        b.Unlock().map_err(|e| e.to_string())?;
                        if !data.is_empty() {
                            self.pending.push_back(data);
                        }
                        return Ok(true);
                    }
                    Err(e) if e.code() == MF_E_TRANSFORM_NEED_MORE_INPUT => return Ok(false),
                    Err(e) if e.code() == MF_E_TRANSFORM_STREAM_CHANGE => {
                        // The encoder renegotiated its output: take the type it offers and read the new sequence header.
                        let t = self.mft.GetOutputAvailableType(0, 0).map_err(|e| e.to_string())?;
                        self.mft.SetOutputType(0, &t, 0).map_err(|e| e.to_string())?;
                        let h = read_header(&self.mft);
                        if !h.is_empty() {
                            self.header = h;
                        }
                    }
                    Err(e) => return Err(format!("ProcessOutput: {e}")),
                }
            }
            Ok(false)
        }
    }

    /// Handles what an asynchronous (hardware) MFT has said so far.
    fn pump(&mut self) -> Result<(), String> {
        let Some(ev) = self.events.clone() else { return Ok(()) };
        loop {
            match unsafe { ev.GetEvent(MF_EVENT_FLAG_NO_WAIT) } {
                Ok(e) => {
                    let t = unsafe { e.GetType() }.map_err(|e| e.to_string())?;
                    if t == METransformNeedInput.0 as u32 {
                        self.need_input += 1;
                    } else if t == METransformHaveOutput.0 as u32 {
                        self.take_output()?;
                    } else if t == MEError.0 as u32 {
                        return Err("the encoder reported an error".into());
                    }
                }
                Err(e) if e.code() == MF_E_NO_EVENTS_AVAILABLE => return Ok(()),
                Err(e) => return Err(format!("GetEvent: {e}")),
            }
        }
    }

    fn encode_nv12(&mut self, nv12: &[u8]) -> Result<Option<(Vec<u8>, bool)>, String> {
        if self.force_key {
            self.force_key = false;
            if let Some(c) = &self.codec {
                unsafe {
                    let _ = c.SetValue(&CODECAPI_AVEncVideoForceKeyFrame, &variant_u32(1));
                }
            }
        }
        let sample = self.sample(nv12).map_err(|e| e.to_string())?;
        if self.events.is_some() {
            let t0 = Instant::now();
            while self.need_input == 0 {
                self.pump()?;
                if self.need_input == 0 {
                    if t0.elapsed() > Duration::from_millis(250) {
                        return Err("the encoder stopped asking for pictures".into());
                    }
                    std::thread::sleep(Duration::from_millis(1));
                }
            }
            unsafe { self.mft.ProcessInput(0, &sample, 0) }.map_err(|e| format!("ProcessInput: {e}"))?;
            self.need_input -= 1;
            // An async encoder answers on its own schedule: wait briefly for this picture's unit, never for long.
            let t1 = Instant::now();
            while self.pending.is_empty() && t1.elapsed() < Duration::from_millis(40) {
                self.pump()?;
                if self.pending.is_empty() {
                    std::thread::sleep(Duration::from_millis(1));
                }
            }
        } else {
            match unsafe { self.mft.ProcessInput(0, &sample, 0) } {
                Ok(()) => {}
                Err(e) if e.code() == MF_E_NOTACCEPTING => {
                    while self.take_output()? {}
                    unsafe { self.mft.ProcessInput(0, &sample, 0) }.map_err(|e| format!("ProcessInput: {e}"))?;
                }
                Err(e) => return Err(format!("ProcessInput: {e}")),
            }
            while self.take_output()? {}
        }
        Ok(self.pending.pop_front().map(|au| with_parameter_sets(au, &self.header)))
    }
}

impl Drop for Mft {
    fn drop(&mut self) {
        unsafe {
            let _ = self.mft.ProcessMessage(MFT_MESSAGE_COMMAND_FLUSH, 0);
        }
    }
}

/// The encoder's SPS and PPS as Annex-B (its output type's sequence header), for streams that leave them out of the keyframes.
fn read_header(mft: &IMFTransform) -> Vec<u8> {
    unsafe {
        let Ok(t) = mft.GetOutputCurrentType(0) else { return vec![] };
        let Ok(n) = t.GetBlobSize(&MF_MT_MPEG_SEQUENCE_HEADER) else { return vec![] };
        let mut v = vec![0u8; n as usize];
        if t.GetBlob(&MF_MT_MPEG_SEQUENCE_HEADER, &mut v, None).is_err() {
            return vec![];
        }
        if v.starts_with(&[0, 0, 1]) || v.starts_with(&[0, 0, 0, 1]) {
            v
        } else {
            vec![]
        }
    }
}

pub struct Enc {
    m: Mft,
    /// Held while no picture came out of a hardware encoder: after a few it is swapped for the software one.
    silent: u32,
    cfg: (usize, usize, i64, i64),
    // Dropped last: the MFT must be released before Media Foundation shuts down.
    _mf: Mf,
}

impl Enc {
    pub fn new(w: usize, h: usize, kbps: i64, fps: i64) -> Result<Enc, String> {
        let mf = Mf::start()?;
        let (wu, hu, fu, ku) = (w as u32, h as u32, fps.max(1) as u32, kbps.max(100) as u32);
        let m = Self::open(wu, hu, fu, ku)?;
        Ok(Enc { m, silent: 0, cfg: (w, h, kbps, fps), _mf: mf })
    }

    fn open(w: u32, h: u32, fps: u32, kbps: u32) -> Result<Mft, String> {
        if std::env::var("PARLOR_H264").map(|v| v != "software").unwrap_or(true) {
            for t in activate_hardware() {
                if let Ok(m) = Mft::configure(t, true, w, h, fps, kbps) {
                    return Ok(m);
                }
            }
        }
        Mft::configure(software()?, false, w, h, fps, kbps)
    }

    pub fn force_keyframe(&mut self) {
        self.m.force_keyframe();
    }

    /// Which encoder is running (for logs and tests).
    #[allow(dead_code)]
    pub fn is_hardware(&self) -> bool {
        self.m.hardware
    }

    pub fn encode(&mut self, yuv: &I420) -> Option<(Vec<u8>, bool)> {
        let nv12 = i420_to_nv12(yuv);
        match self.m.encode_nv12(&nv12) {
            Ok(Some(x)) => {
                self.silent = 0;
                Some(x)
            }
            Ok(None) => {
                self.silent += 1;
                if self.m.hardware && self.silent >= 30 {
                    self.fall_back("no pictures");
                }
                None
            }
            Err(e) => {
                if self.m.hardware {
                    self.fall_back(&e);
                } else {
                    eprintln!("parlor: H.264 encode: {e}");
                }
                None
            }
        }
    }

    /// The hardware encoder failed: carry on with Microsoft's software encoder at the same settings, starting with a keyframe.
    fn fall_back(&mut self, why: &str) {
        eprintln!("parlor: the GPU H.264 encoder failed ({why}); using the software encoder");
        let (w, h, kbps, fps) = self.cfg;
        if let Ok(m) = software().and_then(|t| Mft::configure(t, false, w as u32, h as u32, fps.max(1) as u32, kbps.max(100) as u32)) {
            self.m = m;
            self.m.force_key = true;
            self.silent = 0;
        }
    }
}

/// Decodes with Windows' own H.264 decoder MFT (tests only): returns the size of each picture it produced.
#[cfg(test)]
pub fn decode_all(aus: &[Vec<u8>]) -> Vec<(usize, usize)> {
    unsafe {
        let _mf = Mf::start().unwrap();
        let dec: IMFTransform = CoCreateInstance(&CMSH264DecoderMFT, None, CLSCTX_INPROC_SERVER).expect("Windows H.264 decoder");
        let t = MFCreateMediaType().unwrap();
        t.SetGUID(&MF_MT_MAJOR_TYPE, &MFMediaType_Video).unwrap();
        t.SetGUID(&MF_MT_SUBTYPE, &MFVideoFormat_H264).unwrap();
        dec.SetInputType(0, &t, 0).expect("decoder input type");
        let set_output = |dec: &IMFTransform| {
            for i in 0.. {
                let Ok(o) = dec.GetOutputAvailableType(0, i) else { return false };
                if o.GetGUID(&MF_MT_SUBTYPE).map(|g| g == MFVideoFormat_NV12).unwrap_or(false) {
                    return dec.SetOutputType(0, &o, 0).is_ok();
                }
            }
            false
        };
        let _ = set_output(&dec); // may need the stream's SPS first; retried on STREAM_CHANGE below
        dec.ProcessMessage(MFT_MESSAGE_NOTIFY_BEGIN_STREAMING, 0).unwrap();
        dec.ProcessMessage(MFT_MESSAGE_NOTIFY_START_OF_STREAM, 0).unwrap();
        let mut sizes = Vec::new();
        let drain = |dec: &IMFTransform, sizes: &mut Vec<(usize, usize)>| loop {
            let info = dec.GetOutputStreamInfo(0).unwrap();
            let own = if info.dwFlags & MFT_OUTPUT_STREAM_PROVIDES_SAMPLES.0 as u32 != 0 || info.dwFlags & 0x200 != 0 {
                None
            } else {
                let b = MFCreateMemoryBuffer(info.cbSize.max(1 << 20)).unwrap();
                let s = MFCreateSample().unwrap();
                s.AddBuffer(&b).unwrap();
                Some(s)
            };
            let mut out = [MFT_OUTPUT_DATA_BUFFER { dwStreamID: 0, pSample: std::mem::ManuallyDrop::new(own), dwStatus: 0, pEvents: std::mem::ManuallyDrop::new(None) }];
            let mut status = 0u32;
            let r = dec.ProcessOutput(0, &mut out, &mut status);
            let s = std::mem::ManuallyDrop::take(&mut out[0].pSample);
            drop(std::mem::ManuallyDrop::take(&mut out[0].pEvents));
            match r {
                Ok(()) => {
                    if s.is_some() {
                        let cur = dec.GetOutputCurrentType(0).unwrap();
                        let fs = cur.GetUINT64(&MF_MT_FRAME_SIZE).unwrap();
                        sizes.push(((fs >> 32) as usize, (fs & 0xffff_ffff) as usize));
                    }
                }
                Err(e) if e.code() == MF_E_TRANSFORM_NEED_MORE_INPUT => break,
                Err(e) if e.code() == MF_E_TRANSFORM_STREAM_CHANGE => {
                    assert!(set_output(dec), "decoder output type");
                }
                Err(e) => panic!("decoder ProcessOutput: {e}"),
            }
        };
        for (i, au) in aus.iter().enumerate() {
            let buf = MFCreateMemoryBuffer(au.len() as u32).unwrap();
            let mut p = std::ptr::null_mut();
            buf.Lock(&mut p, None, None).unwrap();
            std::ptr::copy_nonoverlapping(au.as_ptr(), p, au.len());
            buf.Unlock().unwrap();
            buf.SetCurrentLength(au.len() as u32).unwrap();
            let s = MFCreateSample().unwrap();
            s.AddBuffer(&buf).unwrap();
            s.SetSampleTime(i as i64 * 333_333).unwrap();
            s.SetSampleDuration(333_333).unwrap();
            loop {
                match dec.ProcessInput(0, &s, 0) {
                    Ok(()) => break,
                    Err(e) if e.code() == MF_E_NOTACCEPTING => drain(&dec, &mut sizes),
                    Err(e) => panic!("decoder ProcessInput: {e}"),
                }
            }
            drain(&dec, &mut sizes);
        }
        dec.ProcessMessage(MFT_MESSAGE_COMMAND_DRAIN, 0).unwrap();
        drain(&dec, &mut sizes);
        sizes
    }
}
