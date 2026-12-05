// SPDX-License-Identifier: AGPL-3.0-or-later
//! Cost of rewind capture on a real core. usage: rewind_bench <core.dylib> <rom> <fine_interval> <coarse_interval> [budget_mb] [frames]
//! Prints serialize size, run time per frame with and without capture, history bytes and the seconds it reaches.
use parlor_host::ffi::*;
use std::ffi::CString;
use std::time::Instant;

fn main() {
    let a: Vec<String> = std::env::args().collect();
    if a.len() < 5 {
        eprintln!("usage: rewind_bench <core> <rom> <fine_interval> <coarse_interval> [budget_mb] [frames]");
        std::process::exit(2);
    }
    let (fine, coarse): (u32, u32) = (a[3].parse().unwrap(), a[4].parse().unwrap());
    let mb: usize = a.get(5).and_then(|s| s.parse().ok()).unwrap_or(96);
    let frames: u32 = a.get(6).and_then(|s| s.parse().ok()).unwrap_or(1200);
    let tmp = CString::new("/tmp").unwrap();
    let (cp, rp) = (CString::new(a[1].clone()).unwrap(), CString::new(a[2].clone()).unwrap());
    let c = ph_open(cp.as_ptr(), tmp.as_ptr(), tmp.as_ptr());
    assert!(!c.is_null(), "open");
    let rom = std::fs::read(&a[2]).expect("rom");
    if ph_core_need_fullpath(c) == 1 {
        assert_eq!(ph_load(c, rp.as_ptr(), std::ptr::null(), 0), 0, "load");
    } else {
        assert_eq!(ph_load(c, rp.as_ptr(), rom.as_ptr(), rom.len()), 0, "load");
    }
    let run = |c: *mut PHCore, n: u32, base: u32| {
        let t = Instant::now();
        let mut worst = 0f64;
        for i in 0..n {
            ph_set_input(c, 0, if ((base + i) / 20) % 3 == 1 { 1 << 3 } else if (base + i) % 11 < 4 { 1 << 8 } else { 0 }, 0, 0, 0, 0);
            let f = Instant::now();
            ph_run(c);
            worst = worst.max(f.elapsed().as_secs_f64());
        }
        (t.elapsed().as_secs_f64() / n as f64 * 1000.0, worst * 1000.0)
    };
    run(c, 300, 0); // warm up past boot
    let size = ph_serialize_size(c);
    let (base_ms, base_worst) = run(c, frames, 300);
    ph_rewind_configure(c, fine, coarse, mb << 20, 0, 0, 0);
    let (rw_ms, rw_worst) = run(c, frames, 300 + frames);
    let (mut co, mut fi) = (0.0, 0.0);
    let bytes = ph_rewind_stats(c, &mut co, &mut fi);
    let t = Instant::now();
    let steps = 30;
    let mut moved = 0;
    for _ in 0..steps {
        moved += ph_rewind_step(c, 1);
    }
    let step_ms = t.elapsed().as_secs_f64() / steps as f64 * 1000.0;
    ph_rewind_end(c);
    let t = Instant::now();
    let jumped = ph_rewind_jump(c, 1800);
    let jump_ms = t.elapsed().as_secs_f64() * 1000.0;
    println!(
        "state {:.0} KB | frame {base_ms:.3} ms (worst {base_worst:.2}) -> {rw_ms:.3} ms with capture fine/{fine} coarse/{coarse} (worst {rw_worst:.2}) = +{:.3} ms/frame | after {} frames: {:.1} MB held, reach jump {co:.0} s / hold {fi:.0} s | rewind step {step_ms:.2} ms ({moved}/{steps} moved) | jump {jumped} frames in {jump_ms:.1} ms",
        size as f64 / 1024.0,
        rw_ms - base_ms,
        frames,
        bytes as f64 / 1048576.0
    );
    ph_close(c);
}
