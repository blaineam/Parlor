// SPDX-License-Identifier: AGPL-3.0-or-later
//! A local stand-in for the Tether relay (`Tether/relay/src/index.js`), for tests: the same frames (welcome, join, rename, leave, msg),
//! lowest-free peer ids, host = lowest id, `GET /api/new`, and the same limits: a message over 16 KB, or more than 40 in a second from one
//! peer, is dropped without a word.
use std::collections::HashMap;
use std::io::{Read, Write};
use std::net::{TcpListener, TcpStream};
use std::sync::mpsc::{channel, Sender};
use std::sync::{Arc, Mutex};
use std::time::Duration;
use tungstenite::Message;

struct Peer {
    id: u32,
    name: String,
    tx: Sender<String>,
}

const MAX_MSG_BYTES: usize = 16 * 1024;
const MAX_MSGS_PER_SEC: u32 = 40;

/// Tests that point `PARLOR_RELAY` at their own local relay must not overlap.
pub static ENV: Mutex<()> = Mutex::new(());

type Rooms = Arc<Mutex<HashMap<String, Vec<Peer>>>>;

/// Starts the relay on a free local port; returns its base URL.
pub fn start() -> String {
    let l = TcpListener::bind("127.0.0.1:0").unwrap();
    let base = format!("http://{}", l.local_addr().unwrap());
    let rooms: Rooms = Default::default();
    std::thread::spawn(move || {
        for (n, s) in l.incoming().flatten().enumerate() {
            let rooms = rooms.clone();
            std::thread::spawn(move || serve(s, rooms, n));
        }
    });
    base
}

fn broadcast(room: &[Peer], except: Option<u32>, v: serde_json::Value) {
    let s = v.to_string();
    for p in room.iter().filter(|p| Some(p.id) != except) {
        let _ = p.tx.send(s.clone());
    }
}

fn serve(mut s: TcpStream, rooms: Rooms, n: usize) {
    let mut head = [0u8; 16];
    let k = s.peek(&mut head).unwrap_or(0);
    if head[..k].starts_with(b"GET /api/new") {
        let mut buf = [0u8; 2048];
        let _ = s.read(&mut buf);
        let body = format!("{{\"code\":\"T{:04}\"}}", n % 10000);
        let _ = write!(s, "HTTP/1.1 200 OK\r\ncontent-type: application/json\r\ncontent-length: {}\r\nconnection: close\r\n\r\n{body}", body.len());
        return;
    }
    let mut code = String::new();
    let Ok(mut ws) = tungstenite::accept_hdr(s, |req: &tungstenite::handshake::server::Request, resp| {
        code = req.uri().path().trim_start_matches("/ws/").to_uppercase();
        Ok(resp)
    }) else {
        return;
    };
    let (tx, rx) = channel::<String>();
    let id = {
        let mut g = rooms.lock().unwrap();
        let room = g.entry(code.clone()).or_default();
        let id = (0..).find(|i| !room.iter().any(|p| p.id == *i)).unwrap();
        room.push(Peer { id, name: format!("Player {}", id + 1), tx: tx.clone() });
        let host = room.iter().map(|p| p.id).min().unwrap();
        let peers: Vec<_> = room.iter().map(|p| serde_json::json!({"id": p.id, "name": p.name})).collect();
        let _ = tx.send(serde_json::json!({"t": "welcome", "id": id, "host": host, "peers": peers}).to_string());
        broadcast(room, Some(id), serde_json::json!({"t": "join", "peer": {"id": id, "name": format!("Player {}", id + 1)}}));
        id
    };
    let _ = ws.get_mut().set_read_timeout(Some(Duration::from_millis(10)));
    let mut bucket = (std::time::Instant::now(), 0u32);
    'conn: loop {
        while let Ok(out) = rx.try_recv() {
            if ws.send(Message::text(out)).is_err() {
                break 'conn;
            }
        }
        match ws.read() {
            Ok(Message::Text(t)) => {
                if t.as_str().encode_utf16().count() > MAX_MSG_BYTES {
                    continue;
                }
                if bucket.0.elapsed() >= Duration::from_secs(1) {
                    bucket = (std::time::Instant::now(), 0);
                }
                bucket.1 += 1;
                if bucket.1 > MAX_MSGS_PER_SEC {
                    continue;
                }
                let Ok(v) = serde_json::from_str::<serde_json::Value>(t.as_str()) else { continue };
                let mut g = rooms.lock().unwrap();
                let room = g.get_mut(&code).unwrap();
                match v["t"].as_str() {
                    Some("name") => {
                        let name: String = v["name"].as_str().unwrap_or("").chars().take(24).collect();
                        if let Some(p) = room.iter_mut().find(|p| p.id == id) {
                            p.name = name.clone();
                        }
                        broadcast(room, None, serde_json::json!({"t": "rename", "id": id, "name": name}));
                    }
                    Some("msg") => {
                        let out = serde_json::json!({"t": "msg", "from": id, "data": v["data"]}).to_string();
                        let to = v["to"].as_u64();
                        for p in room.iter().filter(|p| p.id != id && to.map(|t| t == p.id as u64).unwrap_or(true)) {
                            let _ = p.tx.send(out.clone());
                        }
                    }
                    _ => {}
                }
            }
            Ok(Message::Close(_)) => break,
            Ok(_) => {}
            Err(tungstenite::Error::Io(e)) if matches!(e.kind(), std::io::ErrorKind::WouldBlock | std::io::ErrorKind::TimedOut) => {}
            Err(_) => break,
        }
    }
    let mut g = rooms.lock().unwrap();
    if let Some(room) = g.get_mut(&code) {
        room.retain(|p| p.id != id);
        let host = room.iter().map(|p| p.id).min();
        broadcast(room, None, serde_json::json!({"t": "leave", "id": id, "host": host}));
    }
}
