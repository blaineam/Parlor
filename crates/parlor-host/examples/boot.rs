// SPDX-License-Identifier: AGPL-3.0-or-later
//! Boot a core on a ROM, run N frames, report speed and write the last frame as a PPM.
//! usage: boot <core.dylib> <rom> [frames] [out.ppm] [key=value ...]   (extra args are core option overrides)
use parlor_host::Host;
use std::time::Instant;

fn main() {
    let a: Vec<String> = std::env::args().collect();
    if a.len() < 3 {
        eprintln!("usage: boot <core> <rom> [frames] [out.ppm] [key=value ...]");
        std::process::exit(2);
    }
    let frames: u32 = a.get(3).and_then(|s| s.parse().ok()).unwrap_or(300);
    let tmp = std::env::temp_dir().join("parlor-boot");
    let _ = std::fs::create_dir_all(&tmp);
    let t = tmp.to_string_lossy().into_owned();
    let mut h = Host::open(&a[1], &t, &t).expect("open core");
    for kv in a.iter().skip(5) {
        if let Some((k, v)) = kv.split_once('=') {
            h.set_option(k, v);
        }
    }
    let data = if a[2].is_empty() { Vec::new() } else { std::fs::read(&a[2]).expect("read rom") };
    let load_t = Instant::now();
    let r = if a[2].is_empty() { h.load("", &[]) } else if h.need_fullpath { h.load(&a[2], &[]) } else { h.load(&a[2], &data) };
    r.expect("load game");
    let av = h.av_info();
    println!("{} {} loaded in {:.2}s; geometry {}x{} max {}x{} fps {:.2}; gpu: {:?}", h.name, h.version, load_t.elapsed().as_secs_f64(),
        av.geometry.base_width, av.geometry.base_height, av.geometry.max_width, av.geometry.max_height, av.timing.fps, h.gpu_renderer());
    let start = Instant::now();
    let mut worst = 0f64;
    for i in 0..frames {
        // press START now and then so menus advance
        h.set_input(0, if (i / 30) % 4 == 3 { 1 << 3 } else { 0 }, 0, 0, 0, 0);
        let f0 = Instant::now();
        h.run_frame();
        worst = worst.max(f0.elapsed().as_secs_f64());
    }
    let secs = start.elapsed().as_secs_f64();
    let fps = frames as f64 / secs;
    let need = av.timing.fps.max(1.0);
    println!("ran {frames} frames in {secs:.2}s = {fps:.1} fps ({:.0}% of {need:.1}); worst frame {:.1} ms; audio frames {}", fps / need * 100.0, worst * 1000.0, h.audio_total_frames());
    if let Ok(path) = std::env::var("PARLOR_DUMP_RAM") {
        match h.system_ram() {
            Some(r) => { std::fs::write(&path, &r).expect("write ram"); println!("dumped {} bytes of system RAM", r.len()); }
            None => println!("core exposes no system RAM"),
        }
    }
    // PARLOR_SERIALIZE=1: autosave check. Serialize, restore into the same core, run 30 more frames, report size and timings.
    if std::env::var("PARLOR_SERIALIZE").is_ok() {
        let t = Instant::now();
        match h.serialize() {
            Some(st) => {
                let t_ser = t.elapsed().as_secs_f64();
                let t = Instant::now();
                let ok = h.unserialize(&st);
                let t_un = t.elapsed().as_secs_f64();
                for _ in 0..30 { h.run_frame(); }
                println!("serialize: {} bytes in {:.3}s, unserialize ok={} in {:.3}s, 30 frames after restore", st.len(), t_ser, ok, t_un);
            }
            None => println!("serialize: core cannot serialize (size 0)"),
        }
    }
    match h.take_frame(0) {
        Some(f) => {
            let nonblank = f.bgra.chunks_exact(4).filter(|p| p[0] != 0 || p[1] != 0 || p[2] != 0).count();
            let mut distinct = std::collections::HashSet::new();
            for p in f.bgra.chunks_exact(4).take(200_000) { distinct.insert([p[0], p[1], p[2]]); }
            println!("frame {}x{}: {} non-black pixels, {} distinct colours (first 200k px)", f.width, f.height, nonblank, distinct.len());
            if let Some(out) = a.get(4) {
                let mut ppm = format!("P6\n{} {}\n255\n", f.width, f.height).into_bytes();
                for p in f.bgra.chunks_exact(4) { ppm.extend_from_slice(&[p[2], p[1], p[0]]); }
                std::fs::write(out, ppm).expect("write ppm");
            }
        }
        None => println!("NO FRAME produced"),
    }
}
