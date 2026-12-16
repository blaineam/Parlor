# RomM library source

Parlor can connect to a RomM server you run yourself and show its platforms and games next to your own library.
Games that are not on this device yet appear as cloud-only; tapping one downloads it from your server, and then it
plays like any other game. This is free for everyone (it is not a Neon Club feature).

## The rule this follows

Parlor never hosts, stores, serves, mirrors or indexes games. A RomM server is yours: you run it, you filled it. So:

- The only network traffic is **this device ↔ the RomM address you typed**. Nothing goes through a Parlor server,
  nothing about your games, your server address, your user name or your password is sent to us or to any service of ours.
- The list of your server's games is kept in memory (and covers in a throw-away cache). It is not written into the Parlor
  library, not synced to iCloud and not uploaded anywhere. A game becomes a library entry only when you download it.
- The password is stored in the device's secure storage (Apple Keychain, device-only, never iCloud Keychain; Android
  Keystore-encrypted preferences; desktop OS credential store or an encrypted file). It is never logged and never leaves
  the device except as the login to **your** server. The address and user name are stored in this device's settings and
  are not part of any synced setting.
- App Privacy label: unchanged (**Data Not Collected**). Parlor (the developer) never receives these credentials.

## What was checked (Step 0: the real API, not memory)

Read from the RomM source repository (`github.com/rommapp/romm`, `main` at commit `cfb011b`, 2026-12-15, which is
after release `v2.3.1`). The server publishes its own OpenAPI at `/api/docs` (Swagger), `/api/redoc` and
`/api/openapi.json`; the endpoint code (FastAPI, `backend/endpoints/`) is the authority used below. Nothing in this
document was taken from memory. **No real RomM server was available while this was written**, so the client has been
tested against JSON fixtures written from the schemas below, not against a live server (see "Not verified").

All routes are under `/api`. The server may be mounted on a sub-path behind a reverse proxy; Parlor keeps whatever path
the user types (`https://host/romm` → `https://host/romm/api/...`).

### Authentication

RomM accepts, on any protected route (`handler/auth/hybrid_auth.py`):

1. a session cookie from `POST /api/login` (HTTP Basic), used by the web UI. **Parlor does not use it** (cookie jar,
   CSRF middleware, session expiry).
2. `Authorization: Basic base64(user:pass)` on every request. Works but sends the password on every call, and bcrypt
   runs on each one. **Not used.**
3. `Authorization: Bearer <JWT>` from the OAuth2 password grant: `POST /api/token`, form-encoded
   (`application/x-www-form-urlencoded`): `grant_type=password`, `username`, `password`, `scope=<space separated>`.
   Response (`TokenResponse`): `access_token`, `refresh_token`, `token_type: "bearer"`, `expires` (seconds, access) and
   `refresh_expires` (seconds, refresh). Refresh: same endpoint with `grant_type=refresh_token&refresh_token=...`
   (returns a new pair, the old refresh token is consumed). Errors: 400 missing field/unsupported grant, 401 bad
   credentials or invalid refresh token, 403 disabled account or a scope the user does not hold.
   `client_credentials` is "not yet supported" server-side. **This is what Parlor uses**: the password is exchanged once
   for tokens; only the password (needed to sign in again when the refresh token expires) is kept in secure storage.
4. `Authorization: Bearer rmm_...` **client API tokens** (`/api/client-tokens`, created by a signed-in user, with chosen
   scopes; paired through a code at `/api/client-tokens/exchange`). Accepting one in place of a password is a
   **follow-up** (v1 is address + user name + password).

Scopes Parlor requests (read only): `me.read roms.read platforms.read`. (`assets.read` would be added for the saves
follow-up.) A Bearer JWT only gets the intersection of requested scopes and the user's own scopes (`hybrid_auth.py`).

OIDC/SSO-only servers (`/api/login/openid`) have no password to type; such a user needs a local RomM account or a client
token (follow-up). Parlor says so in the error text when sign-in is refused.

Connectivity/version check: `GET /api/heartbeat` (no auth) returns `SYSTEM.VERSION` and more. Used to tell "this is not a
RomM server / wrong address" from "wrong password".

### Platforms

`GET /api/platforms` → `[PlatformSchema]` (scope `platforms.read`). Fields used: `id` (internal int), `slug` (RomM's
canonical platform slug from `utils/platform_slugs.py`, e.g. `nes`, `snes`, `gba`, `psx`, `genesis`, `ngc`, `n64`, `nds`,
`tg16`), `fs_slug` (the folder name on the user's disk, may be custom), `name`, `custom_name`, `display name` =
`custom_name or name`, `rom_count`, `url_logo`, `is_unidentified`, `missing_from_fs`. Platforms are matched by `slug`
(never `fs_slug`, which users rename). `GET /api/platforms/{id}` returns one.

### ROM list, pagination, filters, search

`GET /api/roms` → `CustomLimitOffsetPage[SimpleRomSchema]` = `{items, total, limit, offset, char_index, rom_id_index}`.

- Pagination: `limit` (1…1000, default 50) and `offset`. Parlor uses `limit=100`.
- Platform filter: `platform_ids=<id>` (repeatable). Search: `search_term=<text>` (word-prefix, accent-insensitive; `|`
  separates alternatives; hashes match too). `order_by=name`, `order_dir=asc|desc`.
- `group_by_meta_id=true` shows one entry per game instead of one per file/version (other regions/revisions come back in
  `sibling_roms`). Parlor sends it so a game appears once.
- Cost knobs: `with_char_index=false`, `with_rom_id_index=false` (otherwise the response lists **every** matching id),
  `with_provider_metadata=false` (drops the large raw provider blobs). `with_total=true` for the first page only.
  `with_files=true` adds each rom's `files`. Parlor sends `with_files=true` so it can show sizes and handle multi-file.
- Other filters exist (collections, favorite, genres, regions, languages, …); not used in v1.

`SimpleRomSchema` fields used: `id`, `name` (can be null: fall back to `fs_name_no_ext`), `fs_name`, `fs_name_no_tags`,
`fs_name_no_ext`, `fs_extension`, `fs_size_bytes`, `platform_id`, `platform_slug`, `platform_display_name`, `summary`,
`path_cover_small`, `path_cover_large`, `url_cover`, `regions`, `languages`, `revision`, `version`,
`metadatum` (`genres`, `companies`, `publishers`, `developers`, `first_release_date` as Unix **seconds** (IGDB's unit;
Parlor also accepts milliseconds by magnitude), `average_rating`, `player_count`),
`has_simple_single_file`, `has_nested_single_file`, `has_multiple_files`, `has_file_on_disk`, `is_physical`,
`is_metadata_only`, `missing_from_fs`, `files` (`RomFileSchema`: `id`, `file_name`, `file_path`, `file_size_bytes`,
`full_path`, `is_top_level`, `category`, `missing_from_fs`, hashes), `sibling_roms`, `rom_user`.

Games with `has_file_on_disk=false`, `is_physical=true` or `is_metadata_only=true` have nothing to download and are
hidden. `missing_from_fs` games are hidden too.

`GET /api/roms/{id}` returns the full `RomSchema` (same fields plus all provider metadata). Parlor's v1 detail sheet uses
the list item (it already carries the summary, genres, companies); the detail call is not needed.

### Covers

`path_cover_small` / `path_cover_large` are server-relative: `/assets/romm/resources/roms/{platform_id}/{rom_id}/cover/{small|big}.<ext>?ts=<updated_at>`
(empty string when no cover). They are served by nginx as static files under `/assets/romm/resources/` (no auth check in
`docker/nginx/templates/default.conf.template`, so a plain GET works; Parlor still sends its Bearer header, harmlessly).
`url_cover` is the provider's own external URL (IGDB etc.): **Parlor never fetches it** (that would be a request to a third
party about the user's games). Only covers from the user's own server are loaded.

### Downloads

`GET /api/roms/{id}/content/{file_name}` (scope `roms.read`; `file_name` is the output name, any string):

- query `file_ids=1,2,3` limits to chosen file ids; `purpose=download|play` (`download` is the default and is recorded as a
  download in the server's audit log); `hidden_folder=true` (muOS layout, not used); `format=zso,iso` content negotiation
  for single-file conversion (not used: a converted copy can answer 202 Retry-After, which Parlor does not want).
- **Single file** (`has_simple_single_file`): the stored file is served as-is (X-Accel-Redirect), `Content-Length` and
  `Range` supported.
- **Multi-file** (several files, or a folder): the server streams a **zip** of the files, with paths relative to the rom's
  own folder (`file_name_for_download`), plus a generated `.m3u` if it holds discs and no playlist
  (`needs_generated_playlist`). The first non-Range request streams the zip (mod_zip, no Content-Length); a Range request
  is answered from a cached zip, so downloads resume. Parlor downloads to a temporary file with a resumable URLSession
  and treats the result as: a zip when the response says `application/zip` (or `Content-Disposition` ends `.zip`), else a
  single file named by `Content-Disposition`/`fs_name`.
- A rom with no file on disk → 404 "has no file to download". Hidden rom → 404.
- `HEAD` on the same path reports size and zip-ness without starting a conversion.
- `GET /api/roms/{id}/files/content/{file_name}` (by file id) is the per-file variant; `GET /api/roms/download?rom_ids=…`
  zips many roms. Neither is used in v1.

After download, Parlor hands the file (or the zip) to its existing importer, which already knows zips, cue/bin pairs,
multi-disc sets with an `.m3u`, CHD, and detects the system. The RomM platform is used to **confirm** the system: if the
importer detects a different system it wins (it looked at the bytes).

### Saves and states (not in v1)

RomM has `GET/POST /api/saves` and `/api/states` (scope `assets.read`/`assets.write`; list filter `rom_id`,
`platform_id`, `device_id`, `slot`; upload is multipart with `overwrite`, 409 on a slot conflict; downloads at
`/api/saves/{id}/content`), devices at `/api/devices`, and sync channels under `/api/sync`. **Follow-up** (not built):
push Parlor's SRAM/state to RomM and pull it back. The formats differ per core, so it needs an explicit mapping and a
conflict policy; never done silently, and never in v1.

## Platform mapping

RomM slug → Parlor system id. `data/romm-platforms.json` is the single list; Apple, Android and desktop each have a test
that checks their table against it and every target against `data/systems.json`. Platforms Parlor cannot run are hidden
(not greyed out, so the library does not fill with unplayable games): any slug not in the file. Slugs were checked against
`backend/utils/platform_slugs.py`: `nes`/`famicom`/`fds` → `nes`; `snes`/`sfam` → `snes`; `n64` → `n64`; `gb`; `gbc`;
`gba`; `nds`/`nintendo-dsi` → `nds`; `psx` → `psx`; `psp` → `psp`; `genesis` → `genesis`; `sms`; `gamegear` → `gg`;
`sg1000`; `atari2600`; `atari5200`; `atari7800`; `atari800`/`atari8bit` → `atari800`; `lynx`; `jaguar`; `tg16` → `pce`;
`supergrafx`; `neo-geo-pocket`/`neo-geo-pocket-color` → `ngpc`; `wonderswan`/`wonderswan-color` → `wswan`; `virtualboy` →
`vb`; `pokemon-mini` → `pokemini`; `uzebox`. RomM has no Flash or CHIP-8 platform slug, so those Parlor systems have no
RomM counterpart. `ngc` is the GameCube (not Neo Geo Pocket Color); Saturn, Dreamcast, GameCube, PS2 etc. are hidden.

## Transport security

- `https://` works everywhere. Self-signed certificates are **not** accepted (the system trust store decides); a server
  with a private CA needs that CA installed on the device.
- `http://` to a server on your own network needs a platform exception, and Parlor adds the narrowest one:
  - **Apple** (`Apple/Parlor/project.yml`, `info.properties`): `NSAppTransportSecurity` → `NSAllowsLocalNetworking = YES`
    and nothing else. That lets plain http reach *local* hosts only: bare host names, `.local` names and IP-address hosts
    (home LAN addresses). There is **no** `NSAllowsArbitraryLoads` and **no** `NSExceptionDomains`. `NSLocalNetworkUsageDescription`
    now also mentions the RomM server. **Not covered**, on purpose: a fully-qualified name that is not `.local`, such as a Tailscale
    MagicDNS name (`romm.tailnet.ts.net`) or a public name. For those, use the server's IP address, or an https:// address (for
    example `tailscale serve`). If the owner wants `*.ts.net` over plain http, that needs an `NSExceptionDomains` entry for
    `ts.net` (a per-host path, **owner decision, not added**). The app refuses `http://` to such names with an explanation
    instead of letting iOS fail the request. Not verified on a device whether iOS treats a Tailscale `100.x` address as local
    (Apple documents IP-address hosts as exempt from ATS; the app-level check accepts `100.64.0.0/10`).
  - **Android** (`app/src/main/res/xml/network_security_config.xml`, set on `<application>`): `base-config` stays
    `cleartextTrafficPermitted="false"`, and one `domain-config` opens cleartext (with subdomains) for `localhost`, `.local`,
    `.lan`, `.home.arpa`, `.internal`, `.localdomain` and `.ts.net` only. A static config cannot name an IP range, so a server
    reached by its IP address (`192.168.x.x`) or by a bare name (`nas`) **needs `https://` on Android**; the app refuses it with
    a translated explanation instead of letting the request fail. Debug builds keep their existing extra `127.0.0.1` entry (CI
    test servers). A unit test keeps the config, the app-level rule (`HttpPolicy.ANDROID`) and the debug config in step.
    **Owner decision, not taken:** to allow plain http to a bare IP, Android would need `usesCleartextTraffic="true"` for the
    whole app with the app-level rule as the only gate. That is a broader exception than this feature needs, so it was not done.
  - **Desktop**: no platform gate; the app-level rule below applies.
- The app-level rule is shared by all three platforms and unit-tested (Android applies the narrower list above, because that
  is all its platform config can open): `http://` is accepted only for loopback, private
  IPv4 (`10/8`, `172.16/12`, `192.168/16`), link-local, tailnet CGNAT (`100.64/10`), IPv6 loopback/ULA/link-local,
  single-label names and `.local`/`.lan`/`.home.arpa`/`.internal`/`.localdomain` names (plus `.ts.net` on Android and
  desktop; Apple turns that off because ATS would block it anyway). Everything else must be `https://`.
- The sign-in sends the password to the server as a form field of one request to `/api/token`; with `https://` it is
  encrypted, with `http://` on a private network it is not. Parlor says so next to the address field only through the
  rule above (the address is refused unless it is on a private network).

## Where the code is

- Apple: `Apple/Parlor/Sources/RomM/` (`Core` is pure Foundation and runs under `swift test`; `App` is the SwiftUI layer).
- Android: `Android/Parlor/app/src/main/kotlin/com/blainemiller/parlor/romm/` (address and decoding are pure JVM and
  unit-tested with a scripted `MockWebServer`; `RommVault` seals the password with an Android Keystore AES-GCM key kept in
  app-private preferences; `RommUi` is the Compose screen and the Settings panel). The downloaded game keeps its server link
  in the new `Game.source` field (`romm:<server tag>:<rom id>`).
- Desktop (Windows and Linux): `crates/parlor-desktop/src/romm.rs` (address rule, decoding, platform table, blocking `ureq`
  client; unit-tested against a scripted loopback server) and `romm_ui.rs` (the sheet). See "Desktop notes" below.

## What is and is not supported (v1)

Supported: add/remove one server, test connection, sign in with password, token refresh, list platforms (only runnable ones),
list/search a platform's games, covers and metadata from the server, download (single, zip, multi-disc), then play.

Not in v1: pushing or pulling saves/states, client API tokens, OIDC sign-in, several servers, collections/favorites,
manuals/videos, uploading anything to RomM, RomM firmware (BIOS) import.

## Not verified

See the pull request: no real RomM server ran while this was built, no simulator/emulator/UI test was run on the owner's
Mac, only CI and pure-logic tests.

## Desktop notes

- Entry points: Settings > RomM server, and the library's + menu > From RomM server. Both open one sheet that holds the connect
  form (address, user name, password) until a server is saved, then the browser (search, platform chips, cover grid).
- The address and account name are saved in `settings.json` (`romm_address`, `romm_user`); that file is not part of the
  cross-platform mirror. The **password is in the OS credential store** (Windows Credential Manager, Secret Service on Linux,
  Keychain on macOS dev builds), service `parlor.romm`, one entry per server address. It is never written to a file.
- `http://` follows the shared app-level rule above (private addresses, bare names, `.local`/`.lan`/`.home.arpa`/`.internal`/
  `.localdomain`/`.ts.net`); the desktop has no platform gate. Redirects are **not** followed (a redirect could carry the Bearer
  token to another host), so an http→https redirecting server needs its https address typed.
- RomM serves covers as WebP, so the desktop `image` dependency gained the pure-Rust `webp` decoder.
- A download goes to `<library>/RommDownloads/<rom id>/`, through the same importer as dropped files (zips, cue/bin, multi-disc),
  then the staging copy is removed. The game keeps `romm:<server tag>:<rom id>` in `sourceURL` (the same field and format as
  Apple) and RomM's cover, marked custom.
- Strings: nine languages in `i18n.rs`, from the same master list as Apple and Android.

## Follow-ups (not in v1)

- Push and pull saves and states through `/api/saves` and `/api/states` (needs the `assets.read` / `assets.write` scopes; the
  API has `rom_id`, `device_id` and `slot` filters, multipart upload with `overwrite`, and 409 on conflict). Also `/api/devices`
  and `/api/sync` for the device model.
- RomM client API tokens (`rmm_...`) instead of a password, so SSO-only servers work without a local user.
- Resumable downloads (v1 restarts from zero), several servers at once, collections and favourites, manuals.
