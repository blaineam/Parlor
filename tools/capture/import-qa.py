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
OPTIONS = {  # per-core headless options (software rendering only; the app offers no GL)
    "mupen64plus_next": ["mupen64plus-rdp-plugin=angrylion", "mupen64plus-rsp-plugin=cxd4", "mupen64plus-cpucore=cached_interpreter"],
}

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
        key = "%s .%s" % (sysinfo["shortName"] if sysinfo else "?", ext[1:])
        s = summary.setdefault(key, [0, 0, collections.Counter()])
        s[0] += 1
        if not sysinfo: rows.append((path, "no system", "")); s[2]["no system"] += 1; continue
        core = sysinfo["defaultCore"]
        dylib = os.path.join(a.cores, core + "_libretro.dylib")
        if not os.path.exists(dylib): rows.append((path, "core missing: " + core, "")); s[2]["core " + core + " not built"] += 1; continue
        cmd = [os.path.join(ROOT, "build", "bootcheck"), "--core", dylib, "--content", path, "--frames", str(a.frames), "--system-dir", a.system_dir, "--swap-disc"]
        for o in OPTIONS.get(core, []): cmd += ["--option", o]
        t = time.time()
        try:
            p = subprocess.run(cmd, capture_output=True, text=True, timeout=a.timeout)
            line = next((l for l in p.stdout.splitlines() if l.startswith("BOOT ")), "BOOT load=FAIL reason=crash rc=%s" % p.returncode)
        except subprocess.TimeoutExpired:
            line = "BOOT load=FAIL reason=timeout(%ss)" % a.timeout
        ok = p.returncode == 0 if "p" in dir() and "timeout" not in line else False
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
