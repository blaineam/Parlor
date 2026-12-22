# SPDX-License-Identifier: AGPL-3.0-or-later
"""Televisions by era. Each draws with its top-left at the pen's origin, 98 grid units wide, and returns (height, screen rect, screen radius):
the game's cover goes on the screen between the back and the front layers. Generic sets: no maker, no badge."""
from art import P, Pen, alpha, dark, ell, light, pill, poly, rr

GLASS = "#08070F"
WOOD, WOOD_D = "#6B4230", "#4A2C21"


def bulge(x, y, w, h, b, r=3.0):
    """A tube's face: straight-ish edges that bow outwards by `b`, with soft corners."""
    x2, y2 = x + w, y + h
    return P(f"M{x + r} {y} C{x + w * .3} {y - b} {x + w * .7} {y - b} {x2 - r} {y} Q{x2} {y} {x2} {y + r} "
             f"C{x2 + b} {y + h * .3} {x2 + b} {y + h * .7} {x2} {y2 - r} Q{x2} {y2} {x2 - r} {y2} "
             f"C{x + w * .7} {y2 + b} {x + w * .3} {y2 + b} {x + r} {y2} Q{x} {y2} {x} {y2 - r} "
             f"C{x - b} {y + h * .7} {x - b} {y + h * .3} {x} {y + r} Q{x} {y} {x + r} {y} Z")


def glare(g: Pen, x, y, w, h, b):
    """The room light on the glass, over the picture."""
    g.fill(P(f"M{x + 2} {y + 1.5} L{x + w * .46} {y + 1 - b * .6} L{x + w * .22} {y + h * .62} L{x + 1.2} {y + h * .74} Z"), alpha("#FFFFFF", 0.13), alpha("#FFFFFF", 0.02))


def wood(back: Pen, front: Pen):
    """Late 1970s: a wood-grain cabinet, two dials over a slatted speaker on the right, rabbit ears on top."""
    g, h0 = back, 11.0
    for x2, y2 in ((23, 0.8), (76, 1.6)):
        g.line(P(f"M49 {h0 + 1} L{x2} {y2}"), "#8D919C", 1.0)
        g.fill(ell(x2, y2, 1.3), "#C9CCD4")
    g.part(P(f"M41 {h0 + .5} Q42 {h0 - 4} 49 {h0 - 4} Q56 {h0 - 4} 57 {h0 + .5} Z"), "#2B2C35")
    H = 61.0
    g.part(rr(6, h0 + H - 2, 86, 5, 1), "#1D1A20")
    g.part(rr(0, h0, 98, H, 3.2), WOOD, edge=0.55)
    for i, (y, x0, x1) in enumerate([(2.0, 6, 60), (3.0, 30, 92), (57.8, 5, 50), (58.9, 36, 93)]):
        g.line(P(f"M{x0} {h0 + y} C{x0 + 14} {h0 + y - .6} {x1 - 14} {h0 + y + .7} {x1} {h0 + y}"), alpha(WOOD_D, 0.85), 0.5)
    g.fill(rr(3.4, h0 + 4.4, 91.2, H - 8.8, 2.4), "#A7AAB3", "#7C7F8A")
    g.fill(rr(4.8, h0 + 5.8, 88.4, H - 11.6, 1.8), "#17171E")
    sx, sy, sw, sh = 7.5, h0 + 8, 63, 45
    g.fill(bulge(sx - 1, sy - 1, sw + 2, sh + 2, 1.1, 6), "#000000")
    # the control column
    g.fill(rr(74.6, h0 + 7.4, 16.4, H - 14.8, 1.4), "#3A3B45", "#24252D")
    for cy in (h0 + 14.6, h0 + 27.4):
        g.fill(ell(82.8, cy, 6), "#C3C6CE", "#83868F")
        g.fill(ell(82.8, cy, 4.7), "#2B2C35")
        for k in range(12):
            import math
            a = math.radians(k * 30)
            g.fill(ell(82.8 + 5.35 * math.cos(a), cy + 5.35 * math.sin(a), 0.28), "#23242B")
        g.fill(ell(82.8, cy, 3.5), "#D9DBE0", "#9599A3")
        g.line(P(f"M82.8 {cy - 3} L82.8 {cy + 2.6}"), "#4A4C57", 0.9)
    for k in range(6):
        g.line(P(f"M77 {h0 + 37 + k * 2.5} L88.6 {h0 + 37 + k * 2.5}"), "#0D0D13", 1.1)
    glare(front, sx, sy, sw, sh, 1.0)
    return h0 + H + 2, (sx, sy, sw, sh), 7.0


def panel(back: Pen, front: Pen):
    """Mid 1980s: a charcoal plastic box, channel digits, a keypad and rocker buttons beside the screen, one aerial."""
    g, h0 = back, 9.0
    g.line(P(f"M80 {h0 + 1} L95 0.8"), "#8D919C", 0.9)
    g.fill(ell(95, 0.9, 1.1), "#C9CCD4")
    H = 62.0
    g.part(rr(9, h0 + H - 1.5, 80, 4, 1), "#17181E")
    g.part(rr(0, h0, 98, H, 2.6), "#4B4D58", edge=0.6)
    g.line(P(f"M3 {h0 + 1.2} L95 {h0 + 1.2}"), alpha("#FFFFFF", 0.35), 0.6)
    g.fill(rr(2.6, h0 + 3, 92.8, H - 6, 1.8), "#1B1C23", "#121218")
    sx, sy, sw, sh = 6.5, h0 + 6.6, 67, 48.6
    g.fill(bulge(sx - 1, sy - 1, sw + 2, sh + 2, .9, 5), "#000000")
    x = 78.4
    g.fill(rr(x, h0 + 7, 14.4, 6.4, .8), "#050508")
    for dx in (3.6, 8.2):   # green channel digits
        g.line(P(f"M{x + dx} {h0 + 8.6} L{x + dx + 2} {h0 + 8.6} L{x + dx + 2} {h0 + 11.8}"), "#4BE08A", 0.7)
    for r in range(4):
        for c in range(3):
            g.fill(rr(x + .3 + c * 4.9, h0 + 15.6 + r * 3.1, 4, 2.2, .5), "#5B5E6A", "#3C3E48")
    for k, c in enumerate(("#6C6F7B", "#6C6F7B")):
        g.fill(rr(x + .3 + k * 7.4, h0 + 29, 6.4, 5, .8), c, "#454752")
        g.fill(poly([(x + 3.5 + k * 7.4, h0 + 29.9), (x + 4.8 + k * 7.4, h0 + 31.3), (x + 2.2 + k * 7.4, h0 + 31.3)]), "#D9DCE4")
    for k in range(9):
        g.line(P(f"M{x + .4} {h0 + 37 + k * 2.1} L{x + 14} {h0 + 37 + k * 2.1}"), "#33353F", 0.8)
    glare(front, sx, sy, sw, sh, 0.9)
    return h0 + H + 2, (sx, sy, sw, sh), 5.0


def curved(back: Pen, front: Pen):
    """Early 1990s: a big black set, curved glass across the front, two speakers and a row of small buttons under it."""
    g, H = back, 70.0
    g.part(P(f"M12 {H - 2} L86 {H - 2} L83 {H + 2.2} L15 {H + 2.2} Z"), "#14141A")
    g.part(P(f"M5 0 C30 -1 68 -1 93 0 Q98 .2 98 5 L97.4 {H - 6} Q97 {H} 91 {H} L7 {H} Q1 {H} .6 {H - 6} L0 5 Q0 .2 5 0 Z"), "#2A2B34", edge=0.65)
    g.line(P("M6 1.3 C30 .4 68 .4 92 1.3"), alpha("#FFFFFF", 0.3), 0.6)
    g.fill(rr(3.4, 3.2, 91.2, 55, 4.6), "#121218", "#0B0B10")
    sx, sy, sw, sh = 11, 5.8, 76, 50
    g.fill(bulge(sx - 1.2, sy - 1, sw + 2.4, sh + 2, 1.0, 6), "#000000")
    for x0 in (5.5, 67.5):
        g.fill(rr(x0, 60.4, 25, 6.8, 1), "#1A1A21")
        for r in range(3):
            for c in range(11):
                g.fill(ell(x0 + 1.9 + c * 2.1, 61.9 + r * 1.9, .5), "#4A4C58")
    g.fill(rr(33, 60.6, 32, 6.4, 1.2), "#0A0A0F", "#1D1E26")
    for k in range(5):
        g.fill(ell(43 + k * 4.2, 63.8, 1.15), "#8F93A0", "#5B5E6A")
    g.fill(ell(37, 63.8, 1.7), "#5B5E6A", "#33353F")
    g.fill(ell(62.4, 63.8, .75), "#FF4B55")
    glare(front, sx, sy, sw, sh, 1.0)
    return H + 2.2, (sx, sy, sw, sh), 6.0


def flat(back: Pen, front: Pen):
    """Late 1990s: a silver set with dead flat glass, a tall speaker down each side and a flap over the front inputs."""
    g, H, S = back, 66.0, "#B9BDC8"
    g.part(P(f"M10 {H - 2} L88 {H - 2} L91 {H + 3.4} L7 {H + 3.4} Z"), "#7E828F")
    g.part(rr(0, 0, 98, H, [3.4, 3.4, 5, 5]), S, edge=0.6)
    g.line(P("M4 1.2 L94 1.2"), alpha("#FFFFFF", 0.75), 0.7)
    for x0 in (2.6, 87.4):
        g.fill(rr(x0, 4, 8, 50, 2), "#8B8F9C", "#767A87")
        for r in range(17):
            for c in range(3):
                g.fill(ell(x0 + 2 + c * 2, 6.6 + r * 2.8, .5), "#4A4D59")
    g.fill(rr(12.6, 3.2, 72.8, 54.4, 1.6), "#1A1B22", "#0E0E13")
    sx, sy, sw, sh = 14.6, 5.2, 68.8, 50.4
    g.fill(rr(sx - .6, sy - .6, sw + 1.2, sh + 1.2, .8), "#000000")
    g.fill(rr(34, 59.6, 30, 4.4, .9), "#A3A7B4", "#8E92A0")
    g.line(rr(34, 59.6, 30, 4.4, .9), "#6C707D", 0.4)
    g.line(P("M47 63 L51 63"), "#5B5E6A", 0.6)
    g.dot(76, 61.8, 1.9, "#D5D8E0")
    g.fill(ell(70.6, 61.8, .7), "#FF4B55")
    g.fill(rr(21, 60.6, 7, 2.4, .6), "#2A1D28")
    glare(front, sx, sy, sw, sh, 0)
    return H + 3.4, (sx, sy, sw, sh), 1.2


def monitor(back: Pen, front: Pen):
    """Around 2000: a putty-grey computer tube on a tilt stand, a browser window round the game."""
    g, H, S = back, 72.0, "#C9CBD2"
    g.part(P(f"M35 {H - 2} L63 {H - 2} L66 {H + 6} L32 {H + 6} Z"), dark(S, .28))
    g.part(ell(49, H + 7.4, 28, 3.2), S)
    g.part(P(f"M6 0 L92 0 Q97 0 97 5 L95.4 {H - 5} Q95 {H} 90 {H} L8 {H} Q3 {H} 2.6 {H - 5} L1 5 Q1 0 6 0 Z"), S, edge=0.6)
    g.line(P("M7 1.3 L91 1.3"), alpha("#FFFFFF", 0.8), 0.7)
    g.fill(rr(7, 5, 84, 59, 3.4), "#8D909B", "#A9ACB6")
    g.fill(bulge(9.4, 7.4, 79.2, 54.2, .7, 3), "#000000")
    x, y, w = 11, 9, 76
    g.fill(rr(x, y, w, 51, 1), "#DCDFE8")
    g.fill(rr(x, y, w, 4.4, [1, 1, 0, 0]), "#5277D6", "#355BB8")
    for k, c in enumerate(("#FF6B6B", "#E9ECF4", "#E9ECF4")):
        g.fill(rr(x + w - 4.2 - k * 3.8, y + .8, 2.8, 2.8, .5), c)
    g.fill(rr(x + 1.4, y + 1.2, 18, 1.8, .9), alpha("#FFFFFF", .55))
    for k in range(3):
        g.fill(ell(x + 3 + k * 4, y + 6.7, 1.3), "#8A93A9")
    g.fill(rr(x + 16, y + 5.3, w - 19, 2.8, .6), "#FFFFFF")
    g.line(P(f"M{x + 18} {y + 6.7} L{x + 40} {y + 6.7}"), "#A9B0C2", .7)
    for k in range(3):
        g.fill(ell(62 + k * 4, 67.9, 1), "#9A9DA8")
    g.dot(80, 67.9, 1.7, "#B4B7C0")
    g.fill(ell(86, 67.9, .7), "#3FE08F")
    sx, sy, sw, sh = x + 1.2, y + 9.2, w - 2.4, 40.8
    glare(front, sx, sy, sw, sh, 0.4)
    return H + 10, (sx, sy, sw, sh), 0.6


STYLES = {"wood": wood, "panel": panel, "curved": curved, "flat": flat, "monitor": monitor}
