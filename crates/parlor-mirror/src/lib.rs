// SPDX-License-Identifier: AGPL-3.0-or-later
//! Parlor mirror: a serverless, multi-writer sync format for plain synced folders. See docs/MIRROR.md.
pub mod codec;
pub mod crypto;
pub mod error;
pub mod ffi;
pub mod manifest;
pub mod mirror;
pub mod storage;
pub mod testkit;
pub mod types;

pub use error::{MirrorError, Result};
pub use mirror::{Config, Mirror, Outcome, Put, RefreshReport, VerifyReport, WriteOp};
pub use storage::{FsStorage, Storage};
pub use types::{Decision, Op, Policy, Record};
