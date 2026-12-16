// SPDX-License-Identifier: AGPL-3.0-or-later
//! Headless scripted run of a ROM: feed pad input, dump frames and RAM at chosen frames. For checking homebrew games.
//! usage: padrun <core.dylib> <rom> <script>
//! script lines (frames count from 0, masks are names joined with '+': u d l r i ii run sel, or 0):
//!   hold <from> <to> <p1> [<p2>]    hold those buttons on port 0 (and 1) for frames from..=to
//!   shot <frame> <out.ppm>          write the frame as a PPM after that frame ran
//!   peek <frame> <addr,addr,..>     print bytes of the console's work RAM (CPU addresses, hex), e.g. 2300,2301
//!   hash <frame>                    print a hash of the picture
//!   audio <out.wav>                 write the audio as a WAV and print a level/pitch estimate every half second
//!   run <frames>                    total frames to run
use parlor_host::Host;

fn mask(s: &str) -> u16 {
    let mut m = 0u16;
    for p in s.split('+') {
        m |= match p {
            "u" => 1 << 4, "d" => 1 << 5, "l" => 1 << 6, "r" => 1 << 7,
            "i" => 1 << 8, "ii" => 1 << 0, "run" => 1 << 3, "sel" => 1 << 2,
            _ => 0,
        };
    }
    m
}

fn main() {
    let a: Vec<String> = std::env::args().collect();
    if a.len() < 4 { eprintln!("usage: padrun <core> <rom> <script>"); std::process::exit(2); }
    let tmp = std::env::temp_dir().join("parlor-padrun");
    let _ = std::fs::create_dir_all(&tmp);
    let t = tmp.to_string_lossy().into_owned();
    let mut h = Host::open(&a[1], &t, &t).expect("open core");
    let data = std::fs::read(&a[2]).expect("read rom");
    if h.need_fullpath { h.load(&a[2], &[]) } else { h.load(&a[2], &data) }.expect("load");
    let script = std::fs::read_to_string(&a[3]).expect("script");
    let mut holds: Vec<(u32, u32, u16, u16)> = Vec::new();
    let mut shots: Vec<(u32, String)> = Vec::new();
    let mut peeks: Vec<(u32, Vec<usize>)> = Vec::new();
    let mut hashes: Vec<u32> = Vec::new();
    let mut total = 600u32;
    let mut wav: Option<String> = None;
    for line in script.lines() {
        let w: Vec<&str> = line.split_whitespace().collect();
        if w.is_empty() || w[0].starts_with('#') { continue; }
        match w[0] {
            "hold" => holds.push((w[1].parse().unwrap(), w[2].parse().unwrap(), mask(w[3]), w.get(4).map(|s| mask(s)).unwrap_or(0))),
            "shot" => shots.push((w[1].parse().unwrap(), w[2].to_string())),
            "peek" => peeks.push((w[1].parse().unwrap(), w[2].split(',').map(|x| usize::from_str_radix(x, 16).unwrap()).collect())),
            "hash" => hashes.push(w[1].parse().unwrap()),
            "audio" => wav = Some(w[1].to_string()),
            "run" => total = w[1].parse().unwrap(),
            _ => panic!("bad script line: {line}"),
        }
    }
    let mut pcm: Vec<i16> = Vec::new();
    for f in 0..total {
        let (mut p1, mut p2) = (0u16, 0u16);
        for &(from, to, m1, m2) in &holds {
            if f >= from && f <= to { p1 |= m1; p2 |= m2; }
        }
        h.set_input(0, p1, 0, 0, 0, 0);
        h.set_input(1, p2, 0, 0, 0, 0);
        h.run_frame();
        if wav.is_some() {
            let mut buf = vec![0i16; 4096];
            loop { let n = h.read_audio(&mut buf); if n == 0 { break; } pcm.extend_from_slice(&buf[..n * 2]); }
        }
        for (sf, path) in &shots {
            if *sf == f {
                if let Some(fr) = h.take_frame(0) {
                    let mut ppm = format!("P6\n{} {}\n255\n", fr.width, fr.height).into_bytes();
                    for p in fr.bgra.chunks_exact(4) { ppm.extend_from_slice(&[p[2], p[1], p[0]]); }
                    std::fs::write(path, ppm).unwrap();
                }
            }
        }
        for (pf, addrs) in &peeks {
            if *pf == f {
                if let Some(ram) = h.system_ram() {
                    let v: Vec<String> = addrs.iter().map(|&ad| format!("{:04x}={:02x}", ad, ram.get(ad.wrapping_sub(0x2000)).copied().unwrap_or(0))).collect();
                    println!("frame {f}: {}", v.join(" "));
                }
            }
        }
        if hashes.contains(&f) {
            if let Some(fr) = h.take_frame(0) {
                let hh = fr.bgra.iter().fold(0xcbf29ce484222325u64, |x, b| (x ^ *b as u64).wrapping_mul(0x100000001b3));
                println!("frame {f}: picture hash {hh:016x}");
            }
        }
    }
    if let Some(path) = wav {
        let rate = 44100u32; // the core reports its own rate; the level report below only needs relative numbers
        let mut out = Vec::new();
        out.extend_from_slice(b"RIFF"); out.extend_from_slice(&(36 + pcm.len() as u32 * 2).to_le_bytes()); out.extend_from_slice(b"WAVEfmt ");
        out.extend_from_slice(&16u32.to_le_bytes()); out.extend_from_slice(&1u16.to_le_bytes()); out.extend_from_slice(&2u16.to_le_bytes());
        out.extend_from_slice(&rate.to_le_bytes()); out.extend_from_slice(&(rate * 4).to_le_bytes()); out.extend_from_slice(&4u16.to_le_bytes());
        out.extend_from_slice(&16u16.to_le_bytes()); out.extend_from_slice(b"data"); out.extend_from_slice(&(pcm.len() as u32 * 2).to_le_bytes());
        for v in &pcm { out.extend_from_slice(&v.to_le_bytes()); }
        std::fs::write(&path, out).unwrap();
        let per = pcm.len() / 2 / (total as usize / 30).max(1); // frames of stereo per half second of game time
        for (i, c) in pcm.chunks(per * 2).enumerate() {
            let l: Vec<i32> = c.iter().step_by(2).map(|&x| x as i32).collect();
            let peak = l.iter().map(|x| x.abs()).max().unwrap_or(0);
            let rms = (l.iter().map(|&x| (x as f64) * (x as f64)).sum::<f64>() / l.len().max(1) as f64).sqrt();
            let zc = l.windows(2).filter(|w| (w[0] < 0) != (w[1] < 0)).count();
            println!("audio {:5.1}s peak {:6} rms {:7.1} zero-crossings/half-second {}", i as f64 * 0.5, peak, rms, zc);
        }
    }
    println!("ran {total} frames, audio frames {}", h.audio_total_frames());
}
