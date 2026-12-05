#!/usr/bin/env python3
"""Writes the Monkr designs (docs/appstore-screenshots/Parlor-<device>.monkr) used by tools/frame_screenshots.mjs.
Device renders on a neon-violet gradient with a two-line caption on top; captions come from captions*.json. No yellow or gold anywhere."""
import json, os
OUT = os.path.join(os.path.dirname(__file__), '..', 'docs', 'appstore-screenshots')
GRAD = "radial-gradient(ellipse 80% 40% at 50% 0%, rgba(255,92,200,0.35) 0%, rgba(255,92,200,0) 70%), linear-gradient(165deg, #0b0620 0%, #231046 45%, #4a1670 100%)"
def block(i, y, size, w=800):
    return {"id": f"caption-{i}", "text": "", "fontSize": size, "color": "#FFFFFF", "position": "custom", "fontWeight": w,
            "fontFamily": "Avenir Next", "textAlign": "center", "letterSpacing": -0.5, "lineHeight": 1.12, "x": 50, "y": y,
            "tiltX": 0, "tiltY": 0, "rotation": 0,
            "shadow": {"enabled": True, "color": "rgba(10,4,30,0.6)", "blur": 22, "offsetX": 0, "offsetY": 5},
            "arcDegrees": 0, "pathType": "arc", "maxWidth": 0}
def design(canvas, preset, dev, color, scale, x, y, blocks, pad=60):
    return {"version": 3,
            "background": {"type": "gradient", "solidColor": "#231046", "gradientCss": GRAD, "gradientName": "Neon Parlor", "imageUrl": None},
            "canvasSize": {"width": canvas[0], "height": canvas[1], "presetName": preset}, "padding": pad,
            "exportConfig": {"scale": 1, "format": "png"}, "textOverlay": {}, "textBlocks": blocks,
            "sceneObjects": [{"id": "obj-1", "deviceId": dev, "deviceColorId": color, "screenshotUrl": None, "screenshotFile": None,
                              "extraScreenshots": [], "x": x, "y": y, "scale": scale, "rotation": 0, "tiltX": 0, "tiltY": 0,
                              "shadow": {"enabled": True, "color": "rgba(0,0,0,0.5)", "blur": 70, "spread": 0, "offsetX": 0, "offsetY": 20},
                              "frameStyle": "default", "borderRadius": 0,
                              "glow": {"enabled": False, "color": "rgba(255,255,255,0.6)", "blur": 20, "spread": 2}}]}
D = {
 "iphone": design((1320, 2868), 'iPhone 6.9"', "iphone-18-pro-max", "black", 1.78, 50, 60.5, [block(1, 6.4, 104), block(2, 10.4, 104)]),
 "ipad":   design((2064, 2752), 'iPad Pro 13"', "ipad-pro-13", "space-gray", 3.05, 50, 58.5, [block(1, 6.0, 138), block(2, 10.2, 138)]),
 "mac":    design((2880, 1800), 'Mac 16:10', "macbook-air-13", "silver", 4.2, 50, 56, [block(1, 7.5, 128), block(2, 14.0, 128)], 80),
 "tv":     design((3840, 2160), 'Apple TV 4K', "tv-flat", "black", 3.55, 50, 57, [block(1, 7.5, 150), block(2, 14.0, 150)], 80),
}
for k, v in D.items():
    with open(os.path.join(OUT, f"Parlor-{k}.monkr"), "w") as f: json.dump(v, f, indent=1)
print("wrote", ", ".join(D))
