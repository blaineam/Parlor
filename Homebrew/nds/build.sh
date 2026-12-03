#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Builds glimmer-dash.nds with BlocksDS (the community Docker image). Runs on the FreeBIOS: no BIOS files needed.
set -euo pipefail
cd "$(dirname "$0")"
docker run --rm -v "$PWD/..":/work -w /work/nds skylyrac/blocksds:slim-latest bash -c 'make clean >/dev/null 2>&1; make'
rm -rf build
ls -l glimmer-dash.nds
