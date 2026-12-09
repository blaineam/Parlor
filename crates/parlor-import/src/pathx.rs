// SPDX-License-Identifier: AGPL-3.0-or-later
//! Helpers over '/'-separated relative paths with the same semantics as Foundation's NSString path methods.

pub fn base(p: &str) -> &str {
    p.rsplit('/').next().unwrap_or(p)
}

pub fn dir(p: &str) -> &str {
    match p.rfind('/') {
        Some(i) => &p[..i],
        None => "",
    }
}

/// Lower-case extension of the last component ("a.tar.gz" gives "gz"; ".hidden" and "a." give "").
pub fn ext(p: &str) -> String {
    let b = base(p);
    match b.rfind('.') {
        Some(i) if i > 0 => b[i + 1..].to_lowercase(),
        _ => String::new(),
    }
}

/// The last component without its extension.
pub fn stem(p: &str) -> &str {
    let b = base(p);
    match b.rfind('.') {
        Some(i) if i > 0 => &b[..i],
        _ => b,
    }
}

/// `path` with its extension removed (the folder part is kept).
pub fn without_ext(p: &str) -> &str {
    match p.rfind('.') {
        Some(i) if i > 0 && !p[i..].contains('/') && !p[..i].ends_with('/') => &p[..i],
        _ => p,
    }
}

/// Backslashes are path separators in cue sheets and playlists written on Windows.
pub fn slashes(s: &str) -> String {
    s.replace('\\', "/")
}
