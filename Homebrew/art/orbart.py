# SPDX-License-Identifier: AGPL-3.0-or-later
# Original art generator shared by the Parlor test cartridges (SNES, SMS/GG, PCE).
# Everything here (the 5x7 font, the orb sprite, the star tiles, the colour
# ramps) is original to the Parlor project, generated procedurally. No third-party
# assets. Palettes deliberately avoid yellow, gold, amber and orange.
#
# Shared indexed-colour conventions (all three systems use the same layout):
#   BG palette   0 backdrop (deep indigo)   1-4 title gradient   5 pale text
#                6-8 star dim/mid/bright    9-12 divider bar / shadow
#   OBJ palette  0 transparent   1-4 player 1 ramp   5-8 player 2 ramp
import math

FONT_SRC = {
 'A': ".###./#...#/#...#/#####/#...#/#...#/#...#", 'B': "####./#...#/#...#/####./#...#/#...#/####.",
 'C': ".####/#..../#..../#..../#..../#..../.####", 'D': "####./#...#/#...#/#...#/#...#/#...#/####.",
 'E': "#####/#..../#..../####./#..../#..../#####", 'F': "#####/#..../#..../####./#..../#..../#....",
 'G': ".####/#..../#..../#.###/#...#/#...#/.####", 'H': "#...#/#...#/#...#/#####/#...#/#...#/#...#",
 'I': "#####/..#../..#../..#../..#../..#../#####", 'J': "..###/...#./...#./...#./...#./#..#./.##..",
 'K': "#...#/#..#./#.#../##.../#.#../#..#./#...#", 'L': "#..../#..../#..../#..../#..../#..../#####",
 'M': "#...#/##.##/#.#.#/#.#.#/#...#/#...#/#...#", 'N': "#...#/##..#/#.#.#/#..##/#...#/#...#/#...#",
 'O': ".###./#...#/#...#/#...#/#...#/#...#/.###.", 'P': "####./#...#/#...#/####./#..../#..../#....",
 'Q': ".###./#...#/#...#/#...#/#.#.#/#..#./.##.#", 'R': "####./#...#/#...#/####./#.#../#..#./#...#",
 'S': ".####/#..../#..../.###./....#/....#/####.", 'T': "#####/..#../..#../..#../..#../..#../..#..",
 'U': "#...#/#...#/#...#/#...#/#...#/#...#/.###.", 'V': "#...#/#...#/#...#/#...#/#...#/.#.#./..#..",
 'W': "#...#/#...#/#...#/#.#.#/#.#.#/##.##/#...#", 'X': "#...#/#...#/.#.#./..#../.#.#./#...#/#...#",
 'Y': "#...#/#...#/.#.#./..#../..#../..#../..#..", 'Z': "#####/....#/...#./..#../.#.../#..../#####",
 '0': ".###./#...#/#..##/#.#.#/##..#/#...#/.###.", '1': "..#../.##../..#../..#../..#../..#../.###.",
 '2': ".###./#...#/....#/...#./..#../.#.../#####", '3': "####./....#/....#/.###./....#/....#/####.",
 '4': "...#./..##./.#.#./#..#./#####/...#./...#.", '5': "#####/#..../####./....#/....#/#...#/.###.",
 '6': ".###./#..../#..../####./#...#/#...#/.###.", '7': "#####/....#/...#./..#../.#.../.#.../.#...",
 '8': ".###./#...#/#...#/.###./#...#/#...#/.###.", '9': ".###./#...#/#...#/.####/....#/....#/.###.",
 '-': "...../...../...../#####/...../...../.....", '.': "...../...../...../...../...../.##../.##..",
 ' ': "...../...../...../...../...../...../.....",
}
FONT = {k: [[1 if c == '#' else 0 for c in row] for row in v.split('/')] for k, v in FONT_SRC.items()}

def text_width(s, scale):
    return len(s) * 6 * scale - scale

class Image:
    def __init__(self, w, h):
        self.w, self.h = w, h
        self.px = [[0] * w for _ in range(h)]
    def put(self, x, y, c):
        if 0 <= x < self.w and 0 <= y < self.h:
            self.px[y][x] = c
    def text(self, x, y, s, scale, colorfn):
        """colorfn(row_in_glyph 0..6) -> palette index."""
        for ch in s:
            g = FONT[ch]
            for r in range(7):
                for c in range(5):
                    if g[r][c]:
                        for dy in range(scale):
                            for dx in range(scale):
                                self.put(x + c * scale + dx, y + r * scale + dy, colorfn(r))
            x += 6 * scale

def title_image(title, line1, line2, w=256, h=56):
    """Top banner: big gradient title with shadow, two small lines, divider bar."""
    im = Image(w, h)
    sc = 3
    tx = (w - text_width(title, sc)) // 2
    im.text(tx + 2, 10, title, sc, lambda r: 9)                 # shadow
    im.text(tx, 8, title, sc, lambda r: 1 + min(3, r * 4 // 7))  # gradient 1..4
    im.text((w - text_width(line1, 1)) // 2, 33, line1, 1, lambda r: 5)
    im.text((w - text_width(line2, 1)) // 2, 43, line2, 1, lambda r: 7)
    for x in range(w):                                           # divider
        im.put(x, h - 3, 10 + ((x // 16) % 3))
        im.put(x, h - 2, 9)
    return im

def to_tiles(im):
    """Cut an Image into 8x8 tiles, dedupe. Returns (tiles, map rows). Tile 0 is blank."""
    blank = tuple([0] * 64)
    tiles, index = [blank], {blank: 0}
    rows = []
    for ty in range(im.h // 8):
        row = []
        for tx in range(im.w // 8):
            t = tuple(im.px[ty * 8 + y][tx * 8 + x] for y in range(8) for x in range(8))
            if t not in index:
                index[t] = len(tiles)
                tiles.append(t)
            row.append(index[t])
        rows.append(row)
    return tiles, rows

def star_tiles():
    """Eight original star tiles (palette 6..8). Tile k of the returned list is star k."""
    out = []
    spots = [(1, 2, 6), (5, 6, 7), (2, 5, 8), (6, 1, 6), (3, 3, 7), (4, 6, 6)]
    for x, y, c in spots:
        t = [0] * 64
        t[y * 8 + x] = c
        out.append(tuple(t))
    for c_arm, c_mid in ((6, 7), (7, 8)):                       # two small plus-shaped stars
        t = [0] * 64
        for dx, dy in ((0, 0), (1, 0), (-1, 0), (0, 1), (0, -1)):
            t[(3 + dy) * 8 + 3 + dx] = c_mid if (dx, dy) == (0, 0) else c_arm
        out.append(tuple(t))
    return out

def star_map(cols, rows, first_tile, first_row, seed=0x5EED):
    """Deterministic sparse star map; entries are tile numbers (first_tile = star 0)."""
    s = seed
    m = []
    for r in range(rows):
        row = []
        for c in range(cols):
            s = (s * 1103515245 + 12345) & 0x7FFFFFFF
            v = (s >> 8) % 100
            row.append(first_tile + (s >> 16) % 8 if (v < 22 and r >= first_row) else 0)
        m.append(row)
    return m

def orb(player):
    """16x16 orb, indices 1-4 (player 0) or 5-8 (player 1); 0 = transparent."""
    base = 0 if player == 0 else 4
    im = Image(16, 16)
    lx, ly, lz = -0.45, -0.55, 0.7
    for y in range(16):
        for x in range(16):
            dx, dy = (x - 7.5) / 7.6, (y - 7.5) / 7.6
            d2 = dx * dx + dy * dy
            if d2 > 1.0:
                continue
            nz = math.sqrt(1 - d2)
            b = dx * lx + dy * ly + nz * lz
            if d2 > 0.80:
                c = 1
            elif b > 0.82:
                c = 4
            elif b > 0.42:
                c = 3
            elif b > 0.05:
                c = 2
            else:
                c = 1
            im.put(x, y, base + c)
    return im

# colour ramps, 4 shades dark->light, RGB8. No yellow/gold/amber/orange.
RAMPS = [
    [(10, 40, 90), (20, 120, 200), (80, 210, 255), (235, 250, 255)],     # cyan
    [(50, 20, 110), (110, 70, 220), (170, 140, 255), (240, 235, 255)],   # violet
    [(100, 10, 80), (210, 40, 160), (255, 110, 210), (255, 230, 245)],   # magenta
    [(10, 70, 40), (30, 170, 90), (110, 240, 150), (230, 255, 240)],     # green
    [(100, 10, 30), (215, 40, 70), (255, 110, 130), (255, 230, 235)],    # red
    [(20, 60, 90), (60, 130, 170), (150, 200, 230), (240, 250, 255)],    # ice
]
BG_PAL = [
    (24, 16, 72),                                                        # 0 backdrop
    (60, 230, 255), (80, 170, 255), (150, 110, 255), (230, 100, 230),    # 1-4 title gradient
    (225, 235, 255),                                                     # 5 pale text
    (70, 70, 130), (130, 150, 220), (235, 245, 255),                     # 6-8 stars
    (30, 14, 70), (60, 200, 255), (150, 110, 255), (230, 100, 230),      # 9-12 shadow, bar
]

# Dark jingle/beep note table (Hz) used by the sound code of each system.
