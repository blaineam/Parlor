// SPDX-License-Identifier: AGPL-3.0-or-later
// Golden-vector parity: WASM Bumper Bash must hash exactly like the native build.
// usage: wasm-pack build --release --target nodejs --out-dir web/pkg-node && node web/parity.mjs
import { readFileSync } from "node:fs";
import { createRequire } from "node:module";
const require = createRequire(import.meta.url);
const w = require("./pkg-node/parlor_netplay_web.js");
const want = JSON.parse(readFileSync(new URL("../golden/bumperbash.json", import.meta.url), "utf8"));
const got = JSON.parse(w.golden(3600));
let bad = 0;
for (let i = 0; i < want.length; i++) if (got[i] !== want[i]) { if (!bad) console.log(`first mismatch at frame ${(i + 1) * 60}: wasm ${got[i]} native ${want[i]}`); bad++; }
console.log(bad ? `FAIL ${bad}/${want.length} hashes differ` : `PASS: ${want.length} state hashes (3600 frames, 4 players) identical native vs wasm`);
process.exit(bad ? 1 : 0);
