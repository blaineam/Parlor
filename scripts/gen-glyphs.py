#!/usr/bin/env python3
"""Authoring source for the Parlor glyph set. Writes docs/assets/icon/glyphs/*.svg.
24px grid, 2px safe margin, 1.75 stroke, round caps/joins, no fills except dots.
Run via scripts/build-glyphs.sh. Original drawings; no console logos or silhouettes."""
import os, sys
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "docs", "assets", "icon", "glyphs")
os.makedirs(OUT, exist_ok=True)
D = lambda d: f'<path d="{d}"/>'
C = lambda x, y, r, f=False: f'<circle cx="{x}" cy="{y}" r="{r}"' + (' fill="#000" stroke="none"' if f else '') + '/>'
R = lambda x, y, w, h, r=3: f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{r}"/>'
G = {
 # console family shape tags (generic shape + colour tag; see docs/BRAND.md)
 "family-circle":   C(12,12,8),
 "family-square":   R(4.5,4.5,15,15,3),
 "family-triangle": D("M12 4.5 20 19H4Z"),
 "family-diamond":  D("M12 3.5 20.5 12 12 20.5 3.5 12Z"),
 "family-hexagon":  D("M12 3.5 19.5 7.75v8.5L12 20.5l-7.5-4.25v-8.5Z"),
 "family-pill":     R(3.5,7.5,17,9,4.5),
 "family-star":     D("M12 3.5l2.3 6.2 6.2 2.3-6.2 2.3L12 20.5l-2.3-6.2L3.5 12l6.2-2.3Z"),
 "family-arch":     D("M5 20v-8a7 7 0 0 1 14 0v8Z"),
 # library views
 "view-grid":    R(4,4,6.5,6.5,2)+R(13.5,4,6.5,6.5,2)+R(4,13.5,6.5,6.5,2)+R(13.5,13.5,6.5,6.5,2),
 "view-list":    D("M9 7h11M9 12h11M9 17h11")+C(4.75,7,1,True)+C(4.75,12,1,True)+C(4.75,17,1,True),
 "view-shelf":   R(4,4,5,13,1.5)+R(10.5,6.5,4.5,10.5,1.5)+D("M17 17 19.2 6.7")+D("M3 20.5h18"),
 "view-compact": D("M4 7h16M4 12h16M4 17h16"),
 # filters & library
 "filter":    D("M4 6h16M7 12h10M10 18h4"),
 "sort":      D("M8 5v14M5 16l3 3 3-3M16 19V5M13 8l3-3 3 3"),
 "search":    C(10.5,10.5,6)+D("m15 15 5 5"),
 "favorite":  D("M12 20s-7.5-4.6-7.5-10A4.3 4.3 0 0 1 12 7.4 4.3 4.3 0 0 1 19.5 10c0 5.4-7.5 10-7.5 10Z"),
 "recent":    C(12,12,8)+D("M12 7.5V12l3 2"),
 "tag":       D("M4 12.5V5h7.5l8 8-7.5 7.5Z")+C(8.2,8.7,1,True),
 "add-game":  R(4,4,16,16,4)+D("M12 8.5v7M8.5 12h7"),
 # in-game actions
 "save-state":  D("M12 4v9M8.5 9.5 12 13l3.5-3.5")+D("M4.5 14.5V18a1.5 1.5 0 0 0 1.5 1.5h12a1.5 1.5 0 0 0 1.5-1.5v-3.5"),
 "load-state":  D("M12 13V4M8.5 7.5 12 4l3.5 3.5")+D("M4.5 14.5V18a1.5 1.5 0 0 0 1.5 1.5h12a1.5 1.5 0 0 0 1.5-1.5v-3.5"),
 "fast-forward":D("M4 6.5v11L11 12ZM13 6.5v11L20 12Z"),
 "rewind":      D("M20 6.5v11L13 12ZM11 6.5v11L4 12Z"),
 "pause":       R(6,5,4,14,1.5)+R(14,5,4,14,1.5),
 "cheats":      D("M12 3.5v4M12 16.5v4M3.5 12h4M16.5 12h4")+D("M7 7l2 2M15 15l2 2M17 7l-2 2M9 15l-2 2"),
 "achievements":C(12,9.5,5.5)+D("M8.7 14 7 20.5l5-2.5 5 2.5-1.7-6.5")+D("m12 7 .9 1.8 2 .3-1.4 1.4.3 2-1.8-.9-1.8.9.3-2-1.4-1.4 2-.3Z"),
 "netplay":     C(6,17,2.5)+C(18,17,2.5)+C(12,6,2.5)+D("M10.4 8l-3.6 7M13.6 8l3.6 7M8.5 17h7"),
 "controller":  R(2.5,7,19,10.5,5.25)+C(8,12.25,2)+C(15.5,10.75,.9,True)+C(18,13.5,.9,True),
 "skin":        R(5,3.5,10.5,10.5,2.5)+D("M8.5 17.5V16a2.5 2.5 0 0 1 2.5-2.5")+R(9,10,10.5,10.5,2.5),
 "airplay":     D("M7 17H6a2 2 0 0 1-2-2V7a2 2 0 0 1 2-2h12a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2h-1")+D("M12 14.5 16 20H8Z"),
 "settings":    D("M5 8h8M17 8h2M5 16h2M11 16h8")+C(15,8,2)+C(9,16,2),
 "screenshot":  D("M4 8V6a2 2 0 0 1 2-2h2M16 4h2a2 2 0 0 1 2 2v2M20 16v2a2 2 0 0 1-2 2h-2M8 20H6a2 2 0 0 1-2-2v-2")+C(12,12,2.6),
 # empty states (illustration-lite, same grid)
 "empty-library":      D("M3.5 10.5 6 5.5h12l2.5 5")+D("M3.5 10.5V18a1.5 1.5 0 0 0 1.5 1.5h14a1.5 1.5 0 0 0 1.5-1.5v-7.5H15a3 3 0 0 1-6 0Z"),
 "empty-search":       C(10.5,10.5,6)+D("m15 15 5 5M8.5 10.5h4"),
 "empty-friends":      C(8.5,9,3)+C(16,10,2.4)+D("M3.5 19a5 5 0 0 1 10 0M14.5 19a4 4 0 0 1 6.5-3.2"),
 "empty-saves":        R(4.5,3.5,15,17,3)+D("M8.5 8h7M8.5 12h7M8.5 16h3.5"),
 "empty-achievements": D("M7 4.5h10v5a5 5 0 0 1-10 0Z")+D("M7 6.5H4.5v1.5A3 3 0 0 0 7.5 11M17 6.5h2.5V8a3 3 0 0 1-3 3M12 14.5V18M8.5 20h7"),
}
for name, body in G.items():
    svg = ('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" width="24" height="24" fill="none" stroke="#000" '
           f'stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round">{body}</svg>\n')
    open(os.path.join(OUT, name + ".svg"), "w").write(svg)
print(len(G), "glyphs")
