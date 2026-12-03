#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Builds glimmer-dash.z64. Needs Docker; uses the community libdragon image (GCC 10 toolchain, libdragon "classic").
set -euo pipefail
cd "$(dirname "$0")/.."
docker run --rm --platform linux/amd64 -v "$PWD":/work -w /work/n64 anacierdem/libdragon:latest bash -c 'make clean && make'
ls -l n64/glimmer-dash.z64
