// SPDX-License-Identifier: AGPL-3.0-or-later
//! The Tether relay as a client: one WebSocket per lobby code, JSON frames, on its own thread. The same protocol the Apple app
//! (TetherKit `RelayClient`), Android and the browser page speak, so cross-play needs nothing here beyond the wire format:
//!   server to client: welcome {id, host, peers}, join {peer}, rename {id, name}, leave {id, host}, msg {from, data}
//!   client to server: name {name}, msg {data, to?}
//! The relay stores and logs nothing and allows 8 peers, 16 KB per message and 40 messages per second per peer.
use std::sync::mpsc::{channel, Receiver, Sender};
use std::time::{Duration, Instant};
use tungstenite::{stream::MaybeTlsStream, Message};

pub const DEFAULT_RELAY: &str = "https://tether-relay.wemiller.workers.dev";

/// Both TLS users in the app (the relay socket and `ureq`) are rustls, and the crate features leave two crypto providers to choose
/// from, so the process picks ring once, before anything connects.
pub fn install_tls() {
    let _ = rustls::crypto::ring::default_provider().install_default();
}

/// The relay to use: `PARLOR_RELAY` for a self-hosted one, else the shared Worker.
pub fn base() -> String {
    std::env::var("PARLOR_RELAY").ok().filter(|s| s.starts_with("http")).unwrap_or_else(|| DEFAULT_RELAY.to_string())
}

#[derive(Clone, Debug, PartialEq)]
pub struct Peer {
    pub id: u32,
    pub name: String,
}

#[derive(Clone, Debug, PartialEq)]
pub enum Event {
    /// Sent on every (re)connect; `me` can differ after a reconnect.
    Welcome { me: u32, host: u32, peers: Vec<Peer> },
    Join(Peer),
    Rename { id: u32, name: String },
    Leave { id: u32, host: Option<u32> },
    /// `data` is the raw JSON text of the message body.
    Msg { from: u32, data: String },
    Reconnecting(u32),
    Failed(String),
}

enum Cmd {
    Send(Option<u32>, String),
    Name(String),
    Close,
}

pub struct Relay {
    tx: Sender<Cmd>,
    pub rx: Receiver<Event>,
}

/// Letters and digits, upper case: what the relay accepts as a lobby code.
pub fn normalize(code: &str) -> String {
    code.to_uppercase().chars().filter(|c| c.is_ascii_alphanumeric()).collect()
}

/// A fresh lobby code from the relay (`GET /api/new`).
pub fn new_code(base: &str) -> Result<String, String> {
    let (status, body) = crate::http::get(&format!("{}/api/new", base.trim_end_matches('/')), "Parlor")?;
    if status != 200 {
        return Err(format!("the relay answered {status}"));
    }
    let v: serde_json::Value = serde_json::from_slice(&body).map_err(|e| e.to_string())?;
    let code = normalize(v["code"].as_str().unwrap_or(""));
    if (4..=8).contains(&code.len()) {
        Ok(code)
    } else {
        Err("the relay sent no room code".into())
    }
}

pub fn ws_url(base: &str, code: &str) -> String {
    let b = base.trim_end_matches('/');
    let b = if let Some(r) = b.strip_prefix("https://") {
        format!("wss://{r}")
    } else if let Some(r) = b.strip_prefix("http://") {
        format!("ws://{r}")
    } else {
        b.to_string()
    };
    format!("{b}/ws/{}", normalize(code))
}

/// The page a friend opens (or scans) to join: the same `?c=CODE` link every Parlor and the browser guest understand.
pub fn invite_url(base: &str, code: &str) -> String {
    format!("{}/parlor/?c={}", base.trim_end_matches('/'), normalize(code))
}

/// The room code in an invite: a bare code, an `https://.../parlor/?c=CODE` link or a `neonparlor://room?c=CODE` link.
pub fn code_from_invite(text: &str) -> Option<String> {
    let t = text.trim();
    let c = match t.split_once("c=") {
        Some((_, rest)) => normalize(rest.split(['&', '#']).next().unwrap_or("")),
        None => normalize(t),
    };
    ((4..=8).contains(&c.len()) && !t.contains(' ')).then_some(c)
}

impl Relay {
    pub fn connect(base: &str, code: &str, name: &str) -> Relay {
        let (ctx, crx) = channel();
        let (etx, erx) = channel();
        let (url, name) = (ws_url(base, code), name.to_string());
        std::thread::spawn(move || run(url, name, crx, etx));
        Relay { tx: ctx, rx: erx }
    }
    pub fn send(&self, to: Option<u32>, data: &str) {
        let _ = self.tx.send(Cmd::Send(to, data.to_string()));
    }
    pub fn rename(&self, name: &str) {
        let _ = self.tx.send(Cmd::Name(name.to_string()));
    }
}

impl Drop for Relay {
    fn drop(&mut self) {
        let _ = self.tx.send(Cmd::Close);
    }
}

type Socket = tungstenite::WebSocket<MaybeTlsStream<std::net::TcpStream>>;

fn set_timeout(ws: &mut Socket, d: Duration) {
    match ws.get_mut() {
        MaybeTlsStream::Plain(s) => {
            let _ = s.set_read_timeout(Some(d));
        }
        MaybeTlsStream::Rustls(s) => {
            let _ = s.sock.set_read_timeout(Some(d));
        }
        _ => {}
    }
}

fn parse(text: &str) -> Option<Event> {
    let v: serde_json::Value = serde_json::from_str(text).ok()?;
    let id = |x: &serde_json::Value| x.as_u64().map(|n| n as u32);
    let peer = |p: &serde_json::Value| Some(Peer { id: id(&p["id"])?, name: p["name"].as_str().unwrap_or("").chars().take(24).collect() });
    match v["t"].as_str()? {
        "welcome" => Some(Event::Welcome { me: id(&v["id"])?, host: id(&v["host"])?, peers: v["peers"].as_array().map(|a| a.iter().filter_map(peer).collect()).unwrap_or_default() }),
        "join" => Some(Event::Join(peer(&v["peer"])?)),
        "rename" => Some(Event::Rename { id: id(&v["id"])?, name: v["name"].as_str()?.chars().take(24).collect() }),
        "leave" => Some(Event::Leave { id: id(&v["id"])?, host: id(&v["host"]) }),
        "msg" => Some(Event::Msg { from: id(&v["from"])?, data: v["data"].to_string() }),
        _ => None,
    }
}

fn run(url: String, name: String, cmds: Receiver<Cmd>, evs: Sender<Event>) {
    let mut attempt = 0u32;
    let mut my_name = name;
    loop {
        match tungstenite::connect(url.as_str()) {
            Ok((mut ws, _)) => {
                attempt = 0;
                set_timeout(&mut ws, Duration::from_millis(40));
                let _ = ws.send(Message::text(serde_json::json!({"t": "name", "name": my_name}).to_string()));
                let mut last_ping = Instant::now();
                loop {
                    loop {
                        match cmds.try_recv() {
                            Ok(Cmd::Send(to, data)) => {
                                let body = match to {
                                    Some(t) => format!("{{\"t\":\"msg\",\"data\":{data},\"to\":{t}}}"),
                                    None => format!("{{\"t\":\"msg\",\"data\":{data}}}"),
                                };
                                if ws.send(Message::text(body)).is_err() {
                                    break;
                                }
                            }
                            Ok(Cmd::Name(n)) => {
                                my_name = n.clone();
                                let _ = ws.send(Message::text(serde_json::json!({"t": "name", "name": n}).to_string()));
                            }
                            Ok(Cmd::Close) | Err(std::sync::mpsc::TryRecvError::Disconnected) => {
                                let _ = ws.close(None);
                                let _ = ws.flush();
                                return;
                            }
                            Err(std::sync::mpsc::TryRecvError::Empty) => break,
                        }
                    }
                    if last_ping.elapsed() > Duration::from_secs(20) {
                        last_ping = Instant::now();
                        let _ = ws.send(Message::Ping(Default::default()));
                    }
                    match ws.read() {
                        Ok(Message::Text(t)) => {
                            if let Some(e) = parse(t.as_str()) {
                                if evs.send(e).is_err() {
                                    return;
                                }
                            }
                        }
                        Ok(Message::Close(_)) => break,
                        Ok(_) => {}
                        Err(tungstenite::Error::Io(e)) if matches!(e.kind(), std::io::ErrorKind::WouldBlock | std::io::ErrorKind::TimedOut) => {}
                        Err(_) => break,
                    }
                }
            }
            Err(e) => {
                // A full room answers 409 and a bad code 400: retrying cannot help.
                if let tungstenite::Error::Http(r) = &e {
                    let _ = evs.send(Event::Failed(if r.status() == 409 { "full".into() } else { format!("refused ({})", r.status()) }));
                    return;
                }
            }
        }
        attempt += 1;
        if attempt > 10 {
            let _ = evs.send(Event::Failed("The connection to the relay was lost.".into()));
            return;
        }
        if evs.send(Event::Reconnecting(attempt)).is_err() {
            return;
        }
        let until = Instant::now() + Duration::from_millis((attempt as u64 * 800).min(5000));
        while Instant::now() < until {
            match cmds.try_recv() {
                Ok(Cmd::Close) | Err(std::sync::mpsc::TryRecvError::Disconnected) => return,
                _ => std::thread::sleep(Duration::from_millis(50)),
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn urls_and_codes() {
        assert_eq!(ws_url("https://r.example/", "ab-c2d"), "wss://r.example/ws/ABC2D");
        assert_eq!(ws_url("http://127.0.0.1:8799", "xy12"), "ws://127.0.0.1:8799/ws/XY12");
        assert_eq!(invite_url("https://r.example", "abcd2"), "https://r.example/parlor/?c=ABCD2");
        assert_eq!(code_from_invite("https://r.example/parlor/?c=abcd2&x=1").as_deref(), Some("ABCD2"));
        assert_eq!(code_from_invite("neonparlor://room?c=K3M9P").as_deref(), Some("K3M9P"));
        assert_eq!(code_from_invite(" k3m9p ").as_deref(), Some("K3M9P"));
        assert_eq!(code_from_invite("two words"), None);
        assert_eq!(code_from_invite("abc"), None);
    }
    #[test]
    fn relay_frames_parse() {
        assert_eq!(parse(r#"{"t":"welcome","id":1,"host":0,"peers":[{"id":0,"name":"A"}]}"#), Some(Event::Welcome { me: 1, host: 0, peers: vec![Peer { id: 0, name: "A".into() }] }));
        assert_eq!(parse(r#"{"t":"leave","id":2,"host":null}"#), Some(Event::Leave { id: 2, host: None }));
        assert_eq!(parse(r#"{"t":"msg","from":3,"data":{"k":"pl"}}"#), Some(Event::Msg { from: 3, data: r#"{"k":"pl"}"#.into() }));
        assert_eq!(parse("not json"), None);
    }
}
