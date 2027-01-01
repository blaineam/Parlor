#!/usr/bin/env python3
"""Writes the generated part of THIRD_PARTY_NOTICES.md: every shippable core and bundled runtime dependency, its source and licence text.

  scripts/gen-notices.py            regenerate (needs cargo, which fetches the crate sources to read their licence files)
  scripts/gen-notices.py --check    CI: fail if a shippable core, crate or direct Gradle dependency has no entry
  scripts/gen-notices.py --check --gradle-deps FILE   also check `gradlew :app:dependencies` output (transitive libraries)

Inputs: data/third-party.json, licenses/, scripts/shippable-cores.txt, scripts/cores.lock, scripts/core-recipes.sh, Cargo metadata.
"""
import json, os, re, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "THIRD_PARTY_NOTICES.md")
BEGIN = "<!-- BEGIN GENERATED NOTICES (scripts/gen-notices.py; do not edit below) -->"
OWN_SOURCE = "https://github.com/blaineam/Parlor"
WORKSPACES = ["Cargo.toml", "crates/parlor-netplay-web/Cargo.toml"]


def read(path):
    with open(os.path.join(ROOT, path), encoding="utf-8", errors="replace") as f:
        return f.read().replace("\r\n", "\n")


def data():
    return json.loads(read("data/third-party.json"))


def shippable():
    return [l.strip() for l in read("scripts/shippable-cores.txt").splitlines() if l.strip() and not l.startswith("#")]


def core_source(cid, own):
    if own:
        return f"{OWN_SOURCE}/tree/main/Cores/{cid}"
    m = re.search(r"^\s*" + cid + r"\)\s+REPO=(\S+?)(?:\.git)?[\s;]", read("scripts/core-recipes.sh"), re.M)
    pin = re.search(r"^" + cid + r" (\w{40})$", read("scripts/cores.lock"), re.M)
    if not m or not pin:
        sys.exit(f"{cid}: no repository in core-recipes.sh or no commit in cores.lock")
    return f"{m.group(1)}/tree/{pin.group(1)}"


def crates():
    """(name, version) -> package, for every external crate linked (normal and build dependencies) into what ships."""
    found = {}
    for manifest in WORKSPACES:
        meta = json.loads(subprocess.check_output(
            ["cargo", "metadata", "--format-version", "1", "--locked", "--manifest-path", os.path.join(ROOT, manifest)]))
        nodes = {n["id"]: n for n in meta["resolve"]["nodes"]}
        packages = {p["id"]: p for p in meta["packages"]}
        todo, seen = list(meta["workspace_members"]), set()
        while todo:
            i = todo.pop()
            if i in seen:
                continue
            seen.add(i)
            todo += [d["pkg"] for d in nodes[i]["deps"] if any(k["kind"] in (None, "build") for k in d["dep_kinds"])]
        for i in seen:
            p = packages[i]
            if p["source"]:
                found[(p["name"], p["version"])] = p
    return dict(sorted(found.items()))


def crate_texts(p):
    base = os.path.dirname(p["manifest_path"])
    wanted = re.compile(r"^(licen[sc]e|copying|copyright|notice|unlicense|ofl|ufl)", re.I)
    files = []
    for sub in ["", "fonts", "opus"]:
        d = os.path.join(base, sub)
        if os.path.isdir(d):
            files += [os.path.join(d, n) for n in sorted(os.listdir(d))
                      if (wanted.match(n) or (sub == "fonts" and n.endswith(".txt"))) and os.path.isfile(os.path.join(d, n))]
    texts = []
    for f in files:
        with open(f, encoding="utf-8", errors="replace") as fh:
            texts.append(fh.read().replace("\r\n", "\n"))
    if not texts:   # the crate publishes no licence file: the standard text of a licence it offers
        for spdx in ["MIT", "Apache-2.0", "BSL-1.0", "BSD-2-Clause"]:
            if spdx in (p["license"] or ""):
                return [read(f"licenses/spdx/{spdx}.txt")]
        sys.exit(f"crate {p['name']} ({p['license']}) has no licence file; add one to gen-notices.py")
    return texts


def text_key(text):
    """Two copies of one licence share an entry. The many copies of Apache-2.0 differ only in layout and in the unfilled appendix."""
    flat = " ".join(text.split()).replace("http://", "https://")
    end = flat.find("END OF TERMS AND CONDITIONS")
    if "Apache License" not in flat[:200] or end < 0:
        return flat
    owners = [l.strip() for l in text.splitlines() if re.match(r"\s*Copyright\b", l) and not re.search(r"[\[{<]", l)]
    return "|".join([flat[flat.find("TERMS AND CONDITIONS"):end], str("LLVM Exception" in flat), *owners])


def generate():
    d = data()
    blocks, order = {}, []   # normalised text -> (title, text, users)

    def use(text, who):
        key = text_key(text)
        if key not in blocks:
            blocks[key] = (text.strip("\n"), [])
            order.append(key)
        if who not in blocks[key][1]:
            blocks[key][1].append(who)

    out = [BEGIN, "", "## Source code", "",
           f"Parlor is licensed AGPL-3.0-or-later. Its complete source, including the scripts and patches that build every core, is at {OWN_SOURCE}.",
           "", "## Emulator cores", "",
           "Windows, Linux and Android builds use the commit in each source link. Apple builds use the same recipes (`scripts/core-recipes.sh`); "
           "a recipe without a pin there builds the upstream default branch at build time.", ""]
    for cid in shippable():
        c = d["cores"].get(cid) or sys.exit(f"{cid} is shippable but has no entry in data/third-party.json")
        out.append(f"- **{c['name']}** (`{cid}`): {c['license']}. {c['copyright']}. Source: {core_source(cid, c.get('own'))}")
        for t in c["texts"]:
            use(read(f"licenses/{t}.txt"), c["name"])
    out += ["", "## Libraries and assets", ""]
    for c in d["components"] + d["gradle"]:
        who = f". {c['copyright']}" if c.get("copyright") else ""
        out.append(f"- **{c['name']}**: {c['license']}{who}. Source: {c['source']}")
        for t in c["texts"]:
            use(read(f"licenses/{t}.txt"), c["name"])
    out += ["", "## Rust crates", "", "Exact versions are in the `Cargo.lock` files of the source repository.", ""]
    listed = set()
    for (name, _), p in crates().items():
        if name not in listed:
            listed.add(name)
            url = p.get("repository") or f"https://crates.io/crates/{name}"
            out.append(f"- {name}: {p['license']}. Source: {url}")
        for t in crate_texts(p):
            use(t, name)
    out += ["", "## Licence texts", ""]
    for key in order:
        text, users = blocks[key]
        out += [f"### {', '.join(users)}", "", "````text", text, "````", ""]
    hand = read("THIRD_PARTY_NOTICES.md").split(BEGIN)[0].rstrip("\n")
    return hand + "\n\n" + "\n".join(out)


def check(gradle_deps):
    d, problems = data(), []
    notices = read("THIRD_PARTY_NOTICES.md")
    gen = notices.partition(BEGIN)[2]
    if not gen:
        sys.exit("THIRD_PARTY_NOTICES.md has no generated section: run scripts/gen-notices.py")
    for cid in shippable():
        c = d["cores"].get(cid)
        if not c:
            problems.append(f"core {cid}: no entry in data/third-party.json")
        elif f"(`{cid}`)" not in gen or core_source(cid, c.get("own")) not in gen:
            problems.append(f"core {cid}: missing from the notices or its source commit changed")
    for name in sorted({n for n, _ in crates()}):
        if f"\n- {name}: " not in gen:
            problems.append(f"crate {name}: missing from the notices")
    coords = set(re.findall(r'[Ii]mplementation\)?\(\s*"([\w.\-]+:[\w.\-]+)', read("Android/Parlor/app/build.gradle.kts").replace("testImplementation", "test_dep")))
    if gradle_deps:
        with open(gradle_deps, encoding="utf-8") as f:
            found = set(re.findall(r"[+\\]--- ([\w.\-]+:[\w.\-]+)", f.read()))
        if not found:
            problems.append("no dependencies read from the Gradle report")
        coords |= found
    for coord in sorted(coords):
        match = [g for g in d["gradle"] if coord.startswith(g["prefix"])]
        if not match or f"**{match[0]['name']}**" not in gen:
            problems.append(f"Android library {coord}: no entry in data/third-party.json (gradle) or the notices")
    # Mupen64Plus-Next's upstream Makefile compiles angrylion (MAME licence, non-commercial) in unless told not to.
    if not re.search(r'mupen64plus_next\).*HAVE_THR_AL=0', read("scripts/core-recipes.sh")):
        problems.append("core mupen64plus_next: scripts/core-recipes.sh must pass HAVE_THR_AL=0")
    if problems:
        sys.exit("third-party notices are incomplete (add the entry, then run scripts/gen-notices.py):\n  " + "\n  ".join(problems))
    print(f"notices cover {len(shippable())} cores, every Rust crate and {len(coords)} Android libraries")


if __name__ == "__main__":
    args = sys.argv[1:]
    if "--check" in args:
        check(args[args.index("--gradle-deps") + 1] if "--gradle-deps" in args else None)
    else:
        text = generate()
        with open(OUT, "w", encoding="utf-8", newline="\n") as f:
            f.write(text)
