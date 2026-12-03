#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Assemble Apple/Parlor/Resources/StarterPack from Showcase/starter-pack.json.

For every entry: copy the ROM (Showcase/roms/...), make a 256x256 cover from a screenshot (letterboxed on the navy
background), measure sizes and write catalog.json. Fails if a ROM or its license file is missing, a system id is unknown,
or the ROMs total more than the budget (15 MB). Run from anywhere: scripts/build-starter-pack.py
"""
import hashlib, json, os, shutil, sys
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MANIFEST = os.path.join(ROOT, "Showcase", "starter-pack.json")
OUT = os.path.join(ROOT, "Apple", "Parlor", "Resources", "StarterPack")
BUDGET = 15 * 1000 * 1000
NAVY = (24, 16, 58)
SYSTEMS = {"nes", "snes", "gb", "gbc", "gba", "atari2600", "atari7800", "lynx", "pce", "genesis", "sms", "gg", "psx", "n64", "psp", "nds", "parlor"}
EXT = {"nes": {"nes"}, "snes": {"sfc", "smc"}, "gb": {"gb"}, "gbc": {"gbc", "gb"}, "gba": {"gba"}, "atari2600": {"a26", "bin"},
       "atari7800": {"a78"}, "lynx": {"lnx"}, "pce": {"pce"}, "genesis": {"md", "gen", "bin"}, "sms": {"sms"}, "gg": {"gg"}, "psx": {"chd", "pbp", "iso", "cue"},
       "n64": {"z64", "v64", "n64"}, "psp": {"iso", "cso", "pbp"}, "nds": {"nds"}}

def cover(shot, dest):
    im = Image.open(shot).convert("RGB")
    s = 256
    scale = s / max(im.size)
    im = im.resize((round(im.width * scale), round(im.height * scale)), Image.NEAREST if im.width <= 320 else Image.LANCZOS)
    canvas = Image.new("RGB", (s, s), NAVY)
    canvas.paste(im, ((s - im.width) // 2, (s - im.height) // 2))
    canvas.save(dest, optimize=True)

def main():
    man = json.load(open(MANIFEST))
    shutil.rmtree(OUT, ignore_errors=True)
    os.makedirs(OUT)
    entries, total = [], 0
    for m in man["entries"]:
        sid = m["systemID"]
        assert sid in SYSTEMS, f"{m['id']}: unknown system {sid}"
        e = {k: m[k] for k in ["id", "title", "systemID", "collection", "core", "players", "author", "year", "genre", "blurb", "license", "credit", "sourceURL"]}
        size = 0
        if m.get("rom"):
            src = os.path.join(ROOT, m["rom"])
            assert os.path.isfile(src), f"{m['id']}: missing ROM {m['rom']}"
            ext = os.path.splitext(src)[1][1:].lower()
            assert ext in EXT[sid], f"{m['id']}: extension .{ext} does not match system {sid}"
            lic = m.get("licenseFile") or ""
            assert lic and os.path.isfile(os.path.join(ROOT, lic)), f"{m['id']}: license file missing"
            fn = f"{m['id']}.{ext}"
            shutil.copy(src, os.path.join(OUT, fn))
            size = os.path.getsize(src)
            e["file"] = fn
        else:
            assert sid == "parlor" and m["core"], f"{m['id']}: native entries need systemID parlor and a core"
            e["file"] = ""
        e["cover"] = f"cover-{m['id']}.png"
        cover(os.path.join(ROOT, m["shot"]), os.path.join(OUT, e["cover"]))
        e["sizeBytes"] = size
        total += size
        entries.append(e)
    assert total <= BUDGET, f"starter pack ROMs total {total} bytes, over the {BUDGET} budget"
    json.dump({"version": 1, "entries": entries}, open(os.path.join(OUT, "catalog.json"), "w"), indent=1, ensure_ascii=False)
    covers = sum(os.path.getsize(os.path.join(OUT, e["cover"])) for e in entries)
    print(f"{len(entries)} games, ROMs {total/1e6:.2f} MB, covers {covers/1e3:.0f} KB, budget {BUDGET/1e6:.0f} MB")

if __name__ == "__main__":
    main()
