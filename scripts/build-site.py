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
WIN_URL = REPO + "/releases"   # Windows: direct download (the Microsoft Store bans game-system emulators, so it is not a channel); docs/WINDOWS-DISTRIBUTION.md

NAV = [("", "Overview", "home"), ("features/", "Features", "features"), ("systems/", "Systems", "systems"),
       ("couch/", "Couch play", "couch"), ("games/", "Games", "games"), ("download/", "Download", "download"), ("faq/", "FAQ", "faq")]

def store_button(up, big=True):
    if STORE_URL:
        return (f'<a class="btn" href="{STORE_URL}">GET {STORE_NAME.upper()} · FREE</a>'
                f'<a class="btn ghost" href="{WIN_URL}">DOWNLOAD FOR WINDOWS</a>')
    return f'<a class="btn" href="{up}features/">SEE WHAT IT DOES</a>'

def store_status():
    if STORE_URL:
        return '<p class="status"><b class="blink">●</b>Free on the App Store for iPhone, iPad, Mac and Apple TV, and as a direct download for Windows. On Android? <a href="android/">Join the closed beta on Google Play</a>.</p>'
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
SYS_NAMES = {"nes": "NES", "snes": "SNES", "gb": "Game Boy", "gbc": "Game Boy Color", "gba": "Game Boy Advance", "atari2600": "Atari 2600", "atari7800": "Atari 7800", "lynx": "Atari Lynx", "pce": "PC Engine", "genesis": "Mega Drive / Genesis", "sms": "Master System", "gg": "Game Gear", "sg1000": "SG-1000", "atari5200": "Atari 5200", "atari800": "Atari 8-bit", "chip8": "CHIP-8", "uzebox": "Uzebox", "supergrafx": "PC Engine SuperGrafx", "ngpc": "Neo Geo Pocket", "wswan": "WonderSwan", "vb": "Virtual Boy", "pokemini": "Pokemon Mini", "jaguar": "Atari Jaguar", "parlor": "Parlor Arcade", "n64": "Nintendo 64", "nds": "Nintendo DS", "psx": "PlayStation", "ps1": "PlayStation", "psp": "PSP", "md": "Mega Drive / Genesis"}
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
FAQ_TEASER = [
 ("Does it come with games?", "<p>No commercial games, BIOS or firmware, ever. You bring games you own. A starter pack of free, freely licensed homebrew and our own originals is one tap away, so there is something to play on first launch.</p>"),
 ("Is it really free?", "<p>Yes. No ads, no subscription, no accounts, no tracking. The code is open source, so you can read what it does.</p>"),
 ("What can it play?", "<p>NES, SNES, Game Boy, Game Boy Color, Game Boy Advance, Nintendo 64, Nintendo DS, PlayStation, PSP, Master System, Game Gear, SG-1000, Mega Drive / Genesis, Atari 2600, 5200, 7800, Jaguar, the 8-bit Atari computers and Lynx, PC Engine and SuperGrafx, Neo Geo Pocket, WonderSwan, Virtual Boy, Pokemon Mini, CHIP-8 and Uzebox. <a href=\"{UP}systems/\">See the list</a>.</p>"),
 ("Which devices?", f"<p>iPhone, iPad, Mac (Apple silicon) and Apple TV, live on the App Store. An Android beta shares the same engine: <a href=\"android/\">join the closed beta</a>. Windows as a <a href=\"{WIN_URL}\">direct download</a> from GitHub Releases.</p>"),
 ("Do my friends need the app?", "<p>No. Friends can join from a link in the app or just a browser, with no account.</p>"),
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

<section class="strip"><div class="wrap"><ul class="proof px"><li><b class="c3">15+</b> systems</li><li><b class="c2">8</b> controllers at once</li><li><b class="c1">0</b> ads or trackers</li><li><b class="c4">1</b> link to invite a friend</li></ul></div></section>

<span id="library"></span>
{story("YOUR GAMES", "c1", "Your shelf. Real-looking cartridges and discs.", "Import from Files, iCloud Drive or a whole folder of zips. Covers and details fill in on their own, and every game gets a printed label that makes cartridges and discs look real.", phone("iphone-covers", "The library as shelves of cartridges with printed cover labels, grouped by system"), more=("features/", "Everything in your library"))}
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
   ("SHELVES, GRID, LIST, WALL", "Show your collection the way you like, with favorites, filters by system and era, and search."),
   ("STARTER PACK", "A starter pack of freely licensed homebrew and the original Parlor Arcade games, so there is something to play on first launch."),
   ("OPT-IN CARTRIDGE SCANS", "If you want real cartridge and disc art, Parlor can look it up when you ask. Off unless you turn it on. See how it works in the docs.")]),
 ("play", "PLAYING", "c2", "Made for long sessions and short ones.", [
   ("SAVES THAT JUST WORK", "Auto-save when you leave and auto-resume when you return, plus save states with thumbnails."),
   ("REWIND", "Hold to scrub back through your last moments, or jump back 10, 30 or 60 seconds."),
   ("CHEATS", "Cheat codes with a downloadable code database, per game."),
   ("RETROACHIEVEMENTS", "Earn community achievements in supported games, with an optional sign-in."),
   ("CRT, LCD AND SHARP PIXELS", "Pick a look per game: scanlines, curvature, an LCD grid, sharp pixels or smooth scaling."),
   ("SCREENSHOTS AND RECORDING", "Capture a moment, record a clip or stream your game.")]),
 ("controls", "CONTROLS", "c3", "A pad in every hand.", [
   ("UP TO EIGHT CONTROLLERS", "A new controller takes the next seat. Each player's mapping is remembered per controller."),
   ("TOUCH CONTROLS", "On-screen controls with haptics, and a skin maker to design your own layout and look."),
   ("SIRI REMOTE", "On Apple TV the Siri Remote works as a basic controller, so a first round needs nothing else."),
   ("KEYBOARD", "Map keys on Mac and iPad.")]),
 ("together", "TOGETHER", "c4", "Playing together is the point.", [
   ("COUCH CO-OP", "Everyone on the same screen, on the same couch."),
   ("PLAY WITH A LINK", "Share a link or QR code. Friends join from their own device or just a browser. No accounts, no chat."),
   ("ROLLBACK NETPLAY", "Where the core allows it, games run in sync on each device and hide lag by rewinding a few frames."),
   ("REMOTE SEATS", "Stream a friend's player into your game when a core cannot do rollback."),
   ("ONLINE FOR DS AND PSP", "Community online servers for Nintendo DS and PSP multiplayer.")]),
 ("sync", "EVERYWHERE", "c1", "One library, four screens.", [
   ("iPHONE, iPAD, MAC, APPLE TV", "Built natively for each, with a couch-first library on Apple TV. Each Apple TV profile gets its own library."),
   ("ICLOUD SYNC (OPTIONAL)", "Library, covers, saves, save states, settings and game files follow you between devices through your own iCloud."),
   ("WORKS OFFLINE", "On a plane, in the car, in a cabin. Everything works once your games are on the device."),
   ("ANDROID BETA", "An Android beta shares the same engine. <a href=\"{UP}android/\">Join it</a> and help it reach Google Play."),
   ("AIRPLAY", "Send the game to the TV from iPhone, iPad or Mac while your device stays free.")]),
]
fb = "".join(cat(*c) for c in FEAT)
features = f"""<div class="wrap" style="padding-top:56px"><p class="eyebrow px">FEATURES</p><h1 class="px" style="font-size:clamp(22px,3.6vw,40px)">The whole <em>arcade</em>.</h1>
<p class="lede">Everything {{NAME}} does, in one place. The <a href="{{UP}}">overview</a> has the short version.</p>
<ul class="chips px">{"".join(f'<li><a href="#{i}">{t.split(" ")[-1] if t=="YOUR LIBRARY" else t}</a></li>' for i, t, _, _, _ in FEAT)}</ul></div>{fb}{CLOSING}"""
page("features/index.html", f"Features · {NAME}", f"Everything {NAME} does: library, playing, controls, play with friends and sync.", features, "features", 1)

# ---------------------------------------------------------------- systems
SYSTEMS = [
 ("NINTENDO", "c1", [("NES / Famicom", "FCEUmm"), ("Super Nintendo", "bsnes"), ("Game Boy and Game Boy Color", "mGBA"), ("Game Boy Advance", "mGBA"), ("Nintendo 64", "Mupen64Plus-Next"), ("Nintendo DS", "melonDS DS"), ("Virtual Boy", "Beetle VB"), ("Pokemon Mini", "PokeMini")]),
 ("SONY", "c2", [("PlayStation", "PCSX-ReARMed"), ("PSP", "PPSSPP")]),
 ("SEGA", "c3", [("Master System", "Gearsystem"), ("Game Gear", "Gearsystem"), ("SG-1000", "Gearsystem"), ("Mega Drive / Genesis", "ClownMDEmu")]),
 ("ATARI", "c4", [("Atari 2600", "Stella"), ("Atari 5200", "Atari800"), ("Atari 7800", "ProSystem"), ("Atari Jaguar (experimental)", "Virtual Jaguar"), ("Atari 8-bit computers", "Atari800"), ("Atari Lynx", "Handy")]),
 ("NEC", "c1", [("PC Engine / TurboGrafx-16", "PCE-Fast"), ("PC Engine SuperGrafx", "Beetle SuperGrafx")]),
 ("SNK AND BANDAI", "c3", [("Neo Geo Pocket and Color", "Beetle NeoPop"), ("WonderSwan and Color", "Beetle WonderSwan")]),
 ("OPEN-SOURCE AND HOBBY", "c2", [("CHIP-8", "jaxe"), ("Uzebox", "Uzem")]),
]
sb = "".join(f'<section style="padding:30px 0"><div class="wrap"><p class="kicker {c} px">{f}</p><div class="grid">' + "".join(f'<div class="card"><h3 class="{c}">{n.upper()}</h3><p>Core: {core}</p></div>' for n, core in items) + '</div></div></section>' for f, c, items in SYSTEMS)
systems = f"""<div class="wrap" style="padding-top:56px"><p class="eyebrow px">SYSTEMS</p><h1 class="px" style="font-size:clamp(22px,3.6vw,40px)">What <em>Parlor</em> plays.</h1>
<p class="lede">Cores are separate open-source emulators, each with its own license, and they ship inside the app (no downloaded code). Only GPLv3-compatible cores are allowed, so a system can wait for a clean option. Console names belong to their owners; {{NAME}} is not affiliated with any of them.</p></div>{sb}
<section style="padding:30px 0"><div class="wrap"><p class="kicker c2 px">HONEST NOTES</p><div class="grid">
{card("MEGA DRIVE", "Cartridge games. Sega CD and 32X are not supported, and save states are manual slots only.", "c3")}
{card("PLAYSTATION AND PSP", "Disc images as chd, cue/bin or iso. Big discs take a while to download to a new device, so keep them on the devices you play on.", "c2")}
{card("NO SPEED TRICKS", "Apple does not allow JIT in App Store apps. The heaviest systems may run below full speed on older devices, and Parlor says so.", "c4")}
{card("NO BIOS INCLUDED", "Systems that need firmware ask you to add your own. Parlor never ships it.", "c1")}</div></div></section>{CLOSING}"""
page("systems/index.html", f"Systems · {NAME}", f"The consoles and handhelds {NAME} plays, and the open-source core behind each.", systems, "systems", 1)

# ---------------------------------------------------------------- couch play
couch = f"""<div class="wrap" style="padding-top:56px"><p class="eyebrow px">COUCH PLAY</p><h1 class="px" style="font-size:clamp(22px,3.6vw,40px)">One screen. <em>Four players.</em></h1>
<p class="lede">The best games are the ones where somebody is yelling across the room. {{NAME}} is made for that.</p></div>
<section><div class="wrap story"><div><p class="kicker c2 px">PLAYER SELECT</p><h2 class="px">Everybody just joins.</h2><p>Connect up to eight controllers at once. Press a button on a new one and it takes the next seat, with each player's controls remembered per controller. No menus when a friend shows up.</p></div><div class="art free">{SEATS}</div></div></section>
<section><div class="wrap"><p class="kicker c3 px">FIVE WAYS TO PLAY</p><h2 class="px">Wherever the party is.</h2><div class="grid">
{card("THE BIG SCREEN", "Apple TV runs everything on its own, with your library synced through iCloud. No phone needed.", "c1")}
{card("THROW IT TO THE TV", "AirPlay from iPhone, iPad or Mac. The TV shows only the game, and your device stays free.", "c2")}
{card("PASS THE PHONE", "On-screen controls for quick two-player rounds anywhere. Bring a controller for more.", "c3")}
{card("ACROSS TOWN OR OCEANS", "Send a link. Games run in sync on each device and hide lag by rewinding a few frames, the way fighting-game fans like it.", "c4")}
{card("WATCH THE FINAL", "Friends can join as a viewer from a link without taking a seat.", "c1")}</div></div></section>
<section id="friends"><div class="wrap story flip"><div><p class="kicker c3 px">THE BOOTH</p><h2 class="px">Send a link. Same room.</h2><p>Start a game and you are hosting. Share the invite or show the QR code, and friends take the open seats from their own device or just a browser. There are no accounts and no chat. The relay forwards small game messages and logs nothing.</p><p>Nintendo DS and PSP games can also use community online servers for their own multiplayer.</p></div><div class="art free">{phone("iphone-friends", "A hosted room with a QR code, room code and four player seats")}</div></div></section>{CLOSING}"""
page("couch/index.html", f"Couch play · {NAME}", "Up to eight controllers, Apple TV, AirPlay, and friends who join from a link.", couch, "couch", 1)

# ---------------------------------------------------------------- games
games = f"""<div class="wrap" style="padding-top:56px"><p class="eyebrow px">GAMES</p><h1 class="px" style="font-size:clamp(22px,3.6vw,40px)">Free games, <em>no strings</em>.</h1>
<p class="lede">{{NAME}} includes no commercial games. The optional in-app starter pack adds the originals and freely licensed homebrew below, so you can show it off without owning a thing. Every license was read and every credit is shown in the app.</p></div>
<section><div class="wrap"><p class="kicker c1 px">PARLOR ARCADE</p><h2 class="px">Our originals.</h2><p class="sub">Original work by the Parlor project (AGPL-3.0-or-later). The art is drawn and the audio synthesised in code. Each one also runs on a real console core.</p>{ARCADE}</div></section>
<section><div class="wrap"><p class="kicker c2 px">COMMUNITY HOMEBREW</p><h2 class="px">Made by people who love these systems.</h2><p class="sub">Freely licensed games from the homebrew scene. Games appear under their real console.</p>{SHELF}</div></section>{CLOSING}"""
page("games/index.html", f"Free games · {NAME}", f"The free games that come with {NAME}'s optional starter pack, with credits and licenses.", games, "games", 1)


# ---------------------------------------------------------------- download
D1 = card("APPLE", "iPhone, iPad, Mac and Apple TV: free on the <a href='" + STORE_URL + "'>App Store</a>.", "c1")
D2 = card("WINDOWS", "Direct download from <a href='" + WIN_URL + "'>GitHub Releases</a>, as a signed installer package and a portable zip with checksums. The first public build is being prepared.", "c2")
D3 = card("LINUX", "A tarball on the same <a href='" + WIN_URL + "'>GitHub Releases</a> page, with checksums, once the first public build is out.", "c3")
D4 = card("ANDROID", "Closed beta on Google Play: <a href='{UP}android/'>join the beta</a>.", "c4")
download = f"""<div class="wrap" style="padding-top:56px"><p class="eyebrow px">DOWNLOAD</p><h1 class="px" style="font-size:clamp(22px,3.6vw,40px)">Get <em>Parlor</em> for your device.</h1>
<p class="lede">Parlor is free and open source. There are no ads, no tracking and no accounts. Pick your platform below. Every download on GitHub Releases comes with a SHA-256 checksum file so you can verify it.</p></div>
<section><div class="wrap"><p class="kicker c2 px">PICK YOUR PLATFORM</p><div class="grid">{D1}{D2}{D3}{D4}</div>
<h2 class="px" style="margin-top:40px;font-size:clamp(16px,2.4vw,24px)">Code signing</h2>
<p class="sub">Free code signing for the Windows builds is provided by <a href="https://signpath.io">SignPath.io</a>, with a certificate from the <a href="https://signpath.org">SignPath Foundation</a>. Windows packages are signed only in an automated build from the public source code, and a signature means the file was built from that code. Parlor does not collect or send any personal data in order to be installed or signed. If a download is not signed, treat it as unofficial.</p>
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
<p class="sub" style="margin-top:28px">Bring friends: the more people who join, the sooner Parlor reaches everyone. If something breaks, tell us on <a href="{REPO}/issues">GitHub</a>. Parlor needs an Android phone running Android 8 or newer.</p></div></section>
{CLOSING}"""
page("android/index.html", f"Android beta · {NAME}", "Join the Neon Parlor Android closed beta on Google Play: free, no ads, and you help it reach everyone.", android, "android", 1)

# ---------------------------------------------------------------- faq
Q = [
 ("DOES IT COME WITH GAMES?", "<p>No. {NAME} includes no commercial games, BIOS or firmware, and it never will. You add games you own, or tap once to add the optional starter pack: free, freely licensed homebrew plus our own Parlor Arcade games, each with its credit and license shown.</p>", None),
 ("IS IT REALLY FREE?", "<p>Yes. No ads, no subscription, no tracking, no accounts. The code is open source under AGPL-3.0-or-later, so you can read what it does.</p>", None),
 ("IS IT ON THE APP STORE?", ("<p>Yes: " + f"<a href=\"{STORE_URL}\">{STORE_NAME} on the App Store</a>. The app is called {STORE_NAME} there and {NAME} on your home screen.</p>") if STORE_URL else f"<p>{STORE_NAME} 1.0 is in App Store review for iPhone, iPad, Mac and Apple TV. It is called {STORE_NAME} on the App Store and {NAME} on your home screen. This page will link to it the day it is live. The source is on <a href=\"{REPO}\">GitHub</a> in the meantime.</p>", "app-store"),
 ("WHAT SYSTEMS DOES IT PLAY?", "<p>NES, SNES, Game Boy, Game Boy Color, Game Boy Advance, Nintendo 64, Nintendo DS, PlayStation, PSP, Master System, Game Gear, SG-1000, Mega Drive / Genesis, Atari 2600, 5200, 7800, Jaguar, the 8-bit Atari computers and Lynx, PC Engine and SuperGrafx, Neo Geo Pocket, WonderSwan, Virtual Boy, Pokemon Mini, CHIP-8 and Uzebox. See <a href=\"{UP}systems/\">Systems</a> for the core behind each. Console names belong to their owners. Parlor is not affiliated with any of them.</p>", None),
 ("WHICH DEVICES?", "<p>iPhone, iPad, Mac (Apple silicon) and Apple TV. An Android beta shares the same engine and is open to testers: <a href=\"{UP}android/\">join the Android beta</a>. Windows as a <a href=\"" + WIN_URL + "\">direct download</a> from GitHub Releases. Linux and Quest are planned.</p>", None),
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
