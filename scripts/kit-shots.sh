#!/bin/bash
# Capture marketing screenshots + starter-pack covers for the Parlor Arcade kit games (headless, via the test harness).
# usage: scripts/kit-shots.sh   (writes docs/assets/shots/<slug>-{title,play,win}.png at 640x480 and Apple/Parlor/Resources/StarterPack/cover-<slug>.png)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; cd "$ROOT"
python3 -I - "$@" <<'PY'
import subprocess, os, sys, zlib, struct
root=os.getcwd()
# slug, core dir, title frame, play frame, win frame, cover frame (determined from harness first-state report)
games=[("slice-showdown","sliceshowdown"),("pizza-puck","pizzapuck"),("topping-panic","toppingpanic")]
def ppm(path):
    d=open(path,'rb').read()
    parts=d.split(b'\n',3)
    w,h=map(int,parts[1].split()); return w,h,parts[3]
def png(path,w,h,rgb,scale):
    W,H=w*scale,h*scale
    raw=bytearray()
    for y in range(H):
        raw.append(0)
        row=rgb[(y//scale)*w*3:(y//scale+1)*w*3]
        for x in range(w):
            px=row[x*3:x*3+3]
            raw+=px*scale
    def chunk(t,b): 
        c=struct.pack('>I',len(b))+t+b
        return c+struct.pack('>I',zlib.crc32(t+b)&0xffffffff)
    open(path,'wb').write(b'\x89PNG\r\n\x1a\n'+chunk(b'IHDR',struct.pack('>IIBBBBB',W,H,8,2,0,0,0))+chunk(b'IDAT',zlib.compress(bytes(raw),9))+chunk(b'IEND',b''))
for slug,core in games:
    out=subprocess.run(["scripts/kit-test.sh",core,"--nstates","3"],capture_output=True,text=True).stdout
    line=[l for l in out.splitlines() if l.startswith("[4]")][0]
    import re
    first={int(m.group(1)):int(m.group(3)) for m in re.finditer(r's(\d+)=(\d+)\(@(\d+)\)',line)}
    # title: frame 30; play: ~300 frames into PLAY state; end: ~100 frames into the last state
    states=sorted(first)
    frames={"title":30,"play":first[2]+300,"win":first[4]+90 if 4 in first else first[states[-1]]+60}
    d=f"build/shots-{core}"; os.makedirs(d,exist_ok=True)
    subprocess.run(["scripts/kit-test.sh",core,"--shots",d,",".join(str(v) for v in frames.values()),"--nstates","3"],capture_output=True)
    for name,f in frames.items():
        w,h,rgb=ppm(f"{d}/f{f:05d}.ppm")
        png(f"docs/assets/shots/{slug}-{name}.png",w,h,rgb,2)
        if name=="title":
            # square cover: the title frame letterboxed on the navy background, 320x320
            navy=bytes([24,16,58])
            pad=navy*(w*40)
            os.makedirs("Apple/Parlor/Resources/StarterPack",exist_ok=True)
            png(f"Apple/Parlor/Resources/StarterPack/cover-{core}.png",w,h+80,pad+rgb+pad,1)
    print(slug,frames)
PY
