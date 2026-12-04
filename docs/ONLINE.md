# Online play (Nintendo DS and PSP)

Status 2026-12-03. PSP: built and wired to the shipped PPSSPP core, **not yet played end to end against a live game**. DS: the shipped DS core is now **melonDS DS 1.4.0** (JesseTG/melonds-ds, Wi-Fi in Indirect mode), built for every Apple SDK and driven by the Online play screen; checked against the real core on this Mac (options, layouts, touch, save states, the Wi-Fi switch), but **no DS game was played online** (no Wi-Fi homebrew exists in the repo, and no game library is used).

What it is: the player points a game at the **community-run servers other emulators already use**, from Parlor's own screen. Parlor does not run, check, log, endorse or host any of them, and is not affiliated with them. It is off by default, per system, behind a one-time privacy notice, and Parlor never contacts a server by itself.

Where: Settings > Systems and cores and picture > Nintendo DS or PlayStation Portable > **Online play**, and the pause menu > Extras > **Online play** (DS and PSP games). Code: `Apple/Parlor/Sources/Core/OnlinePlay.swift` (pure logic, tested), `OnlineProbe.swift` (Test connection), `OnlineLauncher.swift` (start-of-game glue), `Sources/UI/OnlinePlayView.swift`; tests `Tests/Logic/OnlinePlayTests.swift`, `crates/parlor-host/tests/online.rs`.

## Rules the build keeps

| Rule | How it is enforced |
|---|---|
| Off by default | Switch per system, stored locally. Parlor's core defaults set `ppsspp_enable_wlan`, the built-in server and UPnP to `disabled`, and `melonds_network_mode` to `disabled` (the melonDS DS core's own default is on). Test: `testEverythingIsOffByDefault`. |
| Never without the privacy notice | `OnlineStore.isActive` needs switch AND accepted notice AND an installed core. Test: `testTheSwitchAloneDoesNothingWithoutTheNotice`. |
| Privacy notice text | "your IP address and your nickname are visible to the server and to the other players. Parlor does not run, check or log these servers" (`OnlineText.notice`). Version-stamped: a changed notice asks again. |
| No contact at launch | With the switch off, a game start sends nothing and resolves nothing. With it on, the only thing Parlor itself does is one DNS lookup (PSP, for a server the core cannot look up by name), 2.5 s limit. Everything else is the core, and only when the game opens its online menu. |
| "Test connection" is manual | `OnlineProbe` runs only from the button. PSP: one TCP connect to the Ad Hoc port, closed at once. DS: one DNS question over UDP (`nas.nintendowifi.net`). No nickname, game, device or library data. |
| One way to turn it on | The generic Core settings screen hides every Online play key (`CoreOptionPolicy` reason `onlineOwned`, table in docs/CORE-QA.md). A value saved for one of them elsewhere is dropped at launch, and Online play's output is applied last (`OnlineOptions.merge`). Test: `testStoredNetworkValuesNeverSurviveCoreSettingsResolution`. |
| Stays on this device | Choices are stored under `online.*`, not `display.*`, so iCloud sync and the mirror folder do not carry them. A synced switch would turn networking on where the notice was never read. |
| Nothing else opened | Built-in Ad Hoc server, UPnP, port offset, WLAN channel and MAC options stay denied. Parlor never listens on a port or maps a router port. |
| Nickname | At most 10 letters, digits, space, `-`, `_`; cleaned in Swift and again in the host (`sanitize_nickname`). Reaches the core only while online play is on, through `GET_USERNAME` (see below). |

## PSP

### What the libretro core exposes (checked in the built core `build/cores/macosx/ppsspp_libretro.dylib` and upstream `libretro/libretro.cpp`, `libretro_core_options.h`)

| Option | Values | Meaning |
|---|---|---|
| `ppsspp_enable_wlan` | disabled (default), enabled | The PSP's WLAN switch ("Beta, may break games"). |
| `ppsspp_change_pro_ad_hoc_server_address` | `socom.cc` (default), `psp.gameplayer.club`, `myneighborsushicat.com`, `localhost`, `IP address` | The classic PRO Ad Hoc server. `psp.gameplayer.club` and `myneighborsushicat.com` are listed as defunct by the PPSSPP project and are not offered. |
| `ppsspp_pro_ad_hoc_server_address01` to `12` | 0-9 | The address as twelve digits (`045.076.246.196`), used when the list value is `IP address`. IPv4 only. No host names, no IPv6. |
| `ppsspp_enable_builtin_pro_ad_hoc_server`, `ppsspp_enable_upnp`, `ppsspp_upnp_use_original_port`, `ppsspp_port_offset`, `ppsspp_wlan_channel`, `ppsspp_change_mac_address01` to `12` | | Local server, router port mapping, ports, channel, MAC. All denied. |
| nickname | not a core option | PPSSPP takes the PSP nickname once, in `retro_init`, from the frontend's `GET_USERNAME`. The host now answers it from `PARLOR_NICKNAME` (set by the app only while online play is on). |

How an Ad Hoc server is addressed: the core connects by TCP to the server's host on **port 27312** (the PRO Ad Hoc port; fixed, there is no port option). Parlor therefore stores a host name or an IPv4 number and, for any host that is not the core's own `socom.cc` entry, looks the name up and hands the core the twelve digits (`OnlineOptions.pspDigits`). The player sees names, never digits.

PPSSPP's own app (1.20+) can also use **relay-mode** servers and an Infrastructure mode that talks to revived PSN game servers. **Neither is in the libretro core's option set**, so Parlor offers only servers that speak the classic protocol and does not list servers marked "Relay" in the project list.

### Servers (source: PPSSPP's server list, https://www.ppsspp.org/docs/multiplayer/adhoc-servers/ , mirror https://ppsspp.org/adhoc.html , read 2026-12-03)

Offered in Parlor, each one accepted a TCP connection on port 27312 from the build Mac on 2026-12-03 (`nc -z -G 5 <host> 27312`). "Open" means the port answered, not that a game works.

| Name | Host | Location (per the project list) | Port 27312 on 2026-12-03 |
|---|---|---|---|
| Socom Adhoc Server | socom.cc (core preset) | France | open |
| Madness Gaming Network | psp.mgn.pub | Alaska, USA | open |
| EA Nation Hub | eahub.eu | France | open |
| Psi-Hate | psi-hate.com | Minnesota, USA | open |
| Games Nexus | adhoc.gamesnexus.ovh | Milan, Italy | open |
| Neko PSP | cat.wjg.jp | Japan | open |

Not offered: servers the list marks "Relay" (relay.arenaanywhere.site and its regional hosts did not answer on 27312, Sprawl Relay, Jeddah Relay, Relay Brasileiro), servers that did not answer or are regional and unverified (CVN-Play, NT Arena Brasil, Lason Club Manila, Alpha Adhoc, SWAENET, Andexplaystream, Saya Akan Lawan), the test server `aemu_postoffice`, and the defunct entries (coldbird, myneighborsushicat). The player can type any address in "Custom address".

The list's own rules for inclusion: no explicit content on a server's official channels, no distribution of copyrighted files there. Ownership is not published; most entries link a Discord community.

### Games

PPSSPP's quickstart and wiki (https://www.ppsspp.org/docs/multiplayer/quickstart , https://github.com/hrydgard/ppsspp/wiki/How-to-play-multiplayer-games-with-PPSSPP) describe Ad Hoc as the "wireless game link" mode for games with an Ad Hoc / Wireless / Local menu, all players on the same server. Parlor's per-game suggestions (`OnlineGameHints`) are a short list of widely played Ad Hoc titles matched on the game's title (Monster Hunter, God Eater, Phantasy Star Portable, Tekken, Dissidia, Socom, Peace Walker). They are community reports. **Parlor has not played any of them online.**

### Known limits
- "Beta, may break games" is the core's own label for WLAN. Some games misbehave with WLAN on, even offline; that is why it is a per-system switch and a restart.
- No relay servers, no Infrastructure (PSN revival) mode, IPv4 only, port fixed at 27312.
- Latency: Ad Hoc games were designed for a room, not the internet; expect poor play across continents.
- Parlor's own remote play (docs/NETPLAY.md) is separate and does not use any of this.

### Permissions
- Outbound TCP to a public address needs no extra permission: macOS has `com.apple.security.network.client` already; iOS and tvOS need nothing for public hosts.
- **Local network**: only if the player types a private address (a friend's PSP server on the same Wi-Fi), iOS and tvOS show the system "local network" prompt. `NSLocalNetworkUsageDescription` was added (via `INFOPLIST_KEY_NSLocalNetworkUsageDescription` in `project.yml`) so the prompt says why; without it iOS gives no explanation. Parlor never scans the network and uses no Bonjour (`NSBonjourServices` not added).
- **Multicast entitlement**: not needed. Internet Ad Hoc is unicast TCP. The LAN-discovery path (the built-in server and broadcast) is denied.
- **`network.server`** (macOS sandbox) and UPnP: not added; Parlor never listens.

## DS

### The core: melonDS DS (https://github.com/JesseTG/melonds-ds)
Bundled as core id `melonds_ds` (replaces libretro/melonDS 0.9.3, which has no Wi-Fi option and emulates no network hardware; 0.9.3 and DeSmuME stay buildable, not bundled). Facts read 2026-12-03: **GPL-3.0** (GitHub licence field; every source header read says "version 3 ... or (at your option) any later version"), latest release **v1.4.0** (2026-09-27, commit `f394adb`), CMake build with its own FetchContent pins and an iOS and tvOS recipe of its own; its documentation: https://docs.libretro.com/library/melonds_ds/ . Wi-Fi is emulated in **Indirect** mode (libslirp, userspace, no permissions beyond outbound networking); **Direct** mode needs libpcap and a wired interface and is compiled out of Parlor's build (patch in `scripts/patches/melonds_ds.sh`: no `HAVE_NETWORKING_DIRECT_MODE`, so the core never opens libpcap or lists network adapters).

Build (`scripts/build-core-melonds-ds.sh`, called by `scripts/build-core.sh melonds_ds <sdk>`): `ENABLE_JIT=OFF` (no code generation: no ARMJIT sources are linked, `nm` finds no JIT symbols, no `MAP_JIT`/`PROT_EXEC` use), `ENABLE_OPENGL=OFF` (software renderer only, no host GL bridge needed), threaded software renderer on, pinned to core `f394adb` and the melonDS fork `16f127d` (upstream names a branch; the script passes the commit). Built and loadable on iphoneos, iphonesimulator, macosx, **appletvos and appletvsimulator** (all five, arm64; min OS 17.0 iOS/tvOS, 14.0 macOS). The tvOS builds link and carry the tvOS platform tag; they have not been run on an Apple TV or the tvOS simulator (the ParlorTV Debug build for the tvOS simulator embeds the core and builds). Stripped size as embedded: iphoneos 2,757,776 B, iphonesimulator 2,779,432 B, appletvos 2,758,168 B, appletvsimulator 2,779,816 B, macosx 3,579,088 B; the libretro melonDS 0.9.3 it replaces is 2,667,104 B stripped for iphoneos, so the iOS and tvOS delta is about +90 KB (+3.4%); on macOS the documented 0.9.3 figure was 2,608 KB (about +0.9 MB).

| Option (checked in the built core, `src/libretro/config/constants.hpp`, `definitions/*.hpp`) | Values | What Parlor does |
|---|---|---|
| `melonds_network_mode` | `disabled`, `indirect` (the core's default is `indirect`; `direct` is not offered in this build) | Parlor default `disabled`; Online play sets `indirect`. |
| `melonds_firmware_wfc_dns` ("DNS Override") | `178.62.43.212` Kaeru WFC (core default), `172.104.88.237` AltWFC, `95.217.77.181` Wiimmfi, `0.0.0.0` force default, `Don't Override` | Set to the chosen server. The core parses the value as an IPv4 address, so **any IPv4 number works** (checked: a number outside the list is accepted and reads back); a host name does not, so the custom DS server must be an IPv4 number (`OnlineOptions.launch` says so and keeps online play off otherwise). Parlor does **not** write `wfc.cfg` (v1.4.0 embeds the file but never reads it; the earlier plan to write one was dropped). |
| `melonds_mac_address_mode` | firmware, from-username | Denied: can lock save files. |
| nickname | `melonds_firmware_username` and the frontend user name | Parlor passes `GET_USERNAME`; DS games mostly ask for a name in the game. Unverified. |

The core's option text says: the listed servers "are not affiliated with libretro, Nintendo, the melonDS team, or this core's author. Please respect other players and follow the server's rules", and that some internet providers block them.

### Servers

| Name | DNS address | Source | 2026-12-03 |
|---|---|---|---|
| Kaeru WFC | 178.62.43.212 (primary and secondary) | https://kaeru.world/projects/wfc (page read: free, no patches, most WFC DS games and DSi-enhanced titles; does not support Sudomemo or the eShop) | answered a DNS query for `nas.nintendowifi.net` |
| Wiimmfi | 95.217.77.181 | https://wiimmfi.de (site refused automated reading, HTTP 403; address taken from the melonDS DS core's own list) | answered |
| AltWFC | 172.104.88.237 | https://github.com/JesseTG/melonds-ds (address from the core's own list; altwfc.net did not answer from the build Mac) | answered |

All three answered `nas.nintendowifi.net` when asked directly (`dig +time=3 @<ip> nas.nintendowifi.net`). The first check (2026-12-03, morning) returned Nintendo's old address (205.166.76.53) for all three; **the second (2026-12-03, evening, from the Mac that built the core) returned the same AWS load-balancer name for all three** (`wifinlbasnaswifiasnasprod-...elb.us-west-2.amazonaws.com`, then 54.201.103.197 and 44.245.86.170), which is how a revival server answers: the console asks its DNS server where the Nintendo Wi-Fi Connection game server is, and the revival DNS answers with its own. The same answer from three different servers is expected when they front the same community service, not a fault of the probe. The community name for the project that began this is Wiimmfi; Kaeru WFC and AltWFC are separate community projects. Parlor's "Test connection" (`OnlineProbe`, one DNS question) is the check the app runs.

### Firmware, FreeBIOS and what needs the player's own files
From the melonDS DS documentation (above): the built-in BIOS and firmware replacements work for most games; real `bios7.bin`, `bios9.bin` and a firmware dump are optional for DS. The DNS override is applied to the emulated access point ("melonAP"), so **no Wi-Fi setup inside the game and no user firmware are needed for DS online play**. `wfcsettings.bin` is the built-in firmware's stored Wi-Fi settings. **DSi mode** (DSiWare, DSi online) needs the player's own `dsi_bios7.bin`, `dsi_bios9.bin`, `dsi_firmware.bin` and `dsi_nand.bin`; Parlor keeps DSi mode denied (`melonds_console_mode`) and does not offer DSi online.

### Local wireless between two Parlor instances (evaluated, not built)
- melonDS DS's local multiplayer uses libretro's netplay API and works on a **local network only**; its documentation states VPNs, Hamachi and tunnels do not work. Parlor's host does not implement the libretro netplay interface for it.
- Reusing the Tether relay (docs/NETPLAY.md) does not fit: the relay carries JSON, at most 16 KB per message and 40 messages per second per peer, and Parlor's rollback netplay allow-list has neither melonDS nor PPSSPP (non-deterministic or too heavy to resimulate). Wireless emulation needs per-frame raw packets with tight timing. Not feasible within "free, no infrastructure of ours".
- Decision: not built. PSP "local" play goes through a PRO Ad Hoc server on the same network (Custom address), which the PSP screen already supports.

### DS: what was done (owner decision "I want DS and PSP online play")
1. `melonds_ds` recipe (`scripts/build-core-melonds-ds.sh`), pins, patch, all five SDKs, shippable list, licence notes (docs/CORES-LICENSING.md), option deny rules and defaults (docs/CORE-QA.md, `CoreDefaults`, `CoreOptions`), registry (`SystemRegistry`: default core for DS, alternates melonDS 0.9.3 and DeSmuME, neither bundled).
2. DS touch, layouts, save states and last-frame cover re-checked against the new core (below).
3. Still open: a **live check with a real DS game** against one of the three servers (not possible here: no game content may be used, and the bundled homebrew has no Wi-Fi code).

## What was verified and what was not

Verified for DS (2026-12-03, this Mac, melonDS DS 1.4.0 as built by the recipe):
- `cargo test -p parlor-host --test melonds_ds` opens the built core and boots Glimmer Dash (the bundled homebrew): every key and value Parlor sends exists; the core's own default is Wi-Fi on (Parlor's `disabled` default matters); no direct mode, no JIT, no OpenGL options; the stacked frame is exactly 256x384 and side by side 512x192, switched live; a save state round-trips; a stylus press on the bottom screen through `set_pointer` (the app's path) starts the game; `indirect` and a DNS value outside the core's list reach the running core and read back; `disabled` again afterwards. `fresh_process_resume` (ignored by default, two runs) restores the 19 MB state saved by another process and draws a frame bit-identical to the one the first process drew (hash dd1b81982c41ea77, 70 colours), so Resume works for this core (`autoResume` true).
- In the Debug Mac app (`--autoplay-rom ... --shot`): the picture is the two screens, `--tap 0.75,0.5` (centre of the bottom screen in side by side) starts the game, the last-frame cover is written, and the autosave state is written under core tag `melonds_ds` (19.2 MB, 2.9x the old core's 6.5 MB).

Verified (2026-12-03, this Mac):
- The unit tests for option mapping, off-by-default, the notice gate, deny list and the DNS packet parser (`OnlinePlayTests`, `CoreOptionsTests`); the Rust nickname cleaning tests; `cargo test -p parlor-host --test online` opens the built PPSSPP core, confirms every network option and value Parlor sends exists, that the defaults are off, and that after the game runs and the options are changed the core reads them live.
- Six PSP Ad Hoc servers accept a TCP connection on 27312 from this Mac; three Wi-Fi Connection DNS servers answer a query.

Not verified, and why:
- **No Ad Hoc game was played online.** It needs a second player or two instances plus commercial game content, which this work does not use (no library, no real game). The homebrew in `Showcase/` has no online mode. Whether the pinned PPSSPP core's PRO protocol version still matches each server's is therefore unconfirmed; the core's own preset (`socom.cc`) is the best bet.
- `GET_USERNAME` reaching PPSSPP: the host change is unit-tested (cleaning) but the nickname is not observable from outside the core.
- **No DS game was played online.** A real connection needs a game that uses Nintendo Wi-Fi Connection; the only DS homebrew bundled (Glimmer Dash, Quina) has no Wi-Fi code and no game library may be used. So the emulated access point, libslirp and a server's answer were not exercised end to end. What was exercised: the option reaches the running core, the core keeps running in Indirect mode, and the three DNS servers answer from this Mac.
- The tvOS builds (appletvos, appletvsimulator) link but were not run.
- Whether a server's terms permit Parlor's use: none publishes terms we could read (Wiimmfi refused automated reading).

## Risks

- **Servers disappear or change.** Several entries on PPSSPP's own list are already marked defunct. The list is data in `OnlinePlay.swift`; update it with the review date. Parlor promises none of them.
- **Privacy.** The server sees the player's IP address and nickname; so do other players. The notice says so and the switch is off by default. No analytics, no log of servers contacted.
- **Policy.** The servers are third parties with their own rules and possible terms. Parlor links their pages from the screen ("About this server") and says it is not affiliated. Parlor ships no game content and no BIOS, and nothing here changes that (docs/ASC-NOTES.md, "Online play").
- **Network intrusion.** Parlor opens no listening socket. It connects out only, and only after the player enabled it.
- **Compatibility.** PPSSPP's WLAN is "Beta, may break games". PSP hosts that moved to relay-only protocols will not work with this core.

## Android parity (notes only)

The Android app (docs/ANDROID.md) uses the same cores through the same host. When it gains the Online play screen: same keys and rules, `network` permission is already needed for the relay; no local-network permission on Android for these paths; store the choices in app-private preferences (not backed up, not synced); set `PARLOR_NICKNAME` in the process before the core opens, as `OnlineLauncher` does. Google Play data-safety (docs/PLAY-DATA-SAFETY.md) must say that, after the player turns it on, IP address and a nickname go to the server they pick.

## Sources (read 2026-12-03)

- https://www.ppsspp.org/docs/multiplayer/quickstart
- https://ppsspp.org/adhoc.html (and https://www.ppsspp.org/docs/multiplayer/adhoc-servers/)
- https://github.com/hrydgard/ppsspp/wiki/How-to-play-multiplayer-games-with-PPSSPP
- https://raw.githubusercontent.com/hrydgard/ppsspp/master/libretro/libretro.cpp and `libretro_core_options.h`
- https://github.com/JesseTG/melonds-ds (README, CHANGELOG, `src/libretro/config/*`, `assets/wfc.cfg`), https://docs.libretro.com/library/melonds_ds/
- https://kaeru.world/projects/wfc
- https://wiimmfi.de (not readable by script; listed for reference)
- https://github.com/libretro/melonDS (the core Parlor ships: `src/libretro/libretro_core_options.h`)
