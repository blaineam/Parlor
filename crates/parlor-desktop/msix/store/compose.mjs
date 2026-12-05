#!/usr/bin/env node
// The Microsoft Store screenshots: 1920x1080 images (the Store wants PNG at 1366x768 or larger; ms-submit.mjs converts these JPEGs to PNG when it uploads) composed from real
// in-game frames of Bumper Bash (docs/assets/shots, captured from the game's own core, nothing drawn by hand) over
// the brand's neon-violet gradient (docs/BRAND.md), with the headline of each language from headlines.json.
//   node crates/parlor-desktop/msix/store/compose.mjs [out-dir]
// Uses the Playwright that Monkr installs (MONKR_DIR).
import { createRequire } from 'node:module';
import { mkdir, readFile } from 'node:fs/promises';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const out = process.argv[2] || fileURLToPath(new URL('shots', import.meta.url));
const frames = fileURLToPath(new URL('../../../../docs/assets/shots/', import.meta.url));
const monkr = process.env.MONKR_DIR || join(homedir(), 'Documents/scripts/monkr');
const { chromium } = createRequire(join(monkr, 'package.json'))('playwright');
const headlines = JSON.parse(await readFile(new URL('headlines.json', import.meta.url), 'utf8'));
const SCENES = {
  '01-open': ['bumperbash-title'],
  '02-arena': ['bumperbash-play'],
  '03-together': ['bumperbash-mid'],
  '04-winner': ['bumperbash-winner'],
  '05-controllers': ['bumperbash-title', 'bumperbash-play'],
};
const escape = (s) => s.replace(/[&<>]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;' })[c]);
const png = async (name) => `data:image/png;base64,${(await readFile(join(frames, `${name}.png`))).toString('base64')}`;

const browser = await chromium.launch();
try {
  const page = await browser.newPage({ viewport: { width: 1920, height: 1080 }, deviceScaleFactor: 1 });
  for (const [language, scenes] of Object.entries(headlines)) {
    await mkdir(join(out, language), { recursive: true });
    for (const [scene, names] of Object.entries(SCENES)) {
      const images = await Promise.all(names.map(png));
      // One frame shown at 960x720 beside the headline; two stacked at 640x480.
      const width = names.length === 1 ? 960 : 640;
      await page.setContent(`<!doctype html><html lang="${language}"><meta charset="utf-8"><style>
        body{margin:0;width:1920px;height:1080px;overflow:hidden;color:#FFF3EA;display:flex;flex-direction:row;align-items:center;
          background:radial-gradient(900px 700px at 78% 50%,#3A2490 0%,rgba(58,36,144,0) 70%),linear-gradient(135deg,#0B0720 0%,#1C1056 60%,#2A1A78 100%);
          font-family:"Segoe UI","Helvetica Neue","Hiragino Sans","PingFang SC","Apple SD Gothic Neo",sans-serif}
        h1{font-size:68px;line-height:1.18;margin:0 0 0 120px;width:640px;flex:none;font-weight:700;letter-spacing:-.5px;overflow-wrap:break-word;word-break:auto-phrase}
        h1:before{content:"";display:block;width:84px;height:8px;border-radius:4px;margin-bottom:34px;background:linear-gradient(90deg,#FF5D6C,#FF4D9D,#8658F2,#2EE6C8)}
        .row{display:flex;flex-direction:column;gap:36px;align-items:center;justify-content:center;flex:1;padding-right:90px}
        img{width:${width}px;aspect-ratio:4/3;image-rendering:pixelated;border-radius:14px;
          box-shadow:0 30px 80px rgba(5,2,20,.7),0 0 0 2px rgba(181,149,255,.55),0 0 90px rgba(134,88,242,.45)}
      </style><h1>${escape(scenes[scene])}</h1><div class="row">${images.map((src) => `<img src="${src}">`).join('')}</div></html>`);
      await page.waitForFunction(() => [...document.images].every((i) => i.complete));
      await page.screenshot({ path: join(out, language, `${scene}.jpg`), type: 'jpeg', quality: 92 });
    }
    console.log('composed', language);
  }
} finally {
  await browser.close();
}
