#!/usr/bin/env node
// Parlor's Microsoft Store draft, built through Microsoft's `msstore` command-line tool: category, the
// nine listings with their screenshots, and the package. It never commits: pressing Submit (or
// `msstore submission publish 9NRDGWL77KZH`) is a separate step.
//
//   msstore must be configured (msstore reconfigure …). Start from a draft made by the API: one
//   made in Partner Center can't be changed by the tool. `msstore publish <bundle> -id <id> --noCommit`
//   makes one (it stops at a prompt it can't show without a terminal; that's fine).
//
//   node crates/parlor-desktop/msix/store/ms-submit.mjs <Parlor-x.y.z.msixbundle> [--dry-run]
import { spawnSync } from 'node:child_process';
import { copyFileSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, statSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { basename, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const APP = process.env.STORE_APP_ID || '9NRDGWL77KZH';
const here = fileURLToPath(new URL('.', import.meta.url));
const [bundle] = process.argv.slice(2).filter((a) => !a.startsWith('--'));
const dryRun = process.argv.includes('--dry-run');
const textOnly = process.argv.includes('--text-only');
if (!textOnly && (!bundle || !statSync(bundle).isFile())) throw new Error('use: ms-submit.mjs <bundle.msixbundle> [--dry-run] | ms-submit.mjs --text-only [--dry-run]');

// Listing language → the Store API's language code.
const API = { 'en-us': 'en-us', 'de-de': 'de', 'es-es': 'es', 'fr-fr': 'fr', 'it-it': 'it', 'ja-jp': 'ja', 'ko-kr': 'ko', 'pt-br': 'pt-br', 'zh-hans': 'zh-cn' };
const NOTES = `Neon Parlor is a free, open-source retro game player for Windows (AGPL-3.0). It is a desktop (full trust) app because it loads the game cores that are packaged beside it (cores\\*.dll, built from this repository's source) and opens game files the player picks with the system file dialog. This first Windows package opens straight into Bumper Bash, an original game made for Parlor (written from scratch, no third-party content). No commercial games, BIOS files or downloaded code are included: the cores ship inside the package and nothing is fetched at run time. This version makes no network connections; the internetClient capability is declared for the optional online features (inviting friends to play) that arrive in later updates and will only run when the player uses them. There is no account, no ads, no analytics and no logging. To test: install and launch; the Bumper Bash title screen appears. Press Enter to join as player 1, then press Enter again to start a match against the computer: no second keyboard or controller is needed. For two or more people, each controller (or the keyboard) presses Start to join before the match begins. Keyboard: arrow keys to move, Z/X to dash, Enter to start, P pause, F1 restart, F11 full screen; any game controller also works. Listings are provided in nine languages and the app follows the Windows language. Source: https://github.com/blaineam/Parlor`;

const ms = (args) => {
  const r = spawnSync('msstore', args, { encoding: 'utf8', maxBuffer: 512 * 1024 * 1024 });
  if (r.status !== 0) {
    // The tool hides the service's reason unless asked for verbose output.
    const verbose = spawnSync('msstore', [...args, '-v'], { encoding: 'utf8', maxBuffer: 512 * 1024 * 1024 });
    const lines = `${verbose.stdout}\n${verbose.stderr}`.split('\n');
    const at = lines.findIndex((l) => /fail:/.test(l));
    const why = at < 0 ? '' : lines.slice(at, at + 12).join('\n');
    throw new Error(`msstore ${args[0]} ${args[1] ?? ''} failed (${r.status})\n${(r.stdout || '').slice(-1500)}\n${why}`);
  }
  return r.stdout;
};
const draft = () => { const t = ms(['submission', 'get', APP]); return JSON.parse(t.slice(t.indexOf('{'))); };

// A draft made in Partner Center has no upload address, so the listing text can still be set here (titles, descriptions, features,
// search terms, release notes, certification notes) while the screenshots and the package are added in Partner Center.
if (textOnly) {
  const sub = draft();
  for (const [language, code] of Object.entries(API)) {
    const text = JSON.parse(readFileSync(join(here, 'listings', `${language}.json`), 'utf8'));
    if (text.title.length > 100 || text.short.length > 1000 || text.description.length > 10000 || text.release.length > 1500 || text.features.length > 20 || text.terms.length > 7) throw new Error(`${language}: a listing field is over the Store's limit`);
    const slot = sub.Listings?.[language] ? language : code;
    const base = (sub.Listings[slot] ??= { BaseListing: {} }).BaseListing ??= {};
    Object.assign(base, { Title: text.title, ShortDescription: text.short, Description: text.description, Keywords: text.terms, Features: text.features, ReleaseNotes: text.release });
  }
  sub.NotesForCertification = NOTES;
  console.log(`text for ${Object.keys(API).length} languages${dryRun ? ' (dry run)' : ''}`);
  if (!dryRun) { ms(['submission', 'update', APP, JSON.stringify(sub)]); console.log('draft updated; screenshots and package untouched'); }
  process.exit(0);
}

// Everything local first: the PNGs the Store wants (JPEG in the repository) and the zip to upload.
const work = mkdtempSync(join(tmpdir(), 'parlor-ms-'));
const stage = join(work, 'zip');
mkdirSync(stage);
copyFileSync(bundle, join(stage, basename(bundle)));
const listings = {};
for (const [language, code] of Object.entries(API)) {
  const text = JSON.parse(readFileSync(join(here, 'listings', `${language}.json`), 'utf8'));
  const headlines = JSON.parse(readFileSync(join(here, 'headlines.json'), 'utf8'))[language];
  const images = [];
  if (text.title.length > 100 || text.short.length > 1000 || text.description.length > 10000 || text.release.length > 1500 || text.features.length > 20 || text.terms.length > 7) throw new Error(`${language}: a listing field is over the Store's limit`);
  for (const file of readdirSync(join(here, 'shots', language)).filter((f) => f.endsWith('.jpg')).sort()) {
    const name = `${code}-${file.replace(/\.jpg$/, '.png')}`;
    const r = spawnSync('sips', ['-s', 'format', 'png', join(here, 'shots', language, file), '--out', join(stage, name)], { encoding: 'utf8' });
    if (r.status !== 0) throw new Error(`sips failed for ${file}`);
    images.push({ FileName: name, FileStatus: 'PendingUpload', ImageType: 'Screenshot', Description: headlines[file.replace(/\.jpg$/, '')] });
  }
  listings[code] = {
    BaseListing: {
      Title: text.title, ShortDescription: text.short, Description: text.description,
      Keywords: text.terms, Features: text.features, ReleaseNotes: text.release, Images: images,
    },
  };
}
const zip = join(work, 'package.zip');
const z = spawnSync('zip', ['-q', '-r', zip, '.'], { cwd: stage, encoding: 'utf8' });
if (z.status !== 0) throw new Error(`zip failed: ${z.stderr}`);
console.log(`ready: ${Object.keys(listings).length} languages, ${(statSync(zip).size / 1e6).toFixed(1)} MB to upload`);
if (dryRun) process.exit(0);

const sub = draft();
if (!sub.FileUploadUrl) throw new Error('this draft has no upload address: it was made in Partner Center. Delete it and make one with `msstore publish --noCommit`.');
// A category the submission API accepts; change it in Partner Center (or here) if a better fit exists.
sub.ApplicationCategory = process.env.STORE_CATEGORY || 'Games_ActionAndAdventure';
sub.Listings = listings;
sub.NotesForCertification = NOTES;
// Windows desktop only (the package's TargetDeviceFamily is Windows.Desktop); the service wants all four set.
sub.AllowTargetFutureDeviceFamilies = { Desktop: true, Mobile: false, Xbox: false, Holographic: false };
sub.AllowMicrosoftDecideAppAvailabilityToFutureDeviceFamilies = false;
sub.ApplicationPackages = [{ FileName: basename(bundle), FileStatus: 'PendingUpload', MinimumDirectXVersion: 'None', MinimumSystemRam: 'None' }];
ms(['submission', 'update', APP, JSON.stringify(sub)]);
console.log('draft updated');

// The zip goes to the draft's blob address (a short-lived signed URL: never printed).
const response = await fetch(sub.FileUploadUrl, { method: 'PUT', headers: { 'x-ms-blob-type': 'BlockBlob' }, body: readFileSync(zip) });
if (!response.ok) throw new Error(`upload failed: ${response.status} ${await response.text().then((t) => t.slice(0, 300))}`);
console.log('uploaded; not committed');
const after = draft();
console.log('packages:', JSON.stringify((after.ApplicationPackages || []).map((p) => [p.FileName, p.FileStatus])));
console.log('languages:', Object.keys(after.Listings || {}).join(', '));
