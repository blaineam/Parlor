// SPDX-License-Identifier: AGPL-3.0-or-later
use super::*;

/// A fake core: the state is a pure function of the frame number, with a few bytes changing per frame like a real core's RAM.
fn state_at(frame: u64, len: usize) -> Vec<u8> {
    let mut s = vec![0x5a; len];
    s[..8].copy_from_slice(&frame.to_le_bytes());
    for k in 0..6u64 {
        let at = 8 + ((frame * 31 + k * 977) as usize % (len - 8));
        s[at] = (frame as u8).wrapping_mul(7).wrapping_add(k as u8);
    }
    s
}

fn frame_of(state: &[u8]) -> u64 {
    u64::from_le_bytes(state[..8].try_into().unwrap())
}

fn play(r: &mut Rewind, frames: u64, len: usize) {
    for _ in 0..frames {
        let next = r.frame() + 1;
        r.after_frame(|b| {
            *b = state_at(next, len);
            true
        });
    }
}

fn cfg(fine: u32, coarse: u32, budget: usize) -> RewindConfig {
    RewindConfig { fine_interval: fine, coarse_interval: coarse, budget_bytes: budget, fine_percent: 35, fine_max_frames: 0, coarse_max_frames: 0 }
}

#[test]
fn delta_round_trips_and_is_small() {
    let a: Vec<u8> = (0..5000u32).map(|i| (i * 7 % 251) as u8).collect();
    for edit in [vec![], vec![0usize], vec![4999], vec![10, 11, 12, 900, 4000, 4001], (0..5000).step_by(2).collect()] {
        let mut b = a.clone();
        for &i in &edit {
            b[i] ^= 0xa5;
        }
        let d = encode_delta(&a, &b);
        let mut x = a.clone();
        assert!(apply_delta(&mut x, &d));
        assert_eq!(x, b, "forward");
        assert!(apply_delta(&mut x, &d));
        assert_eq!(x, a, "XOR is its own inverse");
        if edit.len() <= 6 {
            assert!(d.len() < 40, "a handful of edits is a handful of bytes, got {}", d.len());
        }
    }
    assert!(encode_delta(&a, &a).is_empty());
    // Corrupt input is rejected, not a panic.
    let mut x = a.clone();
    assert!(!apply_delta(&mut x, &[0xff, 0xff, 0xff]));
    let big = encode_delta(&a, &vec![0; 5000]);
    assert!(!apply_delta(&mut x[..4], &big));
}

#[test]
fn delta_handles_every_length_and_gap() {
    for len in [1usize, 2, 7, 8, 9, 15, 16, 17, 100] {
        for gap in 0..12usize {
            let a = vec![3u8; len];
            let mut b = a.clone();
            b[0] ^= 1;
            if len > gap + 1 {
                b[gap + 1] ^= 2;
            }
            let mut x = a.clone();
            assert!(apply_delta(&mut x, &encode_delta(&a, &b)));
            assert_eq!(x, b, "len {len} gap {gap}");
        }
    }
}

#[test]
fn capacity_is_bounded_and_oldest_drops_first() {
    let len = 20_000;
    let budget = 60_000;
    let mut r = Rewind::new();
    r.configure(cfg(1, 0, budget));
    play(&mut r, 3000, len);
    let s = r.stats();
    assert!(s.bytes <= budget, "{} > {budget}", s.bytes);
    assert!(s.fine_states > 100 && (s.fine_states as u64) < 3000, "ring wrapped: {}", s.fine_states);
    // The newest history is intact: step to the oldest held state and it matches the model.
    let st = r.rewind_back(100_000).expect("some history").to_vec();
    assert_eq!(st, state_at(frame_of(&st), len));
    assert_eq!(r.rewound_frames(), 3000 - frame_of(&st));
    assert_eq!(s.fine_span_frames, 3000 - frame_of(&st));
}

#[test]
fn step_back_and_forward_match_the_recorded_states() {
    let len = 4096;
    let mut r = Rewind::new();
    r.configure(cfg(2, 0, 1 << 20));
    play(&mut r, 100, len);
    assert!(r.can_rewind());
    let mut want = 99u64; // captured on odd frames: the newest is 99
    for _ in 0..10 {
        let st = r.rewind_back(1).expect("older state").to_vec();
        want -= 2;
        assert_eq!(st, state_at(want, len));
    }
    assert!(r.is_rewinding());
    let st = r.rewind_forward(3).unwrap().to_vec();
    assert_eq!(st, state_at(want + 6, len));
    // Commit: play resumes from there and the future is gone.
    let landed = r.rewind_commit().unwrap();
    assert_eq!(landed, state_at(want + 6, len));
    assert!(!r.is_rewinding());
    assert_eq!(r.frame(), want + 6);
    play(&mut r, 10, len);
    assert_eq!(r.frame(), want + 16);
    let back = r.rewind_back(1).unwrap().to_vec();
    assert_eq!(back, state_at(want + 14, len));
}

#[test]
fn rewind_stops_at_the_oldest_and_nothing_older_is_none() {
    let mut r = Rewind::new();
    r.configure(cfg(1, 0, 1 << 20));
    assert!(r.rewind_back(1).is_none(), "empty");
    play(&mut r, 5, 512);
    assert_eq!(frame_of(r.rewind_back(1000).unwrap()), 1);
    assert!(r.rewind_back(1).is_none(), "already at the oldest");
    assert!(r.is_rewinding());
    assert!(r.rewind_commit().is_some());
}

#[test]
fn clear_empties_history_but_keeps_the_configuration() {
    let mut r = Rewind::new();
    r.configure(cfg(1, 120, 1 << 20));
    play(&mut r, 400, 2048);
    assert!(r.stats().bytes > 0);
    r.clear();
    assert_eq!(r.stats(), RewindStats::default());
    assert!(r.enabled() && !r.can_rewind());
    assert!(r.jump_back(1800).is_none());
    play(&mut r, 10, 2048);
    assert!(r.can_rewind());
}

#[test]
fn disabled_buffer_never_calls_serialize() {
    let mut r = Rewind::new();
    r.after_frame(|_| panic!("serialize must not run when off"));
    r.configure(cfg(0, 0, 1 << 20));
    r.after_frame(|_| panic!("serialize must not run when off"));
    r.configure(cfg(1, 0, 0));
    r.after_frame(|_| panic!("serialize must not run with no budget"));
    assert!(!r.enabled());
}

#[test]
fn oversize_states_switch_a_tier_off() {
    // 100 KB budget, 35 KB fine share: a 40 KB state cannot form useful history in the fine tier (needs <= a third of the share).
    let mut r = Rewind::new();
    r.configure(cfg(1, 60, 400_000));
    play(&mut r, 5, 80_000);
    // (80 KB * 2 > 140 KB fine share)
    assert!(!r.can_rewind());
    assert_eq!(r.config().fine_interval, 0);
    // A state that fits neither tier turns everything off without panicking.
    let mut r = Rewind::new();
    r.configure(cfg(1, 60, 100_000));
    play(&mut r, 5, 90_000);
    assert_eq!(r.stats().fine_states + r.stats().coarse_states, 0);
}

/// 60 fps, a keyframe every 2 s (120 frames).
fn coarse_rig(frames: u64) -> Rewind {
    let mut r = Rewind::new();
    r.configure(cfg(0, 120, 1 << 22));
    play(&mut r, frames, 4096);
    r
}

#[test]
fn jump_lands_on_the_nearest_earlier_keyframe() {
    let mut r = coarse_rig(60 * 100 + 17); // 100 s of play (+17 frames)
    assert!(!r.can_rewind(), "coarse only: no hold-rewind");
    let now = r.frame();
    let (st, jumped) = r.jump_back(30 * 60).expect("jump");
    let landed = frame_of(&st);
    assert_eq!(st, state_at(landed, 4096));
    assert!(landed <= now - 1800, "at or before the target");
    assert!(now - 1800 - landed < 120, "no more than one keyframe period early");
    assert_eq!(jumped, now - landed);
    assert_eq!(r.frame(), landed);
}

#[test]
fn repeated_jumps_keep_going_back() {
    let mut r = coarse_rig(60 * 100);
    let mut prev = r.frame();
    let mut hops = 0;
    while let Some((st, _)) = r.jump_back(30 * 60) {
        let f = frame_of(&st);
        assert!(f < prev, "strictly older each time");
        assert_eq!(st, state_at(f, 4096));
        assert!(prev - f >= 1800 || f <= 1, "a full step, or the oldest point");
        prev = f;
        hops += 1;
    }
    assert!((3..=5).contains(&hops), "100 s in 30 s hops: {hops}");
    assert_eq!(r.frame(), prev);
    assert!(prev <= 120, "ended at the oldest keyframe ({prev})");
    assert!(r.jump_back(1800).is_none(), "nothing older than the oldest point");
}

#[test]
fn buffer_shorter_than_the_step_goes_to_the_oldest_point() {
    let mut r = coarse_rig(60 * 12);
    let (st, _) = r.jump_back(30 * 60).expect("jump");
    assert_eq!(frame_of(&st), 1, "first state ever captured");
    assert_eq!(st, state_at(1, 4096));
    assert!(r.jump_back(30 * 60).is_none());
}

#[test]
fn history_continues_after_a_jump() {
    let mut r = coarse_rig(60 * 100);
    let (st, _) = r.jump_back(30 * 60).unwrap();
    let landed = frame_of(&st);
    play(&mut r, 600, 4096);
    assert_eq!(r.frame(), landed + 600);
    // The timeline is the new one: a 5 s jump lands in the replayed segment, matching the model's states.
    let (st2, _) = r.jump_back(5 * 60).unwrap();
    assert_eq!(st2, state_at(frame_of(&st2), 4096));
    assert!(frame_of(&st2) > landed && frame_of(&st2) <= landed + 600 - 300);
}

#[test]
fn fine_tier_gives_a_closer_landing_than_coarse() {
    let mut r = Rewind::new();
    r.configure(cfg(4, 600, 1 << 22));
    play(&mut r, 3000, 4096);
    // 10 s back = frame 2400: coarse keyframes sit every 600 frames, the fine tier every 4.
    let (st, jumped) = r.jump_back(600).unwrap();
    let landed = frame_of(&st);
    assert!((2397..=2400).contains(&landed), "fine tier lands within its interval: {landed}");
    assert_eq!(jumped, 3000 - landed);
    assert_eq!(r.rewound_frames(), 0);
    assert_eq!(r.frame(), landed);
}

#[test]
fn coarse_tier_reaches_minutes_inside_the_budget() {
    let len = 64 * 1024;
    let budget = 8 << 20;
    let mut r = Rewind::new();
    r.configure(cfg(1, 120, budget));
    play(&mut r, 60 * 60 * 3, len); // three minutes
    let s = r.stats();
    assert!(s.bytes <= budget);
    let (coarse_s, fine_s) = r.reach_seconds(60.0);
    assert!(coarse_s > 150.0, "coarse reach {coarse_s}");
    assert!(fine_s > 1.0 && fine_s <= coarse_s, "fine reach {fine_s}");
}

#[test]
fn time_limits_cap_each_tier_even_with_budget_to_spare() {
    let mut r = Rewind::new();
    r.configure(RewindConfig { fine_interval: 1, coarse_interval: 120, budget_bytes: 1 << 24, fine_percent: 35, fine_max_frames: 600, coarse_max_frames: 6000 });
    play(&mut r, 20_000, 2048);
    let s = r.stats();
    assert!(s.fine_span_frames <= 600 && s.fine_span_frames >= 590, "fine {}", s.fine_span_frames);
    assert!(s.coarse_span_frames <= 6000 + 120 && s.coarse_span_frames >= 5800, "coarse {}", s.coarse_span_frames);
    // A jump larger than the coarse window goes to its oldest state.
    let (st, jumped) = r.jump_back(60_000).unwrap();
    assert_eq!(st, state_at(frame_of(&st), 2048));
    assert!(jumped >= 5800 && jumped <= 6000 + 120);
}
