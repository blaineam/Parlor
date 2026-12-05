# Real cartridge and disc art (ScreenScraper)

What it does, how it is bounded, and what the owner must set up. UX is in docs/UX.md ("Printed labels and real scans"), storage in docs/SYNC.md.

## Behaviour

- **Always on, no network:** every media object wears a printed label made from the game's cover (`PrintedLabel`, `PrintedDiscLabel`, `LabelColors`).
- **Opt-in, network:** Settings > Cartridge and disc art. Off by default. The row only exists when the build carries ScreenScraper credentials (`ScreenScraperConfig.current`). When on, `MediaScanService.backfill` runs from the library view (the same pattern as cover backfill), one game at a time, at most one request every 1.5 s, two requests per game (lookup, then the picture).
- **Sent to screenscraper.fr:** system id, the game's database title (or file name), CRC-32 / SHA-1, byte size, and the developer credentials. Nothing about the player.
- **Result:** a `support-2D` picture (the flat label view of the physical media), region order us, wor, eu, uk, ss, jp, fr, de, au, shrunk to at most 512 px PNG and stored in `Game.mediaScanData`.
- **Failure handling:** no scan found = `mediaScanMissAt` set, not asked again for 30 days (synced). A server error is retried after 5 minutes within the session. Offline stops quietly. HTTP 429/430/431 (limits) pauses all lookups for an hour; 401/403 (credentials refused) for 24 hours. Turning the setting off deletes every stored scan.

## What the owner must do

1. Create a free account at screenscraper.fr and **request a developer account** (their forum, "Developers"): you receive a `devid` and `devpassword`; choose a `softname` (for example `Parlor`). Read their API terms (limits, attribution, and whether an open-source app may embed the credentials) before shipping.
2. Put them in `Apple/Parlor/Resources/Local/ScreenScraper.json` (gitignored; the folder is copied into the app by XcodeGen):

   ```json
   { "devid": "...", "devpassword": "...", "softname": "Parlor" }
   ```

   or set `SCREENSCRAPER_DEVID`, `SCREENSCRAPER_DEVPASSWORD`, `SCREENSCRAPER_SOFTNAME` in the Xcode scheme or CI environment. Credentials embedded in a shipped app are readable by anyone, which is how ScreenScraper expects dev keys to be used, but never commit them.
3. Before shipping: in the CloudKit Console choose Deploy Schema Changes (Development to Production) for `iCloud.com.blainemiller.parlor` so `CD_mediaScanData` and `CD_mediaScanMissAt` exist in Production.
4. Mention the optional lookup in the review notes and privacy page (docs/ASC-NOTES.md).

## Verification gap

The response parser is tested against a saved fixture shaped like the documented `jeuInfos.php` JSON. It has **not** been run against the live service (no credentials exist yet): check one real lookup before shipping, in particular that the media URL host ends in `screenscraper.fr` and that `support-2D` is the type name returned.
