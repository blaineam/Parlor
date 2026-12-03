// SPDX-License-Identifier: AGPL-3.0-or-later
use std::fmt;

#[derive(Debug, Clone, PartialEq)]
pub enum MirrorError {
    /// File exists but its bytes are not on this device yet (cloud placeholder). Retry after materializing.
    NotMaterialized(String),
    NotFound(String),
    Io(String),
    /// Folder is encrypted and no passphrase was given.
    PassphraseRequired,
    WrongPassphrase,
    /// The folder was written by a newer, incompatible format version.
    UnsupportedVersion(u32),
    Corrupt(String),
    /// Optimistic concurrency: the head moved since the caller looked.
    Conflict { head: Option<String> },
    BadArgument(String),
}

impl fmt::Display for MirrorError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::NotMaterialized(p) => write!(f, "not downloaded yet: {p}"),
            Self::NotFound(p) => write!(f, "not found: {p}"),
            Self::Io(m) => write!(f, "i/o error: {m}"),
            Self::PassphraseRequired => write!(f, "this mirror is encrypted; a passphrase is required"),
            Self::WrongPassphrase => write!(f, "wrong passphrase"),
            Self::UnsupportedVersion(v) => write!(f, "mirror format version {v} is newer than this app understands"),
            Self::Corrupt(m) => write!(f, "corrupt data: {m}"),
            Self::Conflict { head } => write!(f, "head changed (now {:?})", head),
            Self::BadArgument(m) => write!(f, "bad argument: {m}"),
        }
    }
}
impl std::error::Error for MirrorError {}
pub type Result<T> = std::result::Result<T, MirrorError>;
