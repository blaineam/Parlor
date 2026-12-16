// SPDX-License-Identifier: AGPL-3.0-or-later
//! The pure rules of the remote seat, ported from `Apple/Parlor/Sources/RemoteSeat/RemoteSeatPolicy.swift`: quality presets, the
//! slowest-guest bitrate loop, the picture size a bitrate can carry, seats, layout names, the invite secret and the app link. No I/O,
//! so every number has a test, and the tests are the Apple tests (`RemoteSeatTests.swift`) with the same values: if the two drift,
//! a vector here fails. The phone-only rules (cellular, thermal, low power) are ported whole so those vectors apply too; a desktop
//! never reaches them, hence the allowance below.
#![cfg_attr(not(test), allow(dead_code))]

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Quality {
    Auto,
    Distance,
    Smooth,
    Balanced,
    Sharp,
}

pub const FLOOR_KBPS: i64 = 250;
pub const UPLINK_BUDGET_KBPS: i64 = 12_000;
pub const CELLULAR_CAP_KBPS: i64 = 1500;
pub const SLOW_LINK_NOTE: &str = "A slow connection at the table lowered the picture quality";

impl Quality {
    pub const ALL: [Quality; 5] = [Quality::Auto, Quality::Distance, Quality::Smooth, Quality::Balanced, Quality::Sharp];
    /// Starting point (fps, kbps) before the live adaptation.
    pub fn start(self) -> (i64, i64) {
        match self {
            Quality::Auto => (60, 2200),
            Quality::Balanced => (60, 2500),
            Quality::Distance => (30, 500),
            Quality::Smooth => (30, 1000),
            Quality::Sharp => (60, 5000),
        }
    }
    pub fn min_kbps(self) -> i64 {
        FLOOR_KBPS
    }
    pub fn max_kbps(self) -> i64 {
        match self {
            Quality::Distance => 900,
            Quality::Smooth => 1500,
            Quality::Auto | Quality::Sharp => 6000,
            Quality::Balanced => 4000,
        }
    }
}

/// Guests a device may carry at once. Mac, iPad and iPhone are Apple's figures; a Windows or Linux PC is a desktop like the Mac.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Device {
    IPhone,
    IPad,
    Mac,
    Desktop,
}

impl Device {
    pub fn max_guests(self) -> usize {
        match self {
            Device::IPhone => 4,
            Device::IPad => 6,
            Device::Mac | Device::Desktop => 7,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Network {
    Wifi,
    Wired,
    Cellular,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Plan {
    pub fps: i64,
    pub kbps: i64,
    pub watchers_from: Option<usize>,
    pub refuse_new: bool,
    pub note: Option<String>,
    pub height: i64,
}

/// How much the slowest connection takes, learned from what actually happens to the stream: it starts sharp and only comes down
/// when packets are lost or start queueing, then climbs back while things stay clean.
#[derive(Clone, Debug, PartialEq)]
pub struct Link {
    pub kbps: i64,
    bad: u32,
    good: u32,
    wall: Option<i64>,
}

pub const LOSS_PERCENT: f64 = 8.0;
pub const SEVERE_LOSS_PERCENT: f64 = 25.0;
pub const QUEUE_MS: i64 = 120;

impl Link {
    pub fn new(start_kbps: i64) -> Link {
        Link { kbps: start_kbps, bad: 0, good: 0, wall: None }
    }
    /// Call about once a second with the worst guest's figures.
    pub fn step(&mut self, loss_percent: f64, queue_ms: i64, sent_kbps: i64, ceiling: i64) -> i64 {
        if loss_percent > LOSS_PERCENT || queue_ms > QUEUE_MS {
            self.good = 0;
            self.bad += 1;
            let severe = loss_percent > SEVERE_LOSS_PERCENT;
            if severe || self.bad >= 2 {
                self.bad = 0;
                self.wall = Some(self.kbps);
                self.kbps = FLOOR_KBPS.max(if severe { self.kbps / 2 } else { self.kbps * 7 / 10 });
            }
        } else {
            self.bad = 0;
            self.good += 1;
            if let Some(w) = self.wall {
                let near = self.kbps * 100 >= w * 80;
                if self.good >= if near { 10 } else { 3 } && sent_kbps * 2 >= self.kbps {
                    self.kbps += if near { 20.max(self.kbps / 40) } else { 80.max(self.kbps / 10) };
                    if near {
                        self.good = 0;
                    }
                }
            } else if self.good >= 3 {
                self.kbps += 120.max(self.kbps / 10);
            }
        }
        self.kbps = self.kbps.min(ceiling);
        self.kbps
    }
}

/// Encode height and frame rate a bitrate can carry. Stepping back up needs a quarter more than the step down did, so a wobbling
/// estimate does not rebuild the encoder over and over.
pub fn shape(kbps: i64, fps: i64, previous: Option<&Plan>) -> (i64, i64) {
    let below = |limit: i64, was_low: bool| kbps < if was_low { limit * 5 / 4 } else { limit };
    let ph = previous.map(|p| p.height).unwrap_or(720);
    let height = if below(900, ph <= 240) { 240 } else if below(1800, ph <= 480) { 480 } else { 720 };
    let slow = below(700, previous.map(|p| p.fps).unwrap_or(60) <= 30);
    (height, if slow { fps.min(30) } else { fps })
}

#[allow(clippy::too_many_arguments)]
pub fn plan(quality: Quality, guests: usize, link_kbps: Option<i64>, encoder_drop: f64, thermal: i32, low_power: bool, device: Device, network: Network, previous: Option<&Plan>) -> Plan {
    plan_with(quality, guests, link_kbps, encoder_drop, thermal, low_power, device, network, previous, None)
}

/// `fps_capped` is the verdict of [`FpsGovernor`] (hysteresis, so the frame rate does not flap and rebuild the encoder over and over);
/// None = the old instant rule (`encoder_drop` above 0.15).
#[allow(clippy::too_many_arguments)]
pub fn plan_with(quality: Quality, guests: usize, link_kbps: Option<i64>, encoder_drop: f64, thermal: i32, low_power: bool, device: Device, network: Network, previous: Option<&Plan>, fps_capped: Option<bool>) -> Plan {
    let (mut fps, mut kbps) = quality.start();
    let mut note: Option<String> = None;
    let mut watchers_from = None;
    let mut refuse = guests >= device.max_guests();
    if let Some(link) = link_kbps {
        if quality == Quality::Auto || link < kbps {
            kbps = quality.max_kbps().min(quality.min_kbps().max(link));
            if link < 800 && quality != Quality::Distance {
                note = Some(SLOW_LINK_NOTE.into());
            }
        }
    }
    if low_power || thermal >= 2 || fps_capped.unwrap_or(encoder_drop > 0.15) {
        fps = 30;
        kbps = kbps.min(1500);
        note = Some(if low_power { "Low Power Mode: 30 fps" } else if thermal >= 2 { "Device is warm: 30 fps" } else { "Device is busy: 30 fps" }.into());
    }
    if network == Network::Cellular {
        kbps = kbps.min(CELLULAR_CAP_KBPS);
        note = note.or(Some("On mobile data: picture quality is lowered to save data".into()));
    }
    if thermal >= 3 || encoder_drop > 0.4 {
        watchers_from = Some(1);
        refuse = true;
        note = Some("Device is very hot: only the first guest can play".into());
    } else if guests > 4 && (thermal >= 2 || low_power) {
        watchers_from = Some(4);
        note = Some("Large table on a warm device: guests after the fourth watch only".into());
    }
    let (h, f) = shape(kbps, fps, previous);
    Plan { fps: f, kbps, watchers_from, refuse_new: refuse, note, height: if quality == Quality::Distance { 240 } else { h } }
}

/// Keyframe requests reach the encoder at most this often (seconds).
pub const KEYFRAME_GAP: f64 = 1.0;
/// Highest bitrate the automatic link loop may climb to (the old 6 Mbps ceiling let a clean spell ramp far above the plan and the next
/// loss burst dropped it again: 1 to 6 Mbps swings). A fixed quality keeps its own start rate.
pub const AUTO_CEILING_KBPS: i64 = 3500;

pub fn link_ceiling(q: Quality) -> i64 {
    if q == Quality::Auto { AUTO_CEILING_KBPS } else { q.start().1 }
}

/// Keyframe requests (a guest's PLI, a stalled page, a new guest) reach the encoder at most once a second, and less often while they
/// keep coming: a keyframe is several times a normal frame, so on a link already losing packets each is a burst that loses more, which
/// stalls the page, which asks for another. After three grants in ten seconds the gap doubles, after five it is four seconds. Requests
/// inside the gap are delayed to its end and merged into one, never dropped. Same rules as Apple's `RemoteKeyframeLimiter`.
#[derive(Clone, Debug, PartialEq)]
pub struct KeyLimiter {
    last: f64,
    pending: bool,
    grants: Vec<f64>,
}

impl Default for KeyLimiter {
    fn default() -> Self {
        KeyLimiter { last: f64::NEG_INFINITY, pending: false, grants: vec![] }
    }
}

impl KeyLimiter {
    pub const WINDOW: f64 = 10.0;
    pub fn gap(&self, now: f64) -> f64 {
        let n = self.grants.iter().filter(|g| now - **g < Self::WINDOW).count();
        if n >= 5 { 4.0 * KEYFRAME_GAP } else if n >= 3 { 2.0 * KEYFRAME_GAP } else { KEYFRAME_GAP }
    }
    /// None = a keyframe is already waiting (merged). Otherwise seconds to wait before asking the encoder (0 = now); `fired` when a
    /// delayed one goes out.
    pub fn request(&mut self, now: f64) -> Option<f64> {
        if self.pending {
            return None;
        }
        self.grants.retain(|g| now - *g < Self::WINDOW);
        let wait = (self.last + self.gap(now) - now).max(0.0);
        self.last = now + wait;
        self.grants.push(self.last);
        self.pending = wait > 0.0;
        Some(wait)
    }
    pub fn fired(&mut self) {
        self.pending = false;
    }
    /// A guest's first keyframe after joining goes out at once, whatever the backoff says: a joiner has no picture to freeze on, so a
    /// delay is a blank screen. It still counts as a grant, so everything after it is rate limited as usual.
    pub fn request_first(&mut self, now: f64) {
        self.grants.retain(|g| now - *g < Self::WINDOW);
        self.last = self.last.max(now);
        self.grants.push(now);
    }
    /// The time a delayed keyframe is due, if one is waiting.
    pub fn due_at(&self) -> Option<f64> {
        self.pending.then_some(self.last)
    }
}

/// When the stream drops from 60 to 30 frames and when it may go back (Apple's `RemoteFpsGovernor`). Every frame-rate change rebuilds the
/// encoder and cuts a keyframe, so a threshold that flapped caused the stalls it was meant to cure. Call about once a second. Caps after
/// 3 bad seconds in a row; lifts after 15 calm ones, and 30, then 60, if it relapses within a minute of lifting.
#[derive(Clone, Debug, PartialEq)]
pub struct FpsGovernor {
    capped: bool,
    bad: u32,
    calm: u32,
    needed: u32,
    since_lift: u32,
}

impl Default for FpsGovernor {
    fn default() -> Self {
        FpsGovernor { capped: false, bad: 0, calm: 0, needed: Self::LIFT_AFTER, since_lift: u32::MAX / 2 }
    }
}

impl FpsGovernor {
    pub const BAD_DROP: f64 = 0.15;
    pub const BAD_LOSS: f64 = 5.0;
    pub const CALM_DROP: f64 = 0.05;
    pub const CALM_LOSS: f64 = 2.0;
    pub const CAP_AFTER: u32 = 3;
    pub const LIFT_AFTER: u32 = 15;
    pub const RELAPSE_WINDOW: u32 = 60;
    pub fn capped(&self) -> bool {
        self.capped
    }
    pub fn step(&mut self, encoder_drop: f64, loss_percent: f64) -> bool {
        if self.capped {
            if encoder_drop < Self::CALM_DROP && loss_percent < Self::CALM_LOSS { self.calm += 1 } else { self.calm = 0 }
            if self.calm >= self.needed {
                self.capped = false;
                self.calm = 0;
                self.bad = 0;
                self.since_lift = 0;
            }
        } else {
            self.since_lift = (self.since_lift + 1).min(u32::MAX / 2);
            if encoder_drop > Self::BAD_DROP || loss_percent > Self::BAD_LOSS { self.bad += 1 } else { self.bad = 0 }
            if self.bad >= Self::CAP_AFTER {
                self.needed = if self.since_lift < Self::RELAPSE_WINDOW { (self.needed * 2).min(60) } else { Self::LIFT_AFTER };
                self.capped = true;
                self.bad = 0;
                self.calm = 0;
            }
        }
        self.capped
    }
}

/// Whether a bitrate-only change is worth rebuilding the encoder for (a rebuild cuts a keyframe, which is itself a burst): a cut of 10 %
/// or more goes through (a mild loss cut must reach the encoder), a rise only when it is 30 % or more (so 2500 -> 3500 is reachable),
/// and either only five seconds after the last rebuild.
pub fn bitrate_rebuild(current_kbps: i64, wanted_kbps: i64, since_last_rebuild_s: f64) -> bool {
    if since_last_rebuild_s < 5.0 {
        return false;
    }
    wanted_kbps * 10 <= current_kbps * 9 || wanted_kbps * 10 >= current_kbps * 13
}

pub fn megabytes_per_hour(video_kbps: i64, audio_kbps: i64) -> i64 {
    ((video_kbps + audio_kbps) as f64 * 1.12 * 3600.0 / 8.0 / 1000.0).round() as i64
}

pub fn uplink_kbps(guests: i64, video_kbps: i64, audio_kbps: i64) -> i64 {
    guests * ((video_kbps + audio_kbps) as f64 * 1.12) as i64
}

/// Player seats a system's libretro core exposes with ordinary content. A 2-player game has 2 seats; extra guests watch.
pub fn ports_for_system(id: &str) -> usize {
    match id {
        "gb" | "gbc" | "gba" | "lynx" | "gg" | "atari7800" | "nds" | "psp" | "ppsspp" | "ngpc" | "wswan" | "vb" | "pokemini" => 1,
        "nes" | "snes" | "genesis" | "sms" | "sg1000" | "atari2600" | "atari800" | "atari5200" | "psx" | "pcsx_rearmed" => 2,
        "n64" => 4,
        "pce" | "supergrafx" => 5,
        "bumperbash" | "pizzapuck" | "sliceshowdown" | "toppingpanic" | "parlor" => 4,
        _ => 2,
    }
}

/// Next free seat for a new guest among the ports the host does not use. Seats are player indexes (0 = first player).
pub fn next_seat(taken: &[usize], host_players: usize, core_ports: usize) -> Option<usize> {
    (host_players..core_ports.max(host_players)).find(|s| !taken.contains(s))
}

/// Layout name sent to the browser so its touch pad shows only the buttons this system has.
pub fn layout_for_core(core: &str) -> &'static str {
    let c = core.to_lowercase();
    if c.contains("fceumm") || (c.contains("nes") && !c.contains("snes")) || c.contains("nestopia") {
        return "nes";
    }
    if c.contains("snes") {
        return "snes";
    }
    if c.contains("gambatte") || c.contains("sameboy") || c == "gb" || (c.contains("mgba") && c.contains("gb") && !c.contains("gba")) {
        return "gb";
    }
    if c.contains("mgba") || c.contains("gba") || c.contains("vba") {
        return "gba";
    }
    if c.contains("genesis") || c.contains("picodrive") {
        return "genesis";
    }
    if c.contains("smsplus") || c.contains("sms") {
        return "sms";
    }
    if c.contains("pce") || c.contains("mednafen_pce") {
        return "pce";
    }
    if c.contains("fbneo") || c.contains("mame") || c.contains("bumperbash") || c.contains("arcade") {
        return "arcade";
    }
    "generic"
}

/// Constant-time compare for the invite secret.
pub fn secret_matches(a: &str, b: &str) -> bool {
    let (x, y) = (a.as_bytes(), b.as_bytes());
    let mut d = x.len() ^ y.len();
    for i in 0..x.len().min(y.len()) {
        d |= (x[i] ^ y[i]) as usize;
    }
    d == 0
}

const SECRET_ALPHABET: &[u8] = b"ABCDEFGHJKMNPQRSTUVWXYZ23456789";

/// 16 random characters from the 31-letter alphabet: 80 bits. It lives in the invite link's `#fragment`, which browsers never send.
pub fn make_secret() -> String {
    // The OS's random source through the standard library's hasher seeds, as `room.rs` does for its token (no extra dependency);
    // 8 bytes per draw, rejection-sampled so every letter is equally likely.
    use std::hash::{BuildHasher, Hasher};
    let mut out = String::new();
    while out.len() < 16 {
        let r = std::collections::hash_map::RandomState::new().build_hasher().finish().to_le_bytes();
        for b in r {
            if b < 248 && out.len() < 16 {
                out.push(SECRET_ALPHABET[(b % 31) as usize] as char);
            }
        }
    }
    out
}

/// The invite link a guest opens: `https://<relay>/seat/?c=CODE#s=SECRET`.
pub fn invite_url(relay: &str, code: &str, secret: &str) -> String {
    format!("{}/seat/?c={}#s={}", relay.trim_end_matches('/'), code, secret)
}

/// The app's own link for the same seat (`neonparlor://seat?c=CODE&s=SECRET`), which `link.rs` turns back into the seat page.
pub fn app_link(code: &str, secret: &str) -> String {
    format!("neonparlor://seat?c={code}&s={secret}")
}

pub const PAUSE_PREFIX: &str = "Host paused";

pub fn pause_text(reason: &str) -> &'static str {
    match reason {
        "background" => "Host paused: they switched to another app. The game resumes when they come back.",
        "interrupted" => "Host paused: a call or alarm interrupted the game.",
        _ => "Host paused the game.",
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn p(q: Quality, guests: usize, link: Option<i64>, drop: f64, thermal: i32, low: bool, dev: Device, net: Network) -> Plan {
        plan(q, guests, link, drop, thermal, low, dev, net, None)
    }
    fn simple(q: Quality, guests: usize, link: Option<i64>, dev: Device) -> Plan {
        p(q, guests, link, 0.0, 0, false, dev, Network::Wifi)
    }

    // The tests below are Apple's RemoteSeatTests, value for value.

    #[test]
    fn balanced_plan_is_sixty_fps() {
        let x = simple(Quality::Balanced, 2, None, Device::Mac);
        assert_eq!((x.fps, x.kbps, x.watchers_from, x.refuse_new), (60, 2500, None, false));
    }

    #[test]
    fn slowest_guest_sets_the_shared_bitrate() {
        let x = simple(Quality::Auto, 3, Some(1500), Device::Mac);
        assert_eq!((x.kbps, x.height), (1500, 480));
        let floor = simple(Quality::Auto, 3, Some(100), Device::Mac);
        assert_eq!(floor.kbps, FLOOR_KBPS);
        assert!(floor.note.is_some());
        let fresh = simple(Quality::Auto, 1, None, Device::Mac);
        assert_eq!((fresh.height, fresh.fps), (720, 60));
    }

    #[test]
    fn a_clean_link_climbs_even_while_the_picture_is_quiet() {
        let mut l = Link::new(3000);
        for _ in 0..60 {
            l.step(0.0, 5, 150, 6000);
        }
        assert_eq!(l.kbps, 6000);
    }

    #[test]
    fn loss_or_growing_delay_brings_it_down_and_one_burst_does_not() {
        let mut l = Link::new(3000);
        assert_eq!(l.step(20.0, 0, 3000, 6000), 3000, "one bad second is a burst");
        assert_eq!(l.step(0.0, 0, 3000, 6000), 3000);
        l.step(0.0, 400, 3000, 6000);
        assert_eq!(l.step(0.0, 400, 3000, 6000), 2100);
        for _ in 0..40 {
            l.step(15.0, 300, 400, 6000);
        }
        assert_eq!(l.kbps, FLOOR_KBPS);
        for _ in 0..30 {
            l.step(0.0, 0, 60, 6000);
        }
        assert_eq!(l.kbps, FLOOR_KBPS, "a pause menu on a link that struggled must not push the rate back up");
        for _ in 0..6 {
            let k = l.kbps;
            l.step(0.0, 0, k, 6000);
        }
        assert!(l.kbps > FLOOR_KBPS);
    }

    #[test]
    fn heavy_loss_halves_at_once_and_the_climb_back_creeps() {
        let mut l = Link::new(2200);
        assert_eq!(l.step(50.0, 0, 2000, 6000), 1100);
        for _ in 0..5 {
            l.step(0.0, 0, 1100, 6000);
        }
        assert!(l.kbps > 1100);
        for _ in 0..20 {
            let k = l.kbps;
            l.step(0.0, 0, k, 6000);
        }
        assert!(l.kbps < 2400, "close to the rate that failed it creeps");
    }

    #[test]
    fn a_thin_link_gets_a_small_picture() {
        for q in Quality::ALL {
            let x = simple(q, 1, Some(450), Device::IPhone);
            assert!(x.kbps <= 450, "{q:?}");
            assert_eq!(x.height, 240, "{q:?}");
            assert_eq!(x.fps, 30, "{q:?}");
        }
    }

    #[test]
    fn picture_size_steps_down_at_once_and_up_only_with_headroom() {
        let low = Plan { fps: 30, kbps: 500, watchers_from: None, refuse_new: false, note: None, height: 240 };
        assert_eq!(shape(950, 60, Some(&low)).0, 240, "not enough headroom yet");
        assert_eq!(shape(1200, 60, Some(&low)).0, 480);
        assert_eq!(shape(3000, 60, Some(&low)).0, 720);
        assert_eq!(shape(800, 60, Some(&low)).1, 30);
        assert_eq!(shape(800, 60, None).1, 60);
    }

    #[test]
    fn heat_and_a_busy_encoder_halve_the_frame_rate_before_anything_else() {
        let warm = p(Quality::Sharp, 2, None, 0.0, 2, false, Device::IPad, Network::Wifi);
        assert_eq!(warm.fps, 30);
        assert!(warm.kbps <= 1500 && !warm.refuse_new);
        assert_eq!(p(Quality::Balanced, 2, None, 0.3, 0, false, Device::Mac, Network::Wifi).fps, 30);
        assert_eq!(p(Quality::Balanced, 1, None, 0.0, 0, true, Device::IPhone, Network::Wifi).fps, 30);
    }

    #[test]
    fn a_very_hot_device_keeps_only_the_first_guest_playing() {
        let x = p(Quality::Balanced, 3, None, 0.0, 3, false, Device::IPhone, Network::Wifi);
        assert_eq!(x.watchers_from, Some(1));
        assert!(x.refuse_new);
    }

    #[test]
    fn device_caps() {
        assert_eq!((Device::Mac.max_guests(), Device::IPad.max_guests(), Device::IPhone.max_guests()), (7, 6, 4));
        assert!(simple(Quality::Balanced, 4, None, Device::IPhone).refuse_new);
        assert!(!simple(Quality::Balanced, 3, None, Device::IPhone).refuse_new);
        assert_eq!(Device::Desktop.max_guests(), 7);
    }

    #[test]
    fn uplink_math() {
        assert!((uplink_kbps(7, 1700, 96) - 14_100).abs() <= 100);
        assert!(uplink_kbps(7, UPLINK_BUDGET_KBPS / 7, 96) <= UPLINK_BUDGET_KBPS * 12 / 10 + 1000);
    }

    #[test]
    fn seat_assignment_skips_host_seats_and_taken_seats() {
        assert_eq!(next_seat(&[], 1, 4), Some(1));
        assert_eq!(next_seat(&[1, 2], 1, 4), Some(3));
        assert_eq!(next_seat(&[1, 2, 3], 1, 4), None);
        assert_eq!(next_seat(&[], 1, 1), None, "a one-player game gives guests no seat: they watch");
        assert_eq!(next_seat(&[], 2, 4), Some(2));
    }

    #[test]
    fn core_port_counts() {
        assert_eq!((ports_for_system("gb"), ports_for_system("nes"), ports_for_system("n64"), ports_for_system("unknown")), (1, 2, 4, 2));
    }

    #[test]
    fn layout_names() {
        assert_eq!(layout_for_core("fceumm"), "nes");
        assert_eq!(layout_for_core("bsnes"), "snes");
        assert_eq!(layout_for_core("snes9x"), "snes");
        assert_eq!(layout_for_core("mgba"), "gba");
        assert_eq!(layout_for_core("bumperbash"), "arcade");
    }

    #[test]
    fn secret_is_long_random_and_compared_exactly() {
        let (a, b) = (make_secret(), make_secret());
        assert_eq!(a.len(), 16);
        assert_ne!(a, b);
        assert!(secret_matches(&a, &a));
        assert!(!secret_matches(&a, &b));
        assert!(!secret_matches(&a, &a[..15]));
        assert!(!secret_matches("", &a));
        assert!(a.bytes().all(|c| SECRET_ALPHABET.contains(&c)));
    }

    #[test]
    fn mobile_data_math_matches_apple() {
        // (1500 + 96) kbps * 1.12 headroom * 3600 s / 8 bits = about 804 MB
        assert_eq!(megabytes_per_hour(1500, 96), 804);
        assert_eq!(megabytes_per_hour(1000, 96), 552);
        let cell = p(Quality::Sharp, 1, None, 0.0, 0, false, Device::IPhone, Network::Cellular);
        assert_eq!(cell.kbps, CELLULAR_CAP_KBPS);
        assert!(cell.note.is_some());
        assert_eq!(p(Quality::Smooth, 1, None, 0.0, 0, false, Device::IPhone, Network::Cellular).kbps, 1000, "a choice below the cap is kept");
    }

    #[test]
    fn pause_messages_start_the_way_the_page_keys_its_bar() {
        for r in ["background", "menu", "interrupted"] {
            assert!(pause_text(r).starts_with(PAUSE_PREFIX));
        }
        assert!(pause_text("background").contains("another app"));
    }

    #[test]
    fn invite_and_app_link_shapes() {
        assert_eq!(invite_url("https://relay.example/", "VC76J", "275DHRGC"), "https://relay.example/seat/?c=VC76J#s=275DHRGC");
        assert_eq!(app_link("VC76J", "275DHRGC"), "neonparlor://seat?c=VC76J&s=275DHRGC");
        // The two forms are the same seat: the app link turns back into the invite page (link.rs).
        assert_eq!(crate::link::seat_url(&app_link("VC76J", "275DHRGC"), "https://relay.example").unwrap(), invite_url("https://relay.example", "VC76J", "275DHRGC"));
    }

    #[test]
    fn keyframe_limiter_answers_at_most_once_a_second_and_merges_the_rest() {
        let mut k = KeyLimiter::default();
        assert_eq!(k.request(100.0), Some(0.0));
        assert!((k.request(100.2).unwrap() - 0.8).abs() < 1e-9);
        assert_eq!(k.request(100.3), None);
        assert_eq!(k.request(100.9), None);
        assert!((k.due_at().unwrap() - 101.0).abs() < 1e-9);
        k.fired();
        assert!((k.request(101.05).unwrap() - 0.95).abs() < 1e-9);
    }

    #[test]
    fn a_new_guests_first_keyframe_skips_the_backoff() {
        let mut k = KeyLimiter::default();
        // Drive the limiter into its four second backoff.
        let mut t = 0.0;
        for _ in 0..6 {
            let w = k.request(t).unwrap();
            k.fired();
            t += w + 0.01;
        }
        assert!(k.gap(t) >= 4.0);
        let before = k.request(t).unwrap();
        assert!(before > 0.0, "an ordinary request is delayed");
        k.fired();
        k.request_first(t);
        assert!(k.request(t + 0.1).unwrap() >= 3.0, "after the first one everything is rate limited again");
    }

    #[test]
    fn keyframe_limiter_backs_off_while_requests_keep_coming() {
        let mut k = KeyLimiter::default();
        let (mut t, mut fired) = (0.0, vec![]);
        for _ in 0..7 {
            let w = k.request(t).unwrap();
            fired.push(t + w);
            k.fired();
            t += w + 0.01;
        }
        let gaps: Vec<f64> = fired.windows(2).map(|w| w[1] - w[0]).collect();
        assert!(gaps.iter().all(|g| *g >= 1.0 - 1e-9));
        assert!(*gaps.last().unwrap() >= 3.9, "after five in ten seconds the gap is four seconds");
        assert_eq!(k.gap(t + 60.0), 1.0);
        assert_eq!(k.request(t + 60.0), Some(0.0));
    }

    #[test]
    fn fps_governor_needs_three_bad_seconds_and_fifteen_calm_ones() {
        let mut g = FpsGovernor::default();
        assert!(!g.step(0.5, 0.0) && !g.step(0.5, 0.0));
        assert!(!g.step(0.0, 0.0), "a good second resets the count");
        assert!(!g.step(0.0, 12.0) && !g.step(0.0, 12.0));
        assert!(g.step(0.0, 12.0), "three in a row: 30 fps");
        for _ in 0..14 {
            assert!(g.step(0.01, 0.5));
        }
        assert!(g.step(0.10, 0.5), "between calm and bad is not calm");
        for _ in 0..14 {
            assert!(g.step(0.0, 0.0));
        }
        assert!(!g.step(0.0, 0.0), "fifteen calm seconds lift it");
    }

    #[test]
    fn fps_governor_stays_down_longer_after_a_relapse() {
        let mut g = FpsGovernor::default();
        let cap = |g: &mut FpsGovernor| (0..3).for_each(|_| { g.step(0.5, 0.0); });
        let calm = |g: &mut FpsGovernor, n: u32| (0..n).fold(true, |_, _| g.step(0.0, 0.0));
        cap(&mut g);
        assert!(!calm(&mut g, 15));
        cap(&mut g);
        assert!(g.capped());
        assert!(calm(&mut g, 15), "the second time fifteen seconds is not enough");
        assert!(!calm(&mut g, 15), "thirty is");
    }

    #[test]
    fn a_governed_plan_ignores_the_instant_drop_rule_but_keeps_heat() {
        let q = Quality::Balanced;
        let plan = |drop, thermal, capped| plan_with(q, 1, None, drop, thermal, false, Device::Mac, Network::Wifi, None, Some(capped));
        assert_eq!(plan(0.3, 0, false).fps, 60);
        assert_eq!(plan(0.0, 0, true).fps, 30);
        assert_eq!(plan(0.0, 2, false).fps, 30);
    }

    #[test]
    fn the_auto_link_ceiling_keeps_the_stream_near_the_plan() {
        assert_eq!(link_ceiling(Quality::Auto), AUTO_CEILING_KBPS);
        assert_eq!(link_ceiling(Quality::Balanced), 2500);
        let mut l = Link::new(2200);
        for _ in 0..80 {
            let k = l.kbps;
            l.step(0.0, 0, k, link_ceiling(Quality::Auto));
        }
        assert_eq!(l.kbps, AUTO_CEILING_KBPS);
    }

    #[test]
    fn a_bitrate_rebuild_is_rare_and_cuts_go_first() {
        assert!(!bitrate_rebuild(2500, 1000, 2.0), "never within five seconds");
        assert!(bitrate_rebuild(2500, 1800, 6.0), "a big cut");
        assert!(bitrate_rebuild(2500, 2250, 6.0), "a mild cut of 10 % reaches the encoder");
        assert!(bitrate_rebuild(2500, 2000, 6.0), "a cut under 25 % is applied too");
        assert!(!bitrate_rebuild(2500, 2300, 60.0), "under 10 % is noise");
        assert!(!bitrate_rebuild(2500, 2400, 60.0));
        assert!(bitrate_rebuild(2500, 3500, 60.0), "the auto ceiling is reachable from the plan rate");
        assert!(!bitrate_rebuild(2500, 3000, 60.0), "a small rise waits");
        assert!(bitrate_rebuild(2000, 3000, 60.0));
        assert!(!bitrate_rebuild(2500, 1000, 4.9), "cuts are still at most every five seconds");
    }
}
