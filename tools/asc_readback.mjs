#!/usr/bin/env node
// Read-only: lists every App Store version of Parlor with its screenshot sets (per locale, display type, count, sizes, delivery state).
// usage: node Tools/asc_readback.mjs [bundle id]
// Needs ASC_API_KEY_ID / ASC_API_ISSUER_ID in the environment and the key in ~/.appstoreconnect/private_keys.
// Finds rocket's lib by walking up to the `_shared` folder next to the app folders (works from a worktree too).
import { homedir } from 'node:os';
import { existsSync } from 'node:fs';
import { join, dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

let dir = dirname(fileURLToPath(import.meta.url));
let lib = process.env.ROCKET_LIB;
while (!lib && dir !== '/') {
  const c = join(dir, '_shared/rocket/lib/asc.mjs');
  if (existsSync(c)) lib = c;
  dir = resolve(dir, '..');
}
if (!lib) { console.error('rocket lib not found (set ROCKET_LIB)'); process.exit(1); }
const { makeToken, asc, resolveApp } = await import(lib);
const keyId = process.env.ASC_API_KEY_ID, issuerId = process.env.ASC_API_ISSUER_ID;
const token = await makeToken({ keyPath: join(homedir(), '.appstoreconnect/private_keys', `AuthKey_${keyId}.p8`), keyId, issuerId });
const api = asc(token);
const app = await resolveApp(api, process.argv[2] || 'com.blainemiller.parlor');
const vers = (await api.get(`/v1/apps/${app.id}/appStoreVersions?limit=20`)).data;
for (const v of vers) {
  console.log(`\n${v.attributes.platform} ${v.attributes.versionString} ${v.attributes.appStoreState}`);
  const locs = (await api.get(`/v1/appStoreVersions/${v.id}/appStoreVersionLocalizations?limit=50`)).data;
  for (const l of locs) {
    const sets = (await api.get(`/v1/appStoreVersionLocalizations/${l.id}/appScreenshotSets?limit=50`)).data;
    const parts = [];
    for (const s of sets) {
      const shots = (await api.get(`/v1/appScreenshotSets/${s.id}/appScreenshots?limit=50`)).data;
      const d = shots.map((x) => `${x.attributes.imageAsset?.width}x${x.attributes.imageAsset?.height}/${x.attributes.assetDeliveryState?.state}`);
      parts.push(`${s.attributes.screenshotDisplayType}: ${shots.length} [${d.join(', ')}]`);
    }
    console.log(`  ${l.attributes.locale}: ${parts.join(' | ') || '(no sets)'}`);
  }
}
