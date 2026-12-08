#!/usr/bin/env python3
"""Generates the package-manager files for a Parlor desktop release from the files that are already in the release folder.

  python3 -I scripts/release-manifests.py --version 0.1.0 --dist release-files [--repo blaineam/Parlor] [--installer msix|portable]

Reads (all in --dist, named as the release assets are):
  Parlor-<v>-x64.msix, Parlor-<v>-arm64.msix   signed MSIX per architecture   (winget installer type msix, the default)
  Parlor-<v>-windows-x64.zip                   portable zip, parlor.exe at its root   (winget portable; Scoop)
Writes:
  packaging/winget/manifests/b/BlaineMiller/Parlor/<v>/   the three-file microsoft/winget-pkgs manifest (singleton-free, 1.9.0)
  packaging/scoop/parlor.json                             a Scoop manifest for the zip
  <dist>/Parlor-x64.appinstaller, Parlor-arm64.appinstaller   App Installer files (updates from the latest release) for the MSIX
Prereleases (a version with a hyphen, e.g. 0.1.0-rc.1) get no winget manifest: the community repository takes stable releases only.
Hashes come from the files themselves; nothing here uploads or submits anything.
"""
import argparse, hashlib, pathlib, re, sys

ap = argparse.ArgumentParser()
ap.add_argument("--version", required=True, help="release version, no tag prefix (0.1.0 or 0.1.0-rc.1)")
ap.add_argument("--dist", required=True)
ap.add_argument("--repo", default="blaineam/Parlor")
ap.add_argument("--installer", choices=["msix", "portable"], default="msix")
ap.add_argument("--publisher-cn", default="", help="the signing certificate's subject, for the .appinstaller Publisher attribute")
ap.add_argument("--identity", default="BlaineMiller.Parlor", help="the MSIX identity name (PARLOR_MSIX_NAME)")
a = ap.parse_args()

m = re.fullmatch(r"(\d+)\.(\d+)\.(\d+)(?:-rc\.(\d+))?", a.version)
if not m:
    sys.exit(f"version must be X.Y.Z or X.Y.Z-rc.N, got {a.version!r}")
msix_version = f"{m[1]}.{m[2]}.{m[3]}.{m[4] or 0}"
pre = m[4] is not None
root = pathlib.Path(__file__).resolve().parent.parent
dist = pathlib.Path(a.dist)
tag = f"desktop-v{a.version}"
base = f"https://github.com/{a.repo}/releases/download/{tag}"

def sha(p):
    return hashlib.sha256(p.read_bytes()).hexdigest().upper()

def need(name):
    p = dist / name
    if not p.is_file():
        sys.exit(f"missing {p}")
    return p

zipf = need(f"Parlor-{a.version}-windows-x64.zip")
msix = {arch: need(f"Parlor-{a.version}-{arch}.msix") for arch in ("x64", "arm64")} if a.installer == "msix" else {}

ID = "BlaineMiller.Parlor"
common = f"PackageIdentifier: {ID}\nPackageVersion: {a.version}\n"
tail = "ManifestType: {t}\nManifestVersion: 1.9.0\n"

if not pre:
    out = root / "packaging/winget/manifests/b/BlaineMiller/Parlor" / a.version
    out.mkdir(parents=True, exist_ok=True)
    (out / f"{ID}.yaml").write_text(common + "DefaultLocale: en-US\n" + tail.format(t="version"))
    (out / f"{ID}.locale.en-US.yaml").write_text(
        common + """PackageLocale: en-US
Publisher: Blaine Miller
PublisherUrl: https://wemiller.com/
PublisherSupportUrl: https://github.com/%s/issues
PrivacyUrl: https://wemiller.com/privacy/
Author: Blaine Miller
PackageName: Parlor
PackageUrl: https://wemiller.com/apps/parlor/
License: AGPL-3.0-or-later
LicenseUrl: https://github.com/%s/blob/main/LICENSE
Copyright: Copyright (c) Blaine Miller
ShortDescription: Retro games, together. A game player for Windows with controllers, play with friends and a library that looks like a shelf.
Description: Parlor plays the retro games you own or that are freely distributable, on a shelf-style library, with up to eight controllers and play with friends over a link. It ships no commercial games and no BIOS files.
Moniker: parlor
Tags:
- emulator
- retro
- games
- controller
- multiplayer
ReleaseNotesUrl: https://github.com/%s/releases/tag/%s
""" % (a.repo, a.repo, a.repo, tag) + tail.format(t="defaultLocale"))
    if a.installer == "msix":
        inst = "".join(f"""- Architecture: {arch}
  InstallerUrl: {base}/{msix[arch].name}
  InstallerSha256: {sha(msix[arch])}
""" for arch in ("x64", "arm64"))
        body = f"""InstallerType: msix
MinimumOSVersion: 10.0.19041.0
InstallerLocale: en-US
Scope: user
ReleaseDate: {__import__('datetime').date.today().isoformat()}
Installers:
{inst}"""
    else:
        body = f"""InstallerType: zip
NestedInstallerType: portable
NestedInstallerFiles:
- RelativeFilePath: parlor.exe
  PortableCommandAlias: parlor
Commands:
- parlor
ReleaseDate: {__import__('datetime').date.today().isoformat()}
Installers:
- Architecture: x64
  InstallerUrl: {base}/{zipf.name}
  InstallerSha256: {sha(zipf)}
"""
    (out / f"{ID}.installer.yaml").write_text(common + body + tail.format(t="installer"))
    print(f"winget manifests ({a.installer}) in {out.relative_to(root)}")
else:
    print("prerelease: no winget manifest")

scoop = {
    "version": a.version,
    "description": "Retro games, together: a game player with controllers and play with friends. Ships no commercial games or BIOS files.",
    "homepage": "https://wemiller.com/apps/parlor/",
    "license": "AGPL-3.0-or-later",
    "architecture": {"64bit": {"url": f"{base}/{zipf.name}", "hash": sha(zipf).lower()}},
    "bin": "parlor.exe",
    "shortcuts": [["parlor.exe", "Parlor"]],
    "checkver": {"url": f"https://github.com/{a.repo}/releases", "regex": r"desktop-v(\d+\.\d+\.\d+)(?!-)"},
    "autoupdate": {"architecture": {"64bit": {"url": f"https://github.com/{a.repo}/releases/download/desktop-v$version/Parlor-$version-windows-x64.zip"}},
                   "hash": {"url": f"https://github.com/{a.repo}/releases/download/desktop-v$version/SHA256SUMS", "regex": "$sha256\\s+$basename"}},
}
import json
(root / "packaging/scoop").mkdir(parents=True, exist_ok=True)
(root / "packaging/scoop/parlor.json").write_text(json.dumps(scoop, indent=4) + "\n")
print("scoop manifest in packaging/scoop/parlor.json")

if a.installer == "msix" and a.publisher_cn:
    for arch in ("x64", "arm64"):
        latest = f"https://github.com/{a.repo}/releases/latest/download"
        (dist / f"Parlor-{arch}.appinstaller").write_text(f"""<?xml version="1.0" encoding="utf-8"?>
<AppInstaller xmlns="http://schemas.microsoft.com/appx/appinstaller/2018" Version="{msix_version}" Uri="{latest}/Parlor-{arch}.appinstaller">
  <MainPackage Name="{a.identity}" Publisher="{a.publisher_cn}" Version="{msix_version}" ProcessorArchitecture="{arch}" Uri="{base}/{msix[arch].name}" />
  <UpdateSettings><OnLaunch HoursBetweenUpdateChecks="24" /></UpdateSettings>
</AppInstaller>
""")
    print("appinstaller files in", dist)
