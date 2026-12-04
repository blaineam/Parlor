// SPDX-License-Identifier: AGPL-3.0-or-later
//! parlor-netplay: sans-IO input-lockstep + rollback netcode for deterministic cores.
//!
//! The crate never touches a clock, a socket or a core. A host feeds it relay messages and a
//! monotonic millisecond clock, drains outgoing JSON text frames, and implements [`Sim`] over
//! whatever steps the game (a libretro core via `parlor-host`, or a test double).
//!
//! * [`Session`] runs GGPO-style rollback (`max_prediction > 0`) or pure lockstep
//!   (`max_prediction == 0`) for up to 4 players plus spectators, with state-hash desync
//!   detection and authoritative-host resync (also used for rejoin and late-joining spectators).
//! * [`wire`] is the JSON wire format carried inside Tether relay `msg` envelopes.
//! * [`allowlist`] gates which cores may be used, with test evidence per core.
//! * [`synctest`] finds nondeterministic or incompletely serialized cores before a session starts.
//! * [`harness`] is a deterministic network simulator (latency, jitter, loss, ordered/datagram).

pub mod allowlist;
pub mod harness;
pub mod session;
pub mod synctest;
pub mod wire;

pub use allowlist::{Allowlist, CoreEntry, CoreStatus};
pub use session::{Config, Event, NetplayError, Outgoing, Role, Session, Stats, Tick};

/// What the netcode needs from a game: deterministic stepping and canonical save/load.
pub trait Sim {
    /// Advance exactly one frame. `inputs[slot]` is the joypad bitmask for each slot.
    /// `resim` is true while replaying after a rollback: skip audio/video output.
    fn step(&mut self, inputs: &[u16], resim: bool);
    /// Append a canonical (identical for identical histories) serialization of the full state.
    /// Returns false if the core cannot serialize.
    fn save(&self, out: &mut Vec<u8>) -> bool;
    /// Restore a state produced by `save`.
    fn load(&mut self, data: &[u8]) -> bool;
    /// Append the *game-visible* part of a saved state: what two peers (or a replay) must agree on.
    /// Cores whose serialization also carries output-only or bookkeeping bytes (audio sample buffers,
    /// capacitor charge, scheduler clocks) zero or drop them here. Used for desync hashes and the
    /// sync-test comparison; snapshots for rollback and resync always carry the full `save` bytes.
    fn canonical(&self, state: &[u8], out: &mut Vec<u8>) { out.extend_from_slice(state); }
}

/// Scripted inputs shared by the native and WASM golden-vector parity runs.
pub fn golden_inputs(frame: u32, slots: usize) -> Vec<u16> {
    (0..slots)
        .map(|s| {
            let mut x = ((frame / 9) as u64)
                .wrapping_mul(0x9E37_79B9_7F4A_7C15)
                .wrapping_add((s as u64).wrapping_mul(0xD1B5_4A32_D192_ED03))
                .wrapping_add(1);
            x ^= x >> 33;
            x = x.wrapping_mul(0xFF51_AFD7_ED55_8CCD);
            x ^= x >> 33;
            // D-pad, dash buttons and Start (joins/starts the match); never Select (leaves)
            (x as u16) & 0x0FFB
        })
        .collect()
}

/// 64-bit FNV-1a, bit-identical to `tether_core::fnv1a64` (Tether's default `state_hash`).
/// Duplicated here so the Parlor workspace builds without the Tether checkout; a test pins the
/// published FNV-1a test vectors that Tether's implementation also satisfies.
pub fn fnv1a64(bytes: &[u8]) -> u64 {
    let mut h: u64 = 0xcbf2_9ce4_8422_2325;
    for b in bytes {
        h ^= *b as u64;
        h = h.wrapping_mul(0x0000_0100_0000_01b3);
    }
    h
}

#[cfg(test)]
mod tests {
    use super::fnv1a64;
    #[test]
    fn fnv_vectors() {
        assert_eq!(fnv1a64(b""), 0xcbf2_9ce4_8422_2325);
        assert_eq!(fnv1a64(b"a"), 0xaf63_dc4c_8601_ec8c);
        assert_eq!(fnv1a64(b"foobar"), 0x8594_4171_f739_67e8);
    }
}
