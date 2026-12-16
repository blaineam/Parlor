#!/usr/bin/env python3
"""Generates the static marketing site in docs/ (served by GitHub Pages and mirrored into the portfolio at /apps/parlor/).
Run: python3 -I scripts/build-site.py     Product images: scripts/site-images.sh (docs/assets/app/*.jpg)

Pages: / (the funnel), features/, systems/, couch/, games/, faq/. When the App Store listing is live, put its URL in STORE_URL and rebuild."""
import os, json, html as _h
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "docs")
NAME = "Parlor"
STORE_NAME = "Neon Parlor"          # the App Store name; the home-screen name is Parlor
STORE_URL = "https://apps.apple.com/us/app/neon-parlor/id6842304681"   # the App Store listing
REPO = "https://github.com/blaineam/Parlor"
SYSJ = json.load(open(os.path.join(ROOT, "..", "data", "systems.json")))
SYS = SYSJ["systems"]
CORE = {c["id"]: c for c in SYSJ["cores"]}
N_SYSTEMS = len(SYS)                  # every entry in data/systems.json (shipping, plus Jaguar marked experimental)
def _listed(path):
    return {l.strip() for l in open(os.path.join(ROOT, "..", path)) if l.strip() and not l.startswith("#")}
ANDROID_CORES = _listed("Android/cores.txt")              # what the Android build really contains
DESKTOP_CORES = _listed("scripts/shippable-cores.txt")    # what the Windows and Linux builds really contain
N_ANDROID = len([x for x in SYS if CORE[x["defaultCore"]]["id"] in ANDROID_CORES])
MAC_DMG_LIVE = True   # the Mac DMG release is published (macos-v1.1.2); the download card changes wording
WIN_URL = REPO + "/releases"
# Each download card links to its own release tag, never /releases/latest: GitHub marks only one release "Latest", and the Mac and
# desktop releases are separate. Bump these two tags when a new release is published.
DESKTOP_TAG_URL = REPO + "/releases/tag/desktop-v0.3.0-rc.3"
MAC_TAG_URL = REPO + "/releases/tag/macos-v1.1.2"
DESKTOP_LIVE = True   # a Windows and Linux release is published (desktop-v0.3.0-rc.3); set False for coming-soon cards when none is
DESK_STATUS = "and as a direct download for Windows, Linux and Mac." if DESKTOP_LIVE else "and as a direct download for Mac. Windows and Linux are coming soon."
DESK_FAQ = ("Windows and Linux as a <a href=\"" + WIN_URL + "\">direct download</a> from GitHub Releases." if DESKTOP_LIVE
            else "Windows and Linux are coming soon as a direct download from <a href=\"" + WIN_URL + "\">GitHub Releases</a>.")
DESK_FEAT = "A direct download from GitHub Releases." if DESKTOP_LIVE else "Coming soon as a direct download from GitHub Releases."
# Windows: direct download (the Microsoft Store bans game-system emulators, so it is not a channel); docs/WINDOWS-DISTRIBUTION.md

# The signing vote (docs/SIGNING-VOTE.md): one public GitHub issue, a thumbs-up is the vote. The URL and N live in data/signing-vote.json
# (also read by the Windows app and scripts/signing-vote-count.sh). An empty url leaves the block off the site.
_VOTE = json.load(open(os.path.join(ROOT, "..", "data", "signing-vote.json")))
SIGNING_VOTE_URL = _VOTE.get("url", "").strip()
SIGNING_VOTE_N = int(_VOTE.get("threshold", 40))

NAV = [("", "Overview", "home"), ("features/", "Features", "features"), ("systems/", "Systems", "systems"),
       ("couch/", "Couch play", "couch"), ("games/", "Games", "games"), ("download/", "Download", "download"), ("faq/", "FAQ", "faq")]

def store_button(up, big=True):
    if STORE_URL:
        return (f'<a class="btn" href="{STORE_URL}">GET {STORE_NAME.upper()} · FREE</a>'
                f'<a class="btn ghost" href="{WIN_URL}">DOWNLOAD FOR WINDOWS</a>')
    return f'<a class="btn" href="{up}features/">SEE WHAT IT DOES</a>'

def store_status():
    if STORE_URL:
        return '<p class="status"><b class="blink">●</b>Free on the App Store for iPhone, iPad, Mac and Apple TV, ' + DESK_STATUS + ' On Android? <a href="android/">Join the closed beta on Google Play</a>.</p>'
    return f'<p class="status"><b class="blink">●</b>{STORE_NAME} 1.0 is in App Store review for iPhone, iPad, Mac and Apple TV. Free, no ads.</p>'

def page(path, title, desc, body, current, depth, og="assets/social-card.png"):
    up = "../" * depth
    nav = "".join(f'<a href="{up}{h}"{" aria-current=\"page\"" if k == current else ""}>{l}</a>' for h, l, k in NAV)
    cta = (f'<a class="pill" href="{STORE_URL}">Get {STORE_NAME}</a>' if STORE_URL else f'<a class="pill" href="{up}faq/#app-store">Free · in review</a>')
    html = f"""<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>{_h.escape(title)}</title><meta name="description" content="{_h.escape(desc)}">
<meta name="theme-color" content="#0b0720"><link rel="icon" href="{up}assets/favicon-32.png" type="image/png" sizes="32x32"><link rel="icon" href="{up}assets/favicon.ico" sizes="48x48"><link rel="apple-touch-icon" href="{up}assets/apple-touch-icon.png">
<meta property="og:title" content="{_h.escape(title)}"><meta property="og:description" content="{_h.escape(desc)}"><meta property="og:image" content="{up}{og}"><meta property="og:type" content="website"><meta name="twitter:card" content="summary_large_image">
<link rel="stylesheet" href="{up}assets/site.css">
</head><body>
<header class="nav"><div class="wrap"><a class="brand" href="{up}"><img src="{up}assets/icon-app.png" alt="" width="34" height="34">{NAME.upper()}</a>
<nav aria-label="Main">{nav}</nav>{cta}</div></header>
<main>{body.replace("{UP}", up).replace("{NAME}", NAME)}</main>
<footer><div class="wrap"><div class="cols"><div>
<p><b>{NAME}</b> is free and open source (AGPL-3.0-or-later). No ads, no tracking, no accounts. It includes no commercial games: you bring your own, or add the optional starter pack of free, freely licensed games shown here. <a href="{REPO}">Source on GitHub</a>.</p>
<p>{NAME} is not affiliated with, endorsed by, or sponsored by Apple, Nintendo, Sony, Sega, Atari, NEC, Microsoft, or any console maker or game publisher. All trademarks belong to their owners. Game art on this site is from freely licensed homebrew with credits under each image, or made by us.</p>
</div><div class="links">{"".join(f'<a href="{up}{h}">{l}</a>' for h, l, k in NAV)}</div></div></div></footer>
<script src="{up}assets/arcade.js" defer></script></body></html>"""
    out = os.path.join(ROOT, path)
    os.makedirs(os.path.dirname(out), exist_ok=True)
    open(out, "w").write(html)

import json, html as _h
CREDITS = json.load(open(os.path.join(ROOT, "assets/shots/CREDITS.json")))
MANIFEST = json.load(open(os.path.join(ROOT, "..", "Showcase", "starter-pack.json")))["entries"]
SYS_NAMES = {"nes": "NES", "snes": "SNES", "gb": "Game Boy", "gbc": "Game Boy Color", "gba": "Game Boy Advance", "atari2600": "Atari 2600", "atari7800": "Atari 7800", "lynx": "Atari Lynx", "pce": "PC Engine", "genesis": "Mega Drive / Genesis", "sms": "Master System", "gg": "Game Gear", "parlor": "Parlor Arcade", "n64": "Nintendo 64", "nds": "Nintendo DS", "psx": "PlayStation", "ps1": "PlayStation", "psp": "PSP", "md": "Mega Drive / Genesis"}
COLS = ["c1", "c2", "c3", "c4"]
def cart(e, i):
    img = os.path.basename(e["shot"])
    sysn = "Parlor Arcade original" if e["systemID"] == "parlor" else SYS_NAMES.get(e["systemID"], e["systemID"].upper()) + (" · Parlor Arcade" if e["collection"] == "arcade" else "")
    return ('<div class="cart"><img src="{UP}assets/shots/%s" alt="%s screenshot" loading="lazy"><div><b class="%s">%s</b><small>%s · %s players · by %s.</small><small>%s</small><small style="opacity:.75;margin-top:6px">%s</small></div></div>'
            % (img, _h.escape(e["title"]), COLS[(i + 1) % 4], _h.escape(e["title"].upper()), _h.escape(sysn), _h.escape(e["players"]), _h.escape(e["author"]), _h.escape(e["blurb"]), _h.escape("License: " + e["license"])))
def shelf_html(arcade):
    es = [e for e in MANIFEST if (e["collection"] == "arcade") == arcade]
    return '<div class="shelf">' + "".join(cart(e, i) for i, e in enumerate(es)) + "</div>"

SHELF = shelf_html(False)
ARCADE = shelf_html(True)

SEATS = """<div class="lobby" aria-label="Four players joined">
<div class="seat" style="color:var(--p1)"><b>P1</b><div class="pad"></div><span>READY</span></div>
<div class="seat" style="color:var(--p2)"><b>P2</b><div class="pad"></div><span>READY</span></div>
<div class="seat" style="color:var(--p3)"><b>P3</b><div class="pad"></div><span>READY</span></div>
<div class="seat" style="color:var(--p4)"><b>P4</b><div class="pad"></div><span>JOIN IN!</span></div></div>"""

def img(name, alt, cls="", eager=False):
    return f'<img class="{cls}" src="{{UP}}assets/app/{name}.jpg" alt="{_h.escape(alt)}"{"" if eager else " loading=\"lazy\""}>'
def phone(name, alt, eager=False): return f'<div class="phone">{img(name, alt, eager=eager)}</div>'
def tablet(name, alt): return f'<div class="tablet">{img(name, alt)}</div>'
def laptop(name, alt): return f'<div class="laptop"><div class="lid">{img(name, alt)}</div><div class="base"></div></div>'
def tv(name, alt, shot=False, eager=False):
    if shot: return f'<div class="tvf"><div class="glass"><img class="px-art" src="{{UP}}assets/shots/{name}.png" alt="{_h.escape(alt)}"{"" if eager else " loading=\"lazy\""}></div><div class="stand"></div></div>'
    return f'<div class="tvf"><div class="glass">{img(name, alt, eager=eager)}</div><div class="stand"></div></div>'

def story(kicker, kc, title, text, art, flip=False, more=None):
    link = f'<p><a class="more" href="{{UP}}{more[0]}">{more[1]} &rarr;</a></p>' if more else ""
    return (f'<section><div class="wrap story{" flip" if flip else ""}"><div><p class="kicker {kc} px">{kicker}</p><h2 class="px">{title}</h2>'
            f'<p>{text}</p>{link}</div><div class="art free">{art}</div></div></section>')

def card(t, d, color): return f'<div class="card"><h3 class="{color}">{t}</h3><p>{d}</p></div>'
def q(a, b, id=None): return f'<details{f" id=\"{id}\"" if id else ""}><summary>{a}</summary><div>{b}</div></details>'

CLOSING = f"""<section class="closing"><div class="wrap"><p class="kicker c2 px">PLAYER 2 HAS ENTERED THE GAME</p>
<h2 class="px">Pass the controller.<br>Keep the <span class="c3">high score</span>.</h2>
<p class="sub" style="margin:0 auto 28px">{{NAME}} is free: no ads, no accounts, no tracking. Your games, your friends, your couch.</p>
<div class="cta" style="justify-content:center">{store_button("{UP}")}<a class="btn ghost" href="{{UP}}couch/">HOW COUCH PLAY WORKS</a></div></div></section>"""

# ---------------------------------------------------------------- home (the funnel)
SYSLINE = ("NES, SNES, Game Boy, Game Boy Color, Game Boy Advance, Nintendo 64, Nintendo DS, PlayStation, PSP, Master System, Game Gear, SG-1000, Mega Drive / Genesis, "
           "Atari 2600, 5200, 7800, Jaguar (experimental), the 8-bit Atari computers and Lynx, PC Engine and SuperGrafx, Neo Geo Pocket, WonderSwan, Virtual Boy, Pokemon Mini, CHIP-8 and Uzebox, "
           "plus Flash movies (.swf) on iPhone, iPad, Mac, Windows and Linux")
FAQ_TEASER = [
 ("Does it come with games?", "<p>No commercial games, BIOS or firmware, ever. You bring games you own. A starter pack of free, freely licensed homebrew and our own originals is one tap away, so there is something to play on first launch.</p>"),
 ("Is it really free?", "<p>Yes. No ads, no subscription, no accounts, no tracking. The code is open source, so you can read what it does.</p>"),
 ("What can it play?", "<p>" + str(N_SYSTEMS) + " systems: " + SYSLINE + ". The Android beta has " + str(N_ANDROID) + " of them (no Nintendo 64, Nintendo DS or PSP yet). <a href=\"{UP}systems/\">See the list, with the core behind each</a>.</p>"),
 ("Which devices?", f"<p>iPhone, iPad, Mac (Apple silicon) and Apple TV, live on the App Store, and the Mac also as a direct download. {DESK_FAQ} An Android beta shares the same engine: <a href=\"android/\">join the closed beta</a>.</p>"),
 ("Do my friends need the app?", "<p>No. Friends can join from a link in the app or just a browser, with no account. In a browser their phone shows a pad drawn like the system's own controller.</p>"),
 ("Is my library private?", "<p>Yes. Saves and games sync through your own iCloud, and the relay for play with friends forwards small game messages and logs nothing.</p>"),
]
home = f"""
<div class="wrap hero"><div>
<p class="eyebrow px">FREE · OPEN SOURCE · NO ADS</p>
<h1 class="px">Retro games.<br><em>Together.</em></h1>
<p class="lede">Parlor is a retro game player built for the couch. Plug in a controller (or eight), invite friends with a link, and play the classics you own on iPhone, iPad, Mac and Apple TV.</p>
<div class="cta">{store_button("{UP}")}<a class="btn ghost" href="#library">TAKE THE TOUR</a></div>
{store_status()}
<ul class="devices px" aria-label="Works on"><li>iPHONE</li><li>iPAD</li><li>MAC</li><li>APPLE TV</li></ul></div>
<div class="heroart">{tv("bumperbash-play", "Bumper Bash, one of the free Parlor Arcade games, running full screen", shot=True, eager=True)}
<div class="floatphone">{phone("iphone-library", "The Parlor library: every game on its own arcade cabinet, sorted by era", eager=True)}</div></div></div>

<section class="strip"><div class="wrap"><ul class="proof px"><li><b class="c3">{N_SYSTEMS}</b> systems</li><li><b class="c2">8</b> controllers at once</li><li><b class="c1">0</b> ads or trackers</li><li><b class="c4">1</b> link to invite a friend</li></ul></div></section>

<span id="library"></span>
{story("YOUR GAMES", "c1", "Your shelf. Every game on its own cabinet.", "Import from Files, iCloud Drive or a whole folder of zips. Covers and details fill in on their own, and every game gets a printed label that makes cartridges and discs look real.", phone("iphone-covers", "The library as a wall of arcade cabinets with cover art"), more=("features/", "Everything in your library"))}
{story("EVERYONE JOINS", "c2", "Pick up a controller. You are in.", "Up to eight controllers at once. Press a button on a new one and it takes the next seat, and each player's mapping is remembered per controller. No menus when a friend shows up.", SEATS.replace('<div class="lobby"', '<div class="lobby"', 1) + '<div style="margin-top:22px">' + phone("iphone-controllers", "The Controllers screen with eight player seats") + "</div>", flip=True, more=("couch/", "How couch play works"))}
{story("FRIENDS, ANYWHERE", "c3", "Send a link. Same room.", "Start a game and share a link or QR code. Friends join from their own device or just a browser. No accounts, no chat. Rollback netplay keeps it tight, and a remote seat can stream a player into your game.", phone("iphone-friends", "A hosted room with a QR code, room code and four player seats"), more=("couch/#friends", "Play with friends"))}
{story("PICK UP ANYWHERE", "c4", "Start on the sofa. Finish on the train.", "Your library, covers, saves, save states and settings follow you through your own iCloud. Save states have thumbnails, games auto-resume, and you can rewind or jump back 10, 30 or 60 seconds.", phone("iphone-settings", "Settings showing iCloud sync, game files and the systems list"), flip=True, more=("features/#sync", "Sync, saves and rewind"))}
<section><div class="wrap"><p class="kicker c2 px">ONE APP, FOUR SCREENS</p><h2 class="px">Built natively for each.</h2>
<p class="sub">Not a stretched phone app. Touch controls and a skin maker on iPhone and iPad, a proper window on Mac, and a couch-first library on Apple TV.</p>
<div class="lineup">{tablet("ipad-library", "Parlor on iPad")}{laptop("mac-library", "Parlor on Mac")}{tv("tv-library", "Parlor on Apple TV")}</div></div></section>
<section><div class="wrap"><p class="kicker c3 px">GAME NIGHT STARTER</p><h2 class="px">Something to play on day one.</h2>
<p class="sub">Parlor Arcade is our own free set of originals, plus freely licensed homebrew from the community. One tap adds them, with every credit and license shown. <a href="{{UP}}games/">Meet the games</a>.</p>
<div class="shelf" style="grid-template-columns:repeat(auto-fit,minmax(240px,1fr))"><div class="cart"><img src="{{UP}}assets/shots/bumperbash-title.png" alt="Bumper Bash title screen with four players ready" loading="lazy"></div><div class="cart"><img src="{{UP}}assets/shots/pizza-puck-play.png" alt="Pizza Puck gameplay" loading="lazy"></div><div class="cart"><img src="{{UP}}assets/shots/slice-showdown-play.png" alt="Slice Showdown gameplay" loading="lazy"></div></div></div></section>
<section><div class="wrap"><p class="kicker c4 px">FINE PRINT, BIG HEART</p><h2 class="px">Free. Open. Respectful.</h2>
<div class="grid">{card("NO COMMERCIAL GAMES", "You bring games you own or that are freely distributable. No ROMs, no BIOS, no piracy tooling, ever.", "c2")}{card("YOUR DATA STAYS YOURS", "No accounts, no analytics. Saves live on your devices and in your own iCloud. We never see them.", "c1")}{card("OPEN SOURCE", "AGPL-3.0-or-later. Read every line, build it yourself, send a fix.", "c3")}</div></div></section>
<section><div class="wrap" style="max-width:860px"><p class="kicker c1 px">QUICK ANSWERS</p><h2 class="px">Before you ask.</h2>
{"".join(q(a.upper(), b) for a, b in FAQ_TEASER)}<p style="margin-top:18px"><a class="more" href="{{UP}}faq/">Every question, answered &rarr;</a></p></div></section>
{CLOSING}"""
page("index.html", f"{STORE_NAME}: retro games, together", "Parlor is a free, open-source retro game player for iPhone, iPad, Mac and Apple TV, built for couch play with up to eight controllers and friends who join from a link.", home, "home", 0)

# ---------------------------------------------------------------- features
def cat(id, title, col, intro, items):
    return (f'<section id="{id}" style="padding:36px 0"><div class="wrap"><p class="kicker {col} px">{title}</p><p class="sub" style="margin-bottom:22px">{intro}</p><div class="grid">'
            + "".join(card(t, d, col) for t, d in items) + "</div></div></section>")
FEAT = [
 ("library", "YOUR LIBRARY", "c1", "Bring what you own. Parlor sorts it out.", [
   ("IMPORT ANYTHING", "Files, iCloud Drive, drag and drop, whole folders and zips. Disc games (cue/bin, m3u multi-disc sets, CHD, PSP images) become one game."),
   ("COVERS AND LABELS", "Cover art on request from the libretro community thumbnails. Cartridges, cards and discs on the shelves wear a printed label made from each game's cover. Edit any detail or choose your own art."),
   ("SHELVES, GRID, LIST, WALL", "Show your collection the way you like, with favorites, filters by system and era, and search. On the wall, handheld systems are drawn as handhelds, not arcade cabinets."),
   ("STARTER PACK", "A starter pack of freely licensed homebrew and the original Parlor Arcade games, so there is something to play on first launch."),
   ("FLASH MOVIES (.SWF)", "New on iPhone, iPad, Mac, Windows and Linux: import .swf movies you own and play them in an offline player with touch, controller, keyboard and mouse. A movie cannot reach the internet (on Apple devices you can allow it for one game). Not on Apple TV or Android yet."),
   ("OPT-IN CARTRIDGE SCANS", "If you want real cartridge and disc art, Parlor can look it up when you ask. Off unless you turn it on. See how it works in the docs.")]),
 ("play", "PLAYING", "c2", "Made for long sessions and short ones.", [
   ("SAVES THAT JUST WORK", "Auto-save when you leave and auto-resume when you return, plus save states with thumbnails. Android has three save slots too."),
   ("REWIND", "Hold to scrub back through your last moments, or jump back 10, 30 or 60 seconds. Android has hold-to-rewind and a 30 second jump."),
   ("CHEATS", "Cheat codes (Game Genie, GameShark, Action Replay) with a downloadable code database, per game. On iPhone, iPad, Mac, Apple TV, Windows, Linux and, from the next beta build, Android."),
   ("RETROACHIEVEMENTS", "Earn community achievements in supported games, with an optional sign-in. On Apple devices, Windows and Linux; not on Android yet."),
   ("CRT, LCD AND SHARP PIXELS", "Pick a look per game: scanlines, curvature, an LCD grid, sharp pixels or smooth scaling."),
   ("SCREENSHOTS AND RECORDING", "Capture a moment, record a clip or stream your game.")]),
 ("controls", "CONTROLS", "c3", "A pad in every hand.", [
   ("UP TO EIGHT CONTROLLERS", "A new controller takes the next seat. Each player's mapping is remembered per controller."),
   ("TOUCH CONTROLS", "On-screen controls with haptics, and a skin maker to design your own layout and look."),
   ("SIRI REMOTE", "On Apple TV the Siri Remote works as a basic controller, so a first round needs nothing else."),
   ("KEYBOARD", "Map keys on Mac and iPad.")]),
 ("together", "TOGETHER", "c4", "Playing together is the point.", [
   ("COUCH CO-OP", "Everyone on the same screen, on the same couch."),
   ("PLAY WITH A LINK", "Share a link or QR code. Friends join from their own device or just a browser. No accounts, no chat. On Android, hosting and joining happen inside the app from the next beta build."),
   ("ROLLBACK NETPLAY", "Where the core allows it, games run in sync on each device and hide lag by rewinding a few frames."),
   ("REMOTE SEATS", "Stream a friend's player into your game when a core cannot do rollback. In a browser the friend gets a pad drawn like the system's own controller (a NES pad, an N64 with its stick and C buttons, a PlayStation pad), in portrait or landscape, with haptics they can switch off. Hosted from Apple devices, Windows and Linux."),
   ("ONLINE FOR DS AND PSP", "Community online servers for Nintendo DS and PSP multiplayer.")]),
 ("sync", "EVERYWHERE", "c1", "One app, every screen.", [
   ("iPHONE, iPAD, MAC, APPLE TV", "Built natively for each, with a couch-first library on Apple TV, where the Top Shelf shows your recent games and favorites on the Home Screen. Each Apple TV profile gets its own library."),
   ("ICLOUD SYNC (OPTIONAL)", "Library, covers, saves, save states, settings and game files follow you between devices through your own iCloud."),
   ("WORKS OFFLINE", "On a plane, in the car, in a cabin. Everything works once your games are on the device."),
   ("WINDOWS AND LINUX", "The same app, not a cut-down one: the era shelves, the wall, settings, cheats, RetroAchievements, play with friends and remote seats. " + DESK_FEAT),
   ("MAC, DIRECT DOWNLOAD", "A notarized build for Apple silicon from GitHub Releases, if you would rather not use the App Store. It does not sync through iCloud."),
   ("ANDROID BETA", "A closed beta on Google Play shares the same engine and looks like the iPhone app: library, Classic touch skins, controllers, play with friends, cheats, save slots and rewind. Not yet: Nintendo 64, Nintendo DS, PSP, Flash, RetroAchievements and the skin maker. <a href=\"{UP}android/\">Join it</a>."),
   ("AIRPLAY", "Send the game to the TV from iPhone, iPad or Mac while your device stays free.")]),
]
NEWS = ("new", "NEW IN 1.1", "c3", "What changed since 1.0.", [
   ("FLASH MOVIES", "Play .swf movies you own on iPhone, iPad, Mac, Windows and Linux, offline and sealed."),
   ("MORE SYSTEMS", f"{N_SYSTEMS} systems in all, from SG-1000 and Atari 5200 to WonderSwan, Virtual Boy and CHIP-8."),
   ("HANDHELDS LOOK LIKE HANDHELDS", "On the library wall, Game Boy, DS, Lynx and the other handhelds are drawn as handhelds."),
   ("APPLE TV TOP SHELF", "Your recent games and favorites on the Home Screen. Select one to start playing."),
   ("BETTER BROWSER PADS", "A friend's phone shows a pad drawn like the system's own controller, and the picture no longer freezes on still screens."),
   ("ANDROID CATCHES UP", "Play with friends in the app, cheats, save slots and rewind arrive in the next Android beta build."),
   ("WINDOWS, LINUX AND MAC DOWNLOADS", "The same app on Windows and Linux, and a notarized Mac build that does not need the App Store.")])
fb = "".join(cat(*c) for c in [NEWS] + FEAT)
features = f"""<div class="wrap" style="padding-top:56px"><p class="eyebrow px">FEATURES</p><h1 class="px" style="font-size:clamp(22px,3.6vw,40px)">The whole <em>arcade</em>.</h1>
<p class="lede">Everything {{NAME}} does, in one place. The <a href="{{UP}}">overview</a> has the short version.</p>
<ul class="chips px">{"".join(f'<li><a href="#{i}">{t.split(" ")[-1] if t=="YOUR LIBRARY" else t}</a></li>' for i, t, _, _, _ in [NEWS] + FEAT)}</ul></div>{fb}{CLOSING}"""
page("features/index.html", f"Features · {NAME}", f"Everything {NAME} does: library, playing, controls, play with friends and sync.", features, "features", 1)

# ---------------------------------------------------------------- systems
SYS_BY_ID = {x["id"]: x for x in SYS}
SYS_LABEL = {"nes": "NES / Famicom", "snes": "Super Nintendo", "n64": "Nintendo 64", "gb": "Game Boy", "gbc": "Game Boy Color", "gba": "Game Boy Advance", "nds": "Nintendo DS",
             "vb": "Virtual Boy", "pokemini": "Pokemon Mini", "psx": "PlayStation", "psp": "PSP", "genesis": "Mega Drive / Genesis", "sms": "Master System", "gg": "Game Gear",
             "sg1000": "SG-1000", "atari2600": "Atari 2600", "atari5200": "Atari 5200", "atari7800": "Atari 7800", "atari800": "Atari 8-bit computers", "lynx": "Atari Lynx",
             "jaguar": "Atari Jaguar (experimental)", "pce": "PC Engine / TurboGrafx-16", "supergrafx": "PC Engine SuperGrafx", "ngpc": "Neo Geo Pocket and Color",
             "wswan": "WonderSwan and Color", "chip8": "CHIP-8", "uzebox": "Uzebox", "flash": "Flash movies (.swf)"}
SYS_GROUPS = [
 ("NINTENDO", "c1", ["nes", "snes", "n64", "gb", "gbc", "gba", "nds", "vb", "pokemini"]),
 ("SONY", "c2", ["psx", "psp"]),
 ("SEGA", "c3", ["genesis", "sms", "gg", "sg1000"]),
 ("ATARI", "c4", ["atari2600", "atari5200", "atari7800", "atari800", "lynx", "jaguar"]),
 ("NEC, SNK AND BANDAI", "c1", ["pce", "supergrafx", "ngpc", "wswan"]),
 ("OPEN-SOURCE AND HOBBY", "c2", ["chip8", "uzebox", "flash"]),
]
assert sorted(i for _, _, ids in SYS_GROUPS for i in ids) == sorted(SYS_BY_ID), "systems page is missing a system from data/systems.json"
def where(i):
    core = SYS_BY_ID[i]["defaultCore"]
    if i == "flash": return "iPhone, iPad, Mac · Windows, Linux"
    out = ["Apple"]
    if core in DESKTOP_CORES: out.append("Windows, Linux")
    if core in ANDROID_CORES: out.append("Android beta")
    return " · ".join(out)
def sys_card(i, c):
    core = CORE[SYS_BY_ID[i]["defaultCore"]]["name"]
    return f'<div class="card"><h3 class="{c}">{SYS_LABEL[i].upper()}</h3><p>Core: {core}<br><small>{where(i)}</small></p></div>'
sb = "".join(f'<section style="padding:30px 0"><div class="wrap"><p class="kicker {c} px">{f}</p><div class="grid">' + "".join(sys_card(i, c) for i in ids) + '</div></div></section>' for f, c, ids in SYS_GROUPS)
systems = f"""<div class="wrap" style="padding-top:56px"><p class="eyebrow px">SYSTEMS</p><h1 class="px" style="font-size:clamp(22px,3.6vw,40px)">What <em>Parlor</em> plays.</h1>
<p class="lede">{N_SYSTEMS} systems on Apple devices ({N_ANDROID} in the Android beta). Cores are separate open-source emulators, each with its own license, and they ship inside the app (no downloaded code). Only GPLv3-compatible cores are allowed, so a system can wait for a clean option. Console names belong to their owners; {{NAME}} is not affiliated with any of them.</p></div>{sb}
<section style="padding:30px 0"><div class="wrap"><p class="kicker c2 px">HONEST NOTES</p><div class="grid">
{card("MEGA DRIVE", "Cartridge games. Sega CD and 32X are not supported, and save states are manual slots only.", "c3")}
{card("PLAYSTATION AND PSP", "Disc images as chd, cue/bin or iso. Big discs take a while to download to a new device, so keep them on the devices you play on.", "c2")}
{card("ANDROID IS CATCHING UP", "The Android beta has no Nintendo 64, Nintendo DS or PSP yet (their graphics paths are not built for Android) and no Flash.", "c3")}
{card("FLASH, NOT EVERYWHERE YET", "Flash movies play on iPhone, iPad, Mac, Windows and Linux with the open-source Ruffle player, offline. Apple TV has no web view, and Android does not have it yet.", "c2")}
{card("JAGUAR IS EXPERIMENTAL", "Heavy for a software emulator. It runs comfortably on an Apple silicon Mac, but phones and Apple TV may run below full speed.", "c4")}
{card("NO SPEED TRICKS", "Apple does not allow JIT in App Store apps. The heaviest systems may run below full speed on older devices, and Parlor says so.", "c4")}
{card("NO BIOS INCLUDED", "Systems that need firmware ask you to add your own. Parlor never ships it.", "c1")}</div></div></section>{CLOSING}"""
page("systems/index.html", f"Systems · {NAME}", f"The consoles and handhelds {NAME} plays, and the open-source core behind each.", systems, "systems", 1)

# ---------------------------------------------------------------- couch play
couch = f"""<div class="wrap" style="padding-top:56px"><p class="eyebrow px">COUCH PLAY</p><h1 class="px" style="font-size:clamp(22px,3.6vw,40px)">One screen. <em>Four players.</em></h1>
<p class="lede">The best games are the ones where somebody is yelling across the room. {{NAME}} is made for that.</p></div>
<section><div class="wrap story"><div><p class="kicker c2 px">PLAYER SELECT</p><h2 class="px">Everybody just joins.</h2><p>Connect up to eight controllers at once. Press a button on a new one and it takes the next seat, with each player's controls remembered per controller. No menus when a friend shows up.</p></div><div class="art free">{SEATS}</div></div></section>
<section><div class="wrap"><p class="kicker c3 px">FIVE WAYS TO PLAY</p><h2 class="px">Wherever the party is.</h2><div class="grid">
{card("THE BIG SCREEN", "Apple TV runs everything on its own, with your library synced through iCloud. Your recent games and favorites sit on the Top Shelf. No phone needed.", "c1")}
{card("THROW IT TO THE TV", "AirPlay from iPhone, iPad or Mac. The TV shows only the game, and your device stays free.", "c2")}
{card("PASS THE PHONE", "On-screen controls for quick two-player rounds anywhere. Bring a controller for more.", "c3")}
{card("ACROSS TOWN OR OCEANS", "Send a link. Games run in sync on each device and hide lag by rewinding a few frames, the way fighting-game fans like it.", "c4")}
{card("WATCH THE FINAL", "Friends can join as a viewer from a link without taking a seat.", "c1")}</div></div></section>
<section id="friends"><div class="wrap story flip"><div><p class="kicker c3 px">THE BOOTH</p><h2 class="px">Send a link. Same room.</h2><p>Start a game and you are hosting. Share the invite or show the QR code, and friends take the open seats from their own device or just a browser. There are no accounts and no chat. The relay forwards small game messages and logs nothing.</p><p>Nintendo DS and PSP games can also use community online servers for their own multiplayer.</p><p>On Android you can host and join from inside the app, with a code, an invite link or a QR scan. Rollback only runs between devices that are known to produce identical results, so a match between different kinds of device is limited to the games Parlor has checked (Bumper Bash is verified across Apple devices and the browser); other games play between devices of the same kind, or through a remote seat.</p></div><div class="art free">{phone("iphone-friends", "A hosted room with a QR code, room code and four player seats")}</div></div></section>{CLOSING}"""
page("couch/index.html", f"Couch play · {NAME}", "Up to eight controllers, Apple TV, AirPlay, and friends who join from a link.", couch, "couch", 1)

# ---------------------------------------------------------------- games
games = f"""<div class="wrap" style="padding-top:56px"><p class="eyebrow px">GAMES</p><h1 class="px" style="font-size:clamp(22px,3.6vw,40px)">Free games, <em>no strings</em>.</h1>
<p class="lede">{{NAME}} includes no commercial games. The optional in-app starter pack adds the originals and freely licensed homebrew below, so you can show it off without owning a thing. Every license was read and every credit is shown in the app.</p></div>
<section><div class="wrap"><p class="kicker c1 px">PARLOR ARCADE</p><h2 class="px">Our originals.</h2><p class="sub">Original work by the Parlor project (AGPL-3.0-or-later). The art is drawn and the audio synthesised in code. Each one also runs on a real console core.</p>{ARCADE}</div></section>
<section><div class="wrap"><p class="kicker c2 px">COMMUNITY HOMEBREW</p><h2 class="px">Made by people who love these systems.</h2><p class="sub">Freely licensed games from the homebrew scene. Games appear under their real console.</p>{SHELF}</div></section>{CLOSING}"""
page("games/index.html", f"Free games · {NAME}", f"The free games that come with {NAME}'s optional starter pack, with credits and licenses.", games, "games", 1)


# ---------------------------------------------------------------- download
D1 = card("APPLE", "iPhone, iPad, Mac and Apple TV: free on the <a href='" + STORE_URL + "'>App Store</a>.", "c1")
D2 = card("WINDOWS", ("Direct download from <a href='" + DESKTOP_TAG_URL + "'>GitHub Releases</a>: a portable zip for x64 and Arm64, plus installer packages, with checksums. Windows builds are not signed yet, so Windows may show a SmartScreen warning the first time you run one."
     if DESKTOP_LIVE else "Coming soon. Parlor for Windows will be a free direct download from <a href='" + WIN_URL + "'>GitHub Releases</a>, with checksums. For now it is on the App Store for Apple devices and in closed beta on Android."), "c2")
D3 = card("LINUX", ("A tarball on the same <a href='" + DESKTOP_TAG_URL + "'>GitHub Releases</a> page, with checksums. Remote seats need Cisco's OpenH264 library; the app tells you what to download if it is missing, and controller seats work without it."
     if DESKTOP_LIVE else "Coming soon. Parlor for Linux will be a tarball on the same <a href='" + WIN_URL + "'>GitHub Releases</a> page, with checksums."), "c3")
D5 = card("MAC · DIRECT", ("Prefer no App Store? <a href='" + MAC_TAG_URL + "'>Download the DMG</a> from GitHub Releases: a notarized build for Apple silicon, with a checksum. The direct build does not sync through iCloud."
     if MAC_DMG_LIVE else "Prefer no App Store? A notarized DMG for Apple silicon, with a checksum, is coming to <a href='" + WIN_URL + "'>GitHub Releases</a>. Until it is published, the App Store build above is the way to get Parlor on a Mac. The direct build will not sync through iCloud."), "c1")
D4 = card("ANDROID", "Closed beta on Google Play, Android 8 or newer, arm64 phones and tablets: <a href='{UP}android/'>join the beta</a>.", "c4")
WIN_HELP = ("<p class=\"sub\" style=\"margin-top:16px\"><b>Running an unsigned Windows build.</b> Windows may show \"Windows protected your PC\" with an unknown publisher. "
    "Check the file against the SHA-256 checksum on the release page, then choose <i>More info</i> and <i>Run anyway</i>. The portable zip is the simplest way to start; "
    "the installer package needs a signature, so it will not install until Parlor is signed.</p>")
VOTE_BLOCK = (WIN_HELP if DESKTOP_LIVE else "") + (
    ("<h2 class=\"px\" style=\"margin-top:28px;font-size:clamp(16px,2.4vw,24px)\">Want signed Windows builds? Cast your vote</h2>"
     "<p class=\"sub\">A proper certificate removes the unknown-publisher warning. It costs about $10 a month, and Parlor is free, optional and made by one person who also makes 24+ other apps, so it only happens if enough people want it. "
     f"If the issue reaches {SIGNING_VOTE_N} thumbs-up, signing gets switched on, and signed builds stay open source. "
     f"<a href=\"{SIGNING_VOTE_URL}\">Vote with a thumbs-up on GitHub</a>. Parlor collects nothing for this: the vote is a reaction on a public issue, one per GitHub account.</p>")
    if SIGNING_VOTE_URL else "")
download = f"""<div class="wrap" style="padding-top:56px"><p class="eyebrow px">DOWNLOAD</p><h1 class="px" style="font-size:clamp(22px,3.6vw,40px)">Get <em>Parlor</em> for your device.</h1>
<p class="lede">Parlor is free and open source. There are no ads, no tracking and no accounts. Pick your platform below. Every download on GitHub Releases comes with a SHA-256 checksum file so you can verify it.</p></div>
<section><div class="wrap"><p class="kicker c2 px">PICK YOUR PLATFORM</p><div class="grid">{D1}{D5}{D2}{D3}{D4}</div>
<h2 class="px" style="margin-top:40px;font-size:clamp(16px,2.4vw,24px)">Code signing</h2>
<p class="sub">Free code signing for the Windows builds is provided by <a href="https://signpath.io">SignPath.io</a>, with a certificate from the <a href="https://signpath.org">SignPath Foundation</a>. Windows packages are signed only in an automated build from the public source code, and a signature means the file was built from that code. Parlor does not collect or send any personal data in order to be installed or signed. If a download is not signed, treat it as unofficial.</p>
{VOTE_BLOCK}
<p class="sub" style="margin-top:16px">Parlor includes no commercial games. You bring your own game files, or add the optional starter pack of free, freely licensed games. Source code and issues are on <a href="{REPO}">GitHub</a>.</p></div></section>
{CLOSING}"""
page("download/index.html", f"Download · {NAME}", "Download Parlor for iPhone, iPad, Mac, Apple TV, Windows, Linux and Android. Free and open source; Windows builds are code signed through the SignPath Foundation.", download, "download", 1)

# ---------------------------------------------------------------- android beta
GROUP_URL = "https://groups.google.com/g/appsbyblaine-testers"
OPTIN_URL = "https://play.google.com/apps/testing/com.blainemiller.parlor"
C1 = card("1. JOIN THE TESTERS GROUP", "Join with the Google account that is signed in on your Android phone. Anyone can join. <a href='" + GROUP_URL + "'>Open the group</a>.", "c1")
C2 = card("2. BECOME A TESTER", "Open the opt-in link on your phone and tap Become a tester. <a href='" + OPTIN_URL + "'>Neon Parlor opt-in</a>.", "c2")
C3 = card("3. INSTALL AND KEEP IT", "Install from Google Play, keep it installed and stay opted in for 14 days. You can leave whenever you like.", "c3")
android = f"""<div class="wrap" style="padding-top:56px"><p class="eyebrow px">ANDROID BETA</p><h1 class="px" style="font-size:clamp(22px,3.6vw,40px)">Help us bring <em>Parlor</em> to Android.</h1>
<p class="lede">Neon Parlor for Android is in a closed beta on Google Play, and you can be in it. Google asks every new app for at least 12 testers who stay opted in for 14 days before it can go public, so joining really does help. You get the app early, it is free, and there are no ads.</p></div>
<section><div class="wrap"><p class="kicker c2 px">THREE STEPS</p><div class="grid">{C1}{C2}{C3}</div>
<p class="sub" style="margin-top:28px">Bring friends: the more people who join, the sooner Parlor reaches everyone. If something breaks, tell us on <a href="{REPO}/issues">GitHub</a>. Parlor needs an Android phone or tablet running Android 8 or newer.</p></div></section>
<section><div class="wrap"><p class="kicker c3 px">WHAT THE BETA DOES</p><div class="grid">
{card("LOOKS LIKE THE IPHONE APP", "The same library: era shelves, cartridge and card art, system chips, Continue playing, and the same console-shaped touch pads. Controllers with rumble work too, and so do foldables.", "c1")}
{card("PLAY WITH FRIENDS", "From the next beta build you can host and join inside the app, with a code, a link or a QR scan. Friends without the app can still use a browser.", "c2")}
{card("CHEATS, SAVE SLOTS, REWIND", "In the next beta build: cheat codes (with an optional community database), three save slots per game, and hold-to-rewind.", "c3")}
{card("HONEST GAPS", f"{N_ANDROID} systems so far: no Nintendo 64, Nintendo DS, PSP or Flash movies yet, no RetroAchievements, and no skin maker. The Play listing is still a closed beta.", "c4")}</div></div></section>
{CLOSING}"""
page("android/index.html", f"Android beta · {NAME}", "Join the Neon Parlor Android closed beta on Google Play: free, no ads, and you help it reach everyone.", android, "android", 1)

# ---------------------------------------------------------------- faq
Q = [
 ("DOES IT COME WITH GAMES?", "<p>No. {NAME} includes no commercial games, BIOS or firmware, and it never will. You add games you own, or tap once to add the optional starter pack: free, freely licensed homebrew plus our own Parlor Arcade games, each with its credit and license shown.</p>", None),
 ("IS IT REALLY FREE?", "<p>Yes. No ads, no subscription, no tracking, no accounts. The code is open source under AGPL-3.0-or-later, so you can read what it does.</p>", None),
 ("IS IT ON THE APP STORE?", ("<p>Yes: " + f"<a href=\"{STORE_URL}\">{STORE_NAME} on the App Store</a>. The app is called {STORE_NAME} there and {NAME} on your home screen.</p>") if STORE_URL else f"<p>{STORE_NAME} 1.0 is in App Store review for iPhone, iPad, Mac and Apple TV. It is called {STORE_NAME} on the App Store and {NAME} on your home screen. This page will link to it the day it is live. The source is on <a href=\"{REPO}\">GitHub</a> in the meantime.</p>", "app-store"),
 ("WHAT SYSTEMS DOES IT PLAY?", "<p>" + str(N_SYSTEMS) + " systems: " + SYSLINE + ". See <a href=\"{UP}systems/\">Systems</a> for the core behind each and where it runs. Console names belong to their owners. Parlor is not affiliated with any of them.</p>", None),
 ("DOES IT PLAY FLASH GAMES?", "<p>Flash movies (.swf) you already own, on iPhone, iPad, Mac, Windows and Linux. Parlor bundles the open-source Ruffle player and runs it offline: a movie cannot reach the internet (on Apple devices you can allow it for one game), and Parlor includes no Flash games. On Windows and Linux the movie plays in its own window; press Esc or Menu to come back. It is not on Apple TV (there is no web view there) or Android yet.</p>", "flash"),
 ("WHICH DEVICES?", "<p>iPhone, iPad, Mac (Apple silicon) and Apple TV from the App Store, and the Mac also as a direct download. Windows and Linux as a <a href=\"" + WIN_URL + "\">direct download</a> from GitHub Releases. An Android beta shares the same engine and is open to testers: <a href=\"{UP}android/\">join the Android beta</a>. Quest is planned.</p>", None),
 ("CAN ANDROID, WINDOWS AND APPLE PLAYERS PLAY TOGETHER?", "<p>Sometimes. Rollback netplay needs both sides to produce identical results, so Parlor turns it on only for games it has checked (its own Bumper Bash is verified across Apple devices and the browser, and other cores play between devices of the same kind). Everything else can still be shared with a remote seat, where one device runs the game and a friend's phone or browser is the controller. The allow-list and its evidence are in <code>docs/NETPLAY.md</code> in the source.</p>", None),
 ("DO MY FRIENDS NEED THE APP?", "<p>No. Share a link or QR code and they can join from their own device or just a browser, with no account.</p>", None),
 ("HOW DOES PLAYING WITH FRIENDS WORK, AND WHAT DOES IT COST?", "<p>Nothing. Start a game and share the invite. Where the core allows it, games run in sync on each device and hide lag by rewinding a few frames (rollback netplay). Otherwise one device runs the game and streams a remote seat. The relay only forwards small game messages, keeps no logs and needs no accounts.</p>", None),
 ("CAN I USE MY OWN TOUCH SKINS?", "<p>Parlor has a skin maker to design your own layout and look, and the bundled skins are ones we made ourselves.</p>", None),
 ("WILL IT SLOW DOWN MY IPHONE?", "<p>Apple does not allow JIT in App Store apps. 8-bit, 16-bit and handheld systems run with lots of room to spare. The heaviest systems, such as Nintendo 64 and PSP, may run below full speed on some devices.</p>", None),
 ("WHERE DO COVERS COME FROM?", "<p>When you ask, covers are fetched from the libretro community thumbnails and cached on your device, and you can edit any detail or set your own art. Nothing is bundled. Optional cartridge and disc scans are off unless you enable them.</p>", None),
 ("WHAT DOES ICLOUD SYNC DO?", "<p>It is optional. Library, covers, saves, save states, settings and game files follow you between your own devices through your iCloud. Everything also works fully offline once your games are on the device.</p>", None),
 ("WHY IS A BIG GAME NOT ON MY APPLE TV YET?", "<p>Large discs (PlayStation, PSP) can be close to a gigabyte, so the first download can take a while. Turn on cellular data for game files in Settings if you want them over a mobile connection.</p>", None),
 ("HOW DO I REPORT A PROBLEM OR A COPYRIGHT CONCERN?", f"<p>Open an issue on <a href=\"{REPO}/issues\">GitHub</a>. We respond to rights-holder reports promptly and keep a record.</p>", None),
]
faq = f"""<div class="wrap" style="padding-top:56px;max-width:860px"><p class="eyebrow px">FAQ</p><h1 class="px" style="font-size:clamp(22px,3.6vw,40px)">Got <em>questions</em>?</h1><p class="lede">Straight answers.</p>
{"".join(q(a, b, i) for a, b, i in Q)}</div>{CLOSING}"""
page("faq/index.html", f"FAQ · {NAME}", "Answers about games, systems, devices, playing with friends and licensing.", faq, "faq", 1)
print("site built")
