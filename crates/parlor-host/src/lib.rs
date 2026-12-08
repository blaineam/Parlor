// SPDX-License-Identifier: AGPL-3.0-or-later
//! parlor-host: a libretro *frontend* with a C ABI.
//!
//! libretro cores are C libraries with process-global state and plain C callbacks without a
//! user-data pointer, so exactly one core can be open per process. The API takes an opaque
//! `PHCore*` anyway so callers do not depend on that, and so a future multi-process or
//! duplicated-framework scheme (run-ahead, netplay resim) can lift the limit.

pub mod bundled;
pub mod cheats;
pub mod core_defaults;
#[doc(hidden)]
pub mod ffi;
#[doc(hidden)]
pub mod ffi_cheevos;
mod host;
pub mod options;
pub mod hostmem;
pub mod rewind;
mod netplay_ffi;
/// The mirror C ABI (pm_*) rides in this static library so Apple targets link one Rust archive.
pub use parlor_mirror::ffi as mirror_ffi;
/// The remote-seat C ABI (pr_*): WebRTC host for browser guests. Same single-archive reason.
pub use parlor_remote::ffi as remote_ffi;
pub mod netplay;
pub mod netplay_cores;

pub use host::{Frame, Host, HostError};
