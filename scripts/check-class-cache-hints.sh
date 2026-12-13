#!/bin/bash
# Checks the class cache's load hints across a change of its key, and the key (dev.apksim.ClassCacheHintsCheck on
# ClassCache and AppClasses.hintsUsable): another build's hints (in R8's names) are refused, a rebuilt build's used,
# both rules at their bounds; a cache with none of its own borrows the newest list under another key, read only, and
# its first save writes it; its own list wins; opening marks its folder (with a list or without) and its list in use;
# a save's sweep drops the current folder's lists unused for 14 days, links the lists under 14 days old of a key's
# folder unused for a day into the current folder (never over its own, keeping their time) and drops that folder, but
# not one used within the day; the key is the same in a process that never noted its jar, and from a copy of the jar
# in another folder or with its entries in another order and of another time (python3 rewrites it); and a process
# whose jar is replaced after it started (as scripts/build.sh replaces it), by a file of another time or another
# size, keeps no classes (ClassCache.JarNote).
# [--jar PATH] checks another jar, named apksim.jar (default work/apksim.jar): the check's own proof runs it on altered
# jars. Exits 1 if any check fails. Needs work/apksim.jar (scripts/build.sh).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
JAR="$ROOT/work/apksim.jar"
if [[ "${1:-}" == --jar ]]; then JAR="$2"; shift 2; fi
[[ -f "$JAR" && "$(basename "$JAR")" == apksim.jar ]] || { echo "FAIL: no jar named apksim.jar at $JAR" >&2; exit 1; }
LIBS="$(ls "$ROOT"/work/runtime/lib/*.jar | tr "\n" ":")"
S="$(mktemp -d)"
trap 'rm -rf "$S"' EXIT
run() {  # JAR MODE ARGS...: a process per mode, as the key is worked out once per process
  local jar="$1"
  shift
  "$JDK/bin/java" -cp "$jar:$LIBS" dev.apksim.ClassCacheHintsCheck "$@"
}
run "$JAR" cache "$S/cache"
KEY="$(run "$JAR" key)"  # from the jar itself, in a process that never noted it
# Copies, each in a folder of its own: the swaps rename a file over theirs while it runs.
mkdir -p "$S/copy" "$S/time" "$S/size" "$S/reordered"
cp "$JAR" "$S/copy/apksim.jar"
run "$S/copy/apksim.jar" copy "$KEY"
cp "$JAR" "$S/time/apksim.jar"
run "$S/time/apksim.jar" swap time "$S/time/apksim.jar"
cp "$JAR" "$S/size/apksim.jar"
run "$S/size/apksim.jar" swap size "$S/size/apksim.jar"
# Another machine's build of the same classes: the same entries, byte for byte, in reverse order but for the manifest
# (kept first), each with another time.
python3 - "$JAR" "$S/reordered/apksim.jar" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1]) as zin, zipfile.ZipFile(sys.argv[2], "w") as zout:
    infos = zin.infolist()
    head = [i for i in infos if i.filename in ("META-INF/", "META-INF/MANIFEST.MF")]
    order = head + [i for i in reversed(infos) if i not in head]
    if [i.filename for i in order] == [i.filename for i in infos]:
        sys.exit("FAIL: the reordered jar's entries are in the jar's order")
    for i in order:
        year = 1999 if i.date_time[0] != 1999 else 2001  # another build's time
        o = zipfile.ZipInfo(i.filename, date_time=(year, 1, 1, 0, 0, 0))
        o.external_attr = i.external_attr
        zout.writestr(o, zin.read(i), compress_type=i.compress_type)
PY
run "$S/reordered/apksim.jar" reordered "$KEY"
echo "class cache hints: ok"
