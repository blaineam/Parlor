// SPDX-License-Identifier: AGPL-3.0-or-later
// Drives the seat page the way a phone does: WebKit (Safari's engine) or Chromium with an iPhone / iPad profile (touch, coarse pointer,
// small viewport, optional landscape), against a running host. Prints connection, latency, audio and layout facts and saves screenshots.
//   npm i playwright-core   (once; `npx playwright-core install webkit` for the Safari engine)
//   python3 -m http.server 8765 --directory crates/parlor-remote/web &      # the page under test, served locally
//   node mobile-guest.mjs "<invite url>" --engine webkit --device "iPhone 15" --seconds 15 --shots /tmp/shots [--landscape]
// The invite URL's room code and secret are reused, but the page is loaded from localhost with ?relay=<the invite's origin>.
import { webkit, chromium, devices } from "playwright-core";

const invite = new URL(process.argv[2]);
const arg = (k, d) => { const i = process.argv.indexOf("--" + k); return i > 0 ? process.argv[i + 1] : d; };
const flag = (k) => process.argv.includes("--" + k);
const engine = arg("engine", "webkit"), deviceName = arg("device", "iPhone 15"), secs = +arg("seconds", 15), shots = arg("shots", "");
const local = arg("page", "http://localhost:8765/index.html");
const dev = devices[deviceName] || {};
const url = `${local}?c=${invite.searchParams.get("c")}&relay=${encodeURIComponent(invite.origin)}${invite.hash}`;
const browser = await (engine === "chromium" ? chromium.launch({ channel: "chrome", args: ["--disable-features=WebRtcHideLocalIpsWithMdns"] }) : webkit.launch());
const ctx = await browser.newContext({ ...dev, ...(flag("landscape") ? { viewport: { width: dev.viewport?.height || 844, height: dev.viewport?.width || 390 }, screen: { width: dev.viewport?.height || 844, height: dev.viewport?.width || 390 } } : {}) });
const p = await ctx.newPage();
const log = [];
p.on("pageerror", (e) => log.push("pageerror " + e.message));
p.on("console", (m) => { if (m.type() === "error") log.push("console " + m.text()); });
await p.goto(url);
await p.fill("#name", "Phone");
await p.click("#go");
const t0 = Date.now();
let live = true;
try { await p.waitForFunction(() => window.__seat.stage === "live" && document.getElementById("v").videoWidth > 0, null, { timeout: 30000 }); } catch { live = false; }
const connectMs = Date.now() - t0;
console.log(JSON.stringify({ engine, deviceName, live, connectMs, ua: await p.evaluate(() => navigator.userAgent.slice(0, 90)) }));
if (!live) { console.log(await p.evaluate(() => JSON.stringify({ stage: window.__seat.stage, veil: document.getElementById("veil").textContent }))); if (shots) await p.screenshot({ path: `${shots}/${engine}-failed.png` }); console.log(log.join("\n")); await browser.close(); process.exit(1); }
await new Promise((r) => setTimeout(r, 1500));
if (shots) await p.screenshot({ path: `${shots}/${engine}-${flag("landscape") ? "landscape" : "portrait"}-live.png` });
// Touch the on-screen buttons: tap the first face button and the d-pad right for a moment, then read what the page believes is pressed.
const touch = await p.evaluate(() => { const r = (sel) => { const e = document.querySelector(sel); if (!e) return null; const b = e.getBoundingClientRect(); return { x: b.x + b.width / 2, y: b.y + b.height / 2, w: b.width, h: b.height }; }; return { pad: document.getElementById("pad").style.display, right: r('.pb[data-b="7"]'), a: r('.pb[data-b="8"]'), video: r("#v"), layout: window.__seat.layout, seat: window.__seat.seat, tapVisible: getComputedStyle(document.getElementById("tap")).display }; });
console.log(JSON.stringify(touch));
let pressed = 0;
if (touch.right) {
  await p.evaluate((pt) => { const el = document.elementFromPoint(pt.x, pt.y); const mk = (t) => el.dispatchEvent(new PointerEvent(t, { pointerId: 7, pointerType: "touch", bubbles: true, clientX: pt.x, clientY: pt.y, isPrimary: true })); mk("pointerdown"); }, touch.right);
  pressed = await p.evaluate(() => window.__seat.touchMask);
  await new Promise((r) => setTimeout(r, 400));
  await p.evaluate((pt) => { const el = document.elementFromPoint(pt.x, pt.y); el.dispatchEvent(new PointerEvent("pointerup", { pointerId: 7, pointerType: "touch", bubbles: true, clientX: pt.x, clientY: pt.y, isPrimary: true })); }, touch.right);
}
console.log("touchMask while a finger held d-pad right:", pressed, "(expect 128)");
// Hold input for a while so frame-latency telemetry accumulates (debug telemetry must be on in the host for non-zero numbers).
const t1 = Date.now();
while (Date.now() - t1 < secs * 1000) {
  await p.evaluate(() => { window.__seat.kbMask = 1 << 7; }); await new Promise((r) => setTimeout(r, 250));
  await p.evaluate(() => { window.__seat.kbMask = 0; }); await new Promise((r) => setTimeout(r, 450));
}
const out = await p.evaluate(async () => {
  const S = window.__seat; const st = await S.pc.getStats(); let v = {}, a = {};
  st.forEach((x) => { if (x.type === "inbound-rtp") (x.kind === "audio" ? a : v).s = x; });
  const pick = (o, ks) => Object.fromEntries(ks.map((k) => [k, o?.[k]]));
  const vid = document.getElementById("v");
  return { summary: S.summary(), video: pick(v.s, ["framesDecoded", "framesDropped", "packetsLost", "packetsReceived", "nackCount", "pliCount", "freezeCount", "frameWidth", "frameHeight", "framesPerSecond"]),
    audio: pick(a.s, ["packetsReceived", "packetsLost", "totalAudioEnergy", "totalSamplesReceived", "concealedSamples"]),
    el: { paused: vid.paused, muted: vid.muted, w: vid.videoWidth, h: vid.videoHeight, rect: vid.getBoundingClientRect().toJSON() },
    pad: document.getElementById("pad").getBoundingClientRect().toJSON(), paused: document.getElementById("paused").style.display, inner: [innerWidth, innerHeight] };
});
console.log(JSON.stringify(out, null, 1));
// Does the touch pad overlap the picture?
const o = out.pad, v = out.el.rect;
const overlap = !(o.right <= v.left || o.left >= v.right || o.bottom <= v.top || o.top >= v.bottom);
console.log("pad box overlaps picture box:", overlap);
if (flag("hold-open")) { console.log("holding open for", arg("hold-open", 20), "s"); await new Promise((r) => setTimeout(r, 1000 * +arg("hold-open", 20))); }
if (log.length) console.log("page log:\n" + log.join("\n"));
await browser.close();
