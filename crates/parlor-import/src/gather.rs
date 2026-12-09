// SPDX-License-Identifier: AGPL-3.0-or-later
//! Gathering files from folders and zips (port of `ImportFiles.gather`). Reads only what the user picked.
use crate::pathx::ext;
use crate::planner::DISC_EXTENSIONS;
use crate::zip::{Failure, ZipReader};
use std::collections::{BTreeMap, HashSet};
use std::path::{Path, PathBuf};

#[derive(Debug, Clone)]
pub struct Root {
    pub base: PathBuf,
    pub files: Vec<String>,
    /// Files already live in app-owned staging: move them instead of copying.
    pub is_staging: bool,
}

#[derive(Debug, Default)]
pub struct Gathered {
    pub roots: Vec<Root>,
    pub failures: Vec<(String, String)>,
}

/// Extensions worth pulling out of a zip.
pub fn wanted(rom_extensions: &HashSet<String>) -> HashSet<String> {
    let mut w = rom_extensions.clone();
    w.extend(DISC_EXTENSIONS.iter().map(|s| s.to_string()));
    w.insert("bin".into());
    w.insert("wav".into());
    w
}

fn walk(base: &Path, dir: &Path, out: &mut Vec<String>, cancel: &dyn Fn() -> bool, depth: usize) {
    if depth > 24 || cancel() {
        return;
    }
    let Ok(rd) = std::fs::read_dir(dir) else { return };
    let mut entries: Vec<_> = rd.flatten().collect();
    entries.sort_by_key(|e| e.file_name());
    for e in entries {
        let name = e.file_name().to_string_lossy().into_owned();
        if name.starts_with('.') {
            continue; // hidden files and folders
        }
        let Ok(ft) = e.file_type() else { continue };
        let p = e.path();
        if ft.is_dir() {
            walk(base, &p, out, cancel, depth + 1);
        } else if ft.is_file() {
            if let Ok(rel) = p.strip_prefix(base) {
                out.push(rel.components().map(|c| c.as_os_str().to_string_lossy()).collect::<Vec<_>>().join("/"));
            }
        }
    }
}

pub fn gather(inputs: &[PathBuf], rom_extensions: &HashSet<String>, staging: &Path, cancel: &dyn Fn() -> bool, on_phase: &dyn Fn(&str)) -> Gathered {
    let mut out = Gathered::default();
    let mut loose: BTreeMap<PathBuf, Vec<String>> = BTreeMap::new();
    let mut zips: Vec<(PathBuf, String)> = vec![];
    for input in inputs {
        if cancel() {
            return out;
        }
        let label = input.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default();
        let Ok(meta) = std::fs::metadata(input) else {
            out.failures.push((label, "Could not be read".into()));
            continue;
        };
        if meta.is_dir() {
            let mut rels = vec![];
            walk(input, input, &mut rels, cancel, 0);
            let mut files = vec![];
            for rel in rels {
                if ext(&rel) == "zip" {
                    zips.push((input.join(&rel), rel));
                } else {
                    files.push(rel);
                }
            }
            out.roots.push(Root { base: input.clone(), files, is_staging: false });
        } else if ext(&label) == "zip" {
            zips.push((input.clone(), label));
        } else {
            let parent = input.parent().map(|p| p.to_path_buf()).unwrap_or_default();
            loose.entry(parent).or_default().push(label);
        }
    }
    for (base, files) in loose {
        out.roots.push(Root { base, files, is_staging: false });
    }
    let want = wanted(rom_extensions);
    for (zip, name) in zips {
        if cancel() {
            return out;
        }
        on_phase(&format!("Unpacking {}", zip.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default()));
        match unpack(&zip, &want, staging, cancel) {
            Ok(Some(root)) => out.roots.push(root),
            Ok(None) => out.failures.push((name, "The archive has nothing Parlor can play".into())),
            Err(Failure::Cancelled) => return out,
            Err(e) => out.failures.push((name, e.to_string())),
        }
    }
    out
}

fn unpack(zip: &Path, want: &HashSet<String>, staging: &Path, cancel: &dyn Fn() -> bool) -> Result<Option<Root>, Failure> {
    let mut r = ZipReader::open(zip)?;
    let dest = staging.join(crate::library::new_uuid());
    std::fs::create_dir_all(&dest).map_err(|e| Failure::Io(e.to_string()))?;
    let mut rels = vec![];
    let mut total: u64 = 0;
    let entries = r.entries.clone();
    let result = (|| {
        for e in entries.iter().filter(|e| !e.is_directory()) {
            let Some(rel) = ZipReader::safe_relative_path(&e.name) else {
                // A path that escapes the folder is refused outright when it names something we would have unpacked.
                if want.contains(&ext(&e.name.replace('\\', "/"))) {
                    return Err(Failure::UnsafePath(e.name.clone()));
                }
                continue;
            };
            if rel.starts_with("__MACOSX/") || !want.contains(&ext(&rel)) {
                continue;
            }
            total += e.size;
            if total > r.limits.max_total_bytes {
                return Err(Failure::TooLarge(zip.display().to_string()));
            }
            r.extract(e, &dest, false, cancel)?;
            rels.push(rel);
        }
        Ok(())
    })();
    if let Err(e) = result {
        let _ = std::fs::remove_dir_all(&dest);
        return Err(e);
    }
    if rels.is_empty() {
        let _ = std::fs::remove_dir_all(&dest);
        return Ok(None);
    }
    Ok(Some(Root { base: dest, files: rels, is_staging: true }))
}
