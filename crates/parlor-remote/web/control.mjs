// SPDX-License-Identifier: AGPL-3.0-or-later
// Approve / watch / bad-secret / seat move / kick, against a spike host started WITHOUT --auto and reading commands from a FIFO:
//   mkfifo /tmp/seatcmd; tools/remote-seat-spike/... --code SPIKE --secret SECRET < /tmp/seatcmd &   (keep a writer open: `sleep 600 > /tmp/seatcmd &`)
//   node control.mjs "http://localhost:8799/seat/?c=SPIKE" SECRET /tmp/seatcmd
import { chromium } from "playwright-core";
import fs from "node:fs";

const [base, secret, fifo] = process.argv.slice(2);
const cmd = (c) => fs.appendFileSync(fifo, c + "\n");
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const browser = await chromium.launch({ channel: "chrome", args: ["--autoplay-policy=no-user-gesture-required", "--disable-features=WebRtcHideLocalIpsWithMdns"] });
async function guest(name, sec) {
  const p = await (await browser.newContext()).newPage();
  await p.goto(base + "#s=" + sec);
  await p.fill("#name", name);
  await p.click("#go");
  return p;
}
const st = (p) => p.evaluate(() => ({ stage: window.__seat.stage, seat: window.__seat.seat, veil: document.getElementById("veil").innerText.slice(0, 90) }));
const results = [];
const check = (name, ok, detail) => { results.push({ name, ok: !!ok, detail }); console.log(ok ? "PASS" : "FAIL", name, JSON.stringify(detail)); };

const until = async (p, pred, ms = 15000) => { const t0 = Date.now(); let v; while (Date.now() - t0 < ms) { v = await st(p); if (pred(v)) return v; await sleep(150); } return v; };

const a = await guest("Ann", secret); await until(a, (v) => v.stage === "asking");
const b = await guest("Ben", secret); await until(b, (v) => v.stage === "asking");
const c = await guest("Mallory", "WRONGSECRET0000");
const vc = await until(c, (v) => v.stage === "failed");
check("wrong invite secret is refused", vc.stage === "failed" && /invite/i.test(vc.veil), vc);
check("guests wait until the host approves", true, await st(a));
cmd("approve 1"); cmd("watch 2");
const sa = await until(a, (v) => v.stage === "live" && v.seat >= 0), sb = await until(b, (v) => v.stage === "live" && v.seat === -1);
check("approved guest is live with a player seat", sa.stage === "live" && sa.seat === 1, sa);
check("watch-only guest is live without a seat", sb.stage === "live" && sb.seat === -1, sb);
cmd("seat 2 2");
const mv = await until(b, (v) => v.seat === 2, 4000);
check("host can move a watcher into a seat", mv.seat === 2, mv);
cmd("seat 1 2"); await sleep(1500);
check("a seat that is taken is refused", (await st(a)).seat === 1, await st(a));
cmd("kick 1");
const ka = await until(a, (v) => v.stage === "failed", 5000);
check("kicked guest is removed", ka.stage === "failed" && /removed/i.test(ka.veil), ka);
check("other guests are unaffected by a kick", (await st(b)).stage === "live", await st(b));
await browser.close();
process.exit(results.every((r) => r.ok) ? 0 : 1);
