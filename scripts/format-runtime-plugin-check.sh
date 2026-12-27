#!/bin/bash
# A face in the Watch Face Format, drawn by a runtime for it that a plugin adds as another package beside the app (docs/internals/wear-watch-faces.md).
# format-runtime-plugin-check.sh WEAR.apk WATCHFACE.apk FORMATFACE.apk OUTPUT [IMAGE]   WEAR.apk can be the face too. Needs scripts/build-tile-host.sh first, or
# WEAR_TILE_HOST=FILE. WATCHFACE.apk is where the runtime's classes come from. With IMAGE the plugin is compiled here, against the image's
# runtime, and all else runs in it.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
ROOT="$root"
image="${5:-}"
# A GitHub runner's JAVA_HOME is older than the runtime's classes.
if [[ -n "$image" ]]; then export APKSIM_JDK="${APKSIM_JDK:-${JAVA_HOME_25_X64:-${JAVA_HOME_25_ARM64:-}}}"; fi
source "$root/scripts/jdk.sh"
out="$(mkdir -p "$4" && cd "$4" && pwd)"
port="${WEAR_PORT:-7553}"
host="${WEAR_TILE_HOST:-$root/work/runtime/wear-tile-host.apk}"
[[ -f "$host" ]] || { echo "format-runtime-plugin-check: no tile host at $host" >&2; exit 1; }
rm -rf "$out/classes" "$out/control.log"
cp "$1" "$out/wear.apk"
rm -f "$out/runtime.apk"
cp "$2" "$out/runtime.apk"
chmod a-w "$out/runtime.apk"  # code is loaded only from a file that nobody can write
cp "$3" "$out/face.apk"
cp "$host" "$out/host.apk"
built="$root"
if [[ -n "$image" ]]; then
  built="$out/image"
  rm -rf "$built"
  mkdir -p "$built/work/runtime"
  id="$(docker create "$image")"
  docker cp -q "$id:/opt/apksim/work/apksim.jar" "$built/work/"
  docker cp -q "$id:/opt/apksim/work/runtime/lib" "$built/work/runtime/"
  docker cp -q "$id:/opt/apksim/work/runtime/android-all-flat.jar" "$built/work/runtime/"
  docker rm "$id" >/dev/null
fi
sandbox=("$built"/work/runtime/lib/sandbox-*.jar)
mkdir -p "$out/classes/META-INF"
"$JDK/bin/javac" --release 22 -cp "$built/work/apksim.jar:$built/work/runtime/android-all-flat.jar:${sandbox[0]}" \
  -d "$out/classes" "$root/scripts/format-runtime-plugin/Runtime.java"
printf 'api=1\nid=format-runtime\nclass=check.Runtime\n' >"$out/classes/META-INF/apksim-plugin.properties"
"$JDK/bin/jar" cf "$out/runtime.jar" -C "$out/classes" .
in="$out"
if [[ -n "$image" ]]; then in=/work; fi
args=(--headless --device watch --no-activity --permissions grant --control "$port" --plugin "$in/runtime.jar"
  --jvm "-Dapksim.tileHost=$in/host.apk" --jvm "-Dcheck.runtime=$in/runtime.apk")
if [[ -n "$image" ]]; then
  name=apksim-format-runtime-$$
  docker run -d --name "$name" -p "127.0.0.1:$port:$port" -v "$out:/work" "$image" --control-bind 0.0.0.0 "${args[@]}" wear.apk >/dev/null
  trap 'docker rm -f "$name" >/dev/null || true' EXIT
  docker logs -f "$name" >"$out/runtime.log" 2>&1 &
else
  "$root/apksim" --no-defaults "${args[@]}" "$out/wear.apk" >"$out/runtime.log" 2>&1 &
  pid=$!
  trap 'if kill -0 "$pid" 2>/dev/null; then kill "$pid" || true; fi' EXIT
fi
# Docker's port proxy accepts before the app listens, so wait for an answer rather than a connection.
answered=
for _ in $(seq 1 480); do
  [[ -n "$image" ]] || kill -0 "$pid" 2>/dev/null || break  # it has ended
  if APKSIM_DRIVE_TRIES=1 python3 "$root/scripts/drive.py" "$port" ping 2>/dev/null | grep -q pong; then answered=1; break; fi
  sleep 0.25
done
[[ -n "$answered" ]] || { tail -20 "$out/runtime.log" >&2; echo "format-runtime-plugin-check: the app never answered on the control channel" >&2; exit 1; }
drive() { APKSIM_DRIVE_TRIES=900 python3 "$root/scripts/drive.py" "$port" "$@"; }
# expect WHAT TEXT CMD...: the commands' answers, which must hold TEXT.
expect() {
  local what=$1 text=$2 got
  shift 2
  got="$(drive "$@" | tee -a "$out/control.log")"
  grep -Fq -- "$text" <<<"$got" || { printf 'format-runtime-plugin-check: %s: no "%s" in\n%s\n' "$what" "$text" "$got" >&2; tail -30 "$out/runtime.log" >&2; exit 1; }
}
if ! cmp -s "$1" "$3"; then
  got="$(drive "watchface show $in/wear.apk" 2>&1 | tee -a "$out/control.log" || true)"
  grep -Fq 'that is the app itself, which is not in the Watch Face Format' <<<"$got" || { echo "format-runtime-plugin-check: the app was taken for a face: $got" >&2; exit 1; }
fi
expect "another package's runtime" '-> ok dev.apksim.formatface' "watchface show $in/face.apk"
ok=
for _ in $(seq 1 30); do
  drive "shot $in/face.png" >>"$out/control.log"
  if python3 "$root/scripts/wear-watch-face-pixels.py" "$out/face.png" 000040 00FFFF 2>"$out/pixels.log"; then ok=1; break; fi
  sleep 0.5
done
[[ -n "$ok" ]] || { cat "$out/pixels.log" >&2; tail -30 "$out/runtime.log" >&2; exit 1; }
if cmp -s "$1" "$3"; then
  # Built again to the same path: a new file with one more entry, as the runtime holds the resources of the one it was launched from.
  cp "$out/wear.apk" "$out/again.apk"
  python3 -c 'import sys, zipfile; zipfile.ZipFile(sys.argv[1], "a").writestr("assets/again", "")' "$out/again.apk"
  mv "$out/again.apk" "$out/wear.apk"
  got="$(drive "watchface show $in/wear.apk" 2>&1 | tee -a "$out/control.log" || true)"
  grep -Fq 'has changed since it was launched' <<<"$got" || { echo "format-runtime-plugin-check: another build of the app was taken for it: $got" >&2; exit 1; }
fi
[[ -z "$image" ]] || rm -rf "$built"
drive quit >/dev/null
echo "A plugin's runtime drew a face in the Watch Face Format"
