// SPDX-License-Identifier: AGPL-3.0-or-later
//! Gamepads and keyboard -> libretro joypad state, eight ports.
//! Bits follow RETRO_DEVICE_ID_JOYPAD_*: B=0 Y=1 SELECT=2 START=3 UP=4 DOWN=5 LEFT=6 RIGHT=7 A=8 X=9 L=10 R=11 L2=12 R2=13 L3=14 R3=15.
use gilrs::{Axis, Button, EventType, GamepadId, Gilrs};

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

/// Up to eight pads; the first to connect gets the first free port and keeps it until unplugged.
pub struct Pads {
    gilrs: Option<Gilrs>,
    slots: [Option<GamepadId>; PORTS],
    keyboard: Option<usize>,
    pub state: [PadState; PORTS],
    pub init_error: Option<String>,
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
        };
        let ids: Vec<GamepadId> = p
            .gilrs
            .iter()
            .flat_map(|g| {
                g.gamepads()
                    .filter(|(_, pad)| pad.is_connected())
                    .map(|(id, _)| id)
            })
            .collect();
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
    /// The keyboard as a player of its own: it takes the first free seat on its first key and stays there,
    /// so a keyboard and one controller are two players. With every seat taken it shares the first.
    pub fn keyboard_seat(&mut self, mask: u16) -> usize {
        if self.keyboard.is_none() && mask != 0 {
            self.keyboard = free_seat(&self.taken(), None);
        }
        self.keyboard.unwrap_or(0)
    }
    pub fn connected(&self) -> usize {
        self.slots.iter().flatten().count()
    }
    pub fn names(&self) -> Vec<String> {
        let Some(g) = &self.gilrs else { return vec![] };
        self.slots
            .iter()
            .flatten()
            .map(|id| g.gamepad(*id).name().to_string())
            .collect()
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
                    }
                }
                EventType::ButtonPressed(b, _) | EventType::ButtonReleased(b, _) => {
                    let down = matches!(e.event, EventType::ButtonPressed(..));
                    if let (Some(i), Some(bit)) = (self.assign(e.id), button_bit(b)) {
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
                    }
                }
                _ => {}
            }
        }
    }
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
