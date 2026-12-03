// SPDX-License-Identifier: AGPL-3.0-or-later
//! Adapter: a libretro `Host` as a netcode `Sim`.
use crate::Host;
use parlor_netplay::Sim;

pub struct HostSim<'a>(pub &'a mut Host);

impl Sim for HostSim<'_> {
    fn step(&mut self, inputs: &[u16], resim: bool) {
        for (port, &m) in inputs.iter().enumerate() {
            self.0.set_input(port, m, 0, 0, 0, 0);
        }
        self.0.set_audio_muted(resim);
        self.0.run_frame();
        if resim {
            self.0.set_audio_muted(false);
        }
    }
    fn save(&self, out: &mut Vec<u8>) -> bool {
        match self.0.serialize() {
            Some(v) => {
                out.extend_from_slice(&v);
                true
            }
            None => false,
        }
    }
    fn load(&mut self, data: &[u8]) -> bool {
        self.0.unserialize(data)
    }
    fn canonical(&self, state: &[u8], out: &mut Vec<u8>) {
        crate::netplay_cores::canonical(&self.0.name, state, out);
    }
}
