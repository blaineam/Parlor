#!/usr/bin/env python3 -I
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Boot every game in a directory headlessly and write a pass/fail report.

usage: import-qa.py --content DIR --cores DIR --report FILE [--frames 600] [--timeout 240] [--only EXT,...]
  DIR    a folder of game files, or Parlor's library ROMs folder (disc games live in their own sub-folders, main file = .m3u/.cue/.chd/.iso/.pbp)
  --cores  folder of <core>_libretro.dylib for this machine (build/cores/macosx)
  FILE   written OUTSIDE any git repository: it names the games. Stdout only shows generic per-format counts.
Needs build/bootcheck (make -C tools/capture ../../build/bootcheck).
"""
import argparse, collections, json, os, subprocess, sys, time

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
DISC_MAIN = [".m3u", ".cue", ".chd", ".pbp", ".iso", ".img"]
# Cores that render through the host's GL bridge cannot run in bootcheck; they go through the parlor-host `boot` example
# (cargo build --release -p parlor-host --example boot) with the options the app uses (CoreDefaults.swift).
GL_CORES = {
    "mupen64plus_next": ["mupen64plus-rsp-plugin=hle", "mupen64plus-cpucore=cached_interpreter"],
    "ppsspp": ["ppsspp_cpu_core=IR JIT"],
}

def is_psp_pbp(path):
    """A .pbp is a PSP eboot unless its DATA.PSAR section holds a PlayStation disc image (PSISOIMG / PSTITLEIMG)."""
    import struct
    with open(path, "rb") as f:
        h = f.read(0x28)
        if h[:4] != b"\0PBP" or len(h) < 0x28: return False
        psar = struct.unpack("<I", h[0x24:0x28])[0]
        size = os.fstat(f.fileno()).st_size
        if psar <= 0 or psar + 16 > size: return True
        f.seek(psar); tag = f.read(16)
        return not (tag.startswith(b"PSISOIMG") or tag.startswith(b"PSTITLEIMG"))

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--content", required=True); ap.add_argument("--cores", required=True); ap.add_argument("--report", required=True)
    ap.add_argument("--frames", type=int, default=600); ap.add_argument("--timeout", type=int, default=240)
    ap.add_argument("--only", default=""); ap.add_argument("--system-dir", default="/tmp")
    a = ap.parse_args()
    if os.path.commonpath([os.path.abspath(a.report), ROOT]) == ROOT:
        sys.exit("refusing to write the report inside the repository")
    systems = json.load(open(os.path.join(ROOT, "data", "systems.json")))["systems"]
    by_ext = {}
    for s in systems:
        for e in s["extensions"]: by_ext.setdefault(e, s)
    only = {e for e in a.only.split(",") if e}
    # choose the entry file of each game
    items = []
    for dirpath, dirs, files in os.walk(a.content):
        dirs[:] = sorted(d for d in dirs if not d.startswith("."))
        names = sorted(f for f in files if not f.startswith("."))
        taken = set()
        for ext in DISC_MAIN:
            mains = [f for f in names if f.lower().endswith(ext)]
            if ext in (".cue", ".img") and any(f.lower().endswith(".m3u") for f in names): continue
            if ext != ".m3u" and any(f.lower().endswith(".m3u") for f in names): continue
            for f in mains:
                if f not in taken: items.append(os.path.join(dirpath, f)); taken.add(f)
            if mains and ext in (".m3u",): break
        for f in names:
            e = os.path.splitext(f)[1].lower()
            if f in taken or e in DISC_MAIN or e == ".bin" and any(n.lower().endswith(".cue") for n in names): continue
            if e[1:] in by_ext: items.append(os.path.join(dirpath, f))
    rows = []
    summary = collections.OrderedDict()
    for path in items:
        ext = os.path.splitext(path)[1].lower()
        if only and ext[1:] not in only: continue
        sysinfo = by_ext.get(ext[1:])
        if ext in (".iso", ".pbp") and b"PSP GAME" in open(path, "rb").read(0x9400): sysinfo = next((x for x in systems if x["id"] == "psp"), sysinfo)
        if ext == ".pbp" and is_psp_pbp(path): sysinfo = next((x for x in systems if x["id"] == "psp"), sysinfo)
        key = "%s .%s" % (sysinfo["shortName"] if sysinfo else "?", ext[1:])
        s = summary.setdefault(key, [0, 0, collections.Counter()])
        s[0] += 1
        if not sysinfo: rows.append((path, "no system", "")); s[2]["no system"] += 1; continue
        core = sysinfo["defaultCore"]
        dylib = os.path.join(a.cores, core + "_libretro.dylib")
        if not os.path.exists(dylib): rows.append((path, "core missing: " + core, "")); s[2]["core " + core + " not built"] += 1; continue
        if core in GL_CORES:
            boot = os.path.join(ROOT, "target", "release", "examples", "boot")
            if not os.path.exists(boot): rows.append((path, "boot example not built", "")); s[2]["boot example not built"] += 1; continue
            t = time.time()
            try:
                p = subprocess.run([boot, dylib, path, str(a.frames), "/dev/null"] + GL_CORES[core], capture_output=True, text=True, timeout=a.timeout)
                out = p.stdout
            except subprocess.TimeoutExpired:
                out = ""
            import re
            m = re.search(r"frame (\d+)x(\d+): (\d+) non-black", out); r = re.search(r"ran (\d+) frames in ([\d.]+)s = ([\d.]+) fps", out)
            ok = bool(m and r and int(m.group(3)) > 0)
            reason = "" if ok else ("black frame" if m else "did not run")
            if ok: s[1] += 1
            else: s[2][reason] += 1
            rows.append((path, "OK" if ok else "FAIL: " + reason, (out.replace("\n", " | ")[:200]) + " wall=%.0fs core=%s" % (time.time() - t, core)))
            continue
        cmd = [os.path.join(ROOT, "build", "bootcheck"), "--core", dylib, "--content", path, "--frames", str(a.frames), "--system-dir", a.system_dir, "--swap-disc"]
        t = time.time()
        try:
            p = subprocess.run(cmd, capture_output=True, text=True, timeout=a.timeout)
            line = next((l for l in p.stdout.splitlines() if l.startswith("BOOT ")), "BOOT load=FAIL reason=crash rc=%s" % p.returncode)
        except subprocess.TimeoutExpired:
            line = "BOOT load=FAIL reason=timeout(%ss)" % a.timeout
        fields = dict(kv.split("=", 1) for kv in line[5:].split() if "=" in kv)
        ok = fields.get("load") == "ok" and int(fields.get("content_frames", "0")) > 0
        reason = fields.get("reason", "?") if not ok else ""
        if ok: s[1] += 1
        else: s[2][reason.split("(")[0]] += 1
        rows.append((path, "OK" if ok else "FAIL: " + reason, line + " wall=%.0fs core=%s" % (time.time() - t, core)))
    with open(a.report, "w") as f:
        f.write("# Boot check (headless, %d frames each)\n\n" % a.frames)
        for path, verdict, line in rows: f.write("- %s: %s\n    %s\n" % (os.path.relpath(path, a.content), verdict, line))
    for k, (n, ok, why) in summary.items():
        print("%-14s %3d files, %3d boot OK%s" % (k, n, ok, "" if ok == n else "  (" + ", ".join("%s x%d" % kv for kv in why.items()) + ")"))

main()
