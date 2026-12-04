// SPDX-License-Identifier: AGPL-3.0-or-later
//! Sync-test (GGRS-style): per frame, save, step, save, load the first save, step again, and
//! require the two results to be byte-identical. Catches nondeterminism (wall clock, uninitialized
//! memory), incomplete serialization, and a load that does not restore everything.
use crate::{fnv1a64, Sim};

#[derive(Debug, Clone, PartialEq)]
pub struct SyncTestFailure {
    pub frame: u32,
    pub reason: String,
}

impl std::fmt::Display for SyncTestFailure {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result { write!(f, "frame {}: {}", self.frame, self.reason) }
}

#[derive(Debug, Clone, PartialEq)]
pub struct SyncTestReport {
    pub frames: u32,
    pub state_bytes: usize,
    pub final_hash: u64,
    /// Frames on which `load(save())` did not give back the same game-visible bytes (always 0 for a strict pass;
    /// only counted, not fatal, in [`ReloadCheck::ReplayOnly`] mode).
    pub reload_inexact_frames: u32,
}

/// How hard to check that a load restores the saved state.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ReloadCheck {
    /// `load(save())` must reproduce the saved bytes exactly (default, the strict check).
    Exact,
    /// The reload may differ in bookkeeping bytes, but replaying the frame from the loaded state must still give
    /// byte-identical results (the property rollback needs). The number of inexact frames is reported.
    ReplayOnly,
}

/// `inputs(frame)` returns the per-slot masks for that frame. Comparisons use [`Sim::canonical`] bytes.
pub fn sync_test<S: Sim>(sim: &mut S, frames: u32, inputs: impl FnMut(u32) -> Vec<u16>) -> Result<SyncTestReport, SyncTestFailure> {
    sync_test_with(sim, frames, ReloadCheck::Exact, inputs)
}

pub fn sync_test_with<S: Sim>(sim: &mut S, frames: u32, reload: ReloadCheck, mut inputs: impl FnMut(u32) -> Vec<u16>) -> Result<SyncTestReport, SyncTestFailure> {
    let (mut a, mut b, mut c) = (Vec::new(), Vec::new(), Vec::new());
    let (mut ca, mut cb, mut cc) = (Vec::new(), Vec::new(), Vec::new());
    let mut size = 0;
    let mut inexact = 0u32;
    for f in 0..frames {
        let inp = inputs(f);
        a.clear(); b.clear(); c.clear();
        ca.clear(); cb.clear(); cc.clear();
        if !sim.save(&mut a) || a.is_empty() { return Err(SyncTestFailure { frame: f, reason: "core cannot serialize".into() }); }
        size = a.len();
        sim.step(&inp, false);
        sim.save(&mut b);
        if !sim.load(&a) { return Err(SyncTestFailure { frame: f, reason: "core refused to load its own state".into() }); }
        sim.save(&mut c);
        sim.canonical(&a, &mut ca);
        sim.canonical(&c, &mut cc);
        if ca != cc {
            match reload {
                ReloadCheck::Exact => return Err(SyncTestFailure { frame: f, reason: format!("load(save()) did not restore the state exactly (first difference at byte {})", first_diff(&ca, &cc)) }),
                ReloadCheck::ReplayOnly => inexact += 1,
            }
        }
        sim.step(&inp, true);
        c.clear();
        sim.save(&mut c);
        sim.canonical(&b, &mut cb);
        cc.clear();
        sim.canonical(&c, &mut cc);
        if cb != cc { return Err(SyncTestFailure { frame: f, reason: format!("re-running the frame from the same state gave a different result (first difference at byte {})", first_diff(&cb, &cc)) }); }
    }
    Ok(SyncTestReport { frames, state_bytes: size, final_hash: fnv1a64(&cc), reload_inexact_frames: inexact })
}

fn first_diff(a: &[u8], b: &[u8]) -> usize { a.iter().zip(b).position(|(x, y)| x != y).unwrap_or(a.len().min(b.len())) }
