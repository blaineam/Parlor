#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Prints the current thumbs-up count on the signing-vote issue against the threshold N (docs/SIGNING-VOTE.md).
# Reads the issue URL and N from data/signing-vote.json. Needs the GitHub CLI (`gh auth login` once). Read-only.
set -euo pipefail
cd "$(dirname "$0")/.."
read -r url n < <(python3 -I -c 'import json;d=json.load(open("data/signing-vote.json"));print(d.get("url","").strip() or "-", int(d.get("threshold",40)))')
if [ "$url" = "-" ]; then echo "No issue URL yet: post the issue (docs/SIGNING-VOTE.md) and put its URL in data/signing-vote.json." >&2; exit 1; fi
if ! [[ "$url" =~ ^https://github\.com/([^/]+/[^/]+)/issues/([0-9]+)$ ]]; then echo "data/signing-vote.json url is not a GitHub issue URL: $url" >&2; exit 1; fi
repo="${BASH_REMATCH[1]}"; num="${BASH_REMATCH[2]}"
up=$(gh api "repos/$repo/issues/$num" --jq '.reactions["+1"]')
echo "Signing vote: $up thumbs-up of $n needed ($([ "$up" -ge "$n" ] && echo "threshold reached: subscribe and turn signing on" || echo "$((n - up)) to go"))"
