# SPDX-License-Identifier: AGPL-3.0-or-later
import math

from art import P, Pen, alpha, cross, dark, ell, light, pill, poly, rot, rr


# MARK: grey disc machine, 1994

def psx_console(g: Pen):
    """275 x 190 x 55 mm: a flat pale slab, the big round lid, power and open on the front corners, two bays with a card slot over each port."""
    S = "#C3C4C9"
    g.fill(rr(4, 40, 88, 3, 1), "#4B4C55")
    top = P("M10 0 L86 0 C87.4 0 88 .6 88.6 2 L95.6 25.4 L.4 25.4 L7.4 2 C8 .6 8.6 0 10 0 Z")
    g.fill(top, light(S, .3), light(S, .02))
    g.line(top, dark(S, .5), .6)
    for s in (0, 1):                                                              # ribbed edges
        for k in range(7):
            x = 6.8 - k * .8 if not s else 89.2 + k * .8
            g.line(P(f"M{x} {4 + k * 2.7} L{x + (2.4 if not s else -2.4)} {4 + k * 2.7}"), dark(S, .3), .5)
    # lid
    g.fill(ell(48, 11.8, 29.6, 11.2), dark(S, .28))
    g.fill(ell(48, 11.2, 29, 10.8), light(S, .34), dark(S, .03))
    g.line(ell(48, 11.2, 29, 10.8), dark(S, .42), .5)
    g.line(ell(48, 11.2, 25.4, 9.2), dark(S, .16), .45)
    g.fill(ell(48, 11.2, 4.6, 1.8), "#8E9099", "#A9ABB3")
    # power with reset behind it, open on the right
    for x, y, rx, ry in ((12.6, 20, 6.4, 3), (83.4, 20, 6.4, 3), (11.6, 13.4, 3, 1.5)):
        g.fill(ell(x, y + .8, rx, ry), dark(S, .5))
        g.fill(ell(x, y, rx, ry), light(S, .3), dark(S, .1))
        g.line(ell(x, y, rx, ry), dark(S, .48), .45)
    g.fill(rr(9, 24, 6, .9, .4), "#3FD07A")
    # front: two solid ends, the recessed middle
    g.part(P("M.4 25.4 L95.6 25.4 L95 38.6 C94.8 40.4 94 41 92.2 41 L3.8 41 C2 41 1.2 40.4 1 38.6 Z"), S, edge=.5, lift=.05)
    g.fill(P("M25.4 26 L70.6 26 L70 40.4 L26 40.4 Z"), "#7A7C86", "#94969F")
    g.line(P("M25.4 26 L26 40.6 M70.6 26 L70 40.6"), dark(S, .5), .5)
    for x in (28, 49.8):
        g.fill(rr(x, 27, 18.2, 4.4, .7), "#5B5D67")
        g.fill(rr(x + 1.2, 28, 15.8, 2.4, .5), "#17171C")
        g.fill(rr(x, 32.4, 18.2, 7, 1.2), "#5B5D67")
        g.fill(rr(x + 1, 33.3, 16.2, 5.2, 1.6), "#17171C")
        for b in range(3):
            g.fill(rr(x + 2 + b * 4.9, 34.2, 4.3, 3.2, .5), "#33343D")
            for k in range(3):
                g.fill(ell(x + 3 + b * 4.9 + k * 1.15, 35.8, .4), "#D5D8E0")


def psx_pad(g: Pen):
    """148 x 93 mm, the first pad: no sticks, four separate arrow keys, coloured symbols on dark keys."""
    S = "#C9CACF"
    for x in (17, 101):
        g.part(rr(x, -4, 30, 10, 3), "#5B5D67", w=.5)
        g.line(P(f"M{x + 1} .4 L{x + 29} .4"), "#33343D", .5)
    shell = P("M32 3 C40 3 44 5 50 6 L98 6 C104 5 108 3 116 3 C134 3 143 16 144.6 34 C146.6 56 146 74 143 86 C140 97 124 97 120.6 86 C117 74 112 64 101 58 L47 58 C36 64 31 74 27.4 86 C24 97 8 97 5 86 C2 74 1.4 56 3.4 34 C5 16 14 3 32 3 Z")
    g.part(shell, S, edge=.5, w=.65, lift=.2)
    g.fill(P("M10 48 C10 64 11 78 12.6 86 C13.6 90 17 90 18.4 86 C21 76 25 67 32 61 C22 60 14 56 10 48 Z"), alpha("#FFFFFF", .28))
    g.fill(P("M106 60 C116 68 122 77 125 86 C126.4 90 129.4 91 131.6 88 C129 76 123 66 112 59 Z"), alpha("#FFFFFF", .28))
    for x in (32, 116):
        g.fill(ell(x, 36, 24), dark(S, .1), light(S, .2))
        g.line(ell(x, 36, 24), dark(S, .22), .4)
    for a in range(0, 360, 90):                                                   # four keys, each a little house pointing inwards
        key = poly([(26.6, 18), (37.4, 18), (37.4, 27.4), (32, 33), (26.6, 27.4)], [1.6, 1.6, .8, .6, .8])
        g.fill(rot(key, a, 32, 36), "#5B5D67", "#3A3B45")
        g.line(rot(key, a, 32, 36), "#24252C", .45)
        g.fill(rot(poly([(30, 24.4), (32, 21), (34, 24.4)]), a, 32, 36), "#C9CACF")
    for x, y in ((116, 23), (129, 36), (116, 49), (103, 36)):
        g.fill(ell(x, y, 6.6), "#5B5D67", "#33343D")
        g.line(ell(x, y, 6.6), "#1E1F25", .45)
    g.line(poly([(112.8, 25), (116, 19.6), (119.2, 25)]), "#3FCF9A", .62)
    g.line(ell(129, 36, 3), "#FF5A60", .62)
    g.line(P("M113.8 46.8 L118.2 51.2 M118.2 46.8 L113.8 51.2"), "#7FA4F2", .7)
    g.line(rr(100.3, 33.3, 5.4, 5.4, .3), "#F08CC4", .62)
    g.fill(rr(61, 43.6, 9.4, 5, 1), "#5B5D67", "#3A3B45")
    g.fill(poly([(79, 43), (88, 46.2), (79, 49.4)], .8), "#5B5D67", "#3A3B45")


# MARK: white card machine, 1987

def pce_console(g: Pen):
    """140 mm square and 35 tall, so it is drawn narrow: white, a finger scoop with the card in the middle, a green power slide, one port."""
    W = "#E9EAEF"
    g.fill(rr(16, 40.4, 64, 2.4, 1), "#5B5E6A")
    for x in (11.4, 80.6):
        g.part(rr(x, 27, 4, 12, 1), dark(W, .12), w=.45)
    g.part(P("M21 2 L75 2 C77 2 78 2.6 78.4 4.6 L82.6 25.4 L13.4 25.4 L17.6 4.6 C18 2.6 19 2 21 2 Z"), W, lift=.4, drop=.05)
    for s in (0, 1):
        for k in range(4):
            x = 19.6 - k * .5 if not s else 69.4 + k * .5
            g.line(P(f"M{x} {15 + k * 2.2} L{x + 7} {15 + k * 2.2}"), dark(W, .3), .6)
    g.fill(ell(48, 6.6, 6, 1.7), "#D9444E")                                           # a plain red oval where the badge sat
    g.part(P("M34.4 10 L61.6 10 L63.4 25.4 L32.6 25.4 Z"), dark(W, .07), w=.5)
    for k in range(4):
        g.line(P(f"M{36.4 - k * .3} {12.4 + k * 2} L{59.6 + k * .3} {12.4 + k * 2}"), dark(W, .26), .5)
    g.fill(P("M36.4 19.6 L59.6 19.6 L60.6 29.4 L35.4 29.4 Z"), "#3A6FB5", "#2B5796")   # the card, poking out
    g.fill(P("M36.4 19.6 L59.6 19.6 L59.9 22 L36.1 22 Z"), "#E4E7EE")
    g.part(P("M13.4 25.4 L82.6 25.4 L82.6 38.6 C82.6 40.4 82 41 80.2 41 L15.8 41 C14 41 13.4 40.4 13.4 38.6 Z"), W, edge=.4, lift=.2, drop=.1)
    g.fill(P("M34.6 25.4 L61.4 25.4 L61.4 27.8 C58 34.4 38 34.4 34.6 27.8 Z"), "#8A8E9B", "#B9BCC7")
    g.fill(P("M36 25.4 L60 25.4 L60.6 28.8 L35.4 28.8 Z"), "#3A6FB5", "#2B5796")
    g.fill(rr(18.4, 30, 11.4, 5, .8), "#5B5E6A")
    g.part(rr(19.2, 30.7, 5.4, 3.6, .6), "#2FAE6B", w=.4)
    g.fill(ell(71, 33, 5), "#B9BCC7", "#D5D8E0")
    g.line(ell(71, 33, 5), "#8A8E9B", .4)
    g.fill(ell(71, 33, 3.7), "#17171C")
    for a in range(0, 360, 51):
        g.fill(ell(71 + 2.3 * math.cos(math.radians(a)), 33 + 2.3 * math.sin(math.radians(a)), .4), "#D5D8E0")


def _nec_pad(g: Pen, shell, face, turbo):
    g.part(P("M54 -4 L76 -4 C78 -4 79 -3 79 -1 L79 4 L51 4 L51 -1 C51 -3 52 -4 54 -4 Z"), shell, w=.5)
    g.part(rr(0, 0, 130, 56, 6), shell, edge=.45, w=.65)
    g.fill(rr(5, 7, 120, 43, 3), light(face, .1), dark(face, .1))
    g.fill(ell(28, 28.5, 17.6), dark(face, .4), light(face, .14))
    g.line(P("M12.6 40 C7.6 31 8.6 20 15 13.6"), "#D9444E", .9)
    g.fill(cross(28, 28.5, 13, 4.8, 1.8), "#8A8E9B", "#5B5E6A")
    g.line(cross(28, 28.5, 13, 4.8, 1.8), "#17171C", .5)
    for x in (55, 70):
        g.fill(pill(x, 38, 11, 5), "#8A8E9B", "#5B5E6A")
    g.fill(rr(51, 13, 24, 3, 1), alpha("#E4E7EE", .6))
    g.fill(pill(101, 34, 42, 20), "#D9444E", "#B52F3A")
    for x in (91.4, 111):
        g.dot(x, 34, 7.2, "#5B5E6A", w=.5)
        if turbo:
            g.fill(rr(x - 2, 11, 4, 9, 1), "#0D0D12")
            g.fill(rr(x - 1.7, 15, 3.4, 4, .8), "#D5D8E0")
        else:
            g.fill(rr(x - 3, 16, 6, 2.4, .8), "#D9444E")


def pce_pad(g: Pen):
    _nec_pad(g, "#E4E5EB", "#33364A", False)


def sgx_pad(g: Pen):
    _nec_pad(g, "#5B5E6C", "#24262F", True)


def sgx_console(g: Pen):
    """The 1989 follow-up that looks like an engine: a ribbed centre block with four bolts, three pipes out of each side."""
    B = "#4A4D59"
    g.fill(rr(8, 40, 80, 3.4, 1), "#17181D")
    g.part(P("M12 6 L84 6 L92 30 L4 30 Z"), dark(B, .24), lift=.1)
    g.part(P("M4 30 L92 30 L91 41 L5 41 Z"), dark(B, .16), lift=.08)
    for m in (lambda p: p, lambda p: p.map(lambda x, y: (96 - x, y))):
        for k in range(3):
            y, x = 11 + k * 6.4, 7.6 - k * 2.2
            g.part(m(rr(x, y, 25, 5.2, 2.4)), light(B, .1), w=.5, lift=.35, drop=.35)
            g.part(m(ell(x + 1.2, y + 2.6, 1.9, 2.8)), light(B, .2), w=.45)
        g.part(m(rr(13, 1.6, 19, 8, 1)), B, w=.5)
    g.part(rr(16.4, 3.2, 9, 3.2, .7), "#2FAE6B", w=.4)
    g.part(P("M34 0 L62 0 L67 31 L29 31 Z"), light(B, .1), lift=.3)
    g.fill(rr(37, 2.2, 22, 3, .6), "#08080B")
    for k in range(5):
        g.line(P(f"M{35.6 - k * .7} {9.4 + k * 3.1} L{60.4 + k * .7} {9.4 + k * 3.1}"), dark(B, .4), .8)
        g.line(P(f"M{35.6 - k * .7} {10.1 + k * 3.1} L{60.4 + k * .7} {10.1 + k * 3.1}"), alpha("#FFFFFF", .16), .4)
    for x, y in ((35, 7), (61, 7), (31.4, 27.4), (64.6, 27.4)):
        g.dot(x, y, 1.9, "#A9ADBA", w=.4)
        g.line(P(f"M{x - 1} {y + .6} L{x + 1} {y - .6}"), "#33353F", .4)
    g.fill(rr(40, 24.6, 16, 2.2, .7), "#5F8FE0")
    g.part(rr(33, 31.4, 26, 8, 1), light(B, .04), w=.5)
    g.line(P("M36 35.4 L56 35.4"), dark(B, .36), .6)
    g.part(rr(65, 31.6, 16, 7.8, 1), B, w=.5)
    g.fill(ell(73, 35.5, 3.6), "#8A8E9B", "#5B5E6A")
    g.fill(ell(73, 35.5, 2.7), "#0D0D12")
    for a in range(0, 360, 51):
        g.fill(ell(73 + 1.7 * math.cos(math.radians(a)), 35.5 + 1.7 * math.sin(math.radians(a)), .32), "#D5D8E0")


# MARK: hobby boards

def _chip(g: Pen, x, y, w, h, pins=0):
    n = pins or max(3, int(w / 2))
    for k in range(n):
        px = x + (k + .5) * w / n
        g.line(P(f"M{px} {y - .7} L{px} {y + h + .7}"), "#C6C9D1", .4)
    g.fill(rr(x, y, w, h, .5), "#2B2C34", "#17171C")
    g.fill(ell(x + 1.2, y + h / 2, .5), "#4A4C57")


def vip_console(g: Pen):
    """COSMAC VIP, 1977: a bare blue board of chips with a sixteen-key hex pad at the lower right and three red lamps."""
    B = "#2C6EC4"
    g.fill(rr(4, 57, 88, 2.4, 1), "#0B1B33")
    g.part(rr(2, 0, 92, 57, 2), B, edge=.5, lift=.12, drop=.16)
    for y in (3.4, 16.2, 29, 41.8):
        for k in range(3):
            g.line(P(f"M{6 + k * 3} {y + 9.4 + k * .9} L{48 - k * 5} {y + 9.4 + k * .9}"), alpha("#BFE0FF", .4), .35)
    for r in range(2):
        for c in range(7):
            _chip(g, 7 + c * 12, 5 + r * 9.6, 9, 4.6, 7)
    _chip(g, 7, 25.4, 22, 6, 14)
    _chip(g, 7, 38, 15, 4.8, 9)
    _chip(g, 26, 38, 12, 4.8, 7)
    for k in range(5):
        g.fill(ell(8 + k * 4.4, 49.4, 1.2), "#C6C9D1")
        g.fill(rr(31 + k * 2.4, 47.6, 1.5, 3.4, .4), "#B5654A")
    g.fill(rr(8, 53, 20, 1.6, .5), alpha("#F4F7FC", .8))
    g.fill(rr(46.6, 26, 4.6, 6, .7), "#C6C9D1")
    g.line(P("M48.9 29 L50.4 26.6"), "#5B5E6A", 1.4)
    for k in range(3):
        g.fill(ell(48.9, 37 + k * 5, 1.6), "#4A1218")
        g.fill(ell(48.9, 37 + k * 5, 1.1), "#FF4B55")
    g.part(rr(55, 24, 36, 31, 1.6), "#8FBBEA", w=.5)
    font = {"0": "7577", "1": "2222"}
    for r in range(4):
        for c in range(4):
            x, y = 57.6 + c * 8, 26.4 + r * 6.8
            g.part(rr(x, y, 6.8, 5.6, 1), "#23427E", w=.4, lift=.22)
            g.fill(rr(x + 2.5, y + 1.6, 1.8, 2.2, .4), "#E9F2FF")


def uzebox_console(g: Pen):
    """An open red board on black feet: two flat sockets at the front, one long chip, picture and sound jacks along the back."""
    B = "#B5303A"
    for x in (18, 78):
        g.fill(ell(x, 42, 4, 2), "#0D0D12")
    g.part(P("M20 7 L76 7 L86 36 L10 36 Z"), B, lift=.16, drop=.08)
    g.fill(P("M10 36 L86 36 L86 38.6 L10 38.6 Z"), dark(B, .4))
    for k in range(5):
        g.line(P(f"M{22 - k * 1.4} {14 + k * 3.6} L{30 - k} {14 + k * 3.6} L{33 - k} {16.4 + k * 3}"), alpha("#FFB7BC", .5), .4)
        g.line(P(f"M{74 + k * 1.4} {14 + k * 3.6} L{66 + k} {14 + k * 3.6} L{63 + k} {16.4 + k * 3}"), alpha("#FFB7BC", .5), .4)
    # rear jacks
    g.part(rr(22, 1.6, 8, 8, .8), "#26272E", w=.45)
    g.part(rr(33, 2.4, 8, 7.2, .8), "#26272E", w=.45)
    for x, c in ((46, "#F4F6FA"), (53, "#F4F6FA"), (60, "#E0424C")):
        g.part(rr(x - 2.6, 1, 5.2, 8.6, .8), c, w=.45)
        g.fill(ell(x, 4.4, 1.6), "#8A8E9B")
        g.fill(ell(x, 4.4, .8), "#0D0D12")
    g.part(rr(66, 5.4, 10, 5.4, .6), "#C6C9D1", w=.45)
    _chip(g, 33, 16, 31, 7.4, 16)
    g.part(rr(24.6, 21, 5.4, 3, 1.2), "#C6C9D1", w=.4)
    for x in (18, 55):
        g.part(rr(x, 27.6, 23, 12.6, 2.4), "#26272E", w=.5)
        g.fill(rr(x + 1.4, 31, 20.2, 6.6, 3.3), "#5B5E6A")
        g.fill(rr(x + 2.2, 31.8, 18.6, 5, 2.5), "#0D0D12")
        for k in range(7):
            g.fill(ell(x + 4.6 + k * 2.15 + (1.1 if k > 3 else 0), 34.3, .58), "#C6C9D1")
    g.fill(ell(48, 31, 1.2), "#3FE08F")
    for x in (45.4, 50.6):
        g.part(rr(x - 1.4, 34, 2.8, 2.8, .4), "#C6C9D1", w=.35)


# MARK: web games

def keyboard(g: Pen):
    """A full-size putty keyboard."""
    C = "#C9CBD2"
    g.part(P("M4 0 L92 0 C93.6 0 94.4 .6 94.8 2 L96 21 C96 23 95 24 93 24 L3 24 C1 24 0 23 0 21 L1.2 2 C1.6 .6 2.4 0 4 0 Z"), C)
    g.fill(P("M3.6 6 L92.4 6 L93.4 21 L2.6 21 Z"), dark(C, .3))
    for k in range(13):
        g.part(rr(4 + k * 4.7 + (k // 4) * 1.4, 1.8, 3.9, 2.8, .5), light(C, .4) if k else "#E0565E", w=.25)
    for r in range(4):
        for c in range(13):
            wide = 1.6 if c == 12 and r in (1, 2) else 0
            g.part(rr(4 + c * 4.6, 7 + r * 3.5, 4 + wide, 2.9, .5), light(C, .45), w=.25)
        for c in range(3):
            if r != 2:
                g.part(rr(67 + c * 3.4, 7 + r * 3.5, 2.9, 2.9, .5), light(C, .45), w=.25)
        for c in range(4):
            g.part(rr(79 + c * 3.4, 7 + r * 3.5, 2.9, 2.9, .5), light(C, .45), w=.25)
    g.fill(rr(4, 21, 0.1, 0.1), C)


def mouse(g: Pen):
    """A two-button wheel mouse."""
    C = "#C9CBD2"
    shell = P("M22 0 C38 0 44 10 44 26 L44 48 C44 64 36 72 22 72 C8 72 0 64 0 48 L0 26 C0 10 6 0 22 0 Z")
    g.part(shell, C, lift=.4, edge=.5, w=.6)
    g.line(P("M0.6 29 C12 32 32 32 43.4 29 M22 0 L22 30.6"), dark(C, .42), .5)
    g.fill(rr(18.6, 8, 6.8, 15, 3.4), "#5B5E6A")
    g.fill(rr(20, 10, 4, 11, 2), "#33343D", "#8A8E9B")
