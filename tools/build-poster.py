#!/usr/bin/env python3
"""Draws the README poster (docs/assets/poster.png, 1600x800) from the real app icon and real screens.
   python3 -I tools/build-poster.py     (needs Pillow; reads screenshots/ when present, else docs/assets/app/)"""
import os
from PIL import Image, ImageDraw, ImageFilter, ImageFont, ImageChops
R = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
def p(*a): return os.path.join(R, *a)
def first(*c): return next(x for x in c if os.path.exists(x))
W, H = 1600, 800

# --- background: ink with pink / teal / violet pools of light, like a room lit by a cabinet
bg = Image.new("RGB", (W, H), (11, 7, 32))
glow = Image.new("RGB", (W, H), (0, 0, 0))
d = ImageDraw.Draw(glow)
for (x, y, r, c) in [(240, 80, 420, (255, 61, 154)), (1500, 120, 460, (46, 230, 255)), (900, 900, 560, (154, 107, 255)), (1180, 360, 300, (255, 93, 108))]:
    d.ellipse((x - r, y - r, x + r, y + r), fill=tuple(int(v * 0.42) for v in c))
glow = glow.filter(ImageFilter.GaussianBlur(170))
bg = ImageChops.add(bg, glow)
# faint scanlines
sl = Image.new("RGBA", (W, H), (0, 0, 0, 0)); sd = ImageDraw.Draw(sl)
for y in range(0, H, 4): sd.line((0, y, W, y), fill=(0, 0, 0, 38))
bg = Image.alpha_composite(bg.convert("RGBA"), sl)

def rounded(im, radius):
    m = Image.new("L", im.size, 0); ImageDraw.Draw(m).rounded_rectangle((0, 0, im.size[0] - 1, im.size[1] - 1), radius=radius, fill=255)
    out = im.convert("RGBA"); out.putalpha(m); return out
def shadow(canvas, box, radius, color=(0, 0, 0, 170), blur=36, dy=26, spread=0):
    x0, y0, x1, y1 = box
    s = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    ImageDraw.Draw(s).rounded_rectangle((x0 - spread, y0 - spread + dy, x1 + spread, y1 + spread + dy), radius=radius, fill=color)
    return Image.alpha_composite(canvas, s.filter(ImageFilter.GaussianBlur(blur)))
def device(canvas, shot, box, bezel, radius, edge=(70, 56, 150)):
    x0, y0, x1, y1 = box
    canvas = shadow(canvas, box, radius)
    d = ImageDraw.Draw(canvas)
    d.rounded_rectangle(box, radius=radius, fill=(7, 4, 26), outline=edge, width=4)
    iw, ih = (x1 - x0 - 2 * bezel), (y1 - y0 - 2 * bezel)
    sh = shot.convert("RGB").resize((iw, ih), Image.LANCZOS)
    canvas.paste(rounded(sh, max(radius - bezel, 8)), (x0 + bezel, y0 + bezel), rounded(sh, max(radius - bezel, 8)))
    return canvas

# --- the TV: a real Bumper Bash frame, then the real library on the phone in front of it
game = Image.open(first(p("docs/assets/shots/bumperbash-play.png")))
tvw = 760; tvh = 470
tv_box = (760, 130, 760 + tvw, 130 + tvh)
bg = device(bg, game.resize((tvw, tvh)), tv_box, 14, 26)
d = ImageDraw.Draw(bg)
d.rounded_rectangle((1090, 600, 1230, 618), radius=8, fill=(40, 30, 110)); d.rounded_rectangle((1010, 616, 1310, 634), radius=9, fill=(30, 22, 90))
# tablet-ish second screen: the Mac-style library from the TV capture, small, behind
lib = Image.open(first(p("screenshots/appletv/01-library.png"), p("docs/assets/app/tv-library.jpg")))
ph = Image.open(first(p("screenshots/iphone-6.9/04-covers.png"), p("docs/assets/app/iphone-covers.jpg")))
pw = 270; phh = int(pw * 2868 / 1320) + 0
phone_box = (1250, 250, 1250 + pw, 250 + phh)
bg = device(bg, ph, phone_box, 10, 44)

# --- the icon, glowing
icon = Image.open(first(p("docs/assets/icon/export/appstore-1024.png"))).convert("RGBA").resize((210, 210), Image.LANCZOS)
icon = rounded(icon, int(210 * 0.2237))
halo = Image.new("RGBA", bg.size, (0, 0, 0, 0)); ImageDraw.Draw(halo).rounded_rectangle((96, 96, 96 + 210, 96 + 210), radius=47, fill=(255, 77, 157, 190))
bg = Image.alpha_composite(bg, halo.filter(ImageFilter.GaussianBlur(34)))
bg.alpha_composite(icon, (100, 100))

# --- words
px = ImageFont.truetype(p("docs/assets/fonts/PressStart2P.ttf"), 54)
px_s = ImageFont.truetype(p("docs/assets/fonts/PressStart2P.ttf"), 15)
body = ImageFont.truetype("/System/Library/Fonts/SFCompactRounded.ttf", 30)
body.set_variation_by_name("Semibold") if hasattr(body, "set_variation_by_name") else None
def neon(text, xy, font, fill, glow_c, blur=12):
    g = Image.new("RGBA", bg.size, (0, 0, 0, 0)); ImageDraw.Draw(g).text(xy, text, font=font, fill=glow_c + (255,))
    base = Image.alpha_composite(bg, g.filter(ImageFilter.GaussianBlur(blur)))
    ImageDraw.Draw(base).text((xy[0] + 4, xy[1] + 4), text, font=font, fill=(255, 61, 154, 255)) if fill != (255, 61, 154) else None
    ImageDraw.Draw(base).text(xy, text, font=font, fill=fill + (255,))
    return base
bg = neon("Retro games,", (100, 372), px, (255, 255, 255), (255, 61, 154))
bg = neon("together.", (100, 452), px, (61, 255, 176), (61, 255, 176))
ImageDraw.Draw(bg).text((100, 556), "Plug in a controller, send a link, and play.", font=body, fill=(214, 205, 245, 255))
ImageDraw.Draw(bg).text((100, 600), "The couch is back.", font=body, fill=(214, 205, 245, 255))
ImageDraw.Draw(bg).text((100, 700), "FREE  ·  OPEN SOURCE  ·  NO ADS  ·  IPHONE  IPAD  MAC  APPLE TV", font=px_s, fill=(46, 230, 255, 255))
bg.convert("RGB").save(p("docs/assets/poster.png"), optimize=True)
print("poster", os.path.getsize(p("docs/assets/poster.png")) // 1024, "KB")
