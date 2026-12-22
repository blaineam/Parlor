# SPDX-License-Identifier: AGPL-3.0-or-later
from art import P, Pen, alpha, cross, dark, ell, light, mix, pill, poly, rot, rr

BLACK = "#1B1B21"


# MARK: three-pronged 64-bit machine

def n64_console(g: Pen):
    """260 x 190 x 73 mm seen from the front and a little above, 96 units wide, 50 tall (plus the cartridge standing in the slot)."""
    C = "#3D3D45"
    # corner pods, behind the body: two-tier drums on dark feet
    for s in (0, 1):
        m = (lambda p: p.map(lambda x, y: (96 - x, y))) if s else (lambda p: p)
        g.fill(m(rr(2.5, 46, 15.5, 4.4, [1, 1, 3, 3])), "#141419")
        g.part(m(P("M0 32 C0 27.5 4 26.5 9 26.5 C16 26.5 20 28 20 33 L20 44 C20 47.4 17 48.4 10.4 48.4 C4 48.4 .8 47.4 .6 44 Z")), dark(C, .1), lift=.16)
        g.line(m(P("M.5 39.6 C5 42 15 42 20 39.8")), "#19191F", .6)
        g.line(m(P("M2 31.4 C3.4 28.8 6 28.2 9.6 28.2")), alpha("#FFFFFF", .22), .6)
    # front wall, its underside lifted in a shallow arch
    g.part(P("M5 26 L91 26 L90 42.4 C86 43.6 82 44 77 44 C68 42.6 60 42.2 48 42.2 C36 42.2 28 42.6 19 44 C14 44 10 43.6 6 42.4 Z"), dark(C, .16), lift=.06)
    # top: narrow at the back, a domed centre and two hollows along the front edge
    top = P("M20 4 L76 4 C80 4 82 5.4 83.4 8 L92.4 26 C93.4 28.6 91.6 30 88.6 29.6 C80 28.4 73 27.6 67 25.4 C60 22.8 56 21.8 48 21.8 C40 21.8 36 22.8 29 25.4 C23 27.6 16 28.4 7.4 29.6 C4.4 30 2.6 28.6 3.6 26 L12.6 8 C14 5.4 16 4 20 4 Z")
    g.fill(top, light(C, .2), dark(C, .04))
    g.line(top, dark(C, .6), .6)
    g.line(P("M8.5 27.8 C17 26.8 23 25.8 29 23.7 C36 21.2 40 20.2 48 20.2 C56 20.2 60 21.2 67 23.7 C73 25.8 79 26.8 87.5 27.8"), alpha("#FFFFFF", .26), .6)
    # the U-shaped valley round the slot, vents along its front lip
    g.fill(P("M25 4.2 L71 4.2 C70.6 9 69 14.6 63 15 L33 15 C27 14.6 25.4 9 25 4.2 Z"), "#232329", "#31313A")
    for k in range(15):
        x = 32.6 + k * 2.2
        g.fill(poly([(x, 11.4), (x + 1.1, 11.4), (x + .7, 14.1), (x - .4, 14.1)], .2), "#0C0C11")
    # cartridge: one shallow arch over the whole top, seams under its ends
    K = "#A3A4AC"
    g.fill(rr(26, 6.4, 44, 3, 1), "#0A0A0E")
    g.part(P("M27.4 8.4 L27.4 -6 C27.4 -7.4 28 -7.8 29.4 -8.2 C41 -12.4 55 -12.4 66.6 -8.2 C68 -7.8 68.6 -7.4 68.6 -6 L68.6 8.4 Z"), K, edge=.55)
    g.line(P("M33.8 -9.4 L33.8 8.2 M62.2 -9.4 L62.2 8.2"), dark(K, .4), .5)
    g.fill(P("M36.4 -6.4 C43 -8.4 53 -8.4 59.6 -6.4 L59.6 6.8 L36.4 6.8 Z"), "#4C62C8", "#7D4FC4")
    g.fill(ell(43, 1, 3), alpha("#FFFFFF", .75))
    g.fill(poly([(49, 4), (53, -2), (57, 4)], .6), alpha("#FFFFFF", .55))
    g.line(P("M36.4 -6.4 C43 -8.4 53 -8.4 59.6 -6.4 L59.6 6.8 L36.4 6.8 Z"), dark(K, .5), .4)
    # power slider left, reset right, memory lid between them
    for x in (24, 72):
        g.fill(rot(rr(x - 3, 14.6, 6, 9.6, 3), 0, x, 19), "#25252C", "#4B4B55")
        g.part(rr(x - 1.9, 15.6 if x < 48 else 17.2, 3.8, 5.6, 1.9), "#2C2C34", lift=.22)
    lid = P("M39.4 16.6 L56.6 16.6 L58.4 20.6 C54 19.4 42 19.4 37.6 20.6 Z")
    g.line(lid, "#1E1E24", .55)
    g.fill(rr(45.8, 16.4, 4.4, 1.3, .4), "#141419")
    # badge, lamp, four ports in two pairs
    g.fill(P("M38.6 24.6 C44 23.4 52 23.4 57.4 24.6 C58.4 24.9 58.7 25.6 58.4 26.6 L55.8 36.4 C55.5 37.6 55 38 53.8 38 L42.2 38 C41 38 40.5 37.6 40.2 36.4 L37.6 26.6 C37.3 25.6 37.6 24.9 38.6 24.6 Z"), "#0B0B0F", "#17171D")
    g.fill(P("M39.8 25.8 C45 24.8 50 24.8 53 25.2 L45.6 36.6 L42.6 36.6 Z"), alpha("#FFFFFF", .13), alpha("#FFFFFF", .02))
    g.fill(pill(48, 40, 5, 1.3), "#120608")
    g.fill(pill(48, 40, 3, .7), "#FF4B55")
    for i, x in enumerate((24.6, 34.8, 61.2, 71.4)):
        y = 34.4 if i in (0, 3) else 33.6
        g.part(ell(x, y, 4.7), "#B4B5BD", edge=.55)
        g.fill(P(f"M{x - 2.9} {y + 1.7} L{x - 2.9} {y - .2} C{x - 2.9} {y - 3.6} {x + 2.9} {y - 3.6} {x + 2.9} {y - .2} L{x + 2.9} {y + 1.7} Z"), "#0E0E13")
        for k in (-1.5, 0, 1.5):
            g.fill(ell(x + k, y + .4, .5), "#8F919C")
        for k in range(i + 1):
            g.fill(ell(x - i * .55 + k * 1.1, y + 3.2, .3), "#5B5C66")


def n64_pad(g: Pen):
    """Millimetres, 160 x 153: the outer prongs end 33 mm above the centre one, which carries the stick."""
    C = "#B3B4BB"
    for m in (lambda p: p, lambda p: p.map(lambda x, y: (160 - x, y))):
        g.part(m(P("M12 26 C14 14 26 9 47 10 L48 24 L14 34 Z")), dark(C, .22), w=.5)   # shoulder button behind the shell
    shell = P("M48 13 C50 3 60 0 80 0 C100 0 110 3 112 13 C126 12 139 14 147 22 C158 32 162 46 160.6 62 C160 84 158 100 156.4 113 "
              "C154.6 125 139 125 136.6 114 C133 98 126 84 112.5 78 C106 75.6 104.4 80 103.8 88 C102.6 108 98.4 128 94.6 141 "
              "C91 156 69 156 65.4 141 C61.6 128 57.4 108 56.2 88 C55.6 80 54 75.6 47.5 78 C34 84 27 98 23.4 114 C21 125 5.4 125 3.6 113 "
              "C2 100 0 84 -.6 62 C-2 46 2 32 13 22 C21 14 34 12 48 13 Z")
    g.fill(shell, light(C, .22), dark(C, .16))
    # moulded light: down the left of each prong
    g.fill(P("M6 58 C8 82 9 98 10.6 111 C11.4 116 14.6 116 15.6 111 C18 98 24 84 38 76 C24 74 14 68 6 58 Z"), alpha("#FFFFFF", .2))
    g.fill(P("M63 100 C65 118 69 134 71.6 142 C73 146 78 147 80 146 L80 108 C73 107 67 104 63 100 Z"), alpha("#FFFFFF", .18))
    g.fill(P("M122 77 C134 84 140 98 142 111 C143 116 146 117 148 113 C146 98 141 84 130 74 Z"), alpha("#FFFFFF", .2))
    g.line(shell, dark(C, .58), .65)
    g.line(P("M52 14 C56 6 64 3.4 80 3.4 C96 3.4 104 6 108 14"), alpha("#FFFFFF", .6), .5)
    g.line(pill(80, 20, 34, 8.4), dark(C, .24), .4)        # the raised pill where the name was; left blank
    # cross pad
    g.fill(ell(30, 50, 18.5), dark(C, .13), light(C, .1))
    g.fill(cross(30, 50, 13, 4.7, 1.8), "#4A4B56", "#30313A")
    g.line(cross(30, 50, 13, 4.7, 1.8), "#1C1C23", .5)
    for dx, dy, a in ((0, -9, 0), (9, 0, 90), (0, 9, 180), (-9, 0, 270)):
        g.fill(rot(poly([(30 + dx - 2.2, 50 + dy + 1.6), (30 + dx, 50 + dy - 2), (30 + dx + 2.2, 50 + dy + 1.6)]), a, 30 + dx, 50 + dy), "#23242B")
    # stick: dark bowl with its eight-sided gate, a pale ribbed cap
    g.fill(ell(80, 88, 17.6), "#6E707B", "#4B4D58")
    g.line(ell(80, 88, 17.6), "#33343D", .5)
    import math
    g.fill(poly([(80 + 12 * math.cos(math.radians(22.5 + 45 * k)), 88 + 12 * math.sin(math.radians(22.5 + 45 * k))) for k in range(8)], 1), "#1E1E25")
    g.dot(80, 86.4, 8.6, "#DCDDE2", w=.5)
    g.line(ell(80, 86.4, 5.4), "#A2A4AE", .4)
    g.line(ell(80, 86.4, 2.6), "#A2A4AE", .4)
    # start, B and A on their little bridge, and the four C buttons round their ring
    g.dot(80, 54, 7.2, "#E23A40", w=.5)
    g.fill(rot(rr(103, 51, 26, 17, 8.5), 48, 116, 59.5), dark(C, .12), light(C, .06))
    g.dot(110, 53, 7, "#1FA35B", w=.5)
    g.dot(121.6, 65, 7, "#2F62D9", w=.5)
    g.line(ell(133.5, 43, 10.4), dark(C, .3), .4)
    for x, y in ((133.5, 33), (123.6, 43), (143.4, 43), (133.5, 53)):
        g.dot(x, y, 5.4, "#E9EAF0", w=.55)                    # the real ones are yellow; the design rule keeps them silver
    for x, y, a in ((133.5, 33, 0), (143.4, 43, 90), (133.5, 53, 180), (123.6, 43, 270)):
        g.fill(rot(poly([(x - 1.9, y + 1.3), (x, y - 1.8), (x + 1.9, y + 1.3)]), a, x, y), "#6E707B")


# MARK: 8-bit front loader

def nes_console(g: Pen):
    """256 x 203 x 89 mm: light over dark grey, a wide door left, the ribbed black band and both ports to its right."""
    L, D = "#C3C4C8", "#6F7079"
    k = 96 / 256
    bx = 179 * k
    bw = 45 * k
    top = P("M9 0 L87 0 L96 14 L0 14 Z")
    g.part(top, light(L, .1), drop=.05)
    band = poly([(9 + 78 * .699, 0), (9 + 78 * .875, 0), (bx + bw, 14), (bx, 14)])
    g.fill(band, "#1A1A1F")
    for i in range(5):
        t0 = .2 + i * .14
        xa, xb = (9 + 78 * .699) * (1 - t0) + bx * t0, (9 + 78 * .875) * (1 - t0) + (bx + bw) * t0
        g.line(P(f"M{xa + 1.4} {14 * t0} L{xb - 1.4} {14 * t0}"), "#9FA0A7", .8)
    # upper shell, then the darker base that tucks in at the floor
    g.part(P("M0 30 L96 30 L96 34 L91 47 L5 47 L0 34 Z"), D)
    g.part(rr(0, 14, 96, 17, .8), L)
    g.fill(P(f"M{bx} 14 L{bx + bw} 14 L{bx + bw} 47 L{bx} 47 Z"), "#23232A", "#141419")
    g.part(rr(11.4, 14.2, 55, 12.6, .8), light(L, .05), w=.6)              # the door
    g.fill(rr(11.4, 25.2, 55, 1.6, .5), alpha("#000000", .25))
    g.fill(P("M31 26.8 C32 24.4 46 24.4 47 26.8 Z"), "#5C5D66")            # finger lip
    g.fill(rr(14.4, 20.4, 17, 1.6, .5), "#C9353F")                          # red lettering, left unreadable
    g.fill(rr(14.4, 22.9, 11, 1, .4), "#C9353F")
    # buttons
    g.fill(rr(8.8, 31.6, 27, 11.6, .8), "#2A2A31")
    g.fill(rr(11, 36, 2.4, 2.4, .4), "#FF4B55")
    for x in (15, 25.2):
        g.part(rr(x, 34.6, 8.6, 5, .7), "#8E9098", w=.5)
        g.fill(rr(x + 1.8, 36.6, 5, 1, .4), "#C9353F")
    # two upright ports, one corner cut
    for x in (69.2, 76.8):
        g.fill(poly([(x, 33), (x + 4.3, 33), (x + 6, 35), (x + 6, 43.4), (x, 43.4)], .6), "#4A4B55")
        g.fill(poly([(x + .9, 34), (x + 3.9, 34), (x + 5.1, 35.5), (x + 5.1, 42.5), (x + .9, 42.5)], .4), "#08080B")
        for r in range(4):
            g.fill(ell(x + 2, 35.6 + r * 1.8, .42), "#C6C7CE")
        for r in range(3):
            g.fill(ell(x + 3.8, 37.2 + r * 1.8, .42), "#C6C7CE")


def nes_pad(g: Pen):
    """123 x 53 mm."""
    L = "#C6C7CB"
    g.part(rr(0, 0, 123.4, 53.2, 2.6), L, edge=.5, w=.65)
    g.fill(rr(3.8, 8.6, 115.8, 41, 1.6), "#1D1D23", "#141419")
    for y, h in ((9.4, 5.2), (17, 5), (24.4, 5), (46, 3)):
        g.fill(rr(40, y, 35, h, .8), "#8C8E97")
    g.fill(rr(40, 31.6, 35, 12.4, 1.2), "#B9BABF")
    for x in (49, 65.8):
        g.fill(pill(x, 38, 11, 4.4), "#23232A")
    for x in (49, 65.8):
        g.fill(rr(x - 4.4, 26, 8.8, 1.7, .4), "#C9353F")
    g.fill(cross(21.7, 30.5, 13.2, 5, 1), "#5B5D67")
    g.fill(cross(21.7, 30.5, 11.8, 4, .8), "#33343D", "#1C1C22")
    g.line(ell(21.7, 30.5, 2.4), "#101015", .4)
    for x in (87, 104):
        g.fill(rr(x - 7.4, 30.4, 14.8, 14.8, 1.6), "#C6C7CB")
        g.dot(x, 37.8, 5.7, "#C9303A", w=.5)
    g.fill(rr(82, 21.6, 28, 3, .6), "#C9353F")


# MARK: 16-bit

def snes_console(g: Pen):
    """203 x 254 x 68 mm, the North American shape: a stepped hump, two flat ramps down the front, purple sliders."""
    L, D = "#C4C3CC", "#8F8D9B"
    V = "#6B58B5"
    g.fill(rr(5, 47, 86, 3, 1), "#4A4956")
    g.part(P("M9 6 L87 6 L95 34 L95 45 C95 47.6 94 48.4 91 48.4 L5 48.4 C2 48.4 1 47.6 1 45 L1 34 Z"), L)            # whole shell
    g.fill(P("M1.4 34 L94.6 34 L94.6 45 C94.6 47.4 93.4 48 91 48 L5 48 C2.6 48 1.4 47.4 1.4 45 Z"), dark(L, .06), dark(L, .22))  # front wall
    g.line(P("M1.2 34 L94.8 34"), dark(L, .3), .5)
    for k in range(23):                                                                                                       # ribbed skirt
        g.line(P(f"M{4.4 + k * 3.95} 43.6 L{4.4 + k * 3.95} 47.4"), dark(L, .32), .5)
    # raised centre hump with the slot
    g.part(P("M22 0 L74 0 L78 17 L18 17 Z"), D, lift=.2)
    g.part(P("M27 1.6 L69 1.6 L71 10 L25 10 Z"), dark(D, .14), w=.4)
    g.fill(rr(29, 3.8, 38, 3.8, .8), "#0B0B10")
    g.line(P("M29.4 8.4 L66.6 8.4"), alpha("#FFFFFF", .35), .5)
    # power, eject, reset at the head of the ramps
    for x in (25, 60):
        g.fill(rr(x - 1.4, 17.6, 14, 6.4, 1.2), dark(L, .36))
        g.part(rr(x, 18.4, 11.2, 4.4, 1), V, w=.5, lift=.24)
        for k in range(4):
            g.line(P(f"M{x + 3 + k * 1.7} 19.4 L{x + 3 + k * 1.7} 21.8"), dark(V, .35), .4)
    g.part(P("M41.4 17.4 L54.6 17.4 L56 25 L40 25 Z"), dark(D, .22), w=.5)
    g.line(P("M43 23 L53 23"), alpha("#FFFFFF", .25), .6)
    # ramps, port in each foot
    for x in (14, 55):
        g.part(P(f"M{x + 2} 25.6 L{x + 25} 25.6 L{x + 27} 44.6 L{x} 44.6 Z"), light(L, .05), w=.5)
        g.fill(rr(x + 3, 33.6, 21, 7.6, 3.8), "#5C5B69")
        g.fill(rr(x + 4, 34.5, 19, 5.8, 2.9), "#0D0D12")
        for k in range(7):
            g.fill(ell(x + 6.6 + k * 2.15 + (1.1 if k > 3 else 0), 37.4, .6), "#A9A9B6")
    g.fill(ell(7.2, 38.6, 1.2), "#4A1218")
    g.fill(ell(7.2, 38.6, .8), "#FF4B55")


def snes_pad(g: Pen):
    """144 x 61 mm dog-bone; lavender dished X and Y, purple domed A and B."""
    L = "#C9C8D1"
    for x in (17, 96):
        g.part(rr(x, -2.6, 31, 9, 4.4), "#8F8D9B", w=.5)
    shell = P("M31 0 L113 0 C131 0 144.4 14 144.4 31.4 C144.4 49 131 62.8 113.6 62.8 C104 62.8 97.6 60 92 55.4 L52.4 55.4 C46.8 60 40.4 62.8 30.8 62.8 C13.4 62.8 0 49 0 31.4 C0 14 13.4 0 31 0 Z")
    g.part(shell, L, edge=.5, w=.65)
    g.line(P("M14 9 C22 2.6 28 2.4 36 2.4 L108 2.4 C118 2.4 124 4 130.6 9"), alpha("#FFFFFF", .65), .5)
    g.fill(ell(31, 32, 18), dark(L, .12), light(L, .1))
    g.fill(cross(31, 32, 12.6, 4.7, 1.4), "#45444F", "#2A2A32")
    g.line(cross(31, 32, 12.6, 4.7, 1.4), "#17171C", .5)
    g.fill(ell(31, 32, 2.6), "#1F1F26")
    g.fill(ell(113.7, 32, 27.4), "#9C9AA8", "#8A8896")
    for a, b in (((101, 32), (113.7, 21.4)), ((113.7, 42.6), (126.4, 32))):
        cx, cy = (a[0] + b[0]) / 2, (a[1] + b[1]) / 2
        g.fill(pill(cx, cy, 33, 16.4, -39.8), light(L, .05))
    for x, y in ((113.7, 21.4), (101, 32)):
        g.fill(ell(x, y, 6), "#8E83C6", "#B9B0E4")
        g.line(ell(x, y, 6), "#4C4480", .5)
    for x, y in ((126.4, 32), (113.7, 42.6)):
        g.dot(x, y, 6, "#5B47A8", w=.5)
    for x in (59, 75):
        g.fill(pill(x, 37, 12.6, 5, -42), "#4B4A56", "#35343E")


# MARK: the red visor

def vb_console(g: Pen):
    """The unit from the player's side: red shell, black flared eyeshade, on two wire legs. 96 wide, 108 tall; the cover glows in the eyepiece."""
    R, B = "#C8202F", "#1C1A20"
    for s in (1, -1):
        x = lambda v: 48 + s * v
        g.line(P(f"M{x(5)} 66 L{x(17)} 103 L{x(37)} 105.6 M{x(17)} 103 L{x(6)} 106"), "#0C0B10", 2.6)
        g.line(P(f"M{x(5)} 66 L{x(17)} 103 L{x(37)} 105.6 M{x(17)} 103 L{x(6)} 106"), "#4B4954", 1.3)
    g.part(rr(39, 58, 18, 11, 2.6), B)
    for x in (37.4, 58.6):
        g.dot(x, 64.4, 3.2, "#3A3843")
    # shell
    g.part(P("M17 3 C30 0 66 0 79 3 C88 5 93 10 95 19 L96 32 L0 32 L1 19 C3 10 8 5 17 3 Z"), R, edge=.55)
    g.line(P("M14 6.4 C28 3 68 3 82 6.4"), alpha("#FFFFFF", .4), .8)
    g.part(P("M0 31 L96 31 L94 47 C92 56 86 60.6 77 60.6 L62 60.6 C57 60.6 54.6 57 48 57 C41.4 57 39 60.6 34 60.6 L19 60.6 C10 60.6 4 56 2 47 Z"), B, lift=.16)
    for s in (1, -1):
        for k in range(5):
            g.line(P(f"M{48 + s * (41 + k * 1.1)} {37 + k * 2.6} L{48 + s * (45.4 - k * .5)} {37 + k * 2.6}"), "#4B4954", .7)
    # dial and slider on top
    g.part(ell(41, 3.6, 4.6, 2.2), "#8E8E98", w=.5)
    g.part(rr(51, 2, 12, 3.2, 1.4), "#33323B", w=.5)
    g.fill(rr(56, 1.4, 3.4, 4, .9), "#9C9CA6")
    # the soft shade: a wide bean with a notch for the nose
    shade = P("M22 8 L74 8 C85 8 90 15 90 26 L90 36 C90 49 84 56 73 56 L64 56 C57 56 55 50 48 50 C41 50 39 56 32 56 L23 56 C12 56 6 49 6 36 L6 26 C6 15 11 8 22 8 Z")
    g.fill(shade, "#35333D", "#17151B")
    g.line(shade, "#08070B", .8)
    g.line(P("M12 20 C13 13.4 17 10.6 23 10.6 L73 10.6 C79 10.6 83 13.4 84 20"), alpha("#FFFFFF", .22), .7)
    g.fill(P("M25 12.6 L71 12.6 C80 12.6 85 18 85 27 L85 34 C85 44 80 50.6 71 50.6 L65 50.6 C58 50.6 55 45 48 45 C41 45 38 50.6 31 50.6 L25 50.6 C16 50.6 11 44 11 34 L11 27 C11 18 16 12.6 25 12.6 Z"), "#060409")


def vb_pad(g: Pen):
    """An M of two long handles with a cross on each side; only A and B are red."""
    B = "#26242C"
    shell = P("M58 6 C61 1 89 1 92 6 C100 4 112 4 122 8 C138 14 148 28 149 44 C150 60 147 84 142 108 C140 119 124 119 121 108 C117 92 110 76 98 68 C92 64 86 66 82 66 L68 66 C64 66 58 64 52 68 C40 76 33 92 29 108 C26 119 10 119 8 108 C3 84 0 60 1 44 C2 28 12 14 28 8 C38 4 50 4 58 6 Z")
    g.part(rr(56, 48, 38, 30, 5), "#1A181F", w=.5)
    g.part(shell, B, edge=.65, w=.65, lift=.2)
    g.line(P("M14 20 C24 10 40 7.4 56 9.4 M94 9.4 C110 7.4 126 10 136 20"), alpha("#FFFFFF", .3), .5)
    g.fill(rr(66, 6, 18, 7, 2), "#8E8E98")
    g.fill(rr(74, 7, 7, 5, 1.2), "#D5D5DC")
    for x in (27, 123):
        g.fill(ell(x, 38, 16), "#17151B", "#302E38")
        g.fill(cross(x, 38, 12, 4.4, 1.4), "#4E4C58", "#33313B")
        g.line(cross(x, 38, 12, 4.4, 1.4), "#0C0B10", .5)
    for x, y in ((50, 50), (58, 38)):
        g.dot(x, y, 4.6, "#9C9CA6", w=.45)
    for x, y in ((91, 50), (101, 38)):
        g.dot(x, y, 5.8, "#D42536", w=.5)
