// SPDX-License-Identifier: AGPL-3.0-or-later
// Node end-to-end: a host or guest speaking the browser page's protocol over a real relay with the WASM
// game. usage: node e2e.mjs host|guest <relay-base-url> [CODE] [frames]   (prints JSON hashes at the end)
import { createRequire } from "node:module";
const require = createRequire(import.meta.url);
const w = require("./pkg-node/parlor_netplay_web.js");
const [role, base, codeArg, framesArg] = process.argv.slice(2);
const frames = +(framesArg || 600), token = `${role}-${process.pid}`;
let code = codeArg;
if (role === "host" && !code) code = (await (await fetch(base + "/api/new")).json()).code;
if (role === "host") console.error("CODE", code);
const ws = new WebSocket(base.replace(/^http/, "ws") + "/ws/" + code);
const send = (data, to) => ws.send(JSON.stringify(to == null ? { t: "msg", data } : { t: "msg", data, to }));
let myId, members = [], started = false, guest, t0 = performance.now();
const peers = new Map();
ws.onopen = () => ws.send(JSON.stringify({ t: "name", name: role === "host" ? "Hosty" : "Guesty" }));
const publish = () => send({ k: "pl", t: "roster", game: { core: "bumperbash", title: "Bumper Bash", crc: "", max: 4 }, started, delay: 2, pred: 12,
  members: members.map((m) => ({ tok: m.tok, peer: m.peer, ready: m.ready, spec: false, slots: m.slots })) });
ws.onmessage = (ev) => {
  const m = JSON.parse(ev.data);
  if (m.t === "welcome") { myId = m.id; if (role === "host") { members = [{ tok: token, peer: myId, ready: true, slots: [0] }]; } else send({ k: "pl", t: "hello", tok: token, couch: 1, spec: false, core: "bumperbash", crc: "" }); }
  else if (m.t === "msg" && m.data?.k === "pl") {
    const d = m.data;
    if (role === "host" && d.t === "hello" && !members.some((x) => x.tok === d.tok)) { members.push({ tok: d.tok, peer: m.from, ready: false, slots: [members.length] }); publish(); }
    else if (role === "host" && d.t === "ready") { const x = members.find((y) => y.tok === d.tok); if (x) x.ready = d.on; publish(); if (members.length > 1 && members.every((y) => y.ready) && !started) { started = true; publish(); begin(); } }
    else if (role === "guest" && d.t === "roster") { members = d.members; const me = members.find((x) => x.tok === token); if (me && !me.ready && !started && !d.started) send({ k: "pl", t: "ready", tok: token, on: true }); if (d.started && me && !guest) { started = true; begin(); } }
  } else if (m.t === "msg" && m.data?.k === "np" && guest) guest.handle(m.from, JSON.stringify(m.data), performance.now() - t0);
};
function begin() {
  const me = members.find((x) => x.tok === token);
  guest = new w.Guest(JSON.stringify({ slots: members.length, local: me.slots, host: 0, spectator: false, delay: 2, maxpred: 12, join: false }));
  let next = performance.now(), n = 0, rng = role === "host" ? 12345 : 6789;
  let mask = 0;
  const timer = setInterval(() => {
    const now = performance.now();
    while (next <= now) {
      rng = (rng * 1103515245 + 12345) & 0x7fffffff;
      if (rng % 9 === 0) mask = (rng >> 8) & 0x0ff0;
      guest.tick(new Uint16Array([mask]), now - t0);
      for (const o of JSON.parse(guest.drain(now - t0))) send(JSON.parse(o.text), o.to ?? undefined);
      next += (1000 / 60) * guest.time_scale();
    }
    if (guest.frame() >= frames && ++n > 90) { clearInterval(timer); console.log(JSON.stringify({ frame: guest.frame(), hashes: JSON.parse(guest.hashes()), status: JSON.parse(guest.status()) })); ws.close(); process.exit(0); }
  }, 4);
}
setTimeout(() => { console.error("timeout"); process.exit(2); }, 180000);
