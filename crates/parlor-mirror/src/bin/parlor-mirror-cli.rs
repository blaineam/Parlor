// SPDX-License-Identifier: AGPL-3.0-or-later
//! parlor-mirror-cli: inspect, verify and merge a Parlor mirror folder. Also the reference consumer a
//! Windows/Linux Parlor would link (the same `parlor_mirror` crate).
use parlor_mirror::{mirror::Config, FsStorage, Mirror, Op};
use std::sync::Arc;

fn usage() -> ! {
    eprintln!("usage: parlor-mirror-cli <inspect|verify|merge|read> <folder> [--passphrase P | --passphrase-env VAR] [--device ID] [item]\n  inspect  list devices and current items\n  verify   integrity check (segments, blobs, conflicted copies); exit 1 if unhealthy\n  merge    refresh, compact this device's own segments, garbage-collect old blobs\n  read     write the bytes of <item> to stdout");
    std::process::exit(2)
}

fn main() {
    let a: Vec<String> = std::env::args().skip(1).collect();
    if a.len() < 2 { usage() }
    let (cmd, folder) = (a[0].as_str(), a[1].as_str());
    let mut pass = None; let mut dev = "cli0000000000000".to_string(); let mut item = None; let mut i = 2;
    while i < a.len() {
        match a[i].as_str() {
            "--passphrase" => { i += 1; pass = a.get(i).cloned() }
            "--passphrase-env" => { i += 1; pass = a.get(i).and_then(|v| std::env::var(v).ok()) }
            "--device" => { i += 1; dev = a.get(i).cloned().unwrap_or(dev) }
            x => item = Some(x.to_string()),
        }
        i += 1;
    }
    let mut cfg = Config::new(&dev, "parlor-mirror-cli", std::env::consts::OS);
    cfg.passphrase = pass; cfg.create_if_missing = false;
    let mut m = match Mirror::open(Arc::new(FsStorage::new(folder)), cfg) { Ok(m) => m, Err(e) => { eprintln!("error: {e}"); std::process::exit(1) } };
    match cmd {
        "inspect" => {
            println!("folder {} ({} records, {})", m.folder_id, m.record_count(), if m.is_encrypted() { "encrypted" } else { "plaintext" });
            for (id, d) in m.devices() { println!("device {id}  {} [{}]  {} records", d.name, d.platform, d.records) }
            for h in m.heads() {
                match h.op { Op::Put => println!("{:<44} {:>9} B  L{:<5} by {} {}", h.item, h.size, h.lamport, h.device_name, h.game_title), Op::Delete => println!("{:<44} (deleted)  L{}", h.item, h.lamport) }
            }
        }
        "verify" => {
            let v = m.verify().unwrap_or_else(|e| { eprintln!("error: {e}"); std::process::exit(1) });
            println!("segments ok {}  bad {}  records {}  items {}  tombstones {}  orphan blobs {}", v.segments_ok, v.segments_bad.len(), v.records, v.items, v.tombstones, v.orphan_blobs);
            for (p, e) in &v.segments_bad { println!("BAD {p}: {e}") }
            for p in &v.conflicted_copies { println!("conflicted copy: {p}") }
            for p in &v.not_materialized { println!("not downloaded: {p}") }
            for p in &v.missing_blobs { println!("missing data: {p}") }
            for p in &v.corrupt_blobs { println!("corrupt data: {p}") }
            std::process::exit(if v.healthy() { 0 } else { 1 })
        }
        "merge" => {
            let n = m.compact().unwrap_or_else(|e| { eprintln!("error: {e}"); std::process::exit(1) });
            let g = m.gc_blobs(7 * 86_400_000).unwrap_or(0);
            println!("compacted {n} own segment file(s); removed {g} unreferenced blob(s)");
        }
        "read" => {
            let it = item.unwrap_or_else(|| usage());
            let rec = m.head(&it).cloned().unwrap_or_else(|| { eprintln!("no such item"); std::process::exit(1) });
            use std::io::Write;
            std::io::stdout().write_all(&m.read_blob(&rec).unwrap_or_else(|e| { eprintln!("error: {e}"); std::process::exit(1) })).unwrap();
        }
        _ => usage(),
    }
}
