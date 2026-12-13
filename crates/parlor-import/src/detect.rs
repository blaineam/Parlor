// SPDX-License-Identifier: AGPL-3.0-or-later
//! System detection by extension and header, and disc sniffing. Port of `Importer.detectSystem` and `ImportFiles.detectROM/sniffDisc`.
use crate::hash::head;
use crate::pathx::ext;
use crate::planner::looks_like_mega_drive_cartridge;
use crate::systems::{system, system_for_extension, System};
use std::fs::File;
use std::io::{Read, Seek, SeekFrom};
use std::path::Path;

/// Detects the system from the extension and, for ambiguous formats, from the file header.
pub fn detect_system(file_name: &str, data: &[u8]) -> Option<&'static System> {
    let e = ext(file_name);
    if e == "gb" || e == "gbc" {
        // CGB flag at 0x143: 0x80 = CGB-enhanced, 0xC0 = CGB-only.
        if data.len() > 0x143 && (data[0x143] == 0x80 || data[0x143] == 0xC0) {
            return system("gbc");
        }
        return system(if e == "gbc" { "gbc" } else { "gb" });
    }
    // Plain .bin is a Mega Drive cartridge dump when it carries the "SEGA" header at 0x100 (it is otherwise a CD track).
    if e == "bin" {
        return if looks_like_mega_drive_cartridge(data) { system("genesis") } else { None };
    }
    system_for_extension(&e)
}

/// Header-aware system detection for single-file ROMs (reads at most 512 bytes). Returns the system and the copier-header
/// bytes to skip when hashing.
pub fn detect_rom(path: &Path) -> Option<(&'static System, usize)> {
    let h = head(path, 0x200, 0);
    let name = path.file_name()?.to_string_lossy().into_owned();
    let sys = detect_system(&name, &h)?;
    // A .swf is a Flash movie only when it says so itself: a renamed file of another kind is not imported as one.
    if sys.id == "flash" && crate::flash::sniff(&h).is_none() {
        return None;
    }
    let size = std::fs::metadata(path).map(|m| m.len()).unwrap_or(0);
    let skip = match sys.id.as_str() {
        "nes" if h.len() >= 16 && h[..4] == [0x4E, 0x45, 0x53, 0x1A] => 16,
        "snes" if size % 1024 == 512 => 512,
        "lynx" if h.len() >= 64 && &h[..4] == b"LYNX" => 64,
        "atari7800" if h.len() >= 128 && h[1] == 0x41 => 128,
        _ => 0,
    };
    Some((sys, skip))
}

fn contains(hay: &[u8], needle: &[u8]) -> bool {
    hay.windows(needle.len()).any(|w| w == needle)
}

/// Disc system from content when the extension is ambiguous (.iso, .img, .cue/.bin; .chd stays on the registry answer).
pub fn sniff_disc(path: &Path) -> Option<&'static str> {
    let h = head(path, 0x9400, 0);
    if h.len() >= 4 && h[..4] == [0x00, 0x50, 0x42, 0x50] {
        return sniff_pbp(path, &h);
    }
    if contains(&h, b"PSP GAME") {
        return Some("psp");
    }
    if contains(&h, b"SEGA SEGASATURN") {
        return Some("saturn");
    }
    if contains(&h, b"SEGADISCSYSTEM") {
        return Some("segacd");
    }
    if contains(&h, b"PLAYSTATION") {
        return Some("psx");
    }
    None
}

/// `.pbp` is shared by PlayStation eboots (a PSISOIMG / PSTITLEIMG disc image in the DATA.PSAR section) and PSP homebrew /
/// game eboots (a PSP program, no PS1 disc image). Reads the PBP header (offset 0x24 = DATA.PSAR).
pub fn sniff_pbp(path: &Path, h: &[u8]) -> Option<&'static str> {
    if h.len() < 0x28 {
        return None;
    }
    let psar = u32::from_le_bytes([h[0x24], h[0x25], h[0x26], h[0x27]]) as u64;
    let mut f = File::open(path).ok()?;
    let size = f.seek(SeekFrom::End(0)).ok()?;
    if psar == 0 || psar + 16 > size {
        return Some("psp");
    }
    f.seek(SeekFrom::Start(psar)).ok()?;
    let mut tag = [0u8; 16];
    let n = f.read(&mut tag).ok()?;
    let tag = &tag[..n];
    Some(if tag.starts_with(b"PSISOIMG") || tag.starts_with(b"PSTITLEIMG") { "psx" } else { "psp" })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::zip::tests_support::tmp;

    #[test]
    fn extension_and_header_detection() {
        assert_eq!(detect_system("a.gba", &[]).unwrap().id, "gba");
        assert_eq!(detect_system("a.gb", &[]).unwrap().id, "gb");
        let mut cgb = vec![0u8; 0x150];
        cgb[0x143] = 0x80;
        assert_eq!(detect_system("a.gb", &cgb).unwrap().id, "gbc");
        assert_eq!(detect_system("a.gbc", &[]).unwrap().id, "gbc");
        let mut md = vec![0u8; 0x200];
        md[0x100..0x104].copy_from_slice(b"SEGA");
        assert_eq!(detect_system("a.bin", &md).unwrap().id, "genesis");
        assert!(detect_system("track01.bin", &[0u8; 0x200]).is_none());
        assert!(detect_system("a.xyz", &[]).is_none());
    }

    #[test]
    fn every_system_is_detectable_by_its_first_extension() {
        for s in crate::systems::systems() {
            let e = &s.extensions[0];
            let got = detect_system(&format!("game.{e}"), &[0u8; 0x200]).unwrap();
            // gb/gbc share mgba and extensions are unique per system in the registry
            assert_eq!(got.id, s.id, "extension .{e}");
        }
    }

    #[test]
    fn a_swf_must_carry_the_flash_signature() {
        let t = tmp("detect-swf");
        std::fs::write(t.join("real.swf"), crate::flash::tiny_swf(550, 400, [1, 2, 3], true)).unwrap();
        std::fs::write(t.join("fake.swf"), vec![0u8; 64]).unwrap();
        assert_eq!(detect_rom(&t.join("real.swf")).unwrap().0.id, "flash");
        assert!(detect_rom(&t.join("fake.swf")).is_none());
    }

    #[test]
    fn nes_header_is_skipped_and_discs_are_sniffed() {
        let t = tmp("detect");
        let mut nes = b"NES\x1a".to_vec();
        nes.resize(64, 0);
        std::fs::write(t.join("a.nes"), &nes).unwrap();
        let (s, skip) = detect_rom(&t.join("a.nes")).unwrap();
        assert_eq!((s.id.as_str(), skip), ("nes", 16));
        let mut iso = vec![0u8; 0x9000];
        iso[0x8000..0x8000 + 8].copy_from_slice(b"PSP GAME");
        std::fs::write(t.join("g.iso"), &iso).unwrap();
        assert_eq!(sniff_disc(&t.join("g.iso")), Some("psp"));
        iso[0x8000..0x8008].fill(0);
        iso[0x8008..0x8013].copy_from_slice(b"PLAYSTATION");
        std::fs::write(t.join("p.iso"), &iso).unwrap();
        assert_eq!(sniff_disc(&t.join("p.iso")), Some("psx"));
        // a PBP whose DATA.PSAR points at a PSISOIMG is a PlayStation game; one with no disc image is a PSP program
        let mut pbp = vec![0u8; 0x100];
        pbp[..4].copy_from_slice(&[0x00, 0x50, 0x42, 0x50]);
        pbp[0x24..0x28].copy_from_slice(&0x80u32.to_le_bytes());
        pbp[0x80..0x88].copy_from_slice(b"PSISOIMG");
        std::fs::write(t.join("a.pbp"), &pbp).unwrap();
        assert_eq!(sniff_disc(&t.join("a.pbp")), Some("psx"));
        pbp[0x80..0x88].copy_from_slice(b"\0PSP\0\0\0\0");
        std::fs::write(t.join("b.pbp"), &pbp).unwrap();
        assert_eq!(sniff_disc(&t.join("b.pbp")), Some("psp"));
    }
}
