#!/usr/bin/env node
// Frames the raw captures (screenshots/<rawKey>/NN-<scene>.png, caption-free) with Monkr device renders and one caption per scene,
// once per locale: docs/appstore-screenshots/captions[.<locale>].json (keyed device then scene; a list of lines fills the text blocks).
//   node tools/frame_screenshots.mjs [--device iphone-6.9|ipad-13|appletv|mac] [--locale de-DE]
// Writes screenshots/<rawKey>/framed/<locale>/NN-<scene>.png. Designs: tools/make_screenshot_designs.py -> docs/appstore-screenshots/Parlor-*.monkr.
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir, homedir } from 'node:os';
import { basename, dirname, join, resolve } from 'node:path';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const MONKR = join(process.env.MONKR_DIR ?? join(homedir(), 'Documents/scripts/monkr'), 'bin/monkr.mjs');
const arg = (k) => (process.argv.includes(k) ? process.argv[process.argv.indexOf(k) + 1] : null);
const onlyDevice = arg('--device'), onlyLocale = arg('--locale');
const DEVICES = { 'iphone-6.9': 'iphone', 'ipad-13': 'ipad', appletv: 'tv', mac: 'mac' };
const dir = join(ROOT, 'docs/appstore-screenshots');
const locales = ['en-US', ...readdirSync(dir).map((f) => f.match(/^captions\.(.+)\.json$/)?.[1]).filter(Boolean).sort()];
const captions = (l) => JSON.parse(readFileSync(join(dir, l === 'en-US' ? 'captions.json' : `captions.${l}.json`), 'utf8'));
if (!existsSync(MONKR)) throw new Error(`Monkr CLI not found at ${MONKR} (set MONKR_DIR)`);
const scratch = mkdtempSync(join(tmpdir(), 'parlor-frames-'));
// Headlines are single lines that never wrap, so a long translation would run off the canvas. Measure every line in the same browser
// engine Monkr renders with and shrink the type until the widest one leaves a margin. One size per device and language.
const MAX_LINE = 0.88;
const { chromium } = createRequire(MONKR)('playwright');
const browser = await chromium.launch();
const page = await browser.newPage();
// The Mac capture names one scene differently from its caption key.
const sceneOf = (file) => basename(file, '.png').replace(/^\d+-/, '').replace(/^play-with-friends$/, 'friends');
async function fittedSize(design, cap, key, scenes) {
  const { fontSize, fontWeight, fontFamily } = design.textBlocks[0];
  const lines = scenes.flatMap((s) => [].concat(cap[key]?.[s] ?? []));
  const widest = await page.evaluate(({ lines, font }) => {
    const c = document.createElement('canvas').getContext('2d'); c.font = font;
    return Math.max(0, ...lines.map((l) => c.measureText(l).width));
  }, { lines, font: `${fontWeight} ${fontSize}px "${fontFamily}", sans-serif` });
  const room = design.canvasSize.width * MAX_LINE;
  return widest > room ? Math.floor(fontSize * room / widest) : fontSize;
}
try {
  for (const [key, short] of Object.entries(DEVICES)) {
    if (onlyDevice && key !== onlyDevice) continue;
    const raw = join(ROOT, 'screenshots', key);
    if (!existsSync(raw)) continue;
    const shots = readdirSync(raw).filter((f) => /^\d+-.+\.png$/.test(f)).sort();
    const design = JSON.parse(readFileSync(join(dir, `Parlor-${short}.monkr`), 'utf8'));
    for (const locale of locales) {
      if (onlyLocale && locale !== onlyLocale) continue;
      const cap = captions(locale);
      const out = join(raw, 'framed', locale);
      rmSync(out, { recursive: true, force: true }); mkdirSync(out, { recursive: true });
      const size = await fittedSize(design, cap, key, shots.map(sceneOf));
      for (const shot of shots) {
        const scene = sceneOf(shot);
        const lines = [].concat(cap[key]?.[scene] ?? []);
        if (!lines.length) throw new Error(`no ${locale} caption for ${key}/${scene}`);
        const project = structuredClone(design);
        lines.forEach((l, i) => { if (project.textBlocks[i]) Object.assign(project.textBlocks[i], { text: l, fontSize: size }); });
        const temp = join(scratch, `${key}-${locale}-${scene}.monkr`);
        writeFileSync(temp, JSON.stringify(project));
        execFileSync('node', [MONKR, 'render', temp, '--out', out, '--screenshots', join(raw, shot)], { stdio: ['ignore', 'ignore', 'inherit'] });
        if (!existsSync(join(out, shot))) throw new Error(`Monkr wrote no ${shot} for ${key}/${locale}`);
      }
      console.log(`  ✓ ${key}/${locale}: ${shots.length} framed (headline ${size}px)`);
    }
  }
} finally { await browser.close(); rmSync(scratch, { recursive: true, force: true }); }
