# Play Console declarations: answer sheet for the beta AAB

Valid for the manifest of the first closed-test AAB: **no `INTERNET`, no storage, no location, no camera/mic, no ads ID**. Re-check against the merged manifest before every release that adds a permission (`Android/Parlor/app/src/main/AndroidManifest.xml`; the check is: `aapt2 dump permissions app-release.apk`, or `bundletool dump manifest`).

| Console section | Answer | Why |
|---|---|---|
| Privacy policy URL | https://wemiller.com/privacy/ | required even when nothing is collected |
| App access | All functionality available without special access. Add instruction text: "No accounts or sign-in. Open the app and tap a bundled game on the shelf." | avoids login-wall rejections |
| Ads | No | none in the code |
| Data safety: collect or share data | **No data collected, no data shared.** All game files, saves and settings stay in app-private storage on the device. | the beta has no network permission, no analytics, no crash SDK |
| Data safety: encrypted in transit | not applicable (no transmission) | |
| Data safety: deletion | not applicable; uninstalling deletes everything | |
| Content rating (IARC) | Category: Game. Violence: cartoon/fantasy yes (user-supplied and bundled games), no realistic violence, sexual content no, language no, drugs no, gambling no, horror no. **User interaction: no** in this beta (no netplay yet). Shares location: no. Purchases: no. Expect Teen / PEGI 12 / ESRB T. | rate what a player can reach |
| Target audience | 13+ only (13-15, 16-17, 18+). Not for children. | keeps it out of Families policy |
| News / government / health / financial / COVID / social-dating / gambling / AI-generated | No to all | |
| Advertising ID | No (no AD_ID permission) | |
| Trader (DSA) | Not a trader (free, no IAP) | owner decision D20 in Haven docs |
| Store contact | Email and website only; no address or phone shown | owner wants no public address |
| Category and tags | Games > Arcade; tags from Play's list: Emulator, Retro, Controller support, Offline | |

## When the online milestone lands (not in this beta)

Adding `INTERNET` changes the answers: IP addresses seen by the relay and third-party hosts, display name and game id passing through the relay (real-time, not stored), RetroAchievements username and unlock activity shared with retroachievements.org only after login, HTTPS/WSS only so "encrypted in transit: yes". Use the mapping in `docs/ASC-NOTES.md`, set IARC "users can interact: yes", restore the netplay paragraph in `play-metadata.md`, and publish the new answers before the AAB that has the permission goes live.

## Policy checks for an emulator (do before pressing Submit)

* Copy and screenshots show only the bundled homebrew; no box art or BIOS paths. Console names appear only in the description's "Supported systems" list (with the trademark line).
* Cores ship inside the AAB (loaded from `nativeLibraryDir`); nothing executable is downloaded.
* `ANTI_PIRACY.md` contact is linked from the privacy page.
