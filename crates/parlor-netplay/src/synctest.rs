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
pub struct SyncTestReport { pub frames: u32, pub state_bytes: usize, pub final_hash: u64 }

/// `inputs(frame)` returns the per-slot masks for that frame.
pub fn sync_test<S: Sim>(sim: &mut S, frames: u32, mut inputs: impl FnMut(u32) -> Vec<u16>) -> Result<SyncTestReport, SyncTestFailure> {
    let (mut a, mut b, mut c) = (Vec::new(), Vec::new(), Vec::new());
    let mut size = 0;
    for f in 0..frames {
        let inp = inputs(f);
        a.clear(); b.clear(); c.clear();
        if !sim.save(&mut a) || a.is_empty() { return Err(SyncTestFailure { frame: f, reason: "core cannot serialize".into() }); }
        size = a.len();
        sim.step(&inp, false);
        sim.save(&mut b);
        if !sim.load(&a) { return Err(SyncTestFailure { frame: f, reason: "core refused to load its own state".into() }); }
        sim.save(&mut c);
        if a != c { return Err(SyncTestFailure { frame: f, reason: format!("load(save()) did not restore the state exactly (first difference at byte {})", first_diff(&a, &c)) }); }
        sim.step(&inp, true);
        c.clear();
        sim.save(&mut c);
        if b != c { return Err(SyncTestFailure { frame: f, reason: format!("re-running the frame from the same state gave a different result (first difference at byte {})", first_diff(&b, &c)) }); }
    }
    Ok(SyncTestReport { frames, state_bytes: size, final_hash: fnv1a64(&c) })
}

fn first_diff(a: &[u8], b: &[u8]) -> usize { a.iter().zip(b).position(|(x, y)| x != y).unwrap_or(a.len().min(b.len())) }
