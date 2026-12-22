# SPDX-License-Identifier: AGPL-3.0-or-later
"""Drawing kit for the library wall's console sets (see gen.py). Pure Python, no packages.

Everything ends up as filled or stroked paths made of M, L, C and Z only, in the wall cell's 100 x 168 design grid, so the Apple app
(SwiftUI Canvas), the Windows and Linux app (egui) and the review renderer (SVG) draw exactly the same picture."""
import colorsys
import math
import re

K = 0.5522847498  # circle to bezier


def clamp(v):
    return max(0, min(255, round(v)))


def rgb(h):
    h = h.lstrip("#")
    return tuple(int(h[i:i + 2], 16) for i in (0, 2, 4))


def hexs(c):
    return "#%02X%02X%02X" % tuple(clamp(v) for v in c)


def mix(a, b, t):
    a, b = rgb(a), rgb(b)
    return hexs([a[i] + (b[i] - a[i]) * t for i in range(3)])


def light(c, t=0.12):
    return mix(c, "#FFFFFF", t)


def dark(c, t=0.2):
    return mix(c, "#05040C", t)


def alpha(c, a):
    return hexs(rgb(c)) + "%02X" % clamp(a * 255)


def is_yellow(h):
    """The design rule (docs/UX.md): no yellow, gold or amber. Same hue window as the unit tests."""
    r, g, b = [v / 255 for v in rgb(h[:7])]
    hue, _, s = colorsys.rgb_to_hls(r, g, b)
    return s > 0.18 and max(r, g, b) - min(r, g, b) > 0.08 and 38 <= hue * 360 <= 75


class Path:
    """A list of (cmd, [points]) with only M, L, C, Z."""

    def __init__(self, segs, e=None):
        self.segs, self.e = segs, e      # `e` = (cx, cy, rx, ry) for an upright ellipse, written in short form

    def map(self, f):
        return Path([(c, [f(*p) for p in pts]) for c, pts in self.segs])


def P(d):
    """An SVG-like path string with absolute M L H V C Q Z."""
    tok = re.findall(r"[MLHVCQZ]|-?\d*\.?\d+", d)
    segs, i, cur, cmd = [], 0, (0, 0), None

    def num():
        nonlocal i
        v = float(tok[i])
        i += 1
        return v
    while i < len(tok):
        if tok[i].isalpha():
            cmd = tok[i]
            i += 1
            if cmd == "Z":
                segs.append(("Z", []))
                continue
        if cmd == "M":
            cur = (num(), num())
            segs.append(("M", [cur]))
            cmd = "L"
        elif cmd == "L":
            cur = (num(), num())
            segs.append(("L", [cur]))
        elif cmd == "H":
            cur = (num(), cur[1])
            segs.append(("L", [cur]))
        elif cmd == "V":
            cur = (cur[0], num())
            segs.append(("L", [cur]))
        elif cmd == "C":
            a, b, c = (num(), num()), (num(), num()), (num(), num())
            segs.append(("C", [a, b, c]))
            cur = c
        elif cmd == "Q":
            q, c = (num(), num()), (num(), num())
            a = (cur[0] + 2 / 3 * (q[0] - cur[0]), cur[1] + 2 / 3 * (q[1] - cur[1]))
            b = (c[0] + 2 / 3 * (q[0] - c[0]), c[1] + 2 / 3 * (q[1] - c[1]))
            segs.append(("C", [a, b, c]))
            cur = c
    return Path(segs)


def ell(cx, cy, rx, ry=None):
    ry = rx if ry is None else ry
    a, b = rx * K, ry * K
    return Path([("M", [(cx - rx, cy)]), ("C", [(cx - rx, cy - b), (cx - a, cy - ry), (cx, cy - ry)]),
                 ("C", [(cx + a, cy - ry), (cx + rx, cy - b), (cx + rx, cy)]), ("C", [(cx + rx, cy + b), (cx + a, cy + ry), (cx, cy + ry)]),
                 ("C", [(cx - a, cy + ry), (cx - rx, cy + b), (cx - rx, cy)]), ("Z", [])], (cx, cy, rx, ry))


def poly(pts, r=0):
    """A polygon; `r` rounds every corner (a number, or one per corner)."""
    n = len(pts)
    rs = r if isinstance(r, (list, tuple)) else [r] * n
    segs = []
    for i in range(n):
        p0, p, p1 = pts[i - 1], pts[i], pts[(i + 1) % n]
        d0, d1 = math.dist(p, p0), math.dist(p, p1)
        k = min(rs[i], d0 / 2, d1 / 2)
        if k < 0.01:
            segs.append(("L", [p]))
            continue
        a = (p[0] + (p0[0] - p[0]) * k / d0, p[1] + (p0[1] - p[1]) * k / d0)
        b = (p[0] + (p1[0] - p[0]) * k / d1, p[1] + (p1[1] - p[1]) * k / d1)
        segs.append(("L", [a]))
        segs.append(("C", [(a[0] + (p[0] - a[0]) * K, a[1] + (p[1] - a[1]) * K), (b[0] + (p[0] - b[0]) * K, b[1] + (p[1] - b[1]) * K), b]))
    segs[0] = ("M", segs[0][1]) if segs[0][0] == "L" else segs[0]
    return Path(segs + [("Z", [])])


def rr(x, y, w, h, r=0):
    """A rounded rectangle; `r` is one radius or [tl, tr, br, bl]."""
    return poly([(x, y), (x + w, y), (x + w, y + h), (x, y + h)], r)


def rot(path, deg, cx, cy):
    s, c = math.sin(math.radians(deg)), math.cos(math.radians(deg))
    return path.map(lambda x, y: (cx + (x - cx) * c - (y - cy) * s, cy + (x - cx) * s + (y - cy) * c))


def pill(cx, cy, w, h, deg=0):
    return rot(rr(cx - w / 2, cy - h / 2, w, h, min(w, h) / 2), deg, cx, cy)


def cross(cx, cy, arm, half, r=0.6):
    a, b = arm, half
    return poly([(cx - b, cy - a), (cx + b, cy - a), (cx + b, cy - b), (cx + a, cy - b), (cx + a, cy + b), (cx + b, cy + b),
                 (cx + b, cy + a), (cx - b, cy + a), (cx - b, cy + b), (cx - a, cy + b), (cx - a, cy - b), (cx - b, cy - b)],
                [r, r, 0, r, r, 0, r, r, 0, r, r, 0])


class Art:
    """Collects parts. `at(x, y, scale)` returns a pen that draws in its own coordinates (for example millimetres)."""

    def __init__(self):
        self.parts = []

    def at(self, x=0, y=0, s=1.0, sy=None):
        return Pen(self, x, y, s, s if sy is None else sy)


class Pen:
    def __init__(self, art, x, y, s, sy):
        self.art, self.x, self.y, self.s, self.sy = art, x, y, s, sy

    def _t(self, path):
        if path.e:
            cx, cy, rx, ry = path.e
            return ell(self.x + cx * self.s, self.y + cy * self.sy, rx * self.s, ry * self.sy)
        return path.map(lambda x, y: (self.x + x * self.s, self.y + y * self.sy))

    def fill(self, path, c, to=None):
        """A flat fill, or a top-to-bottom gradient from `c` to `to`."""
        self.art.parts.append({"p": self._t(path), "f": c, **({"g": to} if to else {})})

    def line(self, path, c, w=0.5):
        """A round-ended stroke; `w` in grid units, whatever the pen's scale."""
        self.art.parts.append({"p": self._t(path), "s": c, "w": w})

    def part(self, path, c, edge=0.42, w=0.55, lift=0.13, drop=0.14):
        """A moulded plastic part: soft light from above and the cartoon's dark outline."""
        self.fill(path, light(c, lift), dark(c, drop))
        self.line(path, dark(c, edge), w)

    def dot(self, cx, cy, r, c, w=0.4):
        """A raised button: base, dome and a glint."""
        self.fill(ell(cx, cy, r), light(c, 0.16), dark(c, 0.16))
        self.line(ell(cx, cy, r), dark(c, 0.5), w)
        self.fill(ell(cx - r * 0.28, cy - r * 0.38, r * 0.34, r * 0.22), alpha("#FFFFFF", 0.45))

    def shadow(self, cx, cy, rx, ry):
        self.fill(ell(cx, cy, rx, ry), alpha("#000000", 0.32))


# MARK: output

def fmt(v):
    s = "%.2f" % v
    s = s.rstrip("0").rstrip(".")
    return "0" if s in ("-0", "") else s


def d_of(path, short=False):
    if short and path.e:
        return "E" + " ".join(fmt(v) for v in path.e)
    out = []
    for c, pts in path.segs:
        out.append(c + " ".join(fmt(v) for p in pts for v in p))
    return "".join(out)


def bounds(parts):
    xs, ys = [], []
    for q in parts:
        for _, pts in q["p"].segs:
            for x, y in pts:
                xs.append(x)
                ys.append(y)
    return min(xs), min(ys), max(xs), max(ys)
