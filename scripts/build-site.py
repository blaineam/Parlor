#!/usr/bin/env python3
"""Generates the static marketing site in docs/ (GitHub Pages: /docs). Run: python3 -I scripts/build-site.py"""
import os
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "docs")
NAME = "Parlor"  # working name; change here and rebuild

def page(path, title, desc, body, current, depth):
    up = "../" * depth
    def a(href, label, key):
        cur = ' aria-current="page"' if key == current else ""
        return f'<a href="{up}{href}"{cur}>{label}</a>'
    html = f'''<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>{title}</title><meta name="description" content="{desc}">
<meta name="theme-color" content="#0b0720"><link rel="icon" href="{up}assets/favicon.svg" type="image/svg+xml"><link rel="icon" href="{up}assets/favicon.ico" sizes="48x48"><link rel="apple-touch-icon" href="{up}assets/apple-touch-icon.png"><meta property="og:image" content="{up}assets/social-card.png"><meta name="twitter:card" content="summary_large_image"><link rel="stylesheet" href="{up}assets/site.css">
</head><body>
<header class="nav"><div class="wrap"><a class="brand" href="{up}"><i></i>{NAME.upper()}</a>
<nav aria-label="Main">{a("", "Overview", "home")}{a("couch/", "Couch play", "couch")}{a("features/", "Features", "features")}{a("faq/", "FAQ", "faq")}</nav></div></header>
<main>{body.replace("{UP}", up).replace("{NAME}", NAME)}</main>
<footer><div class="wrap"><div class="cols"><div>
<p><b>{NAME}</b> is free and open source (AGPL-3.0-or-later). No ads, no tracking, no accounts. It includes no commercial games: you bring your own, or add the optional starter pack of free, freely licensed games shown here.</p>
<p>{NAME} is not affiliated with, endorsed by, or sponsored by Apple, Nintendo, Sony, Sega, Atari, Microsoft, or any console maker or game publisher. All trademarks belong to their owners. Game art on this site is from freely licensed homebrew with credits under each image, or made by us.</p>
</div><div class="links"><a href="{up}faq/">FAQ</a><a href="{up}couch/">Couch play</a><a href="{up}features/">Features</a></div></div></div></footer>
<script src="{up}assets/arcade.js" defer></script></body></html>'''
    out = os.path.join(ROOT, path)
    os.makedirs(os.path.dirname(out), exist_ok=True)
    open(out, "w").write(html)

import json, html as _h
CREDITS = json.load(open(os.path.join(ROOT, "assets/shots/CREDITS.json")))
MANIFEST = json.load(open(os.path.join(ROOT, "..", "Showcase", "starter-pack.json")))["entries"]
SYS_NAMES = {"nes": "NES", "snes": "SNES", "gb": "Game Boy", "gbc": "Game Boy Color", "gba": "Game Boy Advance", "atari2600": "Atari 2600", "atari7800": "Atari 7800", "lynx": "Atari Lynx", "pce": "PC Engine", "genesis": "Mega Drive / Genesis", "sms": "Master System", "gg": "Game Gear", "parlor": "Parlor Arcade"}
COLS = ["c1", "c2", "c3", "c4"]
def cart(e, i):
    img = os.path.basename(e["shot"])
    sysn = "Parlor Arcade original" if e["systemID"] == "parlor" else SYS_NAMES[e["systemID"]] + (" · Parlor Arcade" if e["collection"] == "arcade" else "")
    return ('<div class="cart"><img src="{UP}assets/shots/%s" alt="%s screenshot" loading="lazy"><div><b class="%s">%s</b><small>%s · %s players · by %s.</small><small>%s</small><small style="opacity:.75;margin-top:6px">%s</small></div></div>'
            % (img, _h.escape(e["title"]), COLS[(i + 1) % 4], _h.escape(e["title"].upper()), _h.escape(sysn), _h.escape(e["players"]), _h.escape(e["author"]), _h.escape(e["blurb"]), _h.escape("License: " + e["license"])))
def shelf_html(arcade):
    es = [e for e in MANIFEST if (e["collection"] == "arcade") == arcade]
    return '<div class="shelf">' + "".join(cart(e, i) for i, e in enumerate(es)) + "</div>"

SHELF = shelf_html(False)
ARCADE = shelf_html(True)
SEATS = '''<div class="lobby" aria-label="Four players joined">
<div class="seat c1" style="color:var(--p1)"><b>P1</b><div class="pad"></div><span>READY</span></div>
<div class="seat" style="color:var(--p2)"><b>P2</b><div class="pad"></div><span>READY</span></div>
<div class="seat" style="color:var(--p3)"><b>P3</b><div class="pad"></div><span>READY</span></div>
<div class="seat" style="color:var(--p4)"><b>P4</b><div class="pad"></div><span>JOIN IN!</span></div></div>'''

CLOSING = '''<section class="closing"><div class="wrap"><p class="kicker c2 px">PLAYER 2 HAS ENTERED THE GAME</p>
<h2 class="px">Pass the controller.<br>Keep the <span class="c3">high score</span>.</h2>
<p class="sub" style="margin:0 auto 28px">{NAME} is in development. Early builds already run classic games with sound and touch controls.</p>
<div class="cta" style="justify-content:center"><a class="btn" href="{UP}couch/">HOW COUCH PLAY WORKS</a><a class="btn ghost" href="{UP}features/">ALL FEATURES</a></div></div></section>'''

home = f'''
<div class="wrap hero"><div>
<p class="eyebrow px">FREE · OPEN SOURCE · NO ADS</p>
<h1 class="px">Grab a controller.<br><em>Press Start.</em></h1>
<p class="lede">The classics, made for your couch. {{NAME}} plays the retro games you already own on iPhone, iPad, Mac and Apple TV, and it is built for playing together: same screen, same room, or across the world.</p>
<div class="cta"><a class="btn" href="{{UP}}couch/">PLAY TOGETHER</a><a class="btn ghost" href="{{UP}}features/">SEE EVERYTHING</a></div>
<p class="status"><b class="blink">●</b>In development. Early builds run; it is not on the App Store yet.</p></div>
<div><div class="cabinet" role="img" aria-label="Demo: four round bumper bots shove each other off a shrinking platform">
<div class="marquee px"><span>P1</span><span>P2</span><span>P3</span><span>P4</span></div>
<div class="screen"><canvas id="attract" width="320" height="240"></canvas></div>
<div class="deck" aria-hidden="true"><i style="color:var(--p1);background:var(--p1)"></i><i style="color:var(--p2);background:var(--p2)"></i><i style="color:var(--p3);background:var(--p3)"></i><i style="color:var(--p4);background:var(--p4)"></i></div></div>
<p class="hint">Original demo game, drawn live. Tap the screen to dash.</p></div></div>

<section><div class="wrap story"><div><p class="kicker c1 px">LEVEL 1</p><h2 class="px">Your games. Your shelf.</h2>
<p>Import the classics you own, or grab free homebrew. Covers and details fill in on their own, and you can fix any of them. No commercial games are included, nothing is sold, nothing is tracked. An optional starter pack of free games is one tap away.</p></div>
<div class="art"><img src="{{UP}}assets/shots/tobu-gameplay.png" alt="A pixel-art platformer running in the app on an iPhone" loading="lazy"></div></div>
<div class="wrap"><p class="hint" style="text-align:left;margin-top:10px">Shown: Tobu Tobu Girl by Simon Larsen (MIT code, art and music CC BY 4.0).</p></div></section>

<section><div class="wrap story flip"><div><p class="kicker c2 px">LEVEL 2</p><h2 class="px">Built for the couch.</h2>
<p>Plug in up to eight controllers and everyone just joins. Play on the big screen with Apple TV on its own, or throw your phone to the TV with AirPlay. Start on the sofa, pick up on the iPad.</p></div>
<div class="art">{SEATS}</div></div></section>

<section><div class="wrap"><p class="kicker c1 px">GAME NIGHT STARTER</p><h2 class="px">Meet the Parlor Arcade.</h2>
<p class="sub">Our own free games, made for {{NAME}} and shelved together as the Parlor Arcade: Bumper Bash (up to four bots on one shrinking platform), Slice Showdown, Pizza Puck and Topping Panic, plus small original cartridges for real consoles. Each one also runs on its own, no accounts, no ads.</p>
<div class="shelf" style="grid-template-columns:repeat(auto-fit,minmax(240px,1fr))"><div class="cart"><img src="{{UP}}assets/shots/bumperbash-title.png" alt="Bumper Bash title screen with four players ready" loading="lazy"></div>
<div class="cart"><img src="{{UP}}assets/shots/bumperbash-play.png" alt="Bumper Bash gameplay: round bots on an icy platform" loading="lazy"></div>
<div class="cart"><img src="{{UP}}assets/shots/bumperbash-winner.png" alt="Bumper Bash winner screen" loading="lazy"></div></div>
<p class="hint" style="text-align:left">All Parlor Arcade games are original work by the {{NAME}} project, AGPL-3.0-or-later.</p>
{ARCADE}</div></section>
<section><div class="wrap story"><div><p class="kicker c3 px">LEVEL 3 <span class="tag soon">COMING SOON</span></p><h2 class="px">Friends who are far away.</h2>
<p>Send a link and you are in the same room. Games talk directly between your devices, so there are no accounts, no servers watching, and no bill for anyone.</p></div>
<div class="art"><div class="px" style="font-size:12px;line-height:2.2;text-align:center"><span class="c1">YOU</span> <span style="font-family:system-ui">&#8644;</span> <span class="c2">FRIEND</span><br><span style="color:var(--muted);font-size:9px">DIRECT · PRIVATE · FREE</span></div></div></div></section>

<section><div class="wrap"><p class="kicker c4 px">FINE PRINT, BIG HEART</p><h2 class="px">Free. Open. Respectful.</h2>
<p class="sub">No ads. No tracking. No subscription. The code is open source, so anyone can see exactly what it does with your games and your saves.</p>
<div class="grid"><div class="card"><h3 class="c3">OFFLINE FIRST</h3><p>Everything works with no connection. Syncing through iCloud is a bonus, never a requirement.</p></div>
<div class="card"><h3 class="c2">NO COMMERCIAL GAMES</h3><p>You bring your own legally obtained games. The optional starter pack holds only free, freely licensed homebrew and our own originals.</p></div>
<div class="card"><h3 class="c1">YOUR DATA STAYS YOURS</h3><p>Saves and settings live on your devices and in your own iCloud. We never see them.</p></div></div></div></section>
{CLOSING}'''
page("index.html", f"{NAME}: grab a controller, press start", "Free, open-source retro game player for iPhone, iPad, Mac and Apple TV, built for couch play with friends.", home, "home", 0)

couch = f'''
<div class="wrap" style="padding-top:56px"><p class="eyebrow px">COUCH PLAY</p><h1 class="px" style="font-size:clamp(22px,3.6vw,40px)">One screen.<br><em>Four players.</em></h1>
<p class="lede">The best games are the ones where somebody is yelling across the room. {{NAME}} is made for that.</p></div>
<section style="padding-top:24px"><div class="wrap story"><div><p class="kicker c1 px">PLAYER SELECT</p><h2 class="px">Everybody just joins.</h2>
<p>Connect up to eight controllers at once. Press a button on a new one and it takes the next seat, with each player's controls remembered per controller. No menus when a friend shows up.</p></div><div class="art">{SEATS}</div></div></section>
<section><div class="wrap"><p class="kicker c2 px">FIVE WAYS TO PLAY</p><h2 class="px">Wherever the party is.</h2>
<div class="grid">
<div class="card"><h3 class="c1">THE BIG SCREEN</h3><p>Apple TV runs everything on its own, with your library synced through iCloud. No phone needed.</p></div>
<div class="card"><h3 class="c2">THROW IT TO THE TV</h3><p>AirPlay from iPhone, iPad or Mac. The TV shows only the game, and your device stays free.</p></div>
<div class="card"><h3 class="c3">PASS THE PHONE</h3><p>On-screen controls for quick two-player rounds anywhere. Bring a controller for more.</p></div>
<div class="card"><h3 class="c4">ACROSS TOWN OR OCEANS <span class="tag soon">SOON</span></h3><p>Send a link. Games run in sync on each device and fix lag by rewinding a few frames, the way fighting-game fans like it.</p></div>
<div class="card"><h3 class="c1">WATCH THE FINAL <span class="tag soon">SOON</span></h3><p>Friends can spectate a match from a link without taking a seat.</p></div></div></div></section>
<section><div class="wrap"><p class="kicker c3 px">FIRST GAMES TO TRY</p><h2 class="px">Free games, no strings.</h2>
<p class="sub">The optional in-app starter pack adds these freely licensed homebrew games (every license was read, and credits are shown in the app) next to the Parlor Arcade originals, so you can show {{NAME}} off without owning a thing. Games appear under their real console. More arrive as we confirm their licenses.</p>
{SHELF}</div></section>
<section><div class="wrap"><p class="kicker c4 px">THE PARTY TOOLKIT</p><h2 class="px">Small things that make a night.</h2>
<div class="grid"><div class="card"><h3 class="c2">SAVE ANYWHERE</h3><p>Quit mid-round and pick up exactly there. Games resume automatically.</p></div>
<div class="card"><h3 class="c1">REWIND THE OOPS</h3><p>Rewind a few seconds when a friend steals the win. Or slow things down.</p></div>
<div class="card"><h3 class="c3">PICK UP ON ANOTHER DEVICE</h3><p>Start on the iPhone, finish on the Apple TV with a controller.</p></div></div></div></section>
{CLOSING}'''
page("couch/index.html", f"Couch play · {NAME}", "Up to eight controllers, Apple TV, AirPlay and remote play with friends.", couch, "couch", 1)

def card(t, d, color, tag=""):
    tg = f'<span class="tag{" soon" if tag=="PLANNED" else ""}">{tag}</span>' if tag else ""
    return f'<div class="card"><h3 class="{color}">{t}{tg}</h3><p>{d}</p></div>'
F = [
 ("PLAY", "c1", [("SAVES THAT JUST WORK","Auto-save when you leave, auto-resume when you return, plus save states with thumbnails.","BUILDING"),("REWIND & FAST-FORWARD","Undo a slip, skip a cutscene, or slow-mo a tricky jump.","PLANNED"),("RUN-AHEAD","Shave input lag on the older systems that can afford it.","PLANNED"),("CHEATS","Game Genie, GameShark and Action Replay style codes, with a downloadable code database.","PLANNED")]),
 ("LOOK", "c2", [("CRT & PIXEL SHADERS","Sharp pixels, scanlines, curvature, LCD grid and smart upscaling. Pick per game.","BUILDING"),("METAL RENDERING","Smooth on every Apple screen, including 120 Hz.","BUILDING"),("YOUR SKINS","Import touch-control skins you already have, or use the built-in originals.","PLANNED"),("BIG-SCREEN MODE","A library made for the sofa, with controller navigation on Apple TV.","PLANNED")]),
 ("CONTROL", "c3", [("UP TO 8 CONTROLLERS","Hot-plug, remap and save profiles per controller.","BUILDING"),("TOUCH CONTROLS","Clean on-screen controls with haptics.","BUILDING"),("KEYBOARD & MOUSE","On Mac and iPad.","PLANNED")]),
 ("LIBRARY", "c4", [("IMPORT ANYTHING","Files, drag and drop, iCloud Drive, zipped games and multi-disc sets.","PLANNED"),("AUTOMATIC COVERS","Matches your games to a public database and fetches covers when you ask. Edit any detail or add your own art.","PLANNED"),("GRID, LIST, SHELF","Show your collection the way you like, with collections, favorites and search.","PLANNED")]),
 ("TOGETHER", "c1", [("COUCH CO-OP","Everyone joins with a button press.","BUILDING"),("REMOTE PLAY","Peer-to-peer play with friends. No accounts, no relay costs, nothing logged.","PLANNED"),("SPECTATE","Watch a friend's match from a link.","PLANNED")]),
 ("EVERYWHERE", "c2", [("IPHONE, IPAD, MAC, APPLE TV","One app, built natively for each.","BUILDING"),("ICLOUD SYNC","Library, saves and settings across devices through your own iCloud.","PLANNED"),("WORKS OFFLINE","On a plane, in the car, in a cabin.","BUILDING"),("ANDROID","Planned after the Apple apps.","PLANNED")]),
 ("ACHIEVEMENTS", "c3", [("RETROACHIEVEMENTS","Earn community achievements in supported games.","PLANNED")]),
]
fb = ""
for title, col, items in F:
    fb += f'<section style="padding:36px 0"><div class="wrap"><p class="kicker {col} px">{title}</p><div class="grid">' + "".join(card(t, d, col, tg) for t, d, tg in items) + "</div></div></section>"
features = f'''<div class="wrap" style="padding-top:56px"><p class="eyebrow px">FEATURES</p><h1 class="px" style="font-size:clamp(22px,3.6vw,40px)">The whole <em>arcade</em>.</h1>
<p class="lede">What {{NAME}} does and what is still on the way. <b class="c2">BUILDING</b> means it runs in early builds today. <b class="c4">PLANNED</b> means designed and queued.</p></div>{fb}{CLOSING}'''
page("features/index.html", f"Features · {NAME}", f"Everything {NAME} does and what is coming.", features, "features", 1)

def q(a, b): return f"<details><summary>{a}</summary><div>{b}</div></details>"
Q = [
 ("DOES IT COME WITH GAMES?", "<p>No. {NAME} includes no commercial games, BIOS or firmware, and it never will. You add games you own, or tap once to add the optional starter pack: free, freely licensed homebrew plus our own Parlor Arcade games, each with its credit and license shown. Every game stays under its real console.</p>"),
 ("IS IT REALLY FREE?", "<p>Yes. No ads, no subscription, no tracking, no accounts. The code is open source under AGPL-3.0-or-later, so you can read what it does.</p>"),
 ("WHAT SYSTEMS WILL IT PLAY?", "<p>Planned launch systems are 8-bit and 16-bit consoles and handhelds, including NES, SNES, Game Boy, Game Boy Color and Game Boy Advance, Atari 2600, 7800 and Lynx, PC Engine, and PlayStation. Nintendo DS, PSP, Sega systems and Nintendo 64 follow as each passes testing. Some emulator cores have licenses that do not allow a free app to include them, so a few systems wait for a clean option.</p><p>Console names belong to their owners. {NAME} is not affiliated with any of them.</p>"),
 ("WHICH DEVICES?", "<p>iPhone, iPad, Mac and Apple TV. Android comes after. A web viewer for spectating is planned.</p>"),
 ("HOW DOES REMOTE PLAY WORK AND WHAT DOES IT COST?", "<p>Planned. Devices connect directly to each other (peer to peer) using an invite link. A tiny helper only introduces the devices and then forgets them. It keeps no logs and needs no accounts, so running it costs next to nothing and we never charge for it. On rare networks that block direct connections, a relay can step in, and you can also use your own.</p><p>For older 8-bit and 16-bit games the app rewinds a few frames to hide lag, so it feels like playing in the same room. Heavier systems use a mode where one device runs the game and shares the picture.</p>"),
 ("CAN I USE MY EXISTING TOUCH SKINS?", "<p>The plan is to import skin files you already have, using the public skin format, so your own collection works. We only bundle skins we made ourselves.</p>"),
 ("WILL IT SLOW DOWN MY IPHONE?", "<p>Apple does not allow the speed-up tricks (JIT) in App Store apps. 8-bit, 16-bit and handheld systems run with lots of room to spare. The heaviest systems, such as Nintendo 64, may run below full speed on some devices and will be labeled honestly.</p>"),
 ("WHERE DO COVERS COME FROM?", "<p>Your games are matched to a public database by their fingerprint. When you ask, covers are fetched from a community collection and cached on your device. You can edit details or set your own art for any game. Nothing is bundled.</p>"),
 ("IS IT ON THE APP STORE?", "<p>Not yet. {NAME} is in development and early builds already run classic games with sound and touch controls. We will say so here when it is ready.</p>"),
 ("HOW DO I REPORT A PROBLEM OR A COPYRIGHT CONCERN?", "<p>Contact details will be published here before release. We respond to rights-holder reports promptly and keep a record.</p>"),
]
faq = f'''<div class="wrap" style="padding-top:56px;max-width:860px"><p class="eyebrow px">FAQ</p><h1 class="px" style="font-size:clamp(22px,3.6vw,40px)">Got <em>questions</em>?</h1><p class="lede">Straight answers.</p>
{"".join(q(a, b) for a, b in Q)}</div>{CLOSING}'''
page("faq/index.html", f"FAQ · {NAME}", "Answers about games, devices, remote play and licensing.", faq, "faq", 1)
print("site built")
