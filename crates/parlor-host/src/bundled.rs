// SPDX-License-Identifier: AGPL-3.0-or-later
//! Where a desktop build finds its cores. Cores ship beside the executable in `cores/` and are loaded only from there
//! (never from a path the player supplies or a download: the same "no downloading code" rule as the stores), and only
//! ids in `scripts/shippable-cores.txt` count. The CI packaging step applies the same list to what it puts in the MSIX and zip.
use std::path::{Path, PathBuf};

/// `scripts/shippable-cores.txt`, compiled in so the app and the packaging step can never disagree about the list.
const SHIPPABLE: &str = include_str!("../../../scripts/shippable-cores.txt");

/// Every core id that may be packaged, in file order.
pub fn shippable_ids() -> Vec<&'static str> {
    SHIPPABLE.lines().map(str::trim).filter(|l| !l.is_empty() && !l.starts_with('#')).collect()
}

pub fn is_shippable(id: &str) -> bool {
    shippable_ids().contains(&id)
}

/// `<dir of the executable>/cores`.
pub fn cores_dir() -> Option<PathBuf> {
    std::env::current_exe().ok().and_then(|e| e.parent().map(|d| d.join("cores")))
}

/// The library file of a bundled core, when the id is shippable and the file exists in `cores/`.
pub fn bundled_core_path(id: &str) -> Option<PathBuf> {
    if !is_shippable(id) {
        return None;
    }
    let p = cores_dir()?.join(format!("{id}_libretro.{}", std::env::consts::DLL_EXTENSION));
    p.is_file().then_some(p)
}

/// True when `path` is a shippable core inside this executable's `cores/` folder: the only thing the app may load.
pub fn is_bundled_core_path(path: &Path) -> bool {
    let (Some(dir), Some(name)) = (cores_dir(), path.file_name().and_then(|n| n.to_str())) else { return false };
    let ext = format!("_libretro.{}", std::env::consts::DLL_EXTENSION);
    let (Some(id), Some(parent)) = (name.strip_suffix(&ext), path.parent()) else { return false };
    is_shippable(id) && parent == dir
}

/// Ids of the shippable cores that are present in `cores/` right now.
pub fn bundled_ids() -> Vec<&'static str> {
    shippable_ids().into_iter().filter(|id| bundled_core_path(id).is_some()).collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn list_has_the_launch_cores_and_no_blanks() {
        let ids = shippable_ids();
        assert!(ids.len() >= 26 && ids.contains(&"mgba") && ids.contains(&"bumperbash") && ids.contains(&"ppsspp"));
        assert!(ids.iter().all(|i| !i.is_empty() && !i.contains(' ')));
        assert!(!is_shippable("melonds") && !is_shippable("blastem"));
    }
    #[test]
    fn only_the_cores_folder_beside_the_exe_counts() {
        assert!(!is_bundled_core_path(Path::new("/tmp/mgba_libretro.so")));
        assert!(!is_bundled_core_path(Path::new("C:\\Users\\x\\Downloads\\mgba_libretro.dll")));
    }
}
