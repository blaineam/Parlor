#!/usr/bin/env python3
"""The library header checks of `ci-emu.sh header`. Exit status 1 on any failure.

header <lang> <narrow.xml> <wide.xml>   the wordmark is whole and clear of the two buttons
menu   <lang> <out-prefix>              opens the menu on the device and reads every row, scrolling if it has to
"""
import os, re, subprocess, sys, time, xml.etree.ElementTree as E

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..")
FOLDER = {"en": "values", "pt-BR": "values-pt-rBR", "zh-CN": "values-b+zh+Hans"}
ROWS = ["hdr_layout_sort", "hdr_lobby", "hdr_join", "hdr_settings"]
CHOICES = ["hdr_wall", "hdr_grid", "hdr_list", "hdr_shelves", "hdr_sort_title", "hdr_sort_recent", "hdr_sort_added", "hdr_sort_system"]


def words(lang):
    folder, out = FOLDER.get(lang, "values-" + lang), {}
    for f in ("strings.xml", "strings_header.xml"):
        for s in E.parse(os.path.join(ROOT, "Android/Parlor/app/src/main/res", folder, f)).getroot().iter("string"):
            out[s.get("name")] = "".join(s.itertext()).replace("\\'", "'").replace("\\\\", "\\")
    return out


def adb(*a):
    return subprocess.run(["adb", "shell", *a], capture_output=True, text=True, errors="replace").stdout


def nodes(xml):
    """(text or description, (left, top, right, bottom)) for every node of a UI dump."""
    out = []
    for n in E.fromstring(xml[xml.index("<hierarchy"):]).iter("node"):
        b = tuple(int(v) for v in re.findall(r"\d+", n.get("bounds")))
        for name in {n.get("text"), n.get("content-desc")} - {"", None}:
            out.append((name, b))
    return out


def dump():
    for _ in range(6):
        adb("uiautomator", "dump", "/sdcard/ui.xml")
        x = adb("cat", "/sdcard/ui.xml")
        if "<node " in x:
            return nodes(x)
        time.sleep(2)
    return []


def find(ns, name):
    return next((b for t, b in ns if t == name), None)


def header(lang, narrow, wide):
    w = words(lang)
    ns, ws = nodes(open(narrow).read()), nodes(open(wide).read())
    title, full = find(ns, "Parlor"), find(ws, "Parlor")
    menu, add = find(ns, w["hdr_menu"]), find(ns, w["add_games"])
    bad = []
    if not (title and full and menu and add):
        bad.append(f"missing title={title} wide={full} add={add} menu={menu}")
    else:
        if title[2] - title[0] != full[2] - full[0]:
            bad.append(f"title cut: {title[2] - title[0]} px, {full[2] - full[0]} px on a wide screen")
        if title[0] < 0 or max(title[2], menu[2]) > 960 or add[0] < 0:
            bad.append("off screen")
        for b in (add, menu):
            if b[0] < title[2] and title[0] < b[2] and b[1] < title[3] and title[1] < b[3]:
                bad.append(f"button {b} over the title {title}")
    # The era strip under the search field scrolls: a name that is on screen in full is as wide as on the wide screen.
    for key in ("era_bit8", "era_bit16", "era_bit3d"):
        # The wide screen also shows the name as a sidebar heading (other spacing), so take the narrower of the two.
        b, wide_widths = find(ns, w[key]), [r - l for t, (l, _, r, _) in ws if t == w[key]]
        if b and wide_widths and b[2] < 900 and b[2] - b[0] < min(wide_widths):
            bad.append(f"era name cut: {w[key]} {b[2] - b[0]} px of {min(wide_widths)}")
    return bad, f"title={title} add={add} menu={menu}"


def read_rows(wanted):
    """Every wanted row of the open menu, scrolling inside it while rows are still unseen."""
    seen, boxes = set(), []
    for _ in range(8):
        ns = dump()
        boxes = [b for t, b in ns if t in wanted]
        new = {t for t, _ in ns if t in wanted} - seen
        seen |= new
        if seen >= set(wanted) or not boxes or not new:
            break
        x, top, bottom = (boxes[0][0] + boxes[0][2]) // 2, min(b[1] for b in boxes), max(b[3] for b in boxes)
        adb("input", "swipe", str(x), str(bottom - 10), str(x), str(top + 10), "600")
        time.sleep(1)
    return seen


def tap(name):
    for _ in range(8):
        ns = dump()
        b = find(ns, name)
        if b:
            adb("input", "tap", str((b[0] + b[2]) // 2), str((b[1] + b[3]) // 2))
            time.sleep(2)
            return True
        time.sleep(1)
    return False


def shot(path):
    subprocess.run(["bash", os.path.join(ROOT, "scripts/android-smoke/shot.sh"), path], check=False)


def menu(lang, out):
    w = words(lang)
    bad = []
    if not tap(w["hdr_menu"]):
        return ["no menu button"], ""
    shot(out + ".png")
    want = [w[k] for k in ROWS]
    got = read_rows(want)
    bad += [f"menu row missing: {n}" for n in want if n not in got]
    adb("input", "keyevent", "BACK")
    time.sleep(1)
    if not (tap(w["hdr_menu"]) and tap(w["hdr_layout_sort"])):
        return bad + ["layout and sort did not open"], ""
    shot(out + "-layout-sort.png")
    want = [w[k] for k in CHOICES]
    got = read_rows(want)
    bad += [f"choice missing: {n}" for n in want if n not in got]
    adb("input", "keyevent", "BACK")
    time.sleep(1)
    return bad, f"{len(ROWS)} rows, {len(CHOICES)} choices"


if __name__ == "__main__":
    what, lang, *rest = sys.argv[1:]
    bad, note = header(lang, *rest) if what == "header" else menu(lang, *rest)
    case = os.path.basename(rest[0])
    print(f"HEADER {'FAIL' if bad else 'PASS'} {what} {lang} {case}: {'; '.join(bad) or note}")
    sys.exit(1 if bad else 0)
