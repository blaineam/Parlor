# SPDX-License-Identifier: AGPL-3.0-or-later
import math

from art import P, Pen, alpha, cross, dark, ell, light, mix, pill, poly, rot, rr

WOOD, WOOD_D = "#8A5236", "#5A3424"
RAINBOW = ("#D9303E", "#E8743B", "#3FA66B", "#2F74C9", "#6A48B5")


def rainbow(g: Pen, x, y, w, h):
    for k, c in enumerate(RAINBOW):
        g.fill(rr(x, y + h * k / 5, w, h / 5 + .02), c)


def port9(g: Pen, x, y, s=1.0, rim="#8F939F"):
    """A nine-pin joystick socket, centred."""
    q = lambda a, b: (x + a * s, y + b * s)
    g.fill(poly([q(-5, -2.8), q(5, -2.8), q(3.9, 2.8), q(-3.9, 2.8)], .6 * s), rim, dark(rim, .25))
    g.fill(poly([q(-4.1, -2), q(4.1, -2), q(3.2, 2), q(-3.2, 2)], .4 * s), "#0D0D12")
    for k in range(5):
        g.fill(ell(*q(-2.6 + k * 1.3, -.7), .36 * s), "#D5D8E0")
    for k in range(4):
        g.fill(ell(*q(-1.95 + k * 1.3, .8), .36 * s), "#D5D8E0")


def vcs_console(g: Pen):
    """346 x 232 x 89 mm: ribbed black deck rising to six metal switches round the slot, a strip of wood across the front."""
    B = "#24242A"
    g.fill(P("M12 41 L84 41 L82 46 L14 46 Z"), "#121216")
    # rear switch panel, sloped
    g.part(P("M9 0 L87 0 L91 13.4 L5 13.4 Z"), B, lift=.24)
    g.line(P("M10.6 1.4 L85.4 1.4 L88.6 12 L7.4 12 Z"), "#E0703F", .55)
    g.part(P("M35 1.8 L61 1.8 L62.4 11.6 L33.6 11.6 Z"), "#17171C", w=.4)
    g.fill(rr(37, 4.2, 22, 4, .8), "#000000")
    for x in (13.6, 21.2, 28.6, 66.6, 74.2, 81.8):
        g.fill(ell(x, 8.8, 2.1, 1.4), "#0B0B0F")
        g.line(P(f"M{x} 8.6 L{x} 4.4"), "#7E828E", 1.7)
        g.line(P(f"M{x - .25} 8 L{x - .25} 4.4"), "#E4E7EE", .7)
    # ribbed deck
    g.part(P("M5 13.4 L91 13.4 L96 28.6 L0 28.6 Z"), "#1D1D22", lift=.1)
    for k in range(8):
        t = k / 8
        g.line(P(f"M{4.6 - 4.4 * t} {15 + 13 * t} L{91.4 + 4.4 * t} {15 + 13 * t}"), "#4A4B55", .7)
        g.line(P(f"M{4.6 - 4.4 * t} {15.8 + 13 * t} L{91.4 + 4.4 * t} {15.8 + 13 * t}"), "#09090C", .6)
    # wood front in its black cheeks
    g.part(P("M0 28.4 L96 28.4 L95.4 40 C95.2 41.8 94.4 42.4 92.6 42.4 L3.4 42.4 C1.6 42.4 .8 41.8 .6 40 Z"), B, lift=.08)
    g.fill(rr(3.6, 30, 88.8, 10.6, .8), light(WOOD, .1), dark(WOOD, .14))
    for y, x0, x1 in ((31.7, 5, 58), (33.2, 28, 91), (35, 5, 40), (35.6, 48, 90), (37.4, 10, 76), (39, 5, 50), (39.2, 62, 91)):
        g.line(P(f"M{x0} {y} C{x0 + 12} {y - .7} {x1 - 12} {y + .8} {x1} {y}"), alpha(WOOD_D, .9), .5)
    g.line(rr(3.6, 30, 88.8, 10.6, .8), "#E08A5E", .4)


def joystick(g: Pen):
    """102 mm square, 127 tall: seen from the front and above, the red button at the back left."""
    B = "#26262C"
    g.fill(P("M2 66 L118 66 L116 88 C115.6 91 114 92 111 92 L9 92 C6 92 4.4 91 4 88 Z"), "#17171C", "#0D0D11")
    g.part(P("M14 36 L106 36 C109 36 111 37 112 40 L119 64 C120 68 118 70 114 70 L6 70 C2 70 0 68 1 64 L8 40 C9 37 11 36 14 36 Z"), B, edge=.7, w=.65, lift=.2)
    g.line(P("M5 75 L115 75"), "#3C3E48", .5)
    # the broken orange ring round the boot
    for a0, a1 in ((15, 75), (105, 165), (195, 255), (285, 345)):
        pts = [(60 + 41 * math.cos(math.radians(a)), 54 + 13.6 * math.sin(math.radians(a))) for a in range(a0, a1 + 1, 12)]
        g.line(P("M" + " L".join(f"{x:.2f} {y:.2f}" for x, y in pts)), "#E0703F", .9)
    for k, (rx, ry) in enumerate(((29, 10.4), (24, 8.4), (19, 6.4), (14.6, 4.8))):
        g.fill(ell(60, 54 - k * 3, rx, ry), "#3A3B44" if k % 2 == 0 else "#17171C", "#101015")
    g.part(P("M52 42 L51 2 C51 -2 54 -4 60 -4 C66 -4 69 -2 69 2 L68 42 C66 45 54 45 52 42 Z"), "#1F2026", edge=.75, w=.6, lift=.26)
    g.line(P("M56.4 0 L57 41 M63.6 0 L63 41"), "#4A4B55", .5)
    g.fill(ell(20, 44, 9, 4.6), "#0D0D11")
    g.fill(ell(20, 42.4, 7.4, 3.8), "#F0535B", "#B5222E")
    g.fill(ell(18, 41.2, 2.6, 1), alpha("#FFFFFF", .5))


def a5200_console(g: Pen):
    """387 x 337 x 108 mm: huge and square, fine ribs, one full-width brushed-silver band, one power button."""
    B = "#212127"
    g.fill(rr(5, 42, 86, 3.4, 1), "#0A0A0D")
    g.part(P("M12 0 L84 0 L87 8 L9 8 Z"), B, lift=.16)
    g.part(P("M9 8 L87 8 L89.6 16 L6.4 16 Z"), "#17171C", lift=.1)
    for k in range(26):
        t = k / 25
        if .3 < t < .7:
            continue
        g.line(P(f"M{10.4 + 75.2 * t} 8.8 L{8 + 80 * t} 15.2"), "#3A3B44", .6)
    g.part(P("M33 6.4 L63 6.4 L64.4 15.4 L31.6 15.4 Z"), B, w=.45)
    g.fill(rr(35.4, 8.8, 25.2, 3.8, .7), "#000000")
    g.fill(P("M6.4 16 L89.6 16 L92 23.6 L4 23.6 Z"), "#D3D6DE", "#9EA2AE")
    g.line(P("M6 17.6 L90 17.6 M5.4 19.6 L90.6 19.6"), alpha("#FFFFFF", .4), .3)
    g.line(P("M6.4 16 L89.6 16 L92 23.6 L4 23.6 Z"), "#3C3E48", .45)
    rainbow(g, 9, 20.8, 24, 1.3)
    g.fill(rr(9, 18, 16, 1.6, .4), "#4A4C57")
    g.part(P("M4 23.6 L92 23.6 L93 27.4 L3 27.4 Z"), "#111115", w=.4)
    g.part(rr(80, 24.1, 5.6, 2.7, .5), "#5B5E6A", w=.35)
    g.fill(ell(77, 25.5, .6), "#FF4B55")
    # sloping lid and its comb edge, four sockets under it
    for k in range(34):
        g.line(P(f"M{4.4 + k * 2.65} 27.6 L{4.3 + k * 2.66} 29"), "#4A4B55", .6)
    g.part(P("M3 29 L93 29 L96 37 L0 37 Z"), B, edge=.7, lift=.2)
    g.part(P("M0 37 L96 37 L94.6 43 L1.4 43 Z"), "#17171C", lift=.04)
    for x in (17, 37, 59, 79):
        g.fill(poly([(x - 5.6, 38.4), (x + 5.6, 38.4), (x + 4.6, 41.8), (x - 4.6, 41.8)], .5), "#8F939F", "#6A6D79")
        g.fill(poly([(x - 4.8, 39), (x + 4.8, 39), (x + 4, 41.2), (x - 4, 41.2)], .4), "#0D0D12")


def a5200_pad(g: Pen):
    """The keypad controller, laid on its side with the cable to the left so the long shape fits: stick, silver strip, twelve keys."""
    B = "#26262C"
    for x in (22, 38):
        g.part(rr(x, -3, 12, 5, 1.4), "#D9443A", w=.45)
        g.part(rr(x, 48, 12, 5, 1.4), "#D9443A", w=.45)
    g.part(P("M6 0 L124 3 C128 3.2 130 5 130 9 L130 41 C130 45 128 46.8 124 47 L6 50 C2 50 0 48 0 44 L0 6 C0 2 2 0 6 0 Z"), B, edge=.75, w=.65, lift=.22)
    for y, c in ((8, "#3FA66B"), (20, "#C6C9D1"), (32, "#D9303E")):
        g.part(rr(4, y, 6, 10, 1.4), "#3C3E48", w=.4)
        g.line(P(f"M7 {y + 2.6} L7 {y + 7.4}"), c, .8)
    for k, r in enumerate((19, 15.6, 12.2)):
        g.fill(ell(37, 25, r), "#3A3B44" if k % 2 == 0 else "#141419", "#17171C")
    for a in range(0, 360, 24):
        g.line(P(f"M{37 + 13 * math.cos(math.radians(a))} {25 + 13 * math.sin(math.radians(a))} L{37 + 18 * math.cos(math.radians(a))} {25 + 18 * math.sin(math.radians(a))}"), "#0D0D11", .5)
    g.dot(37, 25, 9, "#1F2026", w=.55)
    g.line(ell(37, 25, 5), "#4A4B55", .4)
    g.fill(P("M62 2.2 L72 2.4 L72 47.6 L62 47.8 Z"), "#D3D6DE", "#9EA2AE")
    for k, c in enumerate(RAINBOW):
        g.fill(rr(68 + k * .6, 2.6, .62, 44.8), c)
    for c in range(4):
        for r in range(3):
            x, y = 78 + c * 12.4, 7.4 + r * 12.4
            g.part(rr(x, y, 9.8, 9.8, 1.4), "#34353E", w=.4)
            g.fill(ell(x + 4.9, y + 4.9, 1.6), "#D5D8E0")


def a800_console(g: Pen):
    """406 x 318 x 108 mm typewriter wedge: cream case, brown keys, the cartridge door behind them, four sockets in the front lip."""
    C, K = "#DCD6D0", "#4A3A35"
    g.fill(rr(5, 50, 86, 3, 1), "#4B4644")
    g.part(P("M15 0 L81 0 L85 13 L11 13 Z"), C)
    for k in range(5):
        g.line(P(f"M{16.4 - k * .7} {1.8 + k * 1.5} L{79.6 + k * .7} {1.8 + k * 1.5}"), dark(C, .22), .6)
    for x in (20, 60):
        g.fill(rr(x, 2, 16, 5.4, .8), "#6A5B55")
        for k in range(7):
            g.line(P(f"M{x + 2 + k * 2} 2.8 L{x + 2 + k * 2} 6.6"), "#3B302C", .7)
    g.part(P("M30 8.4 L66 8.4 L67 14.6 L29 14.6 Z"), light(C, .3), w=.5)
    g.fill(rr(44.6, 9, 6.8, 1.6, .6), dark(C, .35))
    g.part(P("M10 14 L86 14 L95.4 42 C96 44 95 45 93 45 L3 45 C1 45 0 44 .6 42 Z"), C)
    g.fill(P("M12.6 16 L83.4 16 L84.4 18.6 L11.6 18.6 Z"), "#6A5B55")
    g.fill(rr(16, 16.6, 15, 1.3, .4), "#DCD6D0")
    g.fill(P("M11 19.6 L73.4 19.6 L78.6 41.4 L4.4 41.4 Z"), "#2B211E", "#3A2D29")
    g.fill(P("M75.6 19.6 L85 19.6 L91.6 41.4 L80.8 41.4 Z"), "#2B211E", "#3A2D29")
    for r in range(4):
        t = r / 4.9
        x0, x1 = 12.4 - 6 * t, 72.4 + 5 * t
        n, y, h = 14, 20.6 + r * 4.1, 3.3
        w = (x1 - x0) / n
        for c in range(n):
            g.part(rr(x0 + c * w + .3, y, w - .6, h, .6), K, w=.28, lift=.2)
            g.fill(ell(x0 + c * w + w / 2, y + h * .45, .5), "#DCD6D0")
    g.part(rr(20, 37.2, 44, 3.2, .8), K, w=.3, lift=.2)
    for k, c in enumerate(("#C9563A", "#D8896C", "#D8896C", "#E4CFC2")):
        x = 77.6 + k * 1.3
        g.part(rr(x, 20.8 + k * 4.4, 7.4, 3.5, .7), c, w=.3)
    g.fill(rr(83.4, 38.5, 5.4, 1.7, .4), "#F6F4F2")
    g.part(P("M.6 44.6 L95.4 44.6 L93.6 51 L2.4 51 Z"), dark(C, .1), lift=.04)
    for x in (18, 34, 50, 66):
        g.fill(rr(x - 6, 45.4, 12, 4.8, .8), "#3B302C")
        port9(g, x, 47.8, .78)


def a7800_console(g: Pen):
    """279 x 216 x 76 mm: a low black wedge with a toothed back edge and one silver sash carrying a thin rainbow."""
    B = "#232329"
    g.fill(rr(6, 39, 84, 3.4, 1), "#0A0A0D")
    for k in range(24):
        g.fill(rr(12.4 + k * 3, -.4, 1.8, 2.4, .3), "#17171C")
    g.part(P("M12 1.4 L84 1.4 L88.6 12.6 L7.4 12.6 Z"), B, lift=.2)
    g.part(P("M31 2.8 L65 2.8 L66.4 11 L29.6 11 Z"), "#17171C", w=.45)
    g.fill(rr(34, 5, 28, 3.6, .6), "#000000")
    g.fill(P("M7.4 12.6 L88.6 12.6 L91.4 20 L4.6 20 Z"), "#D3D6DE", "#9A9EAA")
    g.line(P("M6.6 14.6 L89.4 14.6 M6 16.4 L90 16.4"), alpha("#FFFFFF", .4), .3)
    for k, c in enumerate(RAINBOW):
        g.fill(rr(5.2, 17.3 + k * .34, 85.6, .36), c)
    g.fill(rr(12, 14, 17, 1.8, .5), "#4A4C57")
    g.line(P("M7.4 12.6 L88.6 12.6 L91.4 20 L4.6 20 Z"), "#3C3E48", .45)
    g.part(P("M4.6 20 L91.4 20 L95 28 C96 31 95 32 92.6 32 L3.4 32 C1 32 0 31 1 28 Z"), B, lift=.18)
    for x in (12, 34, 52, 74):
        g.part(rr(x, 23.4, 11, 4.4, 1), "#4A4C57", w=.4)
    g.fill(ell(28.6, 25.6, .9), "#FF4B55")
    g.part(P("M3 32 L93 32 L90.4 40 L5.6 40 Z"), "#141419", lift=.05)
    port9(g, 32, 36, .95)
    port9(g, 64, 36, .95)
    for x in (45, 51):
        g.fill(rr(x - 1.6, 34.6, 3.2, 2.8, .4), "#0A0A0D")
        g.fill(rr(x - 1.2, 35, 1.5, 2, .3), "#8F939F")


def proline(g: Pen):
    """The slim stick, laid on its side: a ribbed mushroom knob, silver plate, a red-orange button on each long edge."""
    B = "#232329"
    for y in (-1, 41):
        g.part(rr(12, y, 20, 7, 2), "#E0503F", w=.5)
    g.part(P("M8 2 L118 6 C124 6.4 126 9 126 13 L126 34 C126 38 124 40.6 118 41 L8 45 C3 45 0 43 0 38 L0 9 C0 4 3 2 8 2 Z"), B, edge=.75, w=.65, lift=.24)
    g.part(rr(33, 6, 36, 35.4, 3), "#17171C", w=.5)
    g.line(P("M33.6 6.6 L43 15.6 M68.4 6.6 L59 15.6 M33.6 40.8 L43 31.6 M68.4 40.8 L59 31.6"), "#3A3B44", .5)
    g.fill(ell(51, 23.6, 14), "#0D0D11")
    g.dot(51, 22, 13, "#2B2C34", w=.55)
    for a in range(0, 360, 20):
        g.line(P(f"M{51 + 10 * math.cos(math.radians(a))} {22 + 10 * math.sin(math.radians(a))} L{51 + 12.4 * math.cos(math.radians(a))} {22 + 12.4 * math.sin(math.radians(a))}"), "#0D0D11", .5)
    g.fill(P("M75 9 L117 10.4 C119 10.6 120 11.6 120 13.4 L120 33.6 C120 35.4 119 36.4 117 36.6 L75 38 Z"), "#D3D6DE", "#9A9EAA")
    for k, c in enumerate(RAINBOW):
        g.fill(rr(79 + k * .9, 9.4, .92, 28.2), c)
    g.fill(rr(90, 21, 22, 4, 1), "#4A4C57")


def jaguar_console(g: Pen):
    """241 x 254 x 44 mm: a low black beetle, finned shoulders at the back, a round dish under the slot, a red oval power button."""
    B = "#25252B"
    g.fill(P("M14 40 L82 40 L78 44 L18 44 Z"), "#0A0A0D")
    # shoulders with their fins
    for m in (lambda p: p, lambda p: p.map(lambda x, y: (96 - x, y))):
        g.part(m(P("M20 1 C12 1 7 6 4 14 L1.4 24 L24 24 L28 3 C27 1.4 24 1 20 1 Z")), B, lift=.22)
        for k in range(6):
            g.line(m(P(f"M{19.6 - k * 2.4} {4 + k * 3.1} C{16.4 - k * 2.2} {4.6 + k * 3.1} {13.4 - k * 1.9} {6 + k * 3} {11 - k * 1.5} {8.6 + k * 2.6}")), "#0A0A0D", 1.0)
    g.part(P("M26 2.4 C36 -.6 60 -.6 70 2.4 L74 24 L22 24 Z"), B, lift=.2)
    g.fill(P("M30 4.4 C38 2.8 58 2.8 66 4.4 L67 9 L29 9 Z"), "#101015")
    g.fill(rr(33, 5.2, 30, 2.6, .6), "#000000")
    g.fill(ell(48, 17.4, 15.4, 6.6), "#0D0D11", "#3A3B44")
    g.fill(ell(48, 17.8, 12.4, 5), "#2E2F37", "#1B1C21")
    # bulging oval front
    front = P("M0 28 C2 21 20 20.4 48 20.4 C76 20.4 94 21 96 28 C97 34 90 41 72 42 L24 42 C6 41 -1 34 0 28 Z")
    g.part(P("M2 24 C16 26.6 30 24.4 36 23.4 L60 23.4 C66 24.4 80 26.6 94 24 C97 29 96 38 84 41 C70 43 26 43 12 41 C0 38 -1 29 2 24 Z"), B, edge=.7, lift=.22)
    g.line(P("M6 27 C20 29.4 32 27.2 37 26 L59 26 C64 27.2 76 29.4 90 27"), alpha("#FFFFFF", .22), .5)
    g.fill(rot(ell(48, 28.4, 5.4, 2.4), 0, 48, 28), "#0A0A0D")
    g.fill(ell(48, 28.2, 4.4, 1.8), "#F0535B", "#B5222E")
    for k, (a, b) in enumerate(((11, 25), (14, 23), (12.4, 20))):
        g.line(P(f"M{a} {29 + k * 1.3} L{b} {28.6 + k * 1.3}"), "#C9303A", .7)
    for x in (26, 57):
        g.fill(rr(x - 1, 33.4, 15, 6.4, 2.6), "#0A0A0D")
        g.fill(poly([(x, 34.4), (x + 13, 34.4), (x + 11.8, 38.8), (x + 1.2, 38.8)], .6), "#6A6D79", "#4A4C57")
        for r in range(3):
            for k in range(5):
                g.fill(ell(x + 2.3 + k * 2.1, 35.4 + r * 1.2, .34), "#0A0A0D")


def jaguar_pad(g: Pen):
    """Wide, black and heavy: cross on a disc, three red buttons slanting up, a twelve-key pad below the middle."""
    B = "#26262C"
    shell = P("M34 2 C54 -1 102 -1 122 2 C146 4 156 20 156 40 C156 62 146 80 128 84 C118 86 114 92 108 104 C106 108 102 109 96 109 L60 109 C54 109 50 108 48 104 C42 92 38 86 28 84 C10 80 0 62 0 40 C0 20 10 4 34 2 Z")
    g.part(shell, B, edge=.75, w=.65, lift=.24)
    g.line(P("M14 22 C24 8 42 6 78 5.4 C114 6 132 8 142 22"), alpha("#FFFFFF", .28), .5)
    g.fill(ell(33, 36, 21), "#0D0D11", "#33343D")
    g.fill(ell(33, 36, 16.6), "#3A3B44", "#202127")
    g.fill(cross(33, 36, 13.6, 5, 2), "#5B5E6A", "#3C3E48")
    g.line(cross(33, 36, 13.6, 5, 2), "#0A0A0D", .5)
    for x in (66, 82):
        g.fill(pill(x + 4, 24, 11, 5, 0), "#8F939F", "#6A6D79")
    for x, y in ((104, 48), (120, 37), (137, 27)):
        g.fill(ell(x, y, 10), "#0D0D11")
        g.dot(x, y, 8, "#D93A36", w=.5)
    g.fill(rr(54, 52, 48, 52, 4), "#141419", "#1E1F25")
    for r in range(4):
        for c in range(3):
            g.part(rr(58 + c * 14, 56 + r * 11.6, 12, 8.6, 2), "#7E828E", w=.38)
