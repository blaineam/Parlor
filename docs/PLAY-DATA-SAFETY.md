# Play Console declarations: answer sheet for the beta AAB

Valid for the manifest that adds remote play ("Play with friends"): **`INTERNET` only** (no storage, no location, no camera/mic, no ads ID). The earlier beta manifest had no permissions at all; the answers below replace its "no data collected" sheet and must be published before the AAB with `INTERNET` goes live. Re-check against the merged manifest before every release that adds a permission (`Android/Parlor/app/src/main/AndroidManifest.xml`; the check is: `aapt2 dump permissions app-release.apk`, or `bundletool dump manifest`).

| Console section | Answer | Why |
|---|---|---|
| Privacy policy URL | https://wemiller.com/privacy/ | required even when nothing is collected |
| App access | All functionality available without special access. Add instruction text: "No accounts or sign-in. Open the app and tap a bundled game on the shelf." | avoids login-wall rejections |
| Ads | No | none in the code |
| Data safety: collect or share data | Data **shared** only while a player uses Play with friends, and only through the relay (our free Tether relay on Cloudflare Workers, which keeps nothing and logs nothing): **Device or other IDs: none. App activity / other user-generated content:** the display name the player typed and the game controls (button presses) sent to the other players in the room, real-time only, not stored, not used for ads or analytics. The relay and its network host see the IP address needed to carry the connection. Collection by us: **none**. Game files, saves and settings stay in app-private storage. | `INTERNET` is used only by the room (WebSocket to the relay and one `GET /api/new`); no analytics, no crash SDK, no ads |
| Data safety: encrypted in transit | **Yes**: HTTPS and WSS only (`https://tether-relay.wemiller.workers.dev`, fixed in the code; a link cannot name another host) | |
| Data safety: deletion | not applicable; uninstalling deletes everything | |
| Content rating (IARC) | Category: Game. Violence: cartoon/fantasy yes (user-supplied and bundled games), no realistic violence, sexual content no, language no, drugs no, gambling no, horror no. **User interaction: yes** (remote play with friends; players see each other's chosen display name only; no free-text chat, no photos, no voice). Shares location: no. Purchases: no. Expect Teen / PEGI 12 / ESRB T. | rate what a player can reach |
| Target audience | 13+ only (13-15, 16-17, 18+). Not for children. | keeps it out of Families policy |
| News / government / health / financial / COVID / social-dating / gambling / AI-generated | No to all | |
| Advertising ID | No (no AD_ID permission) | |
| In-app products | None in the current Android build. If Neon Club arrives on Play, purchases are handled by Google Play and Parlor receives no purchase data: Data safety stays "no data collected by us" (owner decision 2026-12-13, same as the App Privacy label: Data Not Collected). | |
| Trader (DSA) | Not a trader (owner decision 2026-12-13, portfolio store policy). The Android build has no in-app purchase in this wave; the Apple Neon Club and packs are documented in docs/NEON-CLUB.md and docs/PACKS.md. | owner decision D20 in Haven docs |
| Store contact | Email and website only; no address or phone shown | owner wants no public address |
| Category and tags | Games > Arcade; tags from Play's list: Emulator, Retro, Controller support, Offline | |

## What remote play changed (this manifest)

Adding `INTERNET` changed the answers (done above): IP addresses seen by the relay and third-party hosts, display name and game id passing through the relay (real-time, not stored), RetroAchievements username and unlock activity shared with retroachievements.org only after login, HTTPS/WSS only so "encrypted in transit: yes". Use the mapping in `docs/ASC-NOTES.md`, set IARC "users can interact: yes", restore the netplay paragraph in `play-metadata.md`, and publish the new answers before the AAB that has the permission goes live.

## Policy checks for an emulator (do before pressing Submit)

* Copy and screenshots show only the bundled homebrew; no box art or BIOS paths. Console names appear only in the description's "Supported systems" list (with the trademark line).
* Cores ship inside the AAB (loaded from `nativeLibraryDir`); nothing executable is downloaded.
* `ANTI_PIRACY.md` contact is linked from the privacy page.

* **Camera:** the in-app "Scan a code" button uses Google's code scanner (Play services `play-services-code-scanner`), which shows its own camera screen and hands back only the decoded text. The app declares **no `CAMERA` permission** and receives no image. Not yet verified on a physical device. On a phone without Play services the button says it cannot open the scanner and typing the code still works.
* **Third-party SDK disclosure:** ZXing core (draws the invite QR; Apache-2.0), OkHttp (the WebSocket; Apache-2.0), Google code scanner (Play services; Google's terms).

## 0.3.0 addendum: cheat lookup
Cheats arrive in the Android build with 0.3.0. The Download codes button asks the libretro-database community cheats on `raw.githubusercontent.com` (the game's file name goes in the URL) only when the player taps it. It is the same posture as the Apple app and adds no new permission. Re-read the Data safety form before the 0.3.0 release: it should still say data is shared only through the relay and on request to public community hosts, with nothing stored by us.

## RomM library source (user-run server, branch `feat/romm`)

When the player adds their own RomM server in Settings, the app sends the user name and password (a sign-in) and requests for the game list, covers and game files to **the address the player typed**, directly from the device. Nothing goes to us or to any service of ours, so "collection by us" stays **none**; describe it like the Tether room and RetroAchievements: data the player sends to a service they choose. The password is kept in Android Keystore-backed encrypted preferences on the device, never logged, never backed up (`allowBackup` rules exclude the file). No new permission (`INTERNET` is already declared).
**Encrypted in transit:** the current answer is "Yes: HTTPS and WSS only". The RomM source also accepts plain `http://`, but on Android only for names ending in `.local`, `.lan`, `.home.arpa`, `.internal`, `.localdomain` or `.ts.net` (a network security config opens exactly those, including Tailscale MagicDNS names, whose traffic WireGuard encrypts end to end; any IP address, Tailscale ones included, needs https or the name); anything on the open internet must be `https://`. Decide before the build that ships it whether that keeps "Yes" or needs the answer "No (some connections are not encrypted)": owner decision, flagged here so it is not missed.
