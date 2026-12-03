// SPDX-License-Identifier: AGPL-3.0-or-later
//! Emulated-memory access for RetroAchievements and cheats: the core's `SET_MEMORY_MAPS`
//! descriptors (copied, so they outlive the call) plus `retro_get_memory_data` regions.
use crate::host::Host;
use libc::{c_char, c_uint, c_void, size_t};
use std::sync::Mutex;

pub const MEMORY_SAVE_RAM: u32 = 0;
pub const MEMORY_SYSTEM_RAM: u32 = 2;

/// `struct retro_memory_descriptor` (libretro.h, MIT).
#[repr(C)]
#[derive(Clone, Copy)]
pub struct MemDesc {
    pub flags: u64,
    pub ptr: *mut c_void,
    pub offset: size_t,
    pub start: size_t,
    pub select: size_t,
    pub disconnect: size_t,
    pub len: size_t,
    pub addrspace: *const c_char,
}

/// `struct retro_memory_map`.
#[repr(C)]
pub struct MemoryMap {
    pub descriptors: *const MemDesc,
    pub num_descriptors: c_uint,
}

struct Held {
    descs: Vec<MemDesc>,
    map: Box<MemoryMap>,
}
// SAFETY: raw pointers point into core-owned memory; access is serialized by the callers' threading contract.
unsafe impl Send for Held {}

static MAP: Mutex<Option<Held>> = Mutex::new(None);

/// Called from the environment callback. Copies the descriptor array.
pub(crate) fn set_memory_map(m: *const MemoryMap) -> bool {
    let mut g = MAP.lock().unwrap_or_else(|e| e.into_inner());
    if m.is_null() {
        *g = None;
        return true;
    }
    let m = unsafe { &*m };
    let descs: Vec<MemDesc> = if m.descriptors.is_null() { Vec::new() } else { unsafe { std::slice::from_raw_parts(m.descriptors, m.num_descriptors as usize) }.to_vec() };
    let mut held = Held { map: Box::new(MemoryMap { descriptors: std::ptr::null(), num_descriptors: descs.len() as c_uint }), descs };
    held.map.descriptors = held.descs.as_ptr();
    *g = Some(held);
    true
}

pub(crate) fn clear_memory_map() {
    *MAP.lock().unwrap_or_else(|e| e.into_inner()) = None;
}

/// Pointer to the retained `retro_memory_map`, or NULL if the core never provided one. Valid until the core closes.
pub fn memory_map_ptr() -> *const MemoryMap {
    MAP.lock().unwrap_or_else(|e| e.into_inner()).as_ref().map(|h| &*h.map as *const MemoryMap).unwrap_or(std::ptr::null())
}

impl Host {
    /// `retro_get_memory_data/size` for a RETRO_MEMORY_* id.
    pub fn memory_region(&self, id: u32) -> Option<(*mut u8, usize)> {
        let (p, n) = unsafe { ((self.fns.get_memory_data)(id), (self.fns.get_memory_size)(id)) };
        (!p.is_null() && n > 0).then_some((p as *mut u8, n))
    }

    /// Resolves a *core-space* address to host memory, through the memory map first, then (if given)
    /// `RETRO_MEMORY_SYSTEM_RAM` at `system_ram_base`. Returns the pointer and contiguous bytes available.
    pub fn resolve(&self, addr: usize, system_ram_base: Option<usize>) -> Option<(*mut u8, usize)> {
        if let Some(h) = MAP.lock().unwrap_or_else(|e| e.into_inner()).as_ref() {
            for d in &h.descs {
                if d.ptr.is_null() || d.len == 0 {
                    continue;
                }
                let hit = if d.select == 0 { addr >= d.start && addr < d.start + d.len } else { (d.start ^ addr) & d.select == 0 };
                if hit {
                    let rel = addr.wrapping_sub(d.start);
                    if rel < d.len {
                        return Some((unsafe { (d.ptr as *mut u8).add(d.offset + rel) }, d.len - rel));
                    }
                }
            }
        }
        let base = system_ram_base?;
        let (p, n) = self.memory_region(MEMORY_SYSTEM_RAM)?;
        let rel = addr.checked_sub(base)?;
        (rel < n).then(|| (unsafe { p.add(rel) }, n - rel))
    }

    pub fn poke(&self, addr: usize, bytes: &[u8], ram_base: Option<usize>) -> bool {
        match self.resolve(addr, ram_base) {
            Some((p, avail)) if avail >= bytes.len() => {
                unsafe { std::ptr::copy_nonoverlapping(bytes.as_ptr(), p, bytes.len()) };
                true
            }
            _ => false,
        }
    }

    pub fn peek(&self, addr: usize, out: &mut [u8], ram_base: Option<usize>) -> bool {
        match self.resolve(addr, ram_base) {
            Some((p, avail)) if avail >= out.len() => {
                unsafe { std::ptr::copy_nonoverlapping(p, out.as_mut_ptr(), out.len()) };
                true
            }
            _ => false,
        }
    }

    /// Core-native cheat interface. Returns false if the core has no `retro_cheat_set`.
    pub fn native_cheat_set(&self, index: u32, enabled: bool, code: &str) -> bool {
        let Some(f) = self.fns.cheat_set else { return false };
        let c = std::ffi::CString::new(code).unwrap_or_default();
        unsafe { f(index, enabled, c.as_ptr()) };
        true
    }
    pub fn native_cheat_reset(&self) {
        if let Some(f) = self.fns.cheat_reset {
            unsafe { f() }
        }
    }
}
