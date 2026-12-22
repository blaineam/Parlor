# SPDX-License-Identifier: AGPL-3.0-or-later
"""The ten handhelds, each in its own grid: the body is 100 wide and `y` runs down from its top edge. Positions were measured from photos
(docs/CONSOLE-SHAPES.md). Every function draws the machine and returns (screen rect, screen radius) for the cover; logos, wordmarks and
printed words are left out."""
import math

from art import P, Pen, alpha, cross, dark, ell, light, mix, pill, poly, rot, rr

GLASS = "#0A0A0E"


def dcross(g: Pen, cx, cy, span, arm, c, well=0, arrows=True):
    if well:
        g.fill(ell(cx, cy, well), alpha("#000000", .2), alpha("#FFFFFF", .16))
    a, h = span / 2, arm / 2
    g.fill(cross(cx, cy + .5, a, h, arm * .22), alpha("#000000", .35))
    g.fill(cross(cx, cy, a, h, arm * .22), light(c, .2), dark(c, .12))
    g.line(cross(cx, cy, a, h, arm * .22), dark(c, .5), .45)
    g.fill(ell(cx, cy, arm * .3), dark(c, .28), light(c, .06))
    if arrows:
        for k in range(4):
            t = arm * .22
            g.fill(rot(poly([(cx - t, cy - a + arm * .72), (cx, cy - a + arm * .3), (cx + t, cy - a + arm * .72)]), 90 * k, cx, cy), dark(c, .35))


def shell(g: Pen, path, c, clear=False):
    g.fill(path, light(c, .2), dark(c, .14))
    if clear:
        g.fill(path, alpha("#FFFFFF", .16), alpha("#FFFFFF", 0))
    g.line(path, dark(c, .55), .8)


def lens_glare(front: Pen, x, y, w, h):
    front.fill(P(f"M{x + 1} {y + 1} L{x + w * .46} {y + 1} L{x + w * .24} {y + h * .6} L{x + 1} {y + h * .72} Z"), alpha("#FFFFFF", .15), alpha("#FFFFFF", .02))


def slot(g: Pen, x0, y0, x1, y1, w, c="#1A1A1F"):
    g.line(P(f"M{x0} {y0} L{x1} {y1}"), c, w * g.s)


def gb(g: Pen, f: Pen):
    C = "#C6C4C4"
    shell(g, rr(0, 0, 100, 164.4, [3, 3, 21, 3]), C)
    g.line(P("M0.6 8.5 L99.4 8.5 M7.5 0.6 L7.5 8.5 M92.5 0.6 L92.5 8.5"), dark(C, .28), .5)
    g.line(P("M1.4 9.5 L98.6 9.5"), alpha("#FFFFFF", .5), .4)
    g.line(pill(20, 5, 18, 3.4), dark(C, .24), .4)
    g.part(rr(7.2, 13.5, 85.6, 64.5, [3.5, 3.5, 14, 3.5]), "#84828B", lift=.06, drop=.12, w=.5)
    for y, c in ((17, "#A33E70"), (18.8, "#4A3C86")):
        for x0, x1 in ((10.5, 33), (79, 89.5)):
            slot(g, x0, y, x1, y, .8, c)
    g.fill(rr(36.5, 16.9, 39, 1.8, .6), alpha("#FFFFFF", .55))
    g.fill(ell(13.4, 38.5, 2), "#3B1016")
    g.fill(ell(13.4, 38.5, 1.5), "#FF4B55")
    g.fill(rr(9.8, 43, 8, 1.3, .4), alpha("#FFFFFF", .5))
    g.fill(rr(21.8, 20.3, 56.4, 51.4, 1), GLASS)
    g.fill(rr(8, 81.6, 30, 3.4, 1), alpha("#4A3C86", .75))           # where the maker's name was: a plain bar
    dcross(g, 20.8, 112.5, 25, 8.6, "#2B2D30", well=0)
    g.fill(pill(79, 110.2, 34, 16.6, -25), dark(C, .1), light(C, .1))
    for x, y in ((70.8, 114), (87, 106.3)):
        g.dot(x, y, 6.4, "#9E2158", w=.5)
    for x in (36.5, 53.8):
        g.fill(pill(x, 136, 15, 6.2, -28), dark(C, .12))
        g.fill(pill(x, 136, 12, 3.6, -28), "#8E8B92", "#69666F")
        g.line(pill(x, 136, 12, 3.6, -28), "#4A4850", .35)
    for k in range(6):
        x, y = 62.8 + 4.9 * k, 146 - 2.75 * k
        slot(g, x, y, x + 8, y + 14, 2.1, dark(C, .24) if k == 0 else "#2B2A2E")
    g.line(pill(45.2, 159, 15, 3.4), dark(C, .22), .4)
    lens_glare(f, 23, 21.5, 54, 49)
    return (23, 21.5, 54, 49), 1


def gbc(g: Pen, f: Pen):
    C = "#7B5CC0"
    shell(g, P("M5 0 L95 0 Q100 0 100 5 L100 153 Q100 160.5 92 162.6 C74 167 62 169 50 169 C38 169 26 167 8 162.6 Q0 160.5 0 153 L0 5 Q0 0 5 0 Z"), C, clear=True)
    g.fill(rr(37, 1.6, 34, 3.4, 1.2), "#4A1426")
    lens = P("M9 7.5 L91.5 7.5 Q94.5 7.5 94.5 10.5 L95.4 79.5 Q95.4 82.6 92.4 82.9 C76 84.8 62 85.4 50 85.4 C38 85.4 24 84.8 7.6 82.9 Q4.6 82.6 4.6 79.5 L5.8 10.5 Q6 7.5 9 7.5 Z")
    g.fill(lens, "#33343A", "#212227")
    g.line(lens, "#15151A", .5)
    g.fill(ell(8.9, 31.4, 1.7), "#3B1016")
    g.fill(ell(8.9, 31.4, 1.2), "#FF4B55")
    for k in range(3):
        g.line(P(f"M{11.8 + k * 2} {29.4 - k * .4} Q{13 + k * 2.2} 31.4 {11.8 + k * 2} {33.4 + k * .4}"), alpha("#FFFFFF", .5), .35)
    for k, c in enumerate(("#E0424C", "#8A5CE0", "#3FBF7A", "#4A7FE8", "#E05AA0")):
        g.fill(rr(37 + k * 5.4, 75, 4, 2.4, .7), c)
    g.fill(rr(19.4, 14.7, 61.2, 54.2, 1), GLASS)
    g.line(pill(50, 95, 27, 6), dark(C, .24), .45)
    dcross(g, 20.6, 113.2, 24.5, 8.4, "#3A3D47", well=17)
    for x, y in ((67, 116), (85.4, 110.5)):
        g.fill(ell(x, y, 7.6), alpha("#000000", .16))
        g.dot(x, y, 6.1, "#3A3D47", w=.5)
    for x in (41.2, 56.4):
        g.fill(ell(x, 141.5, 6.7, 4.2), alpha("#000000", .2))
        g.fill(ell(x, 141.5, 4.8, 2), "#4A4D58", "#2B2D35")
    for r in range(8):
        for c in range(8):
            x, y = 82.4 + (c - 3.5 + (.5 if r % 2 else 0)) * 2.9, 148.4 + (r - 3.5) * 2.6
            if math.dist((x, y), (82.4, 148.4)) < 10.6:
                g.fill(ell(x, y, .85), "#2B1F48")
    lens_glare(f, 20.7, 16, 58.6, 51.6)
    return (20.7, 16, 58.6, 51.6), 1


def gba(g: Pen, f: Pen):
    C, S = "#6253B0", "#CFCFD6"
    out = P("M20 2.4 L27 .3 Q28 0 30 0 L70 0 Q72 0 73 .3 L80 2.4 L88 3.8 Q95 4.6 96.6 8.4 C98.6 18 100 30 100 40 Q100 49 92 50.6 L80 51.6 C72 54.6 68 56.7 62 56.7 L38 56.7 C32 56.7 28 54.6 20 51.6 L8 50.6 Q0 49 0 40 C0 30 1.4 18 3.4 8.4 Q5 4.6 12 3.8 Z")
    shell(g, out, S)
    face = P("M20 2.6 L27 .4 Q28 0 30 0 L70 0 Q72 0 73 .4 L80 2.6 C86 4 89.6 6.6 94 8.4 C96 18 97 30 96.6 41 Q96 48.6 90 49.6 L80 51.4 C72 54.6 68 56.6 62 56.6 L38 56.6 C32 56.6 28 54.6 20 51.4 L10 49.6 Q4 48.6 3.4 41 C3 30 4 18 6 8.4 C10.4 6.6 14 4 20 2.6 Z")
    shell(g, face, C)
    for m in (lambda p: p, lambda p: p.map(lambda x, y: (100 - x, y))):
        g.line(m(P("M20.6 2.6 C15 3.6 11 6 6.2 8.2")), dark(S, .5), .6)
    lens = P("M29 7.4 C40 5.4 60 5.4 71 7.4 Q75 8 75.4 12 C76.4 24 76.8 32 76.4 42 Q76.2 46.4 72 47.4 C60 50.8 40 50.8 28 47.4 Q23.8 46.4 23.6 42 C23.2 32 23.6 24 24.6 12 Q25 8 29 7.4 Z")
    g.fill(lens, "#2B2C33", "#17171C")
    g.line(lens, "#101014", .5)
    g.fill(rr(27.6, 10.9, 44.8, 30.4, .8), GLASS)
    g.fill(rr(40, 44.3, 20, 1.7, .6), alpha("#FFFFFF", .5))
    g.line(pill(50, 3, 12, 2.6), dark(C, .26), .35)
    dcross(g, 13.6, 22.8, 14, 5, S, well=9)
    for y in (36.4, 42.2):
        g.fill(pill(14.6, y - .5, 10.5, 3, 13), alpha("#000000", .2))
        g.dot(18.6, y, 1.6, S, w=.3)
    for x, y in ((80.9, 24.8), (89.6, 21.7)):
        g.fill(ell(x, y, 4.5), alpha("#000000", .18))
        g.dot(x, y, 3.5, S, w=.4)
    g.fill(ell(80.9, 11.4, .9), "#45E08A")
    for k in range(5):
        y = 36.6 + k * 2.1
        slot(g, 79, y, 88.6, y - 2.4, .8, "#241C48")
    lens_glare(f, 28.4, 11.8, 43.2, 28.8)
    return (28.4, 11.8, 43.2, 28.8), .5


def ds(g: Pen, f: Pen):
    C = "#3A3B42"
    shell(g, rr(0, 0, 100, 49.6, [4.4, 4.4, 1.6, 1.6]), C)
    shell(g, rr(0, 56.6, 100, 51.8, [1.6, 1.6, 4.4, 4.4]), C)
    g.part(rr(0, 49.4, 10.6, 7.6, 1.2), light(C, .06), w=.5)
    g.part(rr(11, 49.4, 75.6, 7.6, 1.2), light(C, .1), w=.5)
    g.part(rr(87, 49.4, 13, 7.6, 1.2), light(C, .06), w=.5)
    slot(g, 49, 52, 49, 54.4, .8, "#0C0C10")
    g.fill(rr(92, 52, 1.5, 2.6, .5), "#45E08A")
    g.fill(rr(95, 52, 1.5, 2.6, .5), "#5B3A34")
    for y0, h in ((5.8, 40.2), (60.5, 40.3)):
        g.fill(rr(24, y0, 52, h, 1.2), "#1C1C21", "#26272D")
        g.line(rr(24, y0, 52, h, 1.2), "#0E0E12", .5)
    g.fill(rr(25.8, 7.6, 48.4, 36.8, .8), GLASS)
    g.fill(rr(26.2, 63.2, 47.6, 35.4, .8), "#2C3A6B", "#171B38")
    g.fill(P("M26.8 64 L46 64 L37 86 L26.8 89 Z"), alpha("#FFFFFF", .12), alpha("#FFFFFF", .02))
    for k in range(3):
        g.line(rr(33 + k * 12, 88, 10, 6.4, 1.4), alpha("#A9C4FF", .5), .5)
    for x in (8.1, 11.9, 15.7, 84.3, 88.1, 91.9):
        for y in (24.6, 28.4):
            g.fill(ell(x, y, .75), "#0C0C10")
    dcross(g, 12.2, 77, 14.2, 4.8, "#50525C", well=8.6, arrows=False)
    for k in range(4):
        g.line(rot(P("M12.2 71.4 L12.2 73"), 90 * k, 12.2, 77), "#D9DBE3", .4)
    for x, y in ((88, 69.2), (94, 75.3), (88, 81.4), (82, 75.3)):
        g.dot(x, y, 2.9, "#50525C", w=.4)
        g.fill(ell(x, y, .7), "#E4E6EE")
    for y in (93.4, 99.4):
        g.dot(82, y, 1.4, "#50525C", w=.3)
        g.fill(rr(85, y - .6, 7, 1.2, .4), alpha("#E4E6EE", .6))
    lens_glare(f, 26.6, 8.4, 46.8, 35.2)
    return (26.6, 8.4, 46.8, 35.2), .5


def psp(g: Pen, f: Pen):
    C = "#24252B"
    rim = P("M6 6 L94 6 C99 10 100 16 100 21 C100 28 98.6 34 95.6 39.6 L83 41 L82 44.4 L18 44.4 L17 41 L4.4 39.6 C1.4 34 0 28 0 21 C0 16 1 10 6 6 Z")
    g.fill(rim, "#8E929E", "#D9DCE4")
    g.line(rim, "#4A4C57", .5)
    for x in (6.6, 84.4):
        g.part(P(f"M{x} 6.4 L{x + (2.4 if x < 50 else 0)} 1.6 L{x + (9 if x < 50 else 6.6)} 1.6 L{x + 9} 6.4 Z"), "#A9AEBB", w=.4)
    body = P("M17 0 L83 0 L86.4 3.4 C91 3.2 94 3.8 95.4 5.4 C98.6 9 100 15 100 20.4 C100 27 98.6 33 96 38 Q95 39.6 93 39.7 L84 40 L82.6 42.8 L17.4 42.8 L16 40 L7 39.7 Q5 39.6 4 38 C1.4 33 0 27 0 20.4 C0 15 1.4 9 4.6 5.4 C6 3.8 9 3.2 13.6 3.4 Z")
    g.fill(body, light(C, .22), dark(C, .3))
    g.line(body, "#0A0A0D", .6)
    g.line(P("M18 .9 L82 .9"), alpha("#FFFFFF", .35), .5)
    g.fill(rr(20.4, 2.6, 59.2, 34.6, .9), GLASS)
    for cx, r in ((11.2, 7.9), (88.8, 8.8)):
        g.line(ell(cx, 19, r), "#4A4C57", .35)
    for k in range(4):
        key = rot(poly([(8.8, 11.2), (13.6, 11.2), (13.6, 15), (11.2, 17.4), (8.8, 15)], [.9, .9, .3, .3, .3]), 90 * k, 11.2, 19)
        g.fill(key, "#4A4C57", "#2B2C33")
        g.line(key, "#0C0C10", .4)
        g.line(rot(poly([(10.2, 13.8), (11.2, 12.4), (12.2, 13.8)]), 90 * k, 11.2, 19), "#A9AEBB", .3)
    g.fill(ell(11.3, 32.8, 4.2), "#0C0C10")
    g.fill(ell(11.3, 32.8, 3.4), "#50525C", "#2B2C33")
    for k in range(-2, 3):
        g.line(P(f"M{11.3 + k} {30.6 + abs(k) * .4} L{11.3 + k} {35 - abs(k) * .4} M{9.1 + abs(k) * .4} {32.8 + k} L{13.5 - abs(k) * .4} {32.8 + k}"), "#1A1A1F", .22)
    pts = ((88.8, 13), (94.8, 19), (88.8, 25), (82.8, 19))
    for x, y in pts:
        g.dot(x, y, 2.8, "#33343C", w=.4)
    S = "#B9BDC9"
    g.line(poly([(87.5, 13.8), (88.8, 11.6), (90.1, 13.8)]), S, .35)
    g.line(ell(94.8, 19, 1.3), S, .35)
    g.line(P("M87.8 24 L89.8 26 M89.8 24 L87.8 26"), S, .35)
    g.line(rr(81.7, 17.9, 2.2, 2.2, .1), S, .35)
    for x in (21.7, 71.5, 78):
        g.fill(P(f"M{x - 2.6} 38.9 L{x + 2.6} 38.9 C{x + 2.2} 41.8 {x - 2.2} 41.8 {x - 2.6} 38.9 Z"), "#6A6D79", "#3A3B43")
    for x in (29.1, 35.8, 60.8, 65.2):
        g.fill(ell(x, 40.1, 1.2), "#6A6D79", "#3A3B43")
    g.fill(rr(45, 39.4, 10, 1.3, .5), alpha("#FFFFFF", .4))
    for x in (17.2, 82.8):
        g.fill(pill(x, 37.6, 2.4, 1), "#050507")
    g.fill(ell(96.6, 30.6, .7), "#45E08A")
    lens_glare(f, 21.2, 3.4, 57.6, 32.8)
    return (21.2, 3.4, 57.6, 32.8), .3


def gg(g: Pen, f: Pen):
    C = "#2F3036"
    out = P("M6 1.8 C28 -.6 72 -.6 94 1.8 Q97 2.2 97.6 5.4 C99.4 16 100 28 100 38 Q100 50 90 52 C68 54.6 32 54.6 10 52 Q0 50 0 38 C0 28 .6 16 2.4 5.4 Q3 2.2 6 1.8 Z")
    shell(g, out, C)
    g.line(P("M7 3 C28 .8 72 .8 93 3"), alpha("#FFFFFF", .25), .5)
    g.line(P("M13 1.6 C15 14 20 28 26 37 Q29 41 34 41.2 L66 41.2 Q70.6 41 73.6 37 C79.6 28 84 14 86 1.6"), "#131317", .8)
    lens = P("M23 3.4 L76 3.4 Q82.4 3.4 81.8 9 C80.6 18 77 28 72.6 34.6 Q69.6 38.9 64 38.9 L35.4 38.9 Q30 38.9 27 34.6 C22.6 28 18.6 18 17.6 9 Q17 3.4 23 3.4 Z")
    g.fill(lens, "#16161B", "#0A0A0D")
    g.line(lens, "#4A4B54", .45)
    g.fill(rr(30.6, 4.8, 39.2, 31, 1.2), "#6A6C75", "#4A4C55")
    for x, c in ((21.6, "#D9303E"), (24.2, "#2FA17A"), (26.8, "#3A66C9")):
        g.fill(pill(x, 9, 1.5, 3.2, 25), c)
    g.fill(ell(26.6, 16.6, 1.2), "#3B1016")
    g.fill(ell(26.6, 16.6, .8), "#FF4B55")
    g.fill(rr(73, 9, 5, 1.3, .4), alpha("#FFFFFF", .5))
    g.fill(rr(73, 11.6, 4, .8, .3), "#3FB5A5")
    g.fill(ell(10, 21.6, 8), "#17171B", "#3A3B43")
    g.fill(ell(10, 21.6, 6.4), "#3A3B43", "#1E1F24")
    g.line(ell(10, 21.6, 6.4), "#0A0A0D", .4)
    dcross(g, 10, 21.6, 11.4, 3.8, "#4A4C57", arrows=False)
    for x, y in ((83.4, 26.4), (91.2, 20.2)):
        g.fill(ell(x, y, 4.1), "#17171B")
        g.dot(x, y, 3.3, "#3F414B", w=.4)
    g.line(P("M83 21.4 L91 15.2"), alpha("#FFFFFF", .5), .35)
    g.fill(P("M85.4 8.4 C89.4 9 89.4 14.4 84 14 Z"), "#4A7FE8", "#2B55B8")
    g.line(P("M85.4 8.4 C89.4 9 89.4 14.4 84 14 Z"), "#16295C", .35)
    for r in range(5):
        for c in range(6):
            g.fill(ell(10.8 + c * 1.66, 39.4 + r * 1.72, .55), "#08080A")
    lens_glare(f, 32, 6.4, 36.4, 27.6)
    return (32, 6.4, 36.4, 27.6), .3


def lynx(g: Pen, f: Pen):
    C, O = "#5C5D63", "#E0703F"
    out = P("M12 0 L24 0 C28 .2 29 1 32 1 L68 1 C71 1 72 .2 76 0 L88 0 C96 0 100 8 100 18 C100 30 95 39.6 86 39.6 L72 39.6 L70.6 37.6 L29.4 37.6 L28 39.6 L14 39.6 C5 39.6 0 30 0 18 C0 8 4 0 12 0 Z")
    shell(g, out, C)
    g.line(P("M12 1.2 L24 1.2 C28 1.4 29 2.2 32 2.2 L68 2.2 C71 2.2 72 1.4 76 1.2 L88 1.2"), alpha("#FFFFFF", .35), .45)
    g.part(rr(28.3, 3.6, 43.4, 28.4, 1.6), "#4A4B52", w=.45)
    for x in (30.6, 69.4):
        for y in (5.4, 30.2):
            g.fill(ell(x, y, .6), "#1E1F23")
    g.fill(rr(33, 5, 32.4, 25.4, .5), "#0B0B0E")
    g.fill(rr(42, 6.2, 15, 1.4, .4), O)
    g.fill(ell(15.9, 19, 8.8), "#1A1A1F", "#3A3B42")
    g.fill(ell(15.9, 19, 6.2), "#33343B", "#1A1A1F")
    dcross(g, 15.9, 19, 10.4, 3.6, "#50525C", arrows=False)
    for y in (14.7, 20.4):
        g.fill(pill(30.6, y, 1.6, 3.6), "#17171B")
    for y in (12.6, 17.8, 23):
        g.fill(pill(75.4, y, 4.4, 1.9), "#26272C")
        g.fill(rr(73.8, y - 2.4, 3.2, .8, .3), O)
    for x, y in ((82.9, 6.6), (90, 5.8), (83, 31.6), (90, 32.4)):
        g.fill(ell(x, y, 3.5), "#26272C")
        g.dot(x, y, 2.9, "#3A3B43", w=.4)
    for x, y in ((86.4, 8.6), (86.4, 29.6)):
        g.fill(ell(x, y, .7), O)
    for c in range(9):
        for r in range(9):
            if c > 6 and (r == 0 or r == 8):
                continue
            g.fill(ell(81.4 + c * 1.55, 12.2 + r * 1.75, .42), "#17171B")
    g.fill(rr(24, 35, 5, 1.1, .3), O)
    lens_glare(f, 34.4, 8.8, 29.6, 19.6)
    return (34.4, 8.8, 29.6, 19.6), .2


def wswan(g: Pen, f: Pen):
    C, S, K = "#55575F", "#DADBDF", "#D3D4CF"
    out = P("M12 0 L90 0 Q98 0 99 7 C100 16 100 30 100 40 L99.4 53 Q98.6 60 91 61 C78 61.6 64 61.4 55 61 C46 60 42 57.4 34 57 L12 57 Q4 56.6 2.4 49 C.4 42 0 36 0 30 C0 22 1 12 3.4 6 Q6 0 12 0 Z")
    shell(g, out, C, clear=True)
    for y in (8.4, 10.3, 12.2, 14.1, 16):
        slot(g, 90.4, y, 98, y, .8, "#17171B")
    lens = P("M31 3.6 L77 7.6 Q79.6 7.8 79.8 10 C81.4 22 81.4 38 79.8 49 Q79.6 51 77.4 51.2 L54 51.6 L53 49.6 Q52.6 48.8 51.6 48.8 L37 48.8 Q36 48.8 35.6 49.6 L35 52.8 L31 53 Q28.8 53 28.6 51 C26 38 26 18 28.4 6 Q28.8 3.4 31 3.6 Z")
    g.fill(lens, light(S, .3), dark(S, .12))
    g.line(lens, "#6C6F79", .5)
    g.fill(rr(56, 9.6, 18, 1.4, .4), "#8E919C")
    g.fill(rr(30.2, 12.2, 47.2, 33, .6), GLASS)
    for cy in (15, 41.4):
        cx = 14.4
        g.fill(ell(cx, cy, 11.6), "#26272C", "#3A3B43")
        for k in range(4):
            key = rot(P(f"M{cx - 3.7} {cy - 7.4} C{cx - 3.4} {cy - 9.8} {cx + 3.4} {cy - 9.8} {cx + 3.7} {cy - 7.4} C{cx + 3.6} {cy - 5} {cx + 1.4} {cy - 3} {cx} {cy - 1.9} C{cx - 1.4} {cy - 3} {cx - 3.6} {cy - 5} {cx - 3.7} {cy - 7.4} Z"), 90 * k, cx, cy)
            g.fill(key, light(K, .3), dark(K, .14))
            g.line(key, "#5B5D67", .35)
    for x, y in ((91.4, 40.4), (85.6, 47.4)):
        g.dot(x, y, 3.5, K, w=.4)
    for x in (39.8, 47.8):
        g.fill(pill(x, 52, 6.4, 2.9), light(K, .3), dark(K, .14))
        g.line(pill(x, 52, 6.4, 2.9), "#5B5D67", .35)
    lens_glare(f, 31, 13, 45.6, 31.4)
    return (31, 13, 45.6, 31.4), .3


def ngpc(g: Pen, f: Pen):
    C = "#6F95BE"
    out = P("M3 0 L97 0 Q100 0 100 3 L100 48 Q100 57 91 58.8 C74 62.2 26 62.2 9 58.8 Q0 57 0 48 L0 3 Q0 0 3 0 Z")
    shell(g, out, C)
    g.line(P("M3 50 C24 53.6 76 53.6 97 50"), alpha("#FFFFFF", .4), .6)
    g.line(P("M2.6 3 L2.6 46 M97.4 3 L97.4 46"), alpha("#FFFFFF", .3), .5)
    g.fill(rr(24.8, 2.5, 49.6, 48.6, 2.5), "#33343A", "#1D1E22")
    g.line(rr(24.8, 2.5, 49.6, 48.6, 2.5), "#101014", .5)
    g.fill(rr(29.8, 8.8, 39.8, 38, .6), GLASS)
    g.fill(rr(60, 4.8, 12, 1.5, .5), "#D9303E")
    g.fill(rr(28, 4.9, 24, 1.1, .4), alpha("#FFFFFF", .35))
    g.fill(ell(13.4, 26, 9.4), dark(C, .34), light(C, .06))
    for k in range(8):
        a = math.radians(45 * k)
        g.fill(ell(13.4 + 8.3 * math.sin(a), 26 - 8.3 * math.cos(a), .75), dark(C, .55))
    g.dot(13.4, 26, 5.8, "#3A3B43", w=.5)
    g.fill(ell(13.4, 26, 3), "#26272C", "#50525C")
    g.line(P("M76.6 31 C80 20 86 15.6 95 14.4"), alpha("#FFFFFF", .35), .5)
    for x, y in ((80.6, 27), (90, 20.4)):
        g.fill(ell(x, y, 4.8), dark(C, .26))
        g.dot(x, y, 3.9, "#3A3B43", w=.4)
    g.fill(ell(89.8, 7.4, 2.8), dark(C, .24))
    g.dot(89.8, 7.4, 1.8, "#3A3B43", w=.35)
    g.fill(pill(8.4, 10.8, 7, 3), "#3A3B43", "#1D1E22")
    g.line(P("M12 11 L16.6 11"), dark(C, .3), .35)
    g.fill(ell(18, 11, 1), "#C9303A")
    for r in range(4):
        for c in range(5):
            g.fill(ell(10 + c * 1.75, 42 + r * 1.75, .6), "#1D2A3A")
    for r in range(3):
        for c in range(3):
            g.fill(ell(79.4 + c * 5.6, 38 + r * 5, .9), light(C, .4), dark(C, .1))
    g.line(pill(49.4, 56.4, 13, 2.6), dark(C, .24), .35)
    lens_glare(f, 30.6, 9.6, 38.2, 36.4)
    return (30.6, 9.6, 38.2, 36.4), .3


def pokemini(g: Pen, f: Pen):
    C, B = "#A9BFD6", "#2F74D0"
    out = P("M19 0 L76 0 C86 0 92 5 93.4 14 C97 28 100 46 100 62 C100 84 98.6 106 96.8 118 C95.8 124.4 91 126.4 86.4 125.4 C76 123 72 116 60 115.2 L17 115 C7 114.6 1.4 108 .8 98 C0 86 0 74 0 62 C0 46 2.6 28 5.4 14 C7 5 11 0 19 0 Z")
    g.part(P("M91 4 C99 8 102 22 101 30 L95 28 Z"), B, w=.5)
    shell(g, out, C, clear=True)
    for x, y in ((27.5, 8), (67, 6), (10.6, 71), (90, 65), (15, 106), (88.6, 110)):
        g.fill(ell(x, y, 4), alpha("#FFFFFF", .22))
        g.line(ell(x, y, 4), alpha("#4A5F7A", .35), .4)
    g.fill(ell(49, 44.4, 40.6, 31.4), alpha("#FFFFFF", .4))
    g.fill(ell(49, 44.4, 38, 29), "#26272E", "#111116")
    g.line(ell(49, 44.4, 38, 29), "#0A0A0D", .5)
    g.fill(rr(22, 25.2, 54.2, 38.4, 1.6), "#050507")
    g.fill(rr(40, 19.6, 18, 2.4, 1.2), alpha("#FFFFFF", .45))
    g.fill(ell(26.4, 92.4, 17), alpha("#4A5F7A", .2))
    dcross(g, 26.4, 92.4, 27, 9.4, B)
    for x, y in ((68.3, 96.2), (85.2, 82.2)):
        g.fill(ell(x, y, 8), alpha("#4A5F7A", .25))
        g.dot(x, y, 6.4, B, w=.5)
    for y, r, w in ((87.6, 3, 5.6), (103, 1.8, 4.4)):
        g.fill(ell(51, y, w), alpha("#4A5F7A", .28))
        g.dot(51, y, r, "#8E98A8", w=.4)
    lens_glare(f, 23.4, 26.6, 51.4, 35.6)
    return (23.4, 26.6, 51.4, 35.6), 1.4


# id: (drawing, body height at 100 wide, share of the wall cell's width). The upright ones are narrower so they stand about as tall as
# their neighbours, and the smallest really is smaller.
ALL = {
    "gb": (gb, 164.4, .78), "gbc": (gbc, 169, .72), "gba": (gba, 56.7, 1), "nds": (ds, 108.4, 1), "psp": (psp, 44.4, 1),
    "gg": (gg, 54, 1), "lynx": (lynx, 39.6, 1), "wswan": (wswan, 61.4, 1), "ngpc": (ngpc, 61.5, 1), "pokemini": (pokemini, 126, .62),
}
