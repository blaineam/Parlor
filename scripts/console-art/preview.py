# SPDX-License-Identifier: AGPL-3.0-or-later
"""Review pictures without a Mac: draws the sets from gen.py as SVG and, when cairosvg is installed, as PNG.  usage: preview.py <outDir> [system ...]"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gen  # noqa: E402
from art import d_of  # noqa: E402


def color(c):
    return f'"{c[:7]}"' + (f' OP-opacity="{int(c[7:9], 16) / 255:.3f}"' if len(c) == 9 else "")


def svg_parts(parts, uid):
    out, defs = [], []
    for i, q in enumerate(parts):
        d = d_of(q["p"])
        if "s" in q:
            out.append(f'<path d="{d}" fill="none" stroke={color(q["s"]).replace("OP", "stroke")} stroke-width="{q["w"]}" stroke-linecap="round" stroke-linejoin="round"/>')
        elif "g" in q:
            n = f"{uid}{i}"
            st = "".join(f'<stop offset="{o}" stop-color={color(c).replace("OP", "stop")}/>' for o, c in ((0, q["f"]), (1, q["g"])))
            defs.append(f'<linearGradient id="{n}" x1="0" y1="0" x2="0" y2="1">{st}</linearGradient>')
            out.append(f'<path d="{d}" fill="url(#{n})"/>')
        else:
            out.append(f'<path d="{d}" fill={color(q["f"]).replace("OP", "fill")}/>')
    return "<defs>" + "".join(defs) + "</defs>" + "".join(out)


HUES = ["#5B3FD6", "#1E8C9A", "#B83A7A", "#2F6FD0", "#7A3FB8", "#1F9B6B"]


def svg_set(name, s, i=0):
    x, y, w, h = s["screen"]
    c = HUES[i % len(HUES)]
    cover = (f'<clipPath id="c{name}"><rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{s["radius"]}"/></clipPath><g clip-path="url(#c{name})">'
             f'<rect x="{x}" y="{y}" width="{w}" height="{h}" fill="{c}"/><circle cx="{x + w * .72}" cy="{y + h * .34}" r="{h * .2}" fill="#fff" opacity=".85"/>'
             f'<path d="M{x} {y + h} L{x + w * .3} {y + h * .5} L{x + w * .52} {y + h * .78} L{x + w * .7} {y + h * .6} L{x + w} {y + h} Z" fill="#0B0720" opacity=".75"/></g>')
    return svg_parts(s["back"], name + "b") + cover + svg_parts(s["front"], name + "f")


def sheet(sets, cols, cell):
    rows = -(-len(sets) // cols)
    W, H = cols * 116 + 12, rows * 190 + 12
    body = ""
    for i, (n, s) in enumerate(sets):
        cx, cy = 12 + (i % cols) * 116, 12 + (i // cols) * 190
        body += f'<g transform="translate({cx} {cy})">{svg_set(n, s, i)}<text x="50" y="178" text-anchor="middle" font-size="7" font-family="sans-serif" fill="#F4ECE6">{n}</text></g>'
    return f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {W} {H}" width="{W * cell / 100}" height="{H * cell / 100}"><rect width="{W}" height="{H}" fill="#120C2A"/>{body}</svg>'


if __name__ == "__main__":
    out = sys.argv[1]
    os.makedirs(out, exist_ok=True)
    sets = [(k, v) for k, v in gen.build().items() if len(sys.argv) < 3 or k in sys.argv[2:]]
    cols = min(6 if len(sets) > 4 else len(sets), len(sets))
    for name, cell in (("sheet", 480 if len(sets) <= 4 else 300), ("small", 110)):
        svg = sheet(sets, cols, cell)
        open(f"{out}/{name}.svg", "w").write(svg)
        try:
            import cairosvg
            cairosvg.svg2png(bytestring=svg.encode(), write_to=f"{out}/{name}.png")
        except ImportError:
            pass
