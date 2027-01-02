#!/bin/bash
# Checks the baseline-profile reader (dev.apksim.BaselineProfile: an APK's assets/dexopt/baseline.prof, ART's V010_P as
# androidx.profileinstaller's ProfileTranscoder writes it, by which AppClasses.queueProfile picks a first launch's
# classes to translate ahead) on a plain JVM (dev.apksim.BaselineProfileCheck): profiles the check encodes come back
# field for field (keys, checksums, class indices from u16 deltas that start from 0 in each DEX file, the hot-method
# region skipped, startup bits apart from post-startup ones, bitmaps of every length; 255 DEX files, and one of 65,536
# methods and 65,535 classes); malformed files (another magic or version, every cut of the file, of its zlib stream and
# of its body, sizes and counts past them, a body over 16 MB, a corrupt zlib stream, one that asks for a dictionary, one
# that ends early) throw what queueProfile catches, in time, never an Error, a list or an allocation of the size they
# claim; and each APK given has a profile naming its classes*.dex entries by their zip CRC-32, with indices inside each
# DEX file's tables. An APK path that is not there fails; with none, that part is skipped.
# Usage: check-baseline-profile.sh [--jar PATH] [APK...]. --jar runs the check from another apksim.jar than
# work/apksim.jar: the check's own proof runs it against copies with the reader broken one way each.
# Exits 1 if any check fails. Needs work/apksim.jar (scripts/build.sh).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
JAR="$ROOT/work/apksim.jar"
if [[ "${1:-}" == --jar ]]; then
  JAR="${2:?--jar needs a path}"
  shift 2
fi
[[ -f "$JAR" ]] || { echo "FAIL: no $JAR (scripts/build.sh)"; exit 1; }
CP="$JAR:$(ls "$ROOT"/work/runtime/lib/*.jar | tr "\n" ":")"
S="$(mktemp -d)"
trap 'rm -rf "$S"' EXIT
# The reader writes nothing; were it ever to, it would write here, not in work/cache or the home folder.
"$JDK/bin/java" -Xmx128m -Djava.io.tmpdir="$S" -Dapksim.cacheRoot="$S/cache" -cp "$CP" \
  dev.apksim.BaselineProfileCheck "$@"
echo "baseline profile: ok"
