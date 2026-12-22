#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""The library wall's machines: every handheld, and for every other system a television of the right years, the console and its controller. This is the source; it writes
  data/console-art.json                                   read by the Windows and Linux app
  Apple/Parlor/Sources/Core/ConsoleArtData.swift          the same text for the Apple app
Research behind every shape: docs/CONSOLE-SHAPES.md. Look at the result with preview.py (no Mac needed).

  scripts/console-art/gen.py            write both files
  scripts/console-art/gen.py --check    fail when they are stale (CI)
Rules it enforces: no yellow, gold or amber; nothing leaves the 100 x 168 cell; nothing opaque covers the picture."""
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import atari as A  # noqa: E402
import handhelds as H  # noqa: E402
import nintendo as N  # noqa: E402
import others as O  # noqa: E402
import sega as S  # noqa: E402
import tvs  # noqa: E402
from art import Art, P, bounds, d_of, dark, fmt, is_yellow, rr  # noqa: E402

FLOOR = 166.0


def make(tv, console, ch, pad, pw, ph, px, port, cw=96, cx=2, overlap=2.0, cable="#1D1D24", gap=3.0, padcable=(0.5, 0)):
    """Stacks a set from the floor up: pad, console, TV. `ch` is the console's height at 96 wide; `port` is the socket the cable leaves from."""
    back, front = Art(), Art()
    pad_top = FLOOR - ph if pad else FLOOR
    cy = pad_top - gap - ch if pad else FLOOR - ch
    screen, radius = None, 0
    if tv:
        probe = Art()
        th, _, _ = tvs.STYLES[tv](probe.at(), Art().at())
        ty = cy + overlap - th
        _, (sx, sy, sw, sh), radius = tvs.STYLES[tv](back.at(1, ty), front.at(1, ty))
        screen = (1 + sx, ty + sy, sw, sh)
    f = front.at(cx, cy, cw / 96)
    if tv:
        f.shadow(48, ch - .6, 49, 2.6)
    return back, front, screen, radius, cy, pad_top


def build():
    out = {}

    def add(name, tv, console, ch, pad, pmm, ps, px, port, plug, cable="#1B1B22", overlap=2.0, gap=3.0, swing=None):
        pw, ph = (pmm[0] * ps, pmm[1] * ps) if pad else (0, 0)
        back, front, screen, radius, cy, pt = make(tv, console, ch, pad, pw, ph, px, port, overlap=overlap, gap=gap)
        console(front.at(2, cy))
        if pad:
            x0, y0 = 2 + port[0], cy + port[1]
            x1, y1 = px + plug[0] * ps, pt + plug[1] * ps
            sw = swing if swing is not None else -14
            front.at().shadow(px + pw / 2, FLOOR - .4, pw * .46, 1.8)
            c = P(f"M{x0} {y0} C{x0 + sw * .4} {y0 + 12} {x1 + sw} {y1 - 9} {x1} {y1 + 1}")
            front.at().line(c, dark(cable, .5), 2.0)
            front.at().line(c, cable, 1.2)
            pad(front.at(px, pt, ps))
        out[name] = {"back": back.parts, "front": front.parts, "screen": screen, "radius": radius}

    add("n64", "flat", N.n64_console, 50.4, N.n64_pad, (160, 154), .315, 25, (24.6, 34.4), (80, 0), overlap=.8, gap=-4.6, swing=-22)
    add("nes", "panel", N.nes_console, 47, N.nes_pad, (123.4, 53.2), .56, 15.5, (72.2, 39), (34.6, 0), swing=-6)
    add("snes", "curved", N.snes_console, 50, N.snes_pad, (144, 63), .46, 17, (27.5, 37.4), (72, -2), swing=-6)
    add("psx", "flat", O.psx_console, 43, O.psx_pad, (148, 94), .42, 19, (37, 36), (74, 6), swing=-10)
    add("genesis", "curved", S.genesis_console, 45, S.genesis_pad, (165, 98), .38, 19, (68, 36.4), (82, 3), swing=8)
    add("sms", "panel", S.sms_console, 37.4, S.sms_pad, (128, 52), .56, 14, (29.8, 28.4), (79, 0), swing=-8)
    add("sg1000", "wood", S.sg1000_console, 42, S.sg1000_pad, (122, 53), .5, 20, (6.8, 36.6), (0, 27), swing=-8)
    add("atari2600", "wood", A.vcs_console, 46, A.joystick, (120, 92), .4, 26, (48, 44), (60, 36), swing=-12)
    add("atari5200", "wood", A.a5200_console, 45.4, A.a5200_pad, (130, 52), .5, 18, (17, 40.4), (0, 25), swing=-14)
    add("atari800", "wood", A.a800_console, 53, A.joystick, (120, 92), .34, 30, (34, 47.8), (60, 36), swing=-10)
    add("atari7800", "panel", A.a7800_console, 42.4, A.proline, (126, 47), .52, 18, (32, 36), (0, 23), swing=-14)
    add("pce", "curved", O.pce_console, 43, O.pce_pad, (130, 56), .5, 17.5, (71, 33), (65, -3), swing=6)
    add("supergrafx", "curved", O.sgx_console, 43.4, O.sgx_pad, (130, 56), .5, 17.5, (73, 35.5), (65, -3), swing=6)
    add("jaguar", "curved", A.jaguar_console, 44, A.jaguar_pad, (156, 109), .38, 20, (33, 36.4), (78, 2), swing=-8)
    b, f = Art(), Art()
    b.at().shadow(50, 161, 40, 2)
    N.vb_console(b.at(2, 55))
    c = P("M62 121 C66 130 76 120 76 131")
    f.at().line(c, "#0C0B10", 2.0)
    f.at().line(c, "#2B2932", 1.2)
    f.at().shadow(74, FLOOR - .4, 22, 1.6)
    N.vb_pad(f.at(51, 127, .33))
    # the two dark red windows' glow over the picture
    f.at().fill(rr(17, 71, 66, 27, 9), "#FF203838", "#FF203818")
    out["vb"] = {"back": b.parts, "front": f.parts, "screen": (17, 71, 66, 27), "radius": 9}
    add("chip8", "wood", O.vip_console, 59, None, None, 0, 0, None, None)
    add("uzebox", "panel", O.uzebox_console, 44, N.snes_pad, (144, 63), .46, 17, (29.5, 34.3), (72, -2), swing=-6)
    b, f = Art(), Art()
    ty = 53.0
    h, (sx, sy, sw, sh), r = tvs.monitor(b.at(1, ty), f.at(1, ty))
    f.at().shadow(42, FLOOR - .2, 40, 1.8)
    O.keyboard(f.at(0, 142.2, .8, 1))
    c = P("M89 143 C89 134 96 131 98 126")
    f.at().line(c, "#8A8D98", .9)
    O.mouse(f.at(81.4, 142, .33))
    out["flash"] = {"back": b.parts, "front": f.parts, "screen": (1 + sx, ty + sy, sw, sh), "radius": r}
    for name, (draw, height, share) in H.ALL.items():
        b, f = Art(), Art()
        w = 98 * share
        x, y, k = 50 - w / 2, FLOOR + .6 - height * w / 100, w / 100
        b.at().shadow(50, FLOOR + .2, w * .47, 1.6)
        (sx, sy, sw, sh), r = draw(b.at(x, y, k), f.at(x, y, k))
        out[name] = {"back": b.parts, "front": f.parts, "screen": (x + sx * k, y + sy * k, sw * k, sh * k), "radius": r * k}
    return out


ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
JSON = os.path.join(ROOT, "data", "console-art.json")
SWIFT = os.path.join(ROOT, "Apple", "Parlor", "Sources", "Core", "ConsoleArtData.swift")


def check(name, s):
    x, y, w, h = s["screen"]
    assert x >= 0 and y >= 0 and x + w <= 100 and y + h <= 168, f"{name}: the picture leaves the cell"
    assert 1.0 <= w / h <= 2.5, f"{name}: the picture is {w / h:.2f} to 1"
    for layer in ("back", "front"):
        for q in s[layer]:
            for c in (q.get("f"), q.get("g"), q.get("s")):
                assert not c or not is_yellow(c), f"{name}: {c} is yellow"
            x0, y0, x1, y1 = bounds([q])
            assert x0 >= -1 and y0 >= -.6 and x1 <= 101 and y1 <= 168.6, f"{name}: a part leaves the cell {x0, y0, x1, y1}"
            opaque = len(q.get("f", q.get("s"))) == 7
            if layer == "front" and opaque:
                assert y0 >= y + h - .3 or y1 <= y + .3 or x0 >= x + w or x1 <= x, f"{name}: a part covers the picture {x0, y0, x1, y1}"


def document():
    sets = {}
    for name, s in build().items():
        check(name, s)

        def pack(q):
            d = d_of(q["p"], short=True)
            if "s" in q:
                return [d, q["s"], float(fmt(q["w"]))]
            return [d, q["f"], q["g"]] if "g" in q else [d, q["f"]]
        def merge(parts):
            """Neighbours of one flat, opaque colour (grille dots, vents) become one path."""
            out = []
            for q in map(pack, parts):
                if out and len(q) == 2 and len(out[-1]) == 2 and q[1] == out[-1][1] and len(q[1]) == 7:
                    out[-1][0] += q[0]
                else:
                    out.append(q)
            return out
        sets[name] = {"screen": [float(fmt(v)) for v in s["screen"]], "radius": float(fmt(s["radius"])), "back": merge(s["back"]), "front": merge(s["front"])}
    lines = [f' "{k}": ' + json.dumps(v, separators=(",", ":")) for k, v in sets.items()]
    return "{\n" + ",\n".join(lines) + "\n}\n"


def swift(doc):
    return ("// SPDX-License-Identifier: AGPL-3.0-or-later\n// Generated by scripts/console-art/gen.py. Do not edit; the same text is data/console-art.json.\n"
            "// swiftlint:disable all\nenum ConsoleArtData {\n    static let json = #\"\"\"\n" + doc + "\"\"\"#\n}\n")


if __name__ == "__main__":
    doc = document()
    want = {JSON: doc, SWIFT: swift(doc)}
    if "--check" in sys.argv:
        stale = [f for f, t in want.items() if not os.path.exists(f) or open(f).read() != t]
        if stale:
            sys.exit("stale, run scripts/console-art/gen.py: " + ", ".join(os.path.relpath(f, ROOT) for f in stale))
        print("console art is up to date")
    else:
        for f, t in want.items():
            open(f, "w").write(t)
            print("wrote", os.path.relpath(f, ROOT), len(t))
