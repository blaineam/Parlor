// SPDX-License-Identifier: AGPL-3.0-or-later
// Drives real Chrome guests against a running host (tools/remote-seat-spike) and prints latency / quality numbers.
//   npm i playwright-core   (once, anywhere; Chrome must be installed)
//   node e2e.mjs "http://localhost:8799/seat/?c=SPIKE#s=SECRET" --guests 1 --seconds 20
import { chromium } from "playwright-core";

const url = process.argv[2];
const arg = (k, d) => { const i = process.argv.indexOf("--" + k); return i > 0 ? process.argv[i + 1] : d; };
const N = +arg("guests", 1), secs = +arg("seconds", 20), headless = arg("headed", "") === "";
const browser = await chromium.launch({ channel: "chrome", headless, args: ["--autoplay-policy=no-user-gesture-required", "--use-fake-ui-for-media-stream", "--disable-features=WebRtcHideLocalIpsWithMdns"] });
const pages = [];
for (let i = 0; i < N; i++) {
  const ctx = await browser.newContext({ viewport: { width: 900, height: 800 } });
  const p = await ctx.newPage();
  p.on("pageerror", (e) => console.log(`guest ${i} pageerror`, e.message));
  await p.goto(url);
  await p.fill("#name", "Guest" + (i + 1));
  await p.click("#go");
  pages.push(p);
  await new Promise((r) => setTimeout(r, 600));
}
await Promise.all(pages.map((p) => p.waitForFunction(() => window.__seat.stage === "live" && window.__seat.seat !== undefined && document.getElementById("v").videoWidth > 0, null, { timeout: 25000 }).catch(() => console.log("a guest did not connect"))));
console.log("connected; playing", secs, "s");
// Press a key every 700 ms on every guest that has a player seat, to measure input-to-photon latency.
const t0 = Date.now();
while (Date.now() - t0 < secs * 1000) {
  for (const p of pages) { await p.keyboard.down("ArrowRight"); }
  await new Promise((r) => setTimeout(r, 250));
  for (const p of pages) { await p.keyboard.up("ArrowRight"); }
  await new Promise((r) => setTimeout(r, 450));
}
const out = [];
for (const [i, p] of pages.entries()) {
  const r = await p.evaluate(async () => {
    const S = window.__seat; const st = await S.pc.getStats(); let a = {}, v = {};
    st.forEach((x) => { if (x.type === "inbound-rtp") (x.kind === "audio" ? a : v).s = x; });
    const pick = (o, ks) => Object.fromEntries(ks.map((k) => [k, o?.[k]]));
    return { ...S.summary(), video: pick(v.s, ["framesDecoded", "framesDropped", "packetsLost", "packetsReceived", "nackCount", "pliCount", "freezeCount", "totalDecodeTime", "jitterBufferDelay", "jitterBufferEmittedCount", "frameWidth", "frameHeight", "framesPerSecond", "codecId"]),
      audio: pick(a.s, ["packetsReceived", "packetsLost", "totalAudioEnergy", "totalSamplesReceived", "concealedSamples", "jitter"]), audioLevel: S.audioLevel };
  });
  out.push(r);
}
console.log(JSON.stringify(out, null, 1));
await browser.close();
