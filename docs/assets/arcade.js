// Attract-mode demo: four original bumper-bots shove each other off a shrinking platform.
// All art is drawn in code; nothing here depicts any third-party game or character.
(function () {
  const cv = document.getElementById("attract");
  if (!cv) return;
  const W = 320, H = 240, ctx = cv.getContext("2d");
  cv.width = W; cv.height = H;
  const COLORS = ["#ff3d9a", "#2ee6ff", "#3dffb0", "#9a6bff"];
  const still = matchMedia("(prefers-reduced-motion: reduce)").matches;
  let seed = 7; const rnd = () => (seed = (seed * 1664525 + 1013904223) >>> 0) / 4294967296;
  let bots, radius, t, phase, phaseT, winner, scores = [0, 0, 0, 0], sparks = [], shake = 0;

  function reset() {
    radius = 92; phase = "play"; phaseT = 0; winner = -1;
    bots = COLORS.map((c, i) => {
      const a = i * Math.PI / 2 + 0.6;
      return { x: W / 2 + Math.cos(a) * 54, y: H / 2 + 8 + Math.sin(a) * 54, vx: 0, vy: 0, alive: true, dash: 0, think: 0, tx: 0, ty: 0 };
    });
  }
  function boom(x, y, c) { for (let i = 0; i < 10; i++) sparks.push({ x, y, vx: (rnd() - .5) * 4, vy: (rnd() - .5) * 4, l: 18 + rnd() * 10, c }); }

  function step() {
    t++;
    if (phase === "play") {
      radius = Math.max(40, radius - 0.03);
      const cx = W / 2, cy = H / 2 + 8;
      bots.forEach((b, i) => {
        if (!b.alive) return;
        if (--b.think <= 0) { // pick a target: nearest living rival
          let best = null, bd = 1e9;
          bots.forEach((o, j) => { if (j !== i && o.alive) { const d = Math.hypot(o.x - b.x, o.y - b.y); if (d < bd) { bd = d; best = o; } } });
          b.tx = best ? best.x : cx; b.ty = best ? best.y : cy; b.think = 20 + (rnd() * 25 | 0);
          if (Math.hypot(b.x - cx, b.y - cy) > radius - 16) { b.tx = cx; b.ty = cy; }
          else if (bd < 46 && rnd() < .7) b.dash = 8;
        }
        const dx = b.tx - b.x, dy = b.ty - b.y, d = Math.hypot(dx, dy) || 1, s = b.dash > 0 ? 0.55 : 0.13;
        b.vx += dx / d * s; b.vy += dy / d * s; if (b.dash > 0) b.dash--;
      });
      bots.forEach((b) => { if (!b.alive) return; b.x += b.vx; b.y += b.vy; b.vx *= .93; b.vy *= .93; });
      for (let i = 0; i < 4; i++) for (let j = i + 1; j < 4; j++) {
        const a = bots[i], b = bots[j]; if (!a.alive || !b.alive) continue;
        const dx = b.x - a.x, dy = b.y - a.y, d = Math.hypot(dx, dy);
        if (d < 22 && d > 0) {
          const nx = dx / d, ny = dy / d, f = 1.7 + (a.dash > 0 || b.dash > 0 ? 1.8 : 0);
          a.vx -= nx * f; a.vy -= ny * f; b.vx += nx * f; b.vy += ny * f; shake = 5;
          boom((a.x + b.x) / 2, (a.y + b.y) / 2, "#ffffff");
        }
      }
      bots.forEach((b, i) => {
        if (b.alive && Math.hypot(b.x - cx, b.y - cy) > radius + 6) { b.alive = false; boom(b.x, b.y, COLORS[i]); shake = 9; }
      });
      const live = bots.map((b, i) => b.alive ? i : -1).filter((i) => i >= 0);
      if (live.length <= 1) { phase = "win"; phaseT = 0; winner = live[0] ?? -1; if (winner >= 0) scores[winner]++; }
    } else if (++phaseT > 150) reset();
    sparks = sparks.filter((s) => (s.x += s.vx, s.y += s.vy, --s.l > 0));
    if (shake > 0) shake--;
  }

  function px(x, y, w, h, c) { ctx.fillStyle = c; ctx.fillRect(x | 0, y | 0, w, h); }
  function text(s, x, y, c, size) { ctx.font = (size || 8) + 'px "Press Start 2P", monospace'; ctx.fillStyle = c; ctx.textAlign = "center"; ctx.fillText(s, x, y); }

  function draw() {
    ctx.save();
    if (shake) ctx.translate((rnd() - .5) * shake, (rnd() - .5) * shake);
    px(-10, -10, W + 20, H + 20, "#0b0720");
    for (let y = 0; y < H; y += 16) for (let x = (y / 16 % 2) * 16; x < W; x += 32) px(x, y, 16, 16, "#100a2b"); // checker floor
    const cx = W / 2, cy = H / 2 + 8;
    ctx.fillStyle = "#2c2166"; ctx.beginPath(); ctx.arc(cx, cy + 8, radius, 0, 7); ctx.fill(); // platform side
    ctx.fillStyle = "#4b3aa8"; ctx.beginPath(); ctx.arc(cx, cy, radius, 0, 7); ctx.fill();
    ctx.fillStyle = "#3a2c85"; ctx.beginPath(); ctx.arc(cx, cy, radius - 8, 0, 7); ctx.fill();
    ctx.strokeStyle = "#2ee6ff"; ctx.lineWidth = 2; ctx.beginPath(); ctx.arc(cx, cy, radius, 0, 7); ctx.stroke();
    bots.forEach((b, i) => {
      if (!b.alive) return;
      px(b.x - 9, b.y + 7, 18, 4, "rgba(0,0,0,.45)");
      ctx.fillStyle = COLORS[i]; ctx.beginPath(); ctx.arc(b.x, b.y, 11, 0, 7); ctx.fill();
      ctx.fillStyle = "#fff"; ctx.fillRect(b.x - 5, b.y - 4, 4, 5); ctx.fillRect(b.x + 1, b.y - 4, 4, 5);
      ctx.fillStyle = "#0b0720"; ctx.fillRect(b.x - 4, b.y - 2, 2, 3); ctx.fillRect(b.x + 2, b.y - 2, 2, 3);
      if (b.dash > 0) px(b.x - 14, b.y - 1, 6, 2, "#fff");
    });
    sparks.forEach((s) => px(s.x, s.y, 2, 2, s.c));
    COLORS.forEach((c, i) => { text("P" + (i + 1) + " " + scores[i], 44 + i * 78, 14, c); });
    if (phase === "win" && winner >= 0) { text("P" + (winner + 1) + " WINS!", W / 2, 112, COLORS[winner], 16); }
    else if (phase === "win") text("DRAW!", W / 2, 112, "#fff", 16);
    if (((t / 30) | 0) % 2 === 0) text("PRESS START", W / 2, H - 10, "#fff", 8);
    ctx.restore();
  }

  reset();
  if (still) { for (let i = 0; i < 160; i++) step(); draw(); return; }
  let last = 0, acc = 0;
  function frame(ts) {
    acc += Math.min(100, ts - last); last = ts;
    while (acc >= 1000 / 60) { step(); acc -= 1000 / 60; }
    draw(); requestAnimationFrame(frame);
  }
  requestAnimationFrame((ts) => { last = ts; frame(ts); });
  cv.addEventListener("pointerdown", () => { bots[0].dash = 10; });
})();
