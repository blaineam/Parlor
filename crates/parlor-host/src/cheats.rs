// SPDX-License-Identifier: AGPL-3.0-or-later
//! Cheat codes: libretro `.cht` files, per-system code formats, and the memory-poke fallback.
//!
//! Two ways to apply a code (see docs/ACHIEVEMENTS.md and docs/CHEATS.md):
//! 1. **Native**: hand the raw code string to the core's `retro_cheat_set` (mGBA, FCEUmm, bsnes and
//!    PCSX-ReARMed decode GameShark / Action Replay / Game Genie themselves). Only used for cores we
//!    know implement it (`native_core`), because many cores export a no-op stub.
//! 2. **Poke**: we decode RAM-write codes ourselves and write the bytes after every frame, the way
//!    the real devices did. ROM-patching codes (every Game Genie) cannot be poked and are native-only.
use std::collections::BTreeMap;

// ---------------------------------------------------------------- .cht files

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ChtEntry {
    pub desc: String,
    pub code: String,
    pub enabled: bool,
}

fn unquote(v: &str) -> String {
    let v = v.trim();
    let v = v.strip_prefix('"').unwrap_or(v);
    let v = v.strip_suffix('"').unwrap_or(v);
    v.to_string()
}

/// Parses a libretro-database `.cht` (RetroArch cheat file): `cheats = N`, then
/// `cheatN_desc`, `cheatN_code`, `cheatN_enable` keys. Unknown keys and malformed lines are ignored;
/// entries without a code are dropped.
pub fn parse_cht(text: &str) -> Vec<ChtEntry> {
    let mut map: BTreeMap<usize, (String, String, bool)> = BTreeMap::new();
    for raw in text.lines() {
        let line = raw.trim().trim_start_matches('\u{feff}');
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        let Some((k, v)) = line.split_once('=') else { continue };
        let k = k.trim();
        let Some(rest) = k.strip_prefix("cheat") else { continue };
        let digits: String = rest.chars().take_while(|c| c.is_ascii_digit()).collect();
        let Ok(n) = digits.parse::<usize>() else { continue };
        let field = &rest[digits.len()..];
        let e = map.entry(n).or_default();
        match field {
            "_desc" => e.0 = unquote(v),
            "_code" => e.1 = unquote(v),
            "_enable" => e.2 = unquote(v).eq_ignore_ascii_case("true"),
            _ => {}
        }
    }
    map.into_values().filter(|(_, c, _)| !c.is_empty()).map(|(desc, code, enabled)| ChtEntry { desc, code, enabled }).collect()
}

/// Writes entries back out in the same format (lossless for the three fields we keep).
pub fn write_cht(entries: &[ChtEntry]) -> String {
    let mut s = format!("cheats = {}\n\n", entries.len());
    for (i, e) in entries.iter().enumerate() {
        s.push_str(&format!(
            "cheat{i}_desc = \"{}\"\ncheat{i}_code = \"{}\"\ncheat{i}_enable = {}\n\n",
            e.desc.replace('"', "'"),
            e.code,
            e.enabled
        ));
    }
    s
}

// ---------------------------------------------------------------- formats

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Format {
    GameGenieNes,
    GameGenieSnes,
    GameGenieGb,
    GameGenieGenesis,
    ParSnes,
    GameSharkGb,
    ActionReplayGba,
    ActionReplayGenesis,
    GameSharkPsx,
    GameSharkN64,
    RawNes,
    Unknown,
}

impl Format {
    pub fn label(self) -> &'static str {
        match self {
            Format::GameGenieNes | Format::GameGenieSnes | Format::GameGenieGb | Format::GameGenieGenesis => "Game Genie",
            Format::ParSnes => "Pro Action Replay",
            Format::GameSharkGb | Format::GameSharkPsx | Format::GameSharkN64 => "GameShark",
            Format::ActionReplayGba | Format::ActionReplayGenesis => "Action Replay",
            Format::RawNes => "Raw address:value",
            Format::Unknown => "Unknown",
        }
    }
}

/// Lines of a multi-line code (`+` separated in `.cht`), whitespace-trimmed.
pub fn split_lines(code: &str) -> Vec<String> {
    // Community files sometimes prefix hex codes with '$'.
    code.split(['+', '\n', ';']).map(|l| l.trim().replace('$', "")).map(|l| l.trim().to_string()).filter(|l| !l.is_empty()).collect()
}

fn all_hex(s: &str) -> bool {
    !s.is_empty() && s.bytes().all(|b| b.is_ascii_hexdigit())
}

const NES_GG: &str = "APZLGITYEOXUKSVN";
const SNES_GG: &str = "DF4709156BC8A23E";
const GEN_GG: &str = "ABCDEFGHJKLMNPRSTVWXYZ0123456789";

/// Classifies one line of code for a system id ("nes", "snes", "gb", "gbc", "gba", "genesis", "psx", "n64").
pub fn detect(system: &str, line: &str) -> Format {
    let l = line.trim().to_ascii_uppercase();
    let compact: String = l.chars().filter(|c| !c.is_whitespace()).collect();
    match system {
        "nes" => {
            if (compact.len() == 6 || compact.len() == 8) && compact.chars().all(|c| NES_GG.contains(c)) {
                Format::GameGenieNes
            } else if compact.contains(':') && compact.split([':', '?']).all(all_hex) {
                Format::RawNes
            } else {
                Format::Unknown
            }
        }
        "snes" => {
            if let Some((a, b)) = compact.split_once('-') {
                if a.len() == 4 && b.len() == 4 && compact.chars().filter(|c| *c != '-').all(|c| SNES_GG.contains(c)) {
                    return Format::GameGenieSnes;
                }
                return Format::Unknown;
            }
            if compact.len() == 8 && all_hex(&compact) {
                Format::ParSnes
            } else {
                Format::Unknown
            }
        }
        "gb" | "gbc" => {
            if compact.len() == 8 && all_hex(&compact) {
                Format::GameSharkGb
            } else if compact.contains('-') && compact.split('-').all(|p| p.len() == 3 && all_hex(p)) && matches!(compact.split('-').count(), 2 | 3) {
                Format::GameGenieGb
            } else {
                Format::Unknown
            }
        }
        "gba" => {
            let h: String = compact.chars().filter(|c| *c != '-').collect();
            if h.len() == 16 && all_hex(&h) {
                Format::ActionReplayGba
            } else {
                Format::Unknown
            }
        }
        "genesis" => {
            if let Some((a, b)) = compact.split_once(':') {
                if a.len() == 6 && (b.len() == 2 || b.len() == 4) && all_hex(a) && all_hex(b) {
                    return Format::ActionReplayGenesis;
                }
            }
            if let Some((a, b)) = compact.split_once('-') {
                if a.len() == 4 && b.len() == 4 && compact.chars().filter(|c| *c != '-').all(|c| GEN_GG.contains(c)) {
                    return Format::GameGenieGenesis;
                }
            }
            Format::Unknown
        }
        "psx" => {
            if compact.len() == 12 && all_hex(&compact) {
                Format::GameSharkPsx
            } else {
                Format::Unknown
            }
        }
        "n64" => {
            if compact.len() == 12 && all_hex(&compact) {
                Format::GameSharkN64
            } else {
                Format::Unknown
            }
        }
        _ => Format::Unknown,
    }
}

// ---------------------------------------------------------------- decoding

/// Decoded NES Game Genie code (a ROM patch; shown in the UI, applied natively).
#[derive(Debug, PartialEq, Eq)]
pub struct NesGenie {
    pub addr: u16,
    pub value: u8,
    pub compare: Option<u8>,
}

/// Standard 6/8-letter NES Game Genie decode (APZLGITYEOXUKSVN, see the nesdev wiki).
pub fn decode_nes_genie(code: &str) -> Option<NesGenie> {
    let n: Vec<u16> = code.trim().to_ascii_uppercase().chars().map(|c| NES_GG.find(c).map(|i| i as u16)).collect::<Option<_>>()?;
    if n.len() != 6 && n.len() != 8 {
        return None;
    }
    let addr = 0x8000 | ((n[3] & 7) << 12) | ((n[5] & 7) << 8) | ((n[4] & 8) << 8) | ((n[2] & 7) << 4) | ((n[1] & 8) << 4) | (n[4] & 7) | (n[3] & 8);
    if n.len() == 6 {
        let value = (((n[1] & 7) << 4) | ((n[0] & 8) << 4) | (n[0] & 7) | (n[5] & 8)) as u8;
        Some(NesGenie { addr, value, compare: None })
    } else {
        let value = (((n[1] & 7) << 4) | ((n[0] & 8) << 4) | (n[0] & 7) | (n[7] & 8)) as u8;
        let compare = (((n[7] & 7) << 4) | ((n[6] & 8) << 4) | (n[6] & 7) | (n[5] & 8)) as u8;
        Some(NesGenie { addr, value, compare: Some(compare) })
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Cond {
    pub addr: u32,
    pub value: u32,
    pub size: u8,
    pub equal: bool,
}

/// One RAM write, optionally guarded by a comparison, applied every frame.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Patch {
    pub addr: u32,
    pub value: u32,
    pub size: u8,
    pub cond: Option<Cond>,
    pub big_endian: bool,
}

enum Op {
    Write(Patch),
    /// Guards the *next* write.
    If(Cond),
}

fn hex(s: &str) -> Option<u32> {
    u32::from_str_radix(s, 16).ok()
}

fn decode_line(system: &str, fmt: Format, line: &str) -> Result<Op, String> {
    let c: String = line.chars().filter(|c| !c.is_whitespace() && *c != '-').collect::<String>().to_ascii_uppercase();
    let w = |addr, value, size, be| Op::Write(Patch { addr, value, size, cond: None, big_endian: be });
    match fmt {
        Format::GameSharkGb => {
            let ty = hex(&c[0..2]).ok_or("bad hex")?;
            if ty != 0x01 {
                return Err(format!("GameShark type {:02X} is not a plain RAM write", ty));
            }
            let value = hex(&c[2..4]).ok_or("bad hex")?;
            let addr = hex(&c[6..8]).ok_or("bad hex")? << 8 | hex(&c[4..6]).ok_or("bad hex")?;
            Ok(w(addr, value, 1, false))
        }
        Format::ActionReplayGba => {
            let a = hex(&c[0..8]).ok_or("bad hex")?;
            let v = hex(&c[8..16]).ok_or("bad hex")?;
            let addr = a & 0x0FFF_FFFF;
            match a >> 28 {
                0 => Ok(w(addr, v & 0xFF, 1, false)),
                1 => Ok(w(addr, v & 0xFFFF, 2, false)),
                2 => Ok(w(addr, v, 4, false)),
                t => Err(format!("Action Replay type {t:X} is encrypted or conditional; only the core can run it")),
            }
        }
        Format::ParSnes => {
            let addr = hex(&c[0..6]).ok_or("bad hex")?;
            let value = hex(&c[6..8]).ok_or("bad hex")?;
            if (0x7E0000..0x800000).contains(&addr) {
                Ok(w(addr, value, 1, false))
            } else {
                Err("address is ROM; Pro Action Replay ROM patches need the core".into())
            }
        }
        Format::ActionReplayGenesis => {
            let (a, v) = c.split_once(':').ok_or("missing ':'")?;
            let addr = hex(a).ok_or("bad hex")?;
            if addr < 0xFF0000 {
                return Err("address is ROM; needs the core".into());
            }
            Ok(w(addr, hex(v).ok_or("bad hex")?, (v.len() / 2) as u8, true))
        }
        Format::RawNes => {
            let (left, v) = c.split_once(':').ok_or("missing ':'")?;
            let (a, cmp) = match left.split_once('?') {
                Some((a, cmp)) => (a, Some(cmp)),
                None => (left, None),
            };
            let addr = hex(a).ok_or("bad hex")?;
            if addr >= 0x8000 {
                return Err("address is ROM; needs the core".into());
            }
            let cond = cmp.map(|cm| Cond { addr, value: hex(cm).unwrap_or(0), size: 1, equal: true });
            Ok(Op::Write(Patch { addr, value: hex(v).ok_or("bad hex")?, size: 1, cond, big_endian: false }))
        }
        Format::GameSharkPsx => {
            let ty = hex(&c[0..2]).ok_or("bad hex")?;
            let addr = (0x8000_0000 | hex(&c[2..8]).ok_or("bad hex")?) & 0x1FFF_FFFF;
            let val = hex(&c[8..12]).ok_or("bad hex")?;
            match ty {
                0x30 => Ok(w(addr, val & 0xFF, 1, false)),
                0x80 => Ok(w(addr, val, 2, false)),
                0xD0 => Ok(Op::If(Cond { addr, value: val, size: 2, equal: true })),
                0xD1 => Ok(Op::If(Cond { addr, value: val, size: 2, equal: false })),
                0xE0 => Ok(Op::If(Cond { addr, value: val & 0xFF, size: 1, equal: true })),
                0xE1 => Ok(Op::If(Cond { addr, value: val & 0xFF, size: 1, equal: false })),
                t => Err(format!("GameShark type {t:02X} is not supported by the poke fallback")),
            }
        }
        Format::GameSharkN64 => {
            let ty = hex(&c[0..2]).ok_or("bad hex")?;
            let addr = hex(&c[2..8]).ok_or("bad hex")? & 0x00FF_FFFF;
            let val = hex(&c[8..12]).ok_or("bad hex")?;
            match ty {
                0x80 => Ok(w(addr, val & 0xFF, 1, true)),
                0x81 => Ok(w(addr, val, 2, true)),
                0xD0 => Ok(Op::If(Cond { addr, value: val & 0xFF, size: 1, equal: true })),
                0xD1 => Ok(Op::If(Cond { addr, value: val, size: 2, equal: true })),
                0xD2 => Ok(Op::If(Cond { addr, value: val & 0xFF, size: 1, equal: false })),
                0xD3 => Ok(Op::If(Cond { addr, value: val, size: 2, equal: false })),
                t => Err(format!("GameShark type {t:02X} is not supported by the poke fallback")),
            }
        }
        _ => {
            let _ = system;
            Err("Game Genie codes patch ROM; only a core with cheat support can apply them".into())
        }
    }
}

/// Decodes a possibly multi-line code into per-frame RAM patches.
pub fn decode_patches(system: &str, code: &str) -> Result<Vec<Patch>, String> {
    let mut out = Vec::new();
    let mut pending: Option<Cond> = None;
    for line in split_lines(code) {
        let fmt = detect(system, &line);
        if fmt == Format::Unknown {
            return Err(format!("\"{line}\" is not a valid {system} code"));
        }
        match decode_line(system, fmt, &line)? {
            Op::If(c) => pending = Some(c),
            Op::Write(mut p) => {
                if p.cond.is_none() {
                    p.cond = pending.take();
                }
                out.push(p);
            }
        }
    }
    if out.is_empty() {
        return Err("no writes".into());
    }
    Ok(out)
}

/// Base address of the core's `RETRO_MEMORY_SYSTEM_RAM` in the console's address space, used only
/// when the core gave no memory map.
pub fn system_ram_base(system: &str) -> Option<usize> {
    match system {
        "nes" => Some(0),
        "snes" => Some(0x7E0000),
        "gb" | "gbc" => Some(0xC000),
        "genesis" => Some(0xFF0000),
        "psx" | "n64" => Some(0),
        "gba" => Some(0x0300_0000),
        _ => None,
    }
}

/// Cores that implement `retro_cheat_set` for the given system (matched on `retro_system_info.library_name`).
pub fn native_core(core_name: &str, system: &str) -> bool {
    let n = core_name.to_ascii_lowercase();
    match system {
        "gb" | "gbc" | "gba" => n == "mgba",
        "nes" => n == "fceumm",
        "snes" => n == "bsnes",
        "psx" => n.starts_with("pcsx"),
        _ => false,
    }
}

#[derive(Debug, PartialEq, Eq)]
pub enum Plan {
    Native(String),
    Poke(Vec<Patch>),
    Unsupported(String),
}

pub fn plan(core_name: &str, system: &str, code: &str) -> Plan {
    let lines = split_lines(code);
    if lines.is_empty() {
        return Plan::Unsupported("empty code".into());
    }
    if let Some(bad) = lines.iter().find(|l| detect(system, l) == Format::Unknown) {
        return Plan::Unsupported(format!("\"{bad}\" is not a valid {system} code"));
    }
    if native_core(core_name, system) {
        return Plan::Native(lines.join("+"));
    }
    match decode_patches(system, code) {
        Ok(p) => Plan::Poke(p),
        Err(e) => Plan::Unsupported(e),
    }
}

// ---------------------------------------------------------------- engine

/// Holds the poke-mode cheats of one open core and re-applies them after each frame.
#[derive(Default)]
pub struct Engine {
    active: BTreeMap<u32, (Vec<Patch>, Option<usize>)>,
}

impl Engine {
    pub fn set(&mut self, index: u32, patches: Vec<Patch>, ram_base: Option<usize>) {
        self.active.insert(index, (patches, ram_base));
    }
    pub fn remove(&mut self, index: u32) {
        self.active.remove(&index);
    }
    pub fn clear(&mut self) {
        self.active.clear();
    }
    pub fn is_empty(&self) -> bool {
        self.active.is_empty()
    }

    fn bytes(v: u32, size: u8, be: bool) -> Vec<u8> {
        let le = v.to_le_bytes();
        let mut b: Vec<u8> = le[..size as usize].to_vec();
        if be {
            b.reverse();
        }
        b
    }

    pub fn apply(&self, host: &crate::host::Host) {
        for (patches, base) in self.active.values() {
            for p in patches {
                if let Some(c) = p.cond {
                    let mut buf = vec![0u8; c.size as usize];
                    if !host.peek(c.addr as usize, &mut buf, *base) {
                        continue;
                    }
                    if p.big_endian {
                        buf.reverse();
                    }
                    let mut cur = 0u32;
                    for (i, b) in buf.iter().enumerate() {
                        cur |= (*b as u32) << (8 * i);
                    }
                    if (cur == c.value) != c.equal {
                        continue;
                    }
                }
                host.poke(p.addr as usize, &Self::bytes(p.value, p.size, p.big_endian), *base);
            }
        }
    }
}

// ---------------------------------------------------------------- applying to an open core

/// Enables or disables cheat slot `index` on an open core, the way `ph_cheat_set` does for the C ABI (the desktop app
/// calls this directly). Returns 1 when the core applies the code itself, 2 when the engine pokes memory every frame
/// (call `Engine::apply` after each frame), 0 when it cannot be applied or when disabling.
/// `force_poke` never uses the core's own cheat interface.
pub fn set_slot(engine: &mut Engine, host: &crate::host::Host, index: u32, enabled: bool, system: &str, code: &str, force_poke: bool) -> u8 {
    engine.remove(index);
    if !enabled {
        // Native cores have no per-slot "forget"; disabling is the documented way.
        host.native_cheat_set(index, false, code);
        return 0;
    }
    let name = if force_poke { String::new() } else { host.name.clone() };
    match plan(&name, system, code) {
        Plan::Native(c) => u8::from(host.native_cheat_set(index, true, &c)),
        Plan::Poke(p) => {
            engine.set(index, p, system_ram_base(system));
            2
        }
        Plan::Unsupported(_) => 0,
    }
}

/// Removes every cheat, native and poked.
pub fn clear_all(engine: &mut Engine, host: &crate::host::Host) {
    engine.clear();
    host.native_cheat_reset();
}

/// The system ids the cheat tools understand (the same set the Apple app offers cheats for).
pub fn supported_system(system: &str) -> bool {
    matches!(system, "nes" | "snes" | "gb" | "gbc" | "gba" | "genesis" | "psx" | "n64")
}

// ---------------------------------------------------------------- JSON for the C ABI

fn esc(s: &str) -> String {
    let mut o = String::with_capacity(s.len() + 2);
    for c in s.chars() {
        match c {
            '"' => o.push_str("\\\""),
            '\\' => o.push_str("\\\\"),
            '\n' => o.push_str("\\n"),
            '\r' => o.push_str("\\r"),
            '\t' => o.push_str("\\t"),
            c if (c as u32) < 0x20 => o.push_str(&format!("\\u{:04x}", c as u32)),
            c => o.push(c),
        }
    }
    o
}

pub fn cht_to_json(entries: &[ChtEntry]) -> String {
    let items: Vec<String> =
        entries.iter().map(|e| format!("{{\"desc\":\"{}\",\"code\":\"{}\",\"enabled\":{}}}", esc(&e.desc), esc(&e.code), e.enabled)).collect();
    format!("[{}]", items.join(","))
}

/// `{"valid":bool,"format":"GameShark","error":"...","writes":N}` for the editor UI.
pub fn analyze_json(core_name: &str, system: &str, code: &str) -> String {
    let lines = split_lines(code);
    let fmt = lines.first().map(|l| detect(system, l)).unwrap_or(Format::Unknown);
    let (valid, mode, err) = match plan(core_name, system, code) {
        Plan::Native(_) => (true, "core", String::new()),
        Plan::Poke(_) => (true, "poke", String::new()),
        Plan::Unsupported(e) => (fmt != Format::Unknown && lines.iter().all(|l| detect(system, l) != Format::Unknown), "none", e),
    };
    format!("{{\"valid\":{valid},\"format\":\"{}\",\"mode\":\"{mode}\",\"error\":\"{}\"}}", fmt.label(), esc(&err))
}

#[cfg(test)]
mod tests {
    use super::*;

    const CHT: &str = "cheats = 3\n\ncheat0_desc = \"Infinite Lives\"\ncheat0_code = \"01630AC0\"\ncheat0_enable = false\n\ncheat1_desc = \"Max \\\"Gold\\\" x\"\ncheat1_code = \"0163C0C0+0199C1C0\"\ncheat1_enable = true\n\ncheat2_desc = \"empty\"\ncheat2_code = \"\"\ncheat2_enable = false\n";

    #[test]
    fn cht_roundtrip() {
        let e = parse_cht(CHT);
        assert_eq!(e.len(), 2, "entries without a code are dropped");
        assert_eq!(e[0].desc, "Infinite Lives");
        assert_eq!(e[0].code, "01630AC0");
        assert!(!e[0].enabled && e[1].enabled);
        assert_eq!(parse_cht(&write_cht(&e[..1])), e[..1].to_vec());
    }

    #[test]
    fn cht_tolerates_garbage_and_bom() {
        let e = parse_cht("\u{feff}cheats = 1\r\n# comment\r\nnonsense\r\ncheat0_desc = \"x\"\r\ncheat0_code = \"AAAA:BB\"\r\ncheat0_enable = TRUE\r\n");
        assert_eq!(e, vec![ChtEntry { desc: "x".into(), code: "AAAA:BB".into(), enabled: true }]);
    }

    #[test]
    fn nes_game_genie_known_vectors() {
        // From the nesdev wiki worked examples.
        assert_eq!(decode_nes_genie("GOSSIP"), Some(NesGenie { addr: 0xD1DD, value: 0x14, compare: None }));
        assert_eq!(decode_nes_genie("SXIOPO"), Some(NesGenie { addr: 0x91D9, value: 0xAD, compare: None }));
        assert_eq!(decode_nes_genie("sxiopo"), decode_nes_genie("SXIOPO"));
        assert!(decode_nes_genie("QQQQQQ").is_none());
        // Eight-letter form carries a compare byte.
        let g = decode_nes_genie("GOSSIPAA").unwrap();
        assert_eq!(g.addr, 0xD1DD);
        assert!(g.compare.is_some());
    }

    #[test]
    fn detects_formats_per_system() {
        assert_eq!(detect("nes", "GOSSIP"), Format::GameGenieNes);
        assert_eq!(detect("nes", "07F1:63"), Format::RawNes);
        assert_eq!(detect("snes", "ZZZZ-ZZZZ"), Format::Unknown, "'Z' is not in the SNES alphabet");
        assert_eq!(detect("snes", "DF4D-0709"), Format::GameGenieSnes);
        assert_eq!(detect("snes", "7E0DBE63"), Format::ParSnes);
        assert_eq!(detect("gb", "0163D0C0"), Format::GameSharkGb);
        assert_eq!(detect("gb", "00A-17F-3B5"), Format::GameGenieGb);
        assert_eq!(detect("gba", "02000000 00000063"), Format::ActionReplayGba);
        assert_eq!(detect("genesis", "FFFE20:0009"), Format::ActionReplayGenesis);
        assert_eq!(detect("genesis", "SCRA-BJX0"), Format::GameGenieGenesis);
        assert_eq!(detect("psx", "800A1B2C 00FF"), Format::GameSharkPsx);
        assert_eq!(detect("n64", "8133B21E 0001"), Format::GameSharkN64);
        assert_eq!(detect("atari2600", "01630AC0"), Format::Unknown);
    }

    #[test]
    fn decodes_ram_writes() {
        // GB GameShark: 01 VV LL HH -> write VV at HHLL.
        assert_eq!(decode_patches("gb", "0163D0C0").unwrap(), vec![Patch { addr: 0xC0D0, value: 0x63, size: 1, cond: None, big_endian: false }]);
        assert_eq!(decode_patches("gb", "0163D0C0+0199D1C0").unwrap().len(), 2);
        // GBA Action Replay raw 8/16/32-bit writes.
        let p = decode_patches("gba", "02000100 00000063+12000200 00001234+22000300 DEADBEEF").unwrap();
        assert_eq!((p[0].addr, p[0].value, p[0].size), (0x02000100, 0x63, 1));
        assert_eq!((p[1].addr, p[1].value, p[1].size), (0x02000200, 0x1234, 2));
        assert_eq!((p[2].addr, p[2].value, p[2].size), (0x02000300, 0xDEADBEEF, 4));
        assert!(decode_patches("gba", "E2000000 00000000").is_err(), "encrypted/conditional types stay native-only");
        // SNES PAR: RAM only.
        assert_eq!(decode_patches("snes", "7E0DBE63").unwrap()[0].addr, 0x7E0DBE);
        assert!(decode_patches("snes", "00FFC063").is_err());
        // Genesis AR byte and word.
        let g = decode_patches("genesis", "FFFE20:0009+FFFE22:63").unwrap();
        assert_eq!((g[0].size, g[1].size, g[0].big_endian), (2, 1, true));
        assert!(decode_patches("genesis", "000200:0001").is_err());
        // PSX: 8-bit/16-bit and a conditional guarding the next write.
        let ps = decode_patches("psx", "D00A1000 0001+800A1B2C 00FF+300A1B2E 0063").unwrap();
        assert_eq!(ps.len(), 2);
        assert_eq!(ps[0].addr, 0x000A1B2C);
        assert_eq!(ps[0].cond, Some(Cond { addr: 0x000A1000, value: 1, size: 2, equal: true }));
        assert_eq!(ps[1].cond, None, "a condition only guards the next line");
        // N64.
        let n = decode_patches("n64", "8133B21E 0001").unwrap();
        assert_eq!((n[0].addr, n[0].size, n[0].big_endian), (0x33B21E, 2, true));
        // NES raw with compare.
        let r = decode_patches("nes", "0075?05:09").unwrap();
        assert_eq!(r[0].cond.unwrap().value, 5);
        assert!(decode_patches("nes", "GOSSIP").is_err(), "Game Genie cannot be poked");
    }

    #[test]
    fn plans_prefer_native_cores() {
        assert_eq!(plan("mGBA", "gb", "0163D0C0+0199D1C0"), Plan::Native("0163D0C0+0199D1C0".into()));
        assert!(matches!(plan("FCEUmm", "nes", "GOSSIP"), Plan::Native(_)));
        assert!(matches!(plan("Gambatte", "gb", "0163D0C0"), Plan::Poke(_)));
        assert!(matches!(plan("Gambatte", "gb", "00A-17F-3B5"), Plan::Unsupported(_)));
        assert!(matches!(plan("mGBA", "gb", "zzzz"), Plan::Unsupported(_)));
        assert!(matches!(plan("Stella", "atari2600", "0163D0C0"), Plan::Unsupported(_)));
    }

    #[test]
    fn dollar_prefixed_community_codes() {
        // Real entry from libretro-database cht/Nintendo - Game Boy/1942.cht
        assert_eq!(split_lines("$0D2AC4EF"), vec!["0D2AC4EF".to_string()]);
        assert_eq!(detect("gb", "0D2AC4EF"), Format::GameSharkGb);
    }

    #[test]
    fn json_is_escaped() {
        let j = cht_to_json(&[ChtEntry { desc: "a \"b\"\n".into(), code: "X".into(), enabled: true }]);
        assert_eq!(j, "[{\"desc\":\"a \\\"b\\\"\\n\",\"code\":\"X\",\"enabled\":true}]");
        assert!(analyze_json("mGBA", "gb", "0163D0C0").contains("\"mode\":\"core\""));
        assert!(analyze_json("Gambatte", "gb", "00A-17F-3B5").contains("\"valid\":true"));
    }
}
