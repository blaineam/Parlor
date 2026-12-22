# SPDX-License-Identifier: AGPL-3.0-or-later
import math

from art import P, Pen, alpha, cross, dark, ell, light, pill, poly, rot, rr


def genesis_console(g: Pen):
    """278 x 215 x 57 mm: a black slab, the big dished disc right of centre, a stepped control panel on the left, both ports on the right."""
    B = "#2B2C33"
    g.fill(rr(4, 42, 88, 3, 1), "#0C0C10")
    # deck, back corners cut
    deck = P("M14 2 L82 2 L88 5 L96 30 L0 30 L8 5 Z")
    g.fill(deck, light(B, .24), light(B, .05))
    g.line(deck, "#0D0D12", .6)
    # diagonal vent block, rear left
    for k in range(7):
        g.line(P(f"M{12.6 + k * 2.5 - .8} 13 L{16 + k * 2.2} 4.4"), "#101015", 1.0)
        g.line(P(f"M{13.4 + k * 2.5 - .8} 13 L{16.8 + k * 2.2} 4.4"), alpha("#FFFFFF", .1), .3)
    # disc: ring, dish, slot with its flap
    cx, cy, rx, ry = 58.6, 15.4, 29, 13.4
    g.fill(ell(cx, cy + 1.4, rx, ry), "#0D0D12")
    g.fill(ell(cx, cy, rx, ry), "#A3A7B2", "#5C5F6B")
    g.fill(ell(cx, cy, rx - 1, ry - .6), "#34353E", "#202128")
    g.fill(ell(cx, cy, rx - 4.6, ry - 2.4), "#111116", "#2E2F38")
    g.fill(rr(cx - 17, cy - 6, 34, 6.2, 1.2), "#3A3B45", "#24252C")
    g.fill(rr(cx - 15, cy - 4.4, 30, 3.2, .7), "#050507")
    g.line(P(f"M{cx - 20} {cy + 8.4} C{cx - 9} {cy + 11.6} {cx + 9} {cy + 11.6} {cx + 20} {cy + 8.4}"), "#D5D8E0", .8)   # white ring line, no words
    g.fill(rr(cx - 3, cy + 11.4, 6, 1.4, .5), "#FF4B55")
    # stepped panel: volume slider, power switch, reset
    g.part(P("M5.4 15.6 L24.6 15.6 L25.4 30 L1.6 30 Z"), "#34353E", w=.5)
    g.fill(rr(6.6, 17.6, 3, 10, .8), "#0B0B0F")
    g.part(rr(5.9, 21, 4.4, 2.6, .6), "#8F939F", w=.35)
    g.fill(rr(13, 17.6, 8.4, 3.6, .8), "#0B0B0F")
    g.part(rr(17, 18, 3.8, 2.8, .5), "#8F939F", w=.35)
    g.part(rr(13, 23.6, 8.4, 4, .8), "#DADCE3", w=.4)
    # front wall
    g.part(P("M0 30 L96 30 L95 41 C94.8 42.6 94 43 92 43 L4 43 C2 43 1.2 42.6 1 41 Z"), B, edge=.7, lift=.06)
    g.part(rr(2.2, 30.4, 23.6, 10.6, 1), "#34353E", w=.45)
    g.fill(ell(14, 36, 2.4), "#A3A7B2", "#6C707D")
    g.fill(ell(14, 36, 1.2), "#050507")
    g.line(P("M29 32.4 L58 32.4"), alpha("#FFFFFF", .14), .5)
    g.fill(rr(61, 32, 26, 8.8, 4.2), "#0B0B0F")
    for x in (68.2, 79.8):
        g.fill(P(f"M{x - 4.6} 33.6 L{x + 4.6} 33.6 L{x + 3.6} 39 L{x - 3.6} 39 Z"), "#8F939F", "#6A6D79")
        g.fill(P(f"M{x - 3.8} 34.4 L{x + 3.8} 34.4 L{x + 3} 38.3 L{x - 3} 38.3 Z"), "#15151B")
        for k in range(5):
            g.fill(ell(x - 2.6 + k * 1.3, 35.6, .38), "#D5D8E0")
        for k in range(4):
            g.fill(ell(x - 1.95 + k * 1.3, 37.2, .38), "#D5D8E0")


def genesis_pad(g: Pen):
    """165 x 98 mm, three buttons rising to the right, a pale start pill above them."""
    B = "#2A2B32"
    shell = P("M40 4 C58 1 107 1 125 4 C148 6 164 20 165 44 C166 68 154 92 136 97 C122 100 112 90 106 80 C102 73 96 70 82.5 70 C69 70 63 73 59 80 C53 90 43 100 29 97 C11 92 -1 68 0 44 C1 20 17 6 40 4 Z")
    g.part(shell, B, edge=.75, w=.65, lift=.24)
    g.line(P("M14 26 C24 12 40 8.6 82 8 C124 8.6 140 12 151 26"), alpha("#FFFFFF", .32), .5)
    g.fill(ell(37, 43, 27), "#141419", "#33343D")
    g.fill(ell(37, 43, 21), "#24252C", "#3D3E48")
    g.fill(cross(37, 43, 16, 6, 3), "#4A4C57", "#2B2C34")
    g.line(cross(37, 43, 16, 6, 3), "#0B0B0F", .5)
    for a in range(0, 360, 90):
        x, y = 37 + 11 * math.sin(math.radians(a)), 43 - 11 * math.cos(math.radians(a))
        g.fill(rot(poly([(x - 2.4, y + 1.7), (x, y - 2.2), (x + 2.4, y + 1.7)]), a, x, y), "#D9444E")
    g.fill(pill(128, 45, 58, 28, -25), "#141419", "#33343D")
    for x, y in ((110, 54), (128, 45), (146, 37)):
        g.dot(x, y, 8, "#4A4C57", w=.5)
        g.line(P(f"M{x - 2} {y} L{x + 2} {y}"), "#D9444E", .7)
    g.fill(pill(113, 25, 17, 8, -25), "#DADCE3", "#A3A7B2")
    g.line(pill(113, 25, 17, 8, -25), "#4A4C57", .4)
    g.fill(rr(66, 20, 33, 4, 2), alpha("#D5D8E0", .7))


def sms_console(g: Pen):
    """368 x 165 x 73 mm: a wide black faceted wedge, red patch right of centre with its slot, two pads left and a card slot right."""
    B = "#292A31"
    g.fill(rr(6, 34.6, 84, 2.8, 1), "#0B0B0F")
    top = P("M17 1 L79 1 L96 20 L0 20 Z")
    g.fill(top, light(B, .2), light(B, .04))
    g.fill(P("M17 1 L23 1 L12 20 L0 20 Z"), light(B, .3), light(B, .12))       # side bevels
    g.fill(P("M79 1 L73 1 L84 20 L96 20 Z"), light(B, .3), light(B, .12))
    g.line(top, "#0B0B0F", .6)
    g.line(P("M23 1 L12 20 M73 1 L84 20"), "#0B0B0F", .4)
    # the red patch and the cartridge slot behind it
    g.fill(P("M43 1.8 L70 1.8 L75.4 19 L41.4 19 Z"), "#C42A38", "#A51F2C")
    g.part(P("M46 2.6 L68 2.6 L69.6 8.4 L45.4 8.4 Z"), "#1E1F25", w=.4)
    g.fill(P("M48 4.2 L66 4.2 L67 7 L47.4 7 Z"), "#050507")
    g.line(P("M47 13 L55 13 L57 11 L66 11 M47 15 L60 15 L62 17 L70 17"), alpha("#FFFFFF", .55), .5)
    g.fill(poly([(62.4, 14), (64.2, 11.6), (66, 14)], .2), "#FF7C84")
    for x in (28, 35):
        g.part(P(f"M{x} 9.6 L{x + 4.6} 9.6 L{x + 4.2} 13 L{x - .6} 13 Z"), "#3C3E48", w=.4)
    g.fill(rr(15.6, 15.4, 16, 1.8, .6), alpha("#E4E7EE", .75))
    # front wall with the red pinstripe
    g.part(P("M0 20 L96 20 L96 26 L90 35.6 L6 35.6 L0 26 Z"), B, edge=.75, lift=.05)
    g.line(P("M.6 21.6 L95.4 21.6"), "#D9303E", .9)
    g.part(rr(8.4, 25.6, 7, 4.4, .8), "#3C3E48", w=.4)
    for x in (24, 41):
        g.fill(rr(x - 1, 24.2, 13.6, 8.2, 1.2), "#0B0B0F")
        g.fill(P(f"M{x + .6} 25.6 L{x + 11} 25.6 L{x + 9.8} 31 L{x + 1.8} 31 Z"), "#8F939F", "#6A6D79")
        g.fill(P(f"M{x + 1.5} 26.4 L{x + 10.1} 26.4 L{x + 9.1} 30.2 L{x + 2.5} 30.2 Z"), "#15151B")
        for k in range(5):
            g.fill(ell(x + 3 + k * 1.4, 27.5, .38), "#D5D8E0")
        for k in range(4):
            g.fill(ell(x + 3.7 + k * 1.4, 29.1, .38), "#D5D8E0")
    g.fill(P("M61 24.6 L88 24.6 L85.4 32 L63 32 Z"), "#101015", "#24252C")
    g.fill(rr(65, 26.4, 18.6, 2, .5), "#000000")
    g.line(P("M65 29.8 L83 29.8"), "#D9303E", .5)


def sms_pad(g: Pen):
    """About 2.5 to 1; a square direction plate, not a cross, and two round buttons on grey squares."""
    B = "#2A2B32"
    g.part(rr(0, 0, 128, 52, 4), B, edge=.75, w=.65, lift=.24)
    g.line(P("M7 3 L7 49"), "#101015", .5)
    g.fill(rr(12, 7, 41, 39, 2), "#7E828E", "#6A6D79")
    g.line(rr(12, 7, 41, 39, 2), "#D9303E", .6)
    for a in range(0, 360, 45):
        s, c = math.sin(math.radians(a)), math.cos(math.radians(a))
        g.line(P(f"M{32.5 + 15 * s} {26.5 - 15 * c} L{32.5 + 17.6 * s} {26.5 - 17.6 * c}"), "#1B1B21", .7)
    g.fill(rr(19.5, 13.5, 26, 26, 7), "#3C3E48", "#1E1F25")
    g.line(rr(19.5, 13.5, 26, 26, 7), "#0B0B0F", .5)
    g.fill(ell(32.5, 26.5, 6.4), "#17171C", "#34353E")
    for a in range(0, 360, 90):
        g.fill(ell(32.5 + 9.6 * math.sin(math.radians(a)), 26.5 - 9.6 * math.cos(math.radians(a)), 1.1), "#6A6D79")
    g.fill(rr(58, 12, 16, 3, .8), alpha("#E4E7EE", .75))
    g.fill(rr(78, 9, 42, 4, .8), "#D9303E")
    for x in (88, 110):
        g.fill(rr(x - 9.6, 18, 19.2, 24, 2), "#8F939F", "#7A7E8A")
        g.dot(x, 30.4, 7.4, "#2B2C34", w=.5)


def sg1000_console(g: Pen):
    """Sega's first: a low cream trapezoid, the slot block and louvres at the back, a silver, red and blue plate, one bright button."""
    C, D = "#DDD9D6", "#8C8380"
    g.part(P("M2 30 L94 30 L91 40 C90.6 41.4 90 42 88 42 L8 42 C6 42 5.4 41.4 5 40 Z"), D, lift=.08)
    g.part(P("M17 4 L79 4 C81 4 82 4.6 82.8 6.4 L95 29 C95.8 31 95 32.4 92.6 32.4 L3.4 32.4 C1 32.4 .2 31 1 29 L13.2 6.4 C14 4.6 15 4 17 4 Z"), C)
    g.line(P("M3.4 29.4 L92.6 29.4"), alpha("#FFFFFF", .7), .6)
    g.part(P("M31 1.4 L65 1.4 L68 13 L28 13 Z"), "#8E8B8C", w=.5)
    g.fill(P("M34 4.4 L62 4.4 L63.4 9 L32.6 9 Z"), "#111116")
    for s in (0, 1):
        for k in range(5):
            x0, x1 = 17.6 - k * 1.1, 26.2 - k * .5
            if s:
                x0, x1 = 96 - x1, 96 - x0
            g.line(P(f"M{x0} {6 + k * 1.7} L{x1} {6 + k * 1.7}"), dark(C, .45), .7)
    g.fill(P("M16 15 L66 15 L68.4 20 L13.4 20 Z"), "#C6C9D1", "#A7ABB7")
    g.fill(P("M13.4 20 L68.4 20 L69 21.6 L12.6 21.6 Z"), "#E0503F")
    g.fill(P("M12.6 21.6 L69 21.6 L71 26.4 L10 26.4 Z"), "#2C4EA8", "#234193")
    g.fill(rr(17, 16.6, 15, 1.8, .5), "#5B5E6A")
    g.part(P("M74.6 20 L85.4 20 L88 25.6 L76 25.6 Z"), "#E0503F", w=.45)
    g.fill(ell(48, 30.9, .8), "#FF4B55")
    g.fill(rr(3.6, 34, 6.4, 5, 1), "#3B3534")
    g.fill(rr(86, 34, 6.4, 5, 1), "#3B3534")


def sg1000_pad(g: Pen):
    """The wired stick: a long slab, ball-topped stick in a round dish, a red-orange button on each long edge."""
    B = "#5C5A58"
    for y in (1, 45):
        g.part(rr(19, y, 22, 8, 2), "#E0503F", w=.5)
    g.part(rr(0, 4, 122, 46, 7), B, edge=.6, w=.65)
    g.fill(rr(7, 11, 27, 32, 2.4), "#17171C")
    g.fill(rr(10, 22, 20, 4, 1), alpha("#E4E7EE", .7))
    g.fill(rr(10, 29, 13, 2.6, .8), "#E0503F")
    g.fill(ell(76, 27, 20), "#3A3837", "#6D6A68")
    g.line(ell(76, 27, 20), "#262423", .5)
    g.fill(ell(76, 27, 11), "#17171C", "#2B2C34")
    g.line(P("M76 27 L76 14"), "#101015", 2.6)
    g.dot(76, 9, 8.6, "#26272E", w=.5)
