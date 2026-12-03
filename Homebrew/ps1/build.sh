#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Builds glimmer-dash.cue/.bin (a CD image) with PSn00bSDK v0.24 (MPL-2.0). Needs Docker. The SDK release is downloaded
# once into ./.sdk (Linux x86-64 binaries, run in an amd64 container). Output: Homebrew/ps1/glimmer-dash.bin + .cue
set -euo pipefail
cd "$(dirname "$0")"
SDK=.sdk/PSn00bSDK-0.24-Linux
if [ ! -d "$SDK" ]; then
  mkdir -p .sdk && curl -sL -o .sdk/sdk.zip https://github.com/Lameguy64/PSn00bSDK/releases/download/v0.24/PSn00bSDK-0.24-Linux.zip
  (cd .sdk && unzip -q sdk.zip)
fi
python3 gen_audio.py >/dev/null
docker run --rm --platform linux/amd64 -v "$PWD/..":/work -w /work/ps1 ubuntu:24.04 bash -c '
  set -e
  command -v cmake >/dev/null || (apt-get update -qq && apt-get install -y -qq cmake make >/dev/null)
  SDK=/work/ps1/'$SDK'
  export PATH=$SDK/bin:$PATH PSN00BSDK_LIBS=$SDK/lib/libpsn00b
  rm -rf build
  cmake -S . -B build -G Ninja -DCMAKE_TOOLCHAIN_FILE=$SDK/lib/libpsn00b/cmake/sdk.cmake -DCMAKE_BUILD_TYPE=Release -DPSN00BSDK_TC="" -DPSN00BSDK_TARGET=mipsel-none-elf
  cmake --build build
'
cp build/iso.bin glimmer-dash.bin 2>/dev/null || cp build/glimmer.bin glimmer-dash.bin

# The starter pack ships single files, so cut the 2048-byte user data out of the raw Mode 2 sectors into a plain .iso.
python3 - <<'PY'
raw = open("glimmer-dash.bin", "rb").read()
n = len(raw) // 2352
open("glimmer-dash.iso", "wb").write(b"".join(raw[i * 2352 + 24:i * 2352 + 24 + 2048] for i in range(n)))
PY
rm -f glimmer-dash.bin
ls -l glimmer-dash.iso
