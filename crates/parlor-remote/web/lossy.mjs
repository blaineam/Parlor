// SPDX-License-Identifier: AGPL-3.0-or-later
// One real Chrome guest against a running host (tools/remote-seat-spike) over a simulated bad link: frames shown per second, freezes,
// resend requests and resends received, idle or while pressing a button. The link is simulated in the host's engine:
//   PARLOR_REMOTE_IMPAIR=delay=45,loss=0.02 .build/remote-seat-spike --auto --code <CODE> --secret TESTSECRET12345A --ports 8 --fps 30
//   node lossy.mjs "http://127.0.0.1:8799/seat/?c=<CODE>#s=TESTSECRET12345A" --seconds 30 --input 1
// Needs playwright-core (PLAYWRIGHT_MODULE=/path/to/playwright-core when it is not next to this file) and Chrome.
import { createRequire } from "node:module";
const { chromium } = createRequire(import.meta.url)(process.env.PLAYWRIGHT_MODULE || "playwright-core");
const url = process.argv[2];
const arg = (k, d) => { const i = process.argv.indexOf("--" + k); return i > 0 ? process.argv[i + 1] : d; };
const secs = +arg("seconds", 20), input = arg("input", "1") === "1";
const browser = await chromium.launch({ channel: "chrome", headless: true, args: ["--autoplay-policy=no-user-gesture-required", "--disable-features=WebRtcHideLocalIpsWithMdns"] });
const p = await (await browser.newContext({ viewport: { width: 900, height: 800 } })).newPage();
p.on("pageerror", (e) => console.log("pageerror", e.message));
await p.goto(url); await p.fill("#name", "Guest"); await p.click("#go");
await p.waitForFunction(() => window.__seat.stage === "live" && window.__seat.seat !== undefined && document.getElementById("v").videoWidth > 0, null, { timeout: 30000 });
const snap = () => p.evaluate(async () => { const S = window.__seat; const st = await S.pc.getStats(); let v = {}; st.forEach((x) => { if (x.type === "inbound-rtp" && x.kind === "video") v = x; });
  const q = document.getElementById("v").getVideoPlaybackQuality();
  return { shown: q.totalVideoFrames, dec: v.framesDecoded, lost: v.packetsLost, recv: v.packetsReceived, nack: v.nackCount, pli: v.pliCount, freezes: v.freezeCount, freezeS: v.totalFreezesDuration, rtx: v.retransmittedPacketsReceived, key: v.keyFramesDecoded, w: v.frameWidth, h: v.frameHeight, rtt: S.rtt }; });
await new Promise((r) => setTimeout(r, 2000));   // settle
const a = await snap(); const series = []; let last = a.shown; const t0 = Date.now(); let held = false;
while (Date.now() - t0 < secs * 1000) {
  const sec = Math.floor((Date.now() - t0) / 1000);
  if (input) { const want = (Date.now() - t0) % 700 < 250; if (want !== held) { held = want; await (want ? p.keyboard.down("ArrowRight") : p.keyboard.up("ArrowRight")); } }
  await new Promise((r) => setTimeout(r, 50));
  if (Math.floor((Date.now() - t0) / 1000) > sec) { const n = await p.evaluate(() => document.getElementById("v").getVideoPlaybackQuality().totalVideoFrames); series.push(n - last); last = n; }
}
const b = await snap(); const d = (k) => +(b[k] - a[k]).toFixed(2);
console.log(JSON.stringify({ input, fps: +(d("shown") / secs).toFixed(1), worstSecond: Math.min(...series), secondsUnder10fps: series.filter((x) => x < 10).length, series: series.join(" "), lost: d("lost"), recv: d("recv"), nack: d("nack"), pli: d("pli"), keyframes: d("key"), freezes: d("freezes"), frozenSeconds: d("freezeS"), retransmitsReceived: d("rtx"), size: b.w + "x" + b.h, pingMs: Math.round(b.rtt) }));
await browser.close();
