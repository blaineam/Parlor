// SPDX-License-Identifier: AGPL-3.0-or-later
//! Wire format: one JSON object per Tether relay `msg` payload, tagged `{"k":"np","t":...}` so
//! it can share a lobby with other message kinds. u64 hashes travel as hex strings (JS-safe).
//! Web guests implement the same shapes (see docs/NETPLAY.md).
use base64::{engine::general_purpose::STANDARD as B64, Engine};
use serde_json::{json, Value};

#[derive(Clone, Debug, PartialEq)]
pub enum Msg {
    /// Inputs for `slots` starting at frame `from`, redundantly resent until acked.
    /// `cur` = sender's current frame, `acks` = (slot, next frame needed) for every slot.
    Inputs { from: u32, cur: u32, slots: Vec<(u8, Vec<u16>)>, acks: Vec<(u8, u32)> },
    /// State hash of the start of `frame`; `seat` = sender's first slot, -1 for spectators.
    Hash { seat: i8, frame: u32, hash: u64 },
    Ping { n: u32, t: u64 },
    Pong { n: u32, t: u64 },
    /// Ask the host for an authoritative snapshot (resync, rejoin, spectating).
    SnapReq,
    /// One chunk of a deflated snapshot of the state at the start of `frame`.
    Snap { frame: u32, hash: u64, raw_len: u32, idx: u16, n: u16, data: Vec<u8> },
}

pub fn encode(m: &Msg) -> String {
    let v = match m {
        Msg::Inputs { from, cur, slots, acks } => json!({
            "k": "np", "t": "in", "f": from, "c": cur,
            "s": slots.iter().map(|(s, v)| json!([s, v])).collect::<Vec<_>>(),
            "a": acks.iter().map(|(s, n)| json!([s, n])).collect::<Vec<_>>(),
        }),
        Msg::Hash { seat, frame, hash } => json!({"k":"np","t":"h","p":seat,"f":frame,"h":format!("{hash:016x}")}),
        Msg::Ping { n, t } => json!({"k":"np","t":"ping","n":n,"ts":t}),
        Msg::Pong { n, t } => json!({"k":"np","t":"pong","n":n,"ts":t}),
        Msg::SnapReq => json!({"k":"np","t":"rq"}),
        Msg::Snap { frame, hash, raw_len, idx, n, data } => json!({
            "k":"np","t":"snap","f":frame,"h":format!("{hash:016x}"),"len":raw_len,"i":idx,"n":n,"d":B64.encode(data)
        }),
    };
    v.to_string()
}

fn u(v: &Value, k: &str) -> Option<u64> { v.get(k)?.as_u64() }
fn hex(v: &Value, k: &str) -> Option<u64> { u64::from_str_radix(v.get(k)?.as_str()?, 16).ok() }

/// Returns None for anything that is not a well-formed netplay message (other games' traffic,
/// garbage from untrusted peers): callers just ignore it.
pub fn decode(text: &str) -> Option<Msg> {
    let v: Value = serde_json::from_str(text).ok()?;
    if v.get("k")?.as_str()? != "np" { return None; }
    match v.get("t")?.as_str()? {
        "in" => {
            let mut slots = Vec::new();
            for e in v.get("s")?.as_array()?.iter().take(8) {
                let a = e.as_array()?;
                let slot = a.first()?.as_u64()?;
                if slot > 15 { return None; }
                let vals = a.get(1)?.as_array()?;
                if vals.len() > 256 { return None; }
                let vals = vals.iter().map(|x| x.as_u64().filter(|&n| n <= 0xffff).map(|n| n as u16)).collect::<Option<Vec<_>>>()?;
                slots.push((slot as u8, vals));
            }
            let mut acks = Vec::new();
            for e in v.get("a")?.as_array()?.iter().take(16) {
                let a = e.as_array()?;
                acks.push((a.first()?.as_u64()? as u8, a.get(1)?.as_u64()?.min(u32::MAX as u64) as u32));
            }
            Some(Msg::Inputs { from: u(&v, "f")? as u32, cur: u(&v, "c")? as u32, slots, acks })
        }
        "h" => Some(Msg::Hash { seat: v.get("p")?.as_i64()?.clamp(-1, 15) as i8, frame: u(&v, "f")? as u32, hash: hex(&v, "h")? }),
        "ping" => Some(Msg::Ping { n: u(&v, "n")? as u32, t: u(&v, "ts")? }),
        "pong" => Some(Msg::Pong { n: u(&v, "n")? as u32, t: u(&v, "ts")? }),
        "rq" => Some(Msg::SnapReq),
        "snap" => {
            let data = B64.decode(v.get("d")?.as_str()?).ok()?;
            let (idx, n) = (u(&v, "i")? as u16, u(&v, "n")? as u16);
            if n == 0 || idx >= n || data.len() > 10_000 { return None; }
            Some(Msg::Snap { frame: u(&v, "f")? as u32, hash: hex(&v, "h")?, raw_len: u(&v, "len")? as u32, idx, n, data })
        }
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn roundtrip_and_garbage() {
        let ms = [
            Msg::Inputs { from: 7, cur: 9, slots: vec![(0, vec![1, 2, 65535]), (1, vec![])], acks: vec![(0, 3), (2, 4_000_000)] },
            Msg::Hash { seat: -1, frame: 30, hash: u64::MAX },
            Msg::Ping { n: 1, t: 123456789012 },
            Msg::Pong { n: 1, t: 5 },
            Msg::SnapReq,
            Msg::Snap { frame: 60, hash: 0xdead_beef_0000_0001, raw_len: 99, idx: 1, n: 3, data: vec![0, 1, 2, 255] },
        ];
        for m in ms { assert_eq!(decode(&encode(&m)).as_ref(), Some(&m)); }
        for bad in ["", "{}", "[1]", r#"{"k":"zap","t":"in"}"#, r#"{"k":"np","t":"in","f":1,"c":1,"s":[[0,[70000]]],"a":[]}"#,
                    r#"{"k":"np","t":"snap","f":1,"h":"zz","len":1,"i":0,"n":1,"d":""}"#, r#"{"k":"np","t":"nope"}"#] {
            assert!(decode(bad).is_none(), "{bad}");
        }
    }
    #[test]
    fn snap_chunk_fits_relay_limit() {
        let m = Msg::Snap { frame: 1, hash: 1, raw_len: 1, idx: 0, n: 1, data: vec![0xAB; 9000] };
        assert!(encode(&m).len() < 16 * 1024);
    }
}
