#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Decides which core builds .github/workflows/desktop.yml runs, and writes the matrix to $GITHUB_OUTPUT.

Every id in scripts/shippable-cores.txt is a lane on every target (Windows x64, Windows arm64, Linux x64). The heavy cores
(PPSSPP, Mupen64Plus-Next) are built only when it matters, as docs/DESKTOP.md says: release tags, a manual run, or a commit
message with [heavy]. A commit message with [cores: a,b] restricts the run to those ids (heavy ones included when named) and
[targets: win-x64,linux-x64] restricts the targets. Manual runs take the same as inputs (cores, targets, heavy).
Environment: EVENT, REF, MSG, IN_CORES, IN_TARGETS, IN_HEAVY."""
import json, os, re, sys

HEAVY = {"ppsspp", "mupen64plus_next"}
TARGETS = {
    "win-x64": {"runner": "windows-latest", "os": "windows", "arch": "x64", "msystem": "MINGW64"},
    "win-arm64": {"runner": "windows-11-arm", "os": "windows", "arch": "arm64", "msystem": "CLANGARM64"},
    "linux-x64": {"runner": "ubuntu-24.04", "os": "linux", "arch": "x64", "msystem": ""},
}
root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
ids = [l.strip() for l in open(os.path.join(root, "scripts/shippable-cores.txt")) if l.strip() and not l.startswith("#")]

event, ref = os.environ.get("EVENT", ""), os.environ.get("REF", "")
msg = os.environ.get("MSG", "")
tag = ref.startswith("refs/tags/")
dispatch = event == "workflow_dispatch"

want_cores = None  # None = all light cores
want_targets = list(TARGETS)
heavy = tag
if dispatch:
    c = (os.environ.get("IN_CORES") or "all").strip()
    if c != "all":
        want_cores = [x for x in re.split(r"[,\s]+", c) if x]
    t = (os.environ.get("IN_TARGETS") or "all").strip()
    if t != "all":
        want_targets = [x for x in re.split(r"[,\s]+", t) if x]
    heavy = os.environ.get("IN_HEAVY", "true").lower() == "true"
else:
    m = re.search(r"\[cores:\s*([^\]]+)\]", msg)
    if m:
        want_cores = [x for x in re.split(r"[,\s]+", m.group(1)) if x]
    m = re.search(r"\[targets:\s*([^\]]+)\]", msg)
    if m:
        want_targets = [x for x in re.split(r"[,\s]+", m.group(1)) if x]
    heavy = heavy or "[heavy]" in msg

bad = [x for x in (want_cores or []) if x not in ids] + [x for x in want_targets if x not in TARGETS]
if bad:
    sys.exit(f"unknown core or target: {bad}")
if want_cores is not None:
    chosen = [i for i in ids if i in want_cores]
else:
    chosen = [i for i in ids if i not in HEAVY or heavy]
include = []
for tg in want_targets:
    for i in chosen:
        include.append({"core": i, "target": tg, "heavy": i in HEAVY, **TARGETS[tg]})
# "full": the whole shippable list is in this run (what a Store tag needs); packaging demands it, else demands the chosen set.
full = want_cores is None and heavy and want_targets == list(TARGETS)
out = {
    "matrix": json.dumps({"include": include}),
    "ids": " ".join(chosen),
    "targets": " ".join(want_targets),
    "full": "true" if full else "false",
}
print(json.dumps(out, indent=1))
with open(os.environ.get("GITHUB_OUTPUT", os.devnull), "a") as f:
    for k, v in out.items():
        f.write(f"{k}={v}\n")
