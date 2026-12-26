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
# And a maestro run's translated classes: the launcher passes its folder and seed (-Dapksim.maestroClasses/-Dapksim.maestroSeed) only
# for an APK whose SHA-256 names the folder, and ClassCache.open writes that folder and reads the seed (ClassCacheMaestroCheck).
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
# A maestro run's translated classes, the launcher's share and ClassCache's: the launcher passes the run's folder and the
# seed (-Dapksim.maestroClasses, -Dapksim.maestroSeed) only for an APK whose SHA-256 names the folder; ClassCache.open
# writes that folder and reads the seed (ClassCacheMaestroCheck prints the two it uses); an ordinary run writes
# cacheRoot/classes and reads none. Reverting either the launcher or ClassCache fails one of these (docs/internals/adb.md).
MS="$S/maestro-state"; SEED="$MS/cache/classes"
printf 'hello' > "$S/app.apk"
SHA_OK="$({ shasum -a 256 "$S/app.apk" 2>/dev/null || sha256sum "$S/app.apk"; } | cut -c1-64)"
M="$MS/cache/maestro-classes/$SHA_OK/classes"
mkdir -p "$M" "$SEED"
LAUNCH="$S/launcher"; mkdir -p "$LAUNCH/scripts" "$LAUNCH/work/runtime/lib" "$LAUNCH/work/lib"
cp "$ROOT/apksim" "$LAUNCH/"; cp "$ROOT/scripts/use.sh" "$LAUNCH/scripts/"
: > "$LAUNCH/work/apksim.jar"; : > "$LAUNCH/work/runtime/lib/stand-in.jar"
printf '#!/bin/sh\n' > "$LAUNCH/work/runtime/apksim-client"; chmod +x "$LAUNCH/work/runtime/apksim-client"
printf '#!/bin/sh\nprintf "%%s\\n" "$@" > "%s"\n' "$S/java-args" > "$S/fake-java"; chmod +x "$S/fake-java"
launch() {  # APK: the launcher with a fake java that records its arguments; the run's variables come from the environment
  rm -f "$S/java-args"
  APKSIM_JAVA="$S/fake-java" APKSIM_HOME="$MS" APKSIM_STANDBY=0 "$LAUNCH/apksim" "$1" > "$S/launch.log" 2>&1 || true
}
APKSIM_MAESTRO_CLASSES="$M" APKSIM_MAESTRO_SEED="$SEED" launch "$S/app.apk"
# The launcher names the folders by their real paths (pwd -P: /var is /private/var on a Mac).
MR="$(cd "$M" && pwd -P)" SEEDR="$(cd "$SEED" && pwd -P)"
grep -qx -- "-Dapksim.maestroClasses=$MR" "$S/java-args" && grep -qx -- "-Dapksim.maestroSeed=$SEEDR" "$S/java-args" \
  || { echo "FAIL: the launcher does not pass a maestro run's folder and seed to the JVM" >&2; cat "$S/launch.log" >&2; exit 1; }
# Another APK's folder (a well-formed name of another SHA-256): no folder for the JVM, and the launcher says so.
OTHER="$MS/cache/maestro-classes/$(printf 'b%.0s' {1..64})/classes"; mkdir -p "$OTHER"
APKSIM_MAESTRO_CLASSES="$OTHER" APKSIM_MAESTRO_SEED="$SEED" launch "$S/app.apk"
if grep -q -- "-Dapksim.maestroClasses" "$S/java-args" || ! grep -q "is not a maestro-classes/<sha256>/classes folder" "$S/launch.log"; then
  echo "FAIL: the launcher gives another APK's folder to the JVM" >&2; cat "$S/launch.log" >&2; exit 1
fi
# ClassCache.open, one JVM per case (its static state): the folders it names.
classes() { "$JDK/bin/java" -cp "$JAR:$LIBS" -Dapksim.cacheRoot="$MS/cache" "$@" dev.apksim.ClassCacheMaestroCheck || true; }
[[ "$(classes -Dapksim.maestroClasses="$M" -Dapksim.maestroSeed="$SEED")" == "$M $SEED" ]] \
  || { echo "FAIL: ClassCache does not write a maestro run's folder and read its seed: $(classes -Dapksim.maestroClasses="$M" -Dapksim.maestroSeed="$SEED")" >&2; exit 1; }
[[ "$(classes -Dapksim.maestroClasses="$M")" == "$M -" ]] \
  || { echo "FAIL: ClassCache reads a seed the launcher did not give" >&2; exit 1; }
[[ "$(classes)" == "$MS/cache/classes -" ]] \
  || { echo "FAIL: an ordinary run's classes are not cacheRoot/classes: $(classes)" >&2; exit 1; }
# The seed is only read: a pack aged ten minutes in it keeps its bytes and times through a read (owners) and a save into the
# run's own folder, and the save lands there (ClassCacheSeedCheck: "make" saves the seed, "look" reads it and saves).
SEEDCLS="$S/seed-state/cache/classes"
"$JDK/bin/java" -cp "$JAR:$LIBS" -Dapksim.cacheRoot="$S/seed-state/cache" dev.apksim.ClassCacheSeedCheck make >/dev/null
find "$SEEDCLS" -name rtcheck.pack | grep -q . || { echo "FAIL: ClassCacheSeedCheck made no seed pack" >&2; exit 1; }
python3 -I -c 'import os, sys, time
for d, _, fs in os.walk(sys.argv[1]):
    for f in fs: os.utime(os.path.join(d, f), (time.time() - 600, time.time() - 600))' "$SEEDCLS"
seed_snap() {
  python3 -I -c 'import hashlib, os, sys
for d, _, fs in sorted(os.walk(sys.argv[1])):
    for f in sorted(fs):
        p = os.path.join(d, f)
        print(p, hashlib.sha256(open(p, "rb").read()).hexdigest(), os.stat(p).st_mtime_ns)' "$SEEDCLS"
}
SEED_BEFORE="$(seed_snap)"
RUNCLS="$S/seed-run/cache/classes"
OUT="$("$JDK/bin/java" -cp "$JAR:$LIBS" -Dapksim.maestroClasses="$RUNCLS" -Dapksim.maestroSeed="$SEEDCLS" dev.apksim.ClassCacheSeedCheck look)"
[[ "$OUT" == *"HIT Lcheck/B;"* ]] || { echo "FAIL: ClassCache did not read the seed's pack: $OUT" >&2; exit 1; }
[[ "$(seed_snap)" == "$SEED_BEFORE" ]] || { echo "FAIL: a maestro run changed the seed's files or their times" >&2; exit 1; }
find "$RUNCLS" -name rtcheck.pack | grep -q . || { echo "FAIL: a maestro run saved nothing into its own folder" >&2; exit 1; }
grep -aq 'Lcheck/C;' "$(find "$RUNCLS" -name rtcheck.pack | head -1)" || { echo "FAIL: the run's save is not in its own folder" >&2; exit 1; }
# A maestro run stopped with SIGTERM saves what it translated since its last idle save (the shutdown hook), so a flow that
# ends in a second and a half keeps its classes: an empty seed, one class, SIGTERM after READY, a pack in the run's folder.
STOPCLS="$S/stop-run/cache/classes"; mkdir -p "$S/empty-seed"
"$JDK/bin/java" -cp "$JAR:$LIBS" -Dapksim.maestroClasses="$STOPCLS" -Dapksim.maestroSeed="$S/empty-seed" \
  dev.apksim.ClassCacheSeedCheck stop > "$S/stop.out" 2>&1 &
STOP_PID=$!
for _ in $(seq 100); do grep -q READY "$S/stop.out" 2>/dev/null && break; sleep 0.1; done
sleep 1.5
kill -TERM "$STOP_PID"
for _ in $(seq 100); do kill -0 "$STOP_PID" 2>/dev/null || break; sleep 0.1; done
if kill -0 "$STOP_PID" 2>/dev/null; then kill -KILL "$STOP_PID"; echo "FAIL: a maestro run did not stop within 10 s of SIGTERM" >&2; exit 1; fi
wait "$STOP_PID" 2>/dev/null || true
find "$STOPCLS" -name rtcheck.pack | grep -q . || { echo "FAIL: a maestro run stopped after 1.5 s kept no classes" >&2; exit 1; }
echo "class cache hints: ok"
