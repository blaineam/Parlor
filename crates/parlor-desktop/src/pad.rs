// SPDX-License-Identifier: AGPL-3.0-or-later
//! Gamepads and keyboard -> libretro joypad state, eight ports.
//! Bits follow RETRO_DEVICE_ID_JOYPAD_*: B=0 Y=1 SELECT=2 START=3 UP=4 DOWN=5 LEFT=6 RIGHT=7 A=8 X=9 L=10 R=11 L2=12 R2=13 L3=14 R3=15.
use gilrs::{Axis, Button, EventType, GamepadId, Gilrs};
use std::collections::BTreeMap;
use std::time::{Duration, Instant};

pub const PORTS: usize = 8;
pub const B: u16 = 1 << 0;
pub const Y: u16 = 1 << 1;
pub const SELECT: u16 = 1 << 2;
pub const START: u16 = 1 << 3;
pub const UP: u16 = 1 << 4;
pub const DOWN: u16 = 1 << 5;
pub const LEFT: u16 = 1 << 6;
pub const RIGHT: u16 = 1 << 7;
pub const A: u16 = 1 << 8;
pub const X: u16 = 1 << 9;
pub const L: u16 = 1 << 10;
pub const R: u16 = 1 << 11;
pub const L2: u16 = 1 << 12;
pub const R2: u16 = 1 << 13;
pub const L3: u16 = 1 << 14;
pub const R3: u16 = 1 << 15;

#[derive(Clone, Copy, Default, PartialEq, Debug)]
pub struct PadState {
    pub mask: u16,
    pub lx: i16,
    pub ly: i16,
    pub rx: i16,
    pub ry: i16,
}

/// Positional mapping (the button under the right thumb is libretro A on every layout, like RetroArch's auto-config).
pub fn button_bit(b: Button) -> Option<u16> {
    Some(match b {
        Button::South => B,
        Button::East => A,
        Button::West => Y,
        Button::North => X,
        Button::LeftTrigger => L,
        Button::RightTrigger => R,
        Button::LeftTrigger2 => L2,
        Button::RightTrigger2 => R2,
        Button::Select => SELECT,
        Button::Start => START,
        Button::LeftThumb => L3,
        Button::RightThumb => R3,
        Button::DPadUp => UP,
        Button::DPadDown => DOWN,
        Button::DPadLeft => LEFT,
        Button::DPadRight => RIGHT,
        _ => return None,
    })
}

fn axis_i16(v: f32) -> i16 {
    let v = if v.abs() < 0.12 { 0.0 } else { v }; // dead zone
    (v.clamp(-1.0, 1.0) * 32767.0) as i16
}

/// The first seat that neither a controller nor the keyboard holds.
fn free_seat(pads: &[bool; PORTS], keyboard: Option<usize>) -> Option<usize> {
    (0..PORTS).find(|&i| !pads[i] && keyboard != Some(i))
}

/// Menu navigation, from any controller: the same meaning on every screen of the library and the pause menu.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Nav {
    Up,
    Down,
    Left,
    Right,
    /// South button: choose.
    Confirm,
    /// East button: back out.
    Back,
    /// North button: the screen's secondary action (favorite in the library).
    Alt,
    /// West button: edit.
    Edit,
    /// Start or the guide button: the pause menu while playing.
    Menu,
    /// Shoulder buttons: previous / next tab or shelf.
    Prev,
    Next,
}

/// The libretro buttons a player can remap, in the order the remap screen asks for them.
pub const REMAPPABLE: [(&str, u16); 16] = [
    ("Up", UP), ("Down", DOWN), ("Left", LEFT), ("Right", RIGHT),
    ("A", A), ("B", B), ("X", X), ("Y", Y),
    ("L", L), ("R", R), ("L2", L2), ("R2", R2),
    ("L3", L3), ("R3", R3), ("Select", SELECT), ("Start", START),
];

/// The physical buttons gilrs names, as the strings a saved profile uses.
pub const PHYSICAL: [(&str, Button); 17] = [
    ("South", Button::South), ("East", Button::East), ("West", Button::West), ("North", Button::North),
    ("LeftTrigger", Button::LeftTrigger), ("RightTrigger", Button::RightTrigger),
    ("LeftTrigger2", Button::LeftTrigger2), ("RightTrigger2", Button::RightTrigger2),
    ("Select", Button::Select), ("Start", Button::Start),
    ("LeftThumb", Button::LeftThumb), ("RightThumb", Button::RightThumb),
    ("DPadUp", Button::DPadUp), ("DPadDown", Button::DPadDown), ("DPadLeft", Button::DPadLeft), ("DPadRight", Button::DPadRight),
    ("Mode", Button::Mode),
];

pub fn physical_name(b: Button) -> Option<&'static str> {
    PHYSICAL.iter().find(|(_, x)| *x == b).map(|(n, _)| *n)
}
#[cfg(test)]
pub fn physical_from(name: &str) -> Option<Button> {
    PHYSICAL.iter().find(|(n, _)| *n == name).map(|(_, b)| *b)
}
/// Friendly names for the remap screen (positional, never a maker's labels).
pub fn physical_label(name: &str) -> &'static str {
    match name {
        "South" => crate::i18n::tr("Bottom button"), "East" => crate::i18n::tr("Right button"), "West" => crate::i18n::tr("Left button"), "North" => crate::i18n::tr("Top button"),
        "LeftTrigger" => crate::i18n::tr("Left bumper"), "RightTrigger" => crate::i18n::tr("Right bumper"), "LeftTrigger2" => crate::i18n::tr("Left trigger"), "RightTrigger2" => crate::i18n::tr("Right trigger"),
        "Select" => crate::i18n::tr("Back / Select"), "Start" => crate::i18n::tr("Start"), "LeftThumb" => crate::i18n::tr("Left stick press"), "RightThumb" => crate::i18n::tr("Right stick press"),
        "DPadUp" => crate::i18n::tr("D-pad up"), "DPadDown" => crate::i18n::tr("D-pad down"), "DPadLeft" => crate::i18n::tr("D-pad left"), "DPadRight" => crate::i18n::tr("D-pad right"), "Mode" => crate::i18n::tr("Guide"),
        _ => crate::i18n::tr("Button"),
    }
}

/// Per-controller button layout the player made: physical button name -> libretro bit. Stored by controller name, so a pad keeps
/// its layout whichever port it plugs into.
pub type Profile = BTreeMap<String, u16>;

struct Rumbler {
    effect: Option<gilrs::ff::Effect>,
    last: (u16, u16),
}

/// Up to eight pads; the first to connect gets the first free port and keeps it until unplugged.
pub struct Pads {
    gilrs: Option<Gilrs>,
    slots: [Option<GamepadId>; PORTS],
    keyboard: Option<usize>,
    pub state: [PadState; PORTS],
    pub init_error: Option<String>,
    pub profiles: BTreeMap<String, Profile>,
    /// Navigation presses since the last `take_nav` (any controller).
    nav: Vec<Nav>,
    /// While set, the next physical button press is captured for the remap screen instead of reaching the game.
    pub capture: bool,
    pub captured: Option<(String, &'static str)>,
    held_dir: Option<(Nav, Instant, Instant)>,
    stick_dir: Option<Nav>,
    rumblers: [Option<Rumbler>; PORTS],
    /// Pressed physical buttons on the pad in each port (for the "press to see it light up" view).
    pub physical: [Vec<&'static str>; PORTS],
    pub guide_pressed: bool,
}

impl Pads {
    pub fn new() -> Pads {
        let (gilrs, init_error) = match Gilrs::new() {
            Ok(g) => (Some(g), None),
            Err(e) => (None, Some(e.to_string())),
        };
        let mut p = Pads {
            gilrs,
            slots: [None; PORTS],
            keyboard: None,
            state: [PadState::default(); PORTS],
            init_error,
            profiles: BTreeMap::new(),
            nav: vec![],
            capture: false,
            captured: None,
            held_dir: None,
            stick_dir: None,
            rumblers: std::array::from_fn(|_| None),
            physical: std::array::from_fn(|_| vec![]),
            guide_pressed: false,
        };
        let ids: Vec<GamepadId> = p.gilrs.iter().flat_map(|g| g.gamepads().filter(|(_, pad)| pad.is_connected()).map(|(id, _)| id)).collect();
        for id in ids {
            p.assign(id);
        }
        p
    }
    fn assign(&mut self, id: GamepadId) -> Option<usize> {
        if let Some(i) = self.slots.iter().position(|s| *s == Some(id)) {
            return Some(i);
        }
        let i = free_seat(&self.taken(), self.keyboard)?;
        self.slots[i] = Some(id);
        Some(i)
    }
    fn taken(&self) -> [bool; PORTS] {
        std::array::from_fn(|i| self.slots[i].is_some())
    }
    /// Seats no controller holds, lowest first: shared-keyboard players sit in these.
    pub fn free_seats(&self) -> Vec<usize> {
        (0..PORTS).filter(|i| self.slots[*i].is_none()).collect()
    }
    pub fn connected(&self) -> usize {
        self.slots.iter().flatten().count()
    }
    pub fn names(&self) -> Vec<String> {
        let Some(g) = &self.gilrs else { return vec![] };
        self.slots.iter().flatten().map(|id| g.gamepad(*id).name().to_string()).collect()
    }
    /// (port, name) for every connected pad.
    pub fn roster(&self) -> Vec<(usize, String)> {
        let Some(g) = &self.gilrs else { return vec![] };
        self.slots.iter().enumerate().filter_map(|(i, s)| s.map(|id| (i, g.gamepad(id).name().to_string()))).collect()
    }
    fn name_at(&self, port: usize) -> Option<String> {
        let g = self.gilrs.as_ref()?;
        self.slots[port].map(|id| g.gamepad(id).name().to_string())
    }
    /// Which libretro bit a physical button plays on this pad: the player's layout, else the positional default.
    pub fn bit_for(&self, pad_name: &str, b: Button) -> Option<u16> {
        if let (Some(p), Some(n)) = (self.profiles.get(pad_name), physical_name(b)) {
            if let Some(bit) = p.get(n) {
                return if *bit == 0 { None } else { Some(*bit) };
            }
        }
        button_bit(b)
    }
    pub fn take_nav(&mut self) -> Vec<Nav> {
        std::mem::take(&mut self.nav)
    }
    fn nav_for(b: Button) -> Option<Nav> {
        Some(match b {
            Button::DPadUp => Nav::Up,
            Button::DPadDown => Nav::Down,
            Button::DPadLeft => Nav::Left,
            Button::DPadRight => Nav::Right,
            Button::South => Nav::Confirm,
            Button::East => Nav::Back,
            Button::North => Nav::Alt,
            Button::West => Nav::Edit,
            Button::Start | Button::Mode => Nav::Menu,
            Button::LeftTrigger => Nav::Prev,
            Button::RightTrigger => Nav::Next,
            _ => return None,
        })
    }
    /// Drain pending events into `state`. Call once per UI/emulation tick.
    pub fn poll(&mut self) {
        let mut events = Vec::new();
        if let Some(g) = &mut self.gilrs {
            while let Some(e) = g.next_event() {
                events.push(e);
            }
        }
        for e in events {
            match e.event {
                EventType::Connected => {
                    self.assign(e.id);
                }
                EventType::Disconnected => {
                    if let Some(i) = self.slots.iter().position(|s| *s == Some(e.id)) {
                        self.slots[i] = None;
                        self.state[i] = PadState::default();
                        self.rumblers[i] = None;
                        self.physical[i].clear();
                    }
                }
                EventType::ButtonPressed(b, _) | EventType::ButtonReleased(b, _) => {
                    let down = matches!(e.event, EventType::ButtonPressed(..));
                    let Some(i) = self.assign(e.id) else { continue };
                    let name = self.name_at(i).unwrap_or_default();
                    if let Some(pn) = physical_name(b) {
                        self.physical[i].retain(|x| *x != pn);
                        if down {
                            self.physical[i].push(pn);
                        }
                    }
                    if b == Button::Mode {
                        self.guide_pressed = down;
                    }
                    if down {
                        if self.capture {
                            if let Some(pn) = physical_name(b) {
                                self.captured = Some((name.clone(), pn));
                                self.capture = false;
                            }
                            continue;
                        }
                        if let Some(n) = Self::nav_for(b) {
                            self.nav.push(n);
                            if matches!(n, Nav::Up | Nav::Down | Nav::Left | Nav::Right) {
                                let now = Instant::now();
                                self.held_dir = Some((n, now, now + Duration::from_millis(380)));
                            }
                        }
                    } else if let Some((n, ..)) = self.held_dir {
                        if Self::nav_for(b) == Some(n) {
                            self.held_dir = None;
                        }
                    }
                    if let Some(bit) = self.bit_for(&name, b) {
                        if down {
                            self.state[i].mask |= bit
                        } else {
                            self.state[i].mask &= !bit
                        }
                    }
                }
                EventType::AxisChanged(a, v, _) => {
                    if let Some(i) = self.assign(e.id) {
                        let s = &mut self.state[i];
                        match a {
                            Axis::LeftStickX => s.lx = axis_i16(v),
                            Axis::LeftStickY => s.ly = axis_i16(-v), // libretro: down is positive
                            Axis::RightStickX => s.rx = axis_i16(v),
                            Axis::RightStickY => s.ry = axis_i16(-v),
                            _ => {}
                        }
                        // The left stick also moves through menus, with the same repeat as the d-pad.
                        if matches!(a, Axis::LeftStickX | Axis::LeftStickY) {
                            let (x, y) = (self.state[i].lx as f32 / 32767.0, self.state[i].ly as f32 / 32767.0);
                            let dir = stick_nav(x, y);
                            if dir != self.stick_dir {
                                self.stick_dir = dir;
                                if let Some(d) = dir {
                                    self.nav.push(d);
                                    let now = Instant::now();
                                    self.held_dir = Some((d, now, now + Duration::from_millis(380)));
                                } else {
                                    self.held_dir = None;
                                }
                            }
                        }
                    }
                }
                _ => {}
            }
        }
        // Held direction repeats (menus only read `nav`; the game reads `state`).
        if let Some((d, _, at)) = self.held_dir {
            if Instant::now() >= at {
                self.nav.push(d);
                self.held_dir = Some((d, Instant::now(), Instant::now() + Duration::from_millis(95)));
            }
        }
    }

    /// Drives the motors of the pad in `port` (strong, weak: 0..0xffff, what the core asked for). Cheap when nothing changed.
    pub fn rumble(&mut self, port: usize, strong: u16, weak: u16) {
        use gilrs::ff::{BaseEffect, BaseEffectType, EffectBuilder, Repeat, Replay, Ticks};
        if port >= PORTS {
            return;
        }
        let (Some(id), Some(g)) = (self.slots[port], self.gilrs.as_mut()) else { return };
        let r = self.rumblers[port].get_or_insert(Rumbler { effect: None, last: (0, 0) });
        if r.last == (strong, weak) {
            return;
        }
        r.last = (strong, weak);
        r.effect = None; // dropping an effect stops it
        if strong == 0 && weak == 0 || !g.gamepad(id).is_ff_supported() {
            return;
        }
        let play = Replay { play_for: Ticks::from_ms(1000), ..Default::default() };
        let built = EffectBuilder::new()
            .add_effect(BaseEffect { kind: BaseEffectType::Strong { magnitude: strong }, scheduling: play, ..Default::default() })
            .add_effect(BaseEffect { kind: BaseEffectType::Weak { magnitude: weak }, scheduling: play, ..Default::default() })
            .repeat(Repeat::Infinitely)
            .gamepads(&[id])
            .finish(g);
        if let Ok(eff) = built {
            let _ = eff.play();
            r.effect = Some(eff);
        }
    }
    pub fn stop_rumble(&mut self) {
        for r in self.rumblers.iter_mut().flatten() {
            r.effect = None;
            r.last = (0, 0);
        }
    }
}

fn stick_nav(x: f32, y: f32) -> Option<Nav> {
    if x.abs().max(y.abs()) < 0.6 {
        return None;
    }
    Some(if x.abs() > y.abs() { if x > 0.0 { Nav::Right } else { Nav::Left } } else if y > 0.0 { Nav::Down } else { Nav::Up })
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn face_buttons_are_positional() {
        assert_eq!(button_bit(Button::South), Some(B));
        assert_eq!(button_bit(Button::East), Some(A));
        assert_eq!(button_bit(Button::Start), Some(START));
        assert_eq!(button_bit(Button::DPadUp), Some(UP));
        assert_eq!(button_bit(Button::Mode), None);
    }
    #[test]
    fn every_libretro_bit_is_reachable() {
        let all = [
            Button::South,
            Button::East,
            Button::West,
            Button::North,
            Button::LeftTrigger,
            Button::RightTrigger,
            Button::LeftTrigger2,
            Button::RightTrigger2,
            Button::Select,
            Button::Start,
            Button::LeftThumb,
            Button::RightThumb,
            Button::DPadUp,
            Button::DPadDown,
            Button::DPadLeft,
            Button::DPadRight,
        ];
        let m = all
            .iter()
            .filter_map(|b| button_bit(*b))
            .fold(0u16, |a, b| a | b);
        assert_eq!(m, 0xFFFF);
    }
    #[test]
    fn dead_zone_and_range() {
        assert_eq!(axis_i16(0.05), 0);
        assert_eq!(axis_i16(1.0), 32767);
        assert_eq!(axis_i16(-2.0), -32767);
    }
    #[test]
    fn keyboard_and_controllers_get_their_own_seats() {
        let mut pads = [false; PORTS];
        assert_eq!(free_seat(&pads, None), Some(0)); // keyboard alone is player 1
        assert_eq!(free_seat(&pads, Some(0)), Some(1)); // a controller plugged in later is player 2
        pads[0] = true;
        assert_eq!(free_seat(&pads, None), Some(1)); // a controller already there: the keyboard is player 2
        assert_eq!(free_seat(&[true; PORTS], None), None);
    }
    #[test]
    fn eight_ports() {
        assert_eq!(PORTS, 8);
    }
}

#[cfg(test)]
mod tests_nav {
    use super::*;
    #[test]
    fn sticks_navigate_past_a_threshold_only() {
        assert_eq!(stick_nav(0.3, 0.3), None);
        assert_eq!(stick_nav(0.9, 0.1), Some(Nav::Right));
        assert_eq!(stick_nav(-0.1, -0.9), Some(Nav::Up));
        assert_eq!(stick_nav(0.1, 0.9), Some(Nav::Down));
    }
    #[test]
    fn physical_names_round_trip_and_every_button_has_a_label() {
        for (n, b) in PHYSICAL {
            assert_eq!(physical_from(n), Some(b));
            assert_ne!(physical_label(n), "Button");
            assert_eq!(physical_name(b), Some(n));
        }
    }
    #[test]
    fn remappable_covers_all_sixteen_bits_once() {
        let m = REMAPPABLE.iter().fold(0u16, |a, (_, b)| a | b);
        assert_eq!(m, 0xFFFF);
        assert_eq!(REMAPPABLE.len(), 16);
    }
}
