// SPDX-License-Identifier: AGPL-3.0-or-later
//! Per-core remote-play traits, keyed by the library name the core reports (`retro_get_system_info`).
//!
//! * `netplay_options`: core options forced while a remote-play session runs. They switch off everything the
//!   core keeps outside its save state or reads from the outside world (wall clock, turbo toggles, ...), so two
//!   peers and every rollback replay see the same thing. Options a core does not know are ignored.
//! * `canonical`: the game-visible part of a save state. Output-only bytes (audio sample buffers, filter
//!   charge) are zeroed so a peer that rolled back and a peer that did not still hash the same. Snapshots for
//!   rollback and resync always carry the full state.
//! * `reload_must_be_exact`: false for cores whose `load(save())` is allowed to differ in scheduler bookkeeping
//!   as long as replaying the frame from the loaded state is byte-identical (see `ReloadCheck::ReplayOnly`).

/// Core options to force while remote play is running.
pub fn netplay_options(core_name: &str) -> &'static [(&'static str, &'static str)] {
    match core_name {
        // Patched in scripts/patches/mgba.sh: fixed epoch clock, no turbo buttons.
        "mGBA" => &[("mgba_parlor_netplay", "enabled")],
        // Patched in scripts/patches/stella.sh: constant power-on seed (the clock seeded the RAM contents).
        "Stella 2023" => &[("stella_parlor_netplay", "enabled")],
        // Mesen-S: RAM power-on contents default to random values (different on every start and on every peer).
        "Mesen-S" => &[("mesen-s_ramstate", "All 0s")],
        _ => &[],
    }
}

fn zero(state: &mut [u8], from: usize, to: usize) {
    let to = to.min(state.len());
    if from < to {
        state[from..to].fill(0);
    }
}

/// Appends the canonical (game-visible) bytes of `state`.
pub fn canonical(core_name: &str, state: &[u8], out: &mut Vec<u8>) {
    let start = out.len();
    out.extend_from_slice(state);
    let s = &mut out[start..];
    if core_name == "mGBA" && s.len() >= 4 {
        let magic = u32::from_le_bytes([s[0], s[1], s[2], s[3]]);
        if magic & 0xFF00_0000 != 0x0100_0000 {
            // Game Boy / Color: serialization layout in mgba/internal/gb/serialize.h.
            // The sound generator's private state (channel timers, envelope/sweep position, filter charge, next
            // sample time) and the rendered sample buffer. The game cannot observe these except through the
            // NR52 channel-on bits; RAM, VRAM, registers and CPU state stay in the hash.
            zero(s, 0x48, 0xB4);
            zero(s, 0x1D8, 0x260);
            if s.len() > 0x44 && s[0x44] & 0x08 == 0 {
                zero(s, 0x3C, 0x40); // "EI pending in N cycles" is a stale leftover while no EI is pending
            }
            if s.len() > 0x326 {
                s[0x326] &= 0xF0; // NR52 low nibble: "channel N is playing" status bits derived from that state
            }
        }
    }
    if core_name == "Gearsystem" && (s.len() == 201_933 || s.len() == 201_970) {
        // SMS / Game Gear states: two 32-bit audio clocks (the sound chip's elapsed-cycle counters, at 0x29448 and
        // 0x29478) are stored before they are advanced for the frame, so a reload re-saves them one frame later.
        // They only time the sample buffer; the CPU, VDP, RAM and mapper state is hashed in full.
        zero(s, 0x29448, 0x2944C);
        zero(s, 0x29478, 0x2947C);
    }
    if core_name == "ProSystem" && s.len() > 61 + 0x2200 {
        // Atari 7800 (layout in prosystem_Save): CPU stack pointer at byte 57, 16 KB of RAM from byte 61. Bytes at or
        // below the stack pointer are dead stack (old return addresses and flags); an interrupt that lands on a
        // different instruction of an idle loop leaves different leftovers there although nothing can read them.
        let sp = s[57] as usize;
        for page in [0x100usize, 0x2100] {
            zero(s, 61 + page, 61 + page + sp + 1);
        }
    }
}

/// Whether `load(save())` has to reproduce the saved bytes exactly for the strict sync-test.
pub fn reload_must_be_exact(core_name: &str) -> bool {
    let _ = core_name;
    true
}
