#!/bin/bash
# Checks how serve and beam store an upload (dev.apksim.serve.Catalog.upload: store, its TrailingDigest, publish) in a
# temporary state folder (dev.apksim.serve.CatalogDigestCheck): the file is named by the SHA-256 of the bytes sent and
# holds them, for sizes around the 256 KB buffers, with and without a length (nothing after it read), in odd read sizes,
# with a body that pauses (the hash has kept up, and waits) and a hash held behind (the copy goes on); an expected
# SHA-256 that is another's, a digit off, short or long is refused naming the APK's, with nothing stored and bytes
# stored already kept; every failure (the body's own, short, over the limit, not a ZIP, a part file cut short under the
# hash) leaves no incoming-*.part and no digest thread; the same bytes twice share one file.
# `--jar PATH` checks that build of the runtime instead of work/apksim.jar (the check's own proof runs it on altered
# ones). Exits 1 if any check fails. Needs work/apksim.jar (scripts/build.sh).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
JAR="$ROOT/work/apksim.jar"
if [[ "${1:-}" == --jar ]]; then
  JAR="${2:?--jar needs the path of a runtime jar}"
  shift 2
fi
CP="$JAR:$(ls "$ROOT"/work/runtime/lib/*.jar | tr "\n" ":")"
S="$(mktemp -d)"
# The check makes the uploads folder read-only for one upload: a run that fails then leaves it so.
trap 'chmod -R u+w "$S" 2>/dev/null; rm -rf "$S"' EXIT
"$JDK/bin/java" -Djava.io.tmpdir="$S" -cp "$CP" dev.apksim.serve.CatalogDigestCheck "$S/state"
echo "upload digest: ok"
