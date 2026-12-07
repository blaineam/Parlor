#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Rebuilds zombienator.uze from the Uzebox project source (demos/Zombienator, GPL-3.0-or-later).
# Needs avr-gcc and avr-libc on PATH (for example the one in the Arduino AVR core: `arduino-cli core install arduino:avr`),
# git, make and a C++ compiler. Usage: build.sh [workdir]
set -euo pipefail
W="${1:-$(mktemp -d)}"
git clone -q https://github.com/Uzebox/uzebox.git "$W/uzebox"
git -C "$W/uzebox" checkout -q 3e720fcce13f413d9114eed332ab54a0f5382d08
c++ -O1 -o "$W/uzebox/tools/packrom/packrom" "$W/uzebox/tools/packrom/packrom.cpp"
mkdir -p "$W/uzebox/demos/Zombienator/default/dep"
make -C "$W/uzebox/demos/Zombienator/default" UZEBIN_DIR="$W/uzebox/tools/packrom/"
cp "$W/uzebox/demos/Zombienator/default/Zombienator.uze" "$(dirname "$0")/zombienator.uze"
