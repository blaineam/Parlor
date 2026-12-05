#!/usr/bin/env node
// Frames the raw captures (screenshots/<rawKey>/NN-<scene>.png, caption-free) with Monkr device renders and one caption per scene,
// once per locale: docs/appstore-screenshots/captions[.<locale>].json (keyed device then scene; a list of lines fills the text blocks).
//   node tools/frame_screenshots.mjs [--device iphone-6.9|ipad-13|appletv|mac] [--locale de-DE]
// Writes screenshots/<rawKey>/framed/<locale>/NN-<scene>.png. Designs: tools/make_screenshot_designs.py -> docs/appstore-screenshots/Parlor-*.monkr.
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir, homedir } from 'node:os';
import { basename, dirname, join, resolve } from 'node:path';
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
      for (const shot of shots) {
        const scene = basename(shot, '.png').replace(/^\d+-/, '');
        const lines = [].concat(cap[key]?.[scene] ?? []);
        const project = structuredClone(design);
        lines.forEach((l, i) => { if (project.textBlocks[i]) project.textBlocks[i].text = l; });
        const temp = join(scratch, `${key}-${locale}-${scene}.monkr`);
        writeFileSync(temp, JSON.stringify(project));
        execFileSync('node', [MONKR, 'render', temp, '--out', out, '--screenshots', join(raw, shot)], { stdio: ['ignore', 'ignore', 'inherit'] });
        if (!existsSync(join(out, shot))) throw new Error(`Monkr wrote no ${shot} for ${key}/${locale}`);
      }
      console.log(`  ✓ ${key}/${locale}: ${shots.length} framed`);
    }
  }
} finally { rmSync(scratch, { recursive: true, force: true }); }
