// SPDX-License-Identifier: AGPL-3.0-or-later
//! Rewind history: two tiers of save states kept in memory, bounded by a byte budget.
//!
//! * The **fine** tier holds a state every `fine_interval` frames (1 on cheap 8/16-bit cores) and powers hold-to-rewind.
//! * The **coarse** tier holds a keyframe every `coarse_interval` frames (about 2 s) for minutes of history and powers
//!   "jump back N seconds". On heavy cores it can be the only tier.
//!
//! Each tier stores its newest state whole and every older one as a *reverse XOR delta* against the next newer state, then
//! zero-run-length coded: `d_i = S_i ^ S_(i+1)`. Emulator states change in a few places per frame, so deltas are tiny, and
//! because XOR is its own inverse the same delta steps backward and forward. Dropping the oldest entry to stay inside the
//! budget is a plain pop; no chain has to be rebuilt.
//!
//! This module is pure data (no core calls); `ffi.rs` feeds it states from `retro_serialize`.
use std::collections::VecDeque;

/// Zero-run-length encode `a ^ b` (equal lengths). Tokens: `varint zero_run, varint literal_len, literal bytes (the XOR)`.
/// Trailing zeros are implicit.
pub fn encode_delta(a: &[u8], b: &[u8]) -> Vec<u8> {
    debug_assert_eq!(a.len(), b.len());
    let n = a.len();
    let mut out = Vec::new();
    let mut i = 0usize;
    while i < n {
        // Skip equal bytes, eight at a time.
        let start = i;
        while i + 8 <= n && a[i..i + 8] == b[i..i + 8] {
            i += 8;
        }
        while i < n && a[i] == b[i] {
            i += 1;
        }
        if i >= n {
            break;
        }
        let zero_run = i - start;
        // Literal run: extends until a gap of 4+ equal bytes (shorter gaps cost more as tokens than as literal zeros).
        let lit_start = i;
        let mut last_diff = i;
        while i < n {
            if a[i] != b[i] {
                last_diff = i;
                i += 1;
            } else if i - last_diff > 4 {
                break;
            } else {
                i += 1;
            }
        }
        let lit_end = last_diff + 1;
        put_varint(&mut out, zero_run);
        put_varint(&mut out, lit_end - lit_start);
        out.extend(a[lit_start..lit_end].iter().zip(&b[lit_start..lit_end]).map(|(x, y)| x ^ y));
        i = lit_end;
    }
    out.shrink_to_fit();
    out
}

/// XOR an encoded delta into `buf` in place. Returns false if the delta does not fit `buf` (corrupt).
pub fn apply_delta(buf: &mut [u8], delta: &[u8]) -> bool {
    let mut p = 0usize;
    let mut pos = 0usize;
    while p < delta.len() {
        let Some(zr) = get_varint(delta, &mut p) else { return false };
        let Some(ll) = get_varint(delta, &mut p) else { return false };
        pos += zr;
        if p + ll > delta.len() || pos + ll > buf.len() {
            return false;
        }
        for (d, s) in buf[pos..pos + ll].iter_mut().zip(&delta[p..p + ll]) {
            *d ^= *s;
        }
        pos += ll;
        p += ll;
    }
    true
}

fn put_varint(out: &mut Vec<u8>, mut v: usize) {
    while v >= 0x80 {
        out.push((v as u8 & 0x7f) | 0x80);
        v >>= 7;
    }
    out.push(v as u8);
}
fn get_varint(d: &[u8], p: &mut usize) -> Option<usize> {
    let mut v = 0usize;
    let mut shift = 0;
    loop {
        let b = *d.get(*p)?;
        *p += 1;
        v |= ((b & 0x7f) as usize) << shift;
        if b & 0x80 == 0 {
            return Some(v);
        }
        shift += 7;
        if shift > 56 {
            return None;
        }
    }
}

struct Entry {
    frame: u64,
    /// `S_this ^ S_next_newer`, encoded.
    delta: Vec<u8>,
}

/// One chain of states: oldest..newest entries as deltas, plus the newest state whole.
#[derive(Default)]
struct Tier {
    entries: VecDeque<Entry>,
    head: Vec<u8>,
    head_frame: u64,
    has_head: bool,
    /// Bytes held (delta payloads + head).
    bytes: usize,
    budget: usize,
    /// States older than this many frames behind the newest are dropped (0 = no limit).
    max_frames: u64,
}

impl Tier {
    fn clear(&mut self) {
        self.entries.clear();
        self.head = Vec::new();
        self.has_head = false;
        self.bytes = 0;
    }
    fn len(&self) -> usize {
        self.entries.len() + self.has_head as usize
    }
    /// Frame number of state `idx` (`idx == entries.len()` is the head).
    fn frame_at(&self, idx: usize) -> u64 {
        if idx == self.entries.len() { self.head_frame } else { self.entries[idx].frame }
    }
    fn oldest_frame(&self) -> Option<u64> {
        self.has_head.then(|| self.frame_at(0))
    }
    fn push(&mut self, frame: u64, state: &[u8]) {
        if !self.has_head || self.head.len() != state.len() {
            self.clear();
            self.head = state.to_vec();
            self.bytes = state.len();
        } else {
            let d = encode_delta(&self.head, state);
            self.bytes += d.len();
            self.entries.push_back(Entry { frame: self.head_frame, delta: d });
            self.head.copy_from_slice(state);
        }
        self.head_frame = frame;
        self.has_head = true;
        // `bytes` is the whole head plus every delta; dropping the oldest delta is a plain pop.
        while !self.entries.is_empty() && (self.bytes > self.budget || self.too_old()) {
            if let Some(e) = self.entries.pop_front() {
                self.bytes -= e.delta.len();
            }
        }
    }
    fn too_old(&self) -> bool {
        self.max_frames > 0 && self.entries.front().is_some_and(|e| e.frame + self.max_frames < self.head_frame)
    }
    /// Reconstruct state `idx` into `out` (starting from the head).
    fn materialize(&self, idx: usize, out: &mut Vec<u8>) -> bool {
        out.clear();
        out.extend_from_slice(&self.head);
        for j in (idx..self.entries.len()).rev() {
            if !apply_delta(out, &self.entries[j].delta) {
                return false;
            }
        }
        true
    }
    /// Latest index whose frame is <= `frame`.
    fn index_le(&self, frame: u64) -> Option<usize> {
        (0..self.len()).rev().find(|&i| self.frame_at(i) <= frame)
    }
    /// Make state `idx` the newest (dropping everything newer). Returns that state.
    fn truncate_at(&mut self, idx: usize) -> Option<(u64, Vec<u8>)> {
        let mut st = Vec::new();
        if idx >= self.len() || !self.materialize(idx, &mut st) {
            return None;
        }
        let frame = self.frame_at(idx);
        for e in self.entries.drain(idx..) {
            self.bytes -= e.delta.len();
        }
        self.head = st.clone();
        self.head_frame = frame;
        Some((frame, st))
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct RewindConfig {
    /// Capture a fine state every N frames; 0 = no fine tier (no hold-to-rewind).
    pub fine_interval: u32,
    /// Capture a coarse keyframe every N frames; 0 = no coarse tier (no jump back).
    pub coarse_interval: u32,
    /// Memory ceiling for both tiers together. The two newest whole states are counted inside it.
    pub budget_bytes: usize,
    /// Share of the budget the fine tier may use, 0..=100.
    pub fine_percent: u32,
    /// Longest history each tier keeps, in frames (0 = only the budget limits it).
    pub fine_max_frames: u64,
    pub coarse_max_frames: u64,
}

impl Default for RewindConfig {
    fn default() -> Self {
        RewindConfig { fine_interval: 0, coarse_interval: 0, budget_bytes: 0, fine_percent: 35, fine_max_frames: 0, coarse_max_frames: 0 }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct RewindStats {
    pub fine_states: u32,
    pub coarse_states: u32,
    pub bytes: usize,
    /// Frames the fine tier reaches back from now.
    pub fine_span_frames: u64,
    /// Frames the coarse tier reaches back from now.
    pub coarse_span_frames: u64,
}

pub struct Rewind {
    cfg: RewindConfig,
    fine: Tier,
    coarse: Tier,
    /// Frames of play recorded in this history (reset to the landing point after a rewind or jump).
    frame: u64,
    since_fine: u32,
    since_coarse: u32,
    /// Hold-rewind cursor into the fine tier; `None` when not rewinding.
    cursor: Option<usize>,
    cur: Vec<u8>,
    scratch: Vec<u8>,
}

impl Rewind {
    pub fn new() -> Rewind {
        Rewind { cfg: RewindConfig::default(), fine: Tier::default(), coarse: Tier::default(), frame: 0, since_fine: 0, since_coarse: 0, cursor: None, cur: Vec::new(), scratch: Vec::new() }
    }

    /// True when any tier is on.
    pub fn enabled(&self) -> bool {
        self.cfg.budget_bytes > 0 && (self.cfg.fine_interval > 0 || self.cfg.coarse_interval > 0)
    }
    pub fn config(&self) -> RewindConfig {
        self.cfg
    }
    pub fn configure(&mut self, cfg: RewindConfig) {
        self.clear();
        self.cfg = cfg;
        let fine_pct = if cfg.fine_interval == 0 { 0 } else if cfg.coarse_interval == 0 { 100 } else { cfg.fine_percent.min(100) as usize };
        self.fine.budget = cfg.budget_bytes * fine_pct / 100;
        self.coarse.budget = cfg.budget_bytes - self.fine.budget;
        self.fine.max_frames = cfg.fine_max_frames;
        self.coarse.max_frames = cfg.coarse_max_frames;
    }
    /// Drop all history (state load, reset, disc change, memory pressure). The configuration stays.
    pub fn clear(&mut self) {
        self.fine.clear();
        self.coarse.clear();
        self.frame = 0;
        self.since_fine = 0;
        self.since_coarse = 0;
        self.cursor = None;
        self.cur = Vec::new();
        self.scratch = Vec::new();
    }
    pub fn is_rewinding(&self) -> bool {
        self.cursor.is_some()
    }
    pub fn frame(&self) -> u64 {
        self.frame
    }

    /// Call once after every emulated frame. `serialize` fills the buffer with the core's state and returns false on failure;
    /// it is called at most once per frame, and only when a tier is due.
    pub fn after_frame(&mut self, serialize: impl FnOnce(&mut Vec<u8>) -> bool) {
        if !self.enabled() || self.cursor.is_some() {
            return;
        }
        self.frame += 1;
        self.since_fine += 1;
        self.since_coarse += 1;
        let fine_due = self.cfg.fine_interval > 0 && (self.since_fine >= self.cfg.fine_interval || !self.fine.has_head);
        let coarse_due = self.cfg.coarse_interval > 0 && (self.since_coarse >= self.cfg.coarse_interval || !self.coarse.has_head);
        if !fine_due && !coarse_due {
            return;
        }
        let mut buf = std::mem::take(&mut self.scratch);
        if serialize(&mut buf) && !buf.is_empty() {
            // A state bigger than half a tier's budget cannot hold useful history: that tier is off for this core.
            if fine_due && buf.len() * 2 > self.fine.budget {
                self.cfg.fine_interval = 0;
                self.fine.clear();
            } else if fine_due {
                self.fine.push(self.frame, &buf);
                self.since_fine = 0;
            }
            if coarse_due && buf.len() * 2 > self.coarse.budget {
                self.cfg.coarse_interval = 0;
                self.coarse.clear();
            } else if coarse_due {
                self.coarse.push(self.frame, &buf);
                self.since_coarse = 0;
            }
        }
        self.scratch = buf;
    }

    pub fn stats(&self) -> RewindStats {
        let span = |t: &Tier| t.oldest_frame().map_or(0, |o| self.frame.saturating_sub(o));
        RewindStats {
            fine_states: self.fine.len() as u32,
            coarse_states: self.coarse.len() as u32,
            bytes: self.fine.bytes + self.coarse.bytes,
            fine_span_frames: span(&self.fine),
            coarse_span_frames: span(&self.coarse),
        }
    }

    // ---- hold to rewind (fine tier) ----

    /// True when a hold-rewind has something to step back to.
    pub fn can_rewind(&self) -> bool {
        self.fine.entries.len() > 0 && self.enabled()
    }
    /// Begin or continue a rewind: move `steps` fine states back (stops at the oldest). Returns the state to load and its
    /// frame, or `None` when there is nothing older.
    pub fn rewind_back(&mut self, steps: usize) -> Option<&[u8]> {
        if !self.enabled() || !self.fine.has_head {
            return None;
        }
        let mut idx = match self.cursor {
            Some(i) => i,
            None => {
                self.cur.clear();
                self.cur.extend_from_slice(&self.fine.head);
                self.fine.entries.len()
            }
        };
        let start = idx;
        for _ in 0..steps.max(1) {
            if idx == 0 {
                break;
            }
            idx -= 1;
            if !apply_delta(&mut self.cur, &self.fine.entries[idx].delta) {
                self.clear();
                return None;
            }
        }
        if idx == start && self.cursor.is_some() {
            self.cursor = Some(idx);
            return None;
        }
        self.cursor = Some(idx);
        Some(&self.cur)
    }
    /// Step toward the present while still holding (after going back too far). Same contract as `rewind_back`.
    pub fn rewind_forward(&mut self, steps: usize) -> Option<&[u8]> {
        let mut idx = self.cursor?;
        let start = idx;
        for _ in 0..steps.max(1) {
            if idx >= self.fine.entries.len() {
                break;
            }
            if !apply_delta(&mut self.cur, &self.fine.entries[idx].delta) {
                self.clear();
                return None;
            }
            idx += 1;
        }
        self.cursor = Some(idx);
        (idx != start).then_some(&self.cur[..])
    }
    /// Frames between the cursor and the present (what the player has rewound).
    pub fn rewound_frames(&self) -> u64 {
        self.cursor.map_or(0, |i| self.frame.saturating_sub(self.fine.frame_at(i)))
    }
    /// Let go: play resumes from the cursor. Newer history is dropped. Returns the state to load.
    pub fn rewind_commit(&mut self) -> Option<Vec<u8>> {
        let idx = self.cursor.take()?;
        self.cur = Vec::new();
        let (frame, st) = self.fine.truncate_at(idx)?;
        self.trim(false, frame);
        self.land_at(frame);
        Some(st)
    }

    /// Keep only states at or before `frame` in the fine (`fine == true`) or coarse tier.
    fn trim(&mut self, fine: bool, frame: u64) {
        let t = if fine { &mut self.fine } else { &mut self.coarse };
        match t.index_le(frame) {
            Some(i) => {
                t.truncate_at(i);
            }
            None => t.clear(),
        }
    }

    // ---- jump back N frames (either tier, whichever lands closest) ----

    /// Jump back about `frames` frames. Picks the newest stored state at or before the target, from whichever tier has
    /// one; with less history than asked it goes to the oldest state held. Returns the state to load and the frames
    /// actually jumped, or `None` when nothing older than now is held.
    pub fn jump_back(&mut self, frames: u64) -> Option<(Vec<u8>, u64)> {
        if !self.enabled() || self.frame == 0 {
            return None;
        }
        self.cursor = None;
        self.cur = Vec::new();
        let now = self.frame;
        let want = now.saturating_sub(frames.max(1));
        let f = self.fine.index_le(want).map(|i| (self.fine.frame_at(i), i));
        let c = self.coarse.index_le(want).map(|i| (self.coarse.frame_at(i), i));
        let (from_fine, idx) = match (f, c) {
            (Some(x), Some(y)) => if x.0 >= y.0 { (true, x.1) } else { (false, y.1) },
            (Some(x), None) => (true, x.1),
            (None, Some(y)) => (false, y.1),
            // Less history than asked: the oldest state held, if it is older than now.
            (None, None) => {
                let fo = self.fine.oldest_frame().filter(|&o| o < now);
                let co = self.coarse.oldest_frame().filter(|&o| o < now);
                match (fo, co) {
                    (Some(x), Some(y)) => if x <= y { (true, 0) } else { (false, 0) },
                    (Some(_), None) => (true, 0),
                    (None, Some(_)) => (false, 0),
                    (None, None) => return None,
                }
            }
        };
        let (frame, state) = if from_fine { self.fine.truncate_at(idx)? } else { self.coarse.truncate_at(idx)? };
        self.trim(!from_fine, frame);
        self.land_at(frame);
        // A tier that lost all its history restarts from the landing state.
        if !self.fine.has_head && self.cfg.fine_interval > 0 {
            self.fine.push(frame, &state);
        }
        if !self.coarse.has_head && self.cfg.coarse_interval > 0 {
            self.coarse.push(frame, &state);
        }
        Some((state, now - frame))
    }

    fn land_at(&mut self, frame: u64) {
        self.frame = frame;
        self.since_fine = 0;
        self.since_coarse = 0;
        self.cursor = None;
        self.cur = Vec::new();
    }

    /// Seconds of history the coarse tier (jump back) and fine tier (hold rewind) reach, at `fps`.
    pub fn reach_seconds(&self, fps: f64) -> (f64, f64) {
        let s = self.stats();
        let f = fps.max(1.0);
        (s.coarse_span_frames as f64 / f, s.fine_span_frames as f64 / f)
    }
}

impl Default for Rewind {
    fn default() -> Self {
        Self::new()
    }
}

#[cfg(test)]
mod tests;
