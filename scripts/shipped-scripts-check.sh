#!/bin/bash
# shipped-scripts-check.sh DIR WHAT: every script that a Python script in DIR, the staged scripts/ of a release, loads
# (`import NAME` of a sibling, or a quoted "NAME.py", "NAME.sh", "NAME.tsv", "NAME.html" or "NAME.woff2" it opens by path) must be in DIR too: 0.60.0 left out
# subsystem-audit.py, and every crawl.py --keep-data walk failed in an installed copy. package-release.sh runs it for the
# Mac's archive and docker-build.sh for the image (docker/scripts.list), so in the first job of every change to code.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)" DIR="${1:?usage: shipped-scripts-check.sh DIR WHAT}" WHAT="${2:-the release}" missing=0
for f in "$DIR"/*.py; do
  # A heuristic: names built at run time (importlib with a variable, a path joined with a separator) are not seen.
  for n in $( (grep -E "^[[:space:]]*(import|from)[[:space:]]+[A-Za-z0-9_]" "$f" | sed -E 's/^[[:space:]]*(import|from)[[:space:]]+//; s/[[:space:]]+(import|as)[[:space:]].*//' \
                 | tr ',' '\n' | awk '{print $1 ".py"}'
               grep -oE "[\"'][A-Za-z0-9_-]+\.(py|sh|tsv|html|woff2)[\"']" "$f" | tr -d "\"'") | sort -u); do
    if [[ -e "$ROOT/scripts/$n" && ! -e "$DIR/$n" ]]; then
      echo "scripts/$(basename "$f") loads $n, which $WHAT does not ship" >&2; missing=1
    fi
  done
done
exit "$missing"
