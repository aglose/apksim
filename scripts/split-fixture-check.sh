#!/bin/bash
# Checks that an app delivered as splits runs as one app (testapks/split-fixture: a base APK whose German string,
# xhdpi value, native library and feature class are each only in a split). The committed .apks archive (bundletool's
# layout) is repacked as an .xapk (APKPure's: the APKs at the top with a manifest.json), an .apkm (APKMirror's:
# base.apk and split_*.apk with an info.json) and a folder of APKs, and each is launched headless, --locale de-DE on
# the phone (xhdpi), to its first frame: a split not seen fails the fixture (exit 10). The base APK alone must fail,
# so the check cannot pass without the splits. With adb on the PATH (not in the image), `adb install-multiple` of the
# running set succeeds and of another build is refused. docs/internals/translator-and-caches.md "Split APKs".
#   scripts/split-fixture-check.sh                     the Mac (a built checkout)
#   APKSIM="docker run ... -v DIR:/work IMAGE" OUTDIR=DIR scripts/split-fixture-check.sh   the Linux image
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/testapks/split-fixture/split-fixture.apks"
OUT="${OUTDIR:-$(mktemp -d)}"
[[ -n "${OUTDIR:-}" ]] || trap 'rm -rf "$OUT"' EXIT
mkdir -p "$OUT/split-unpacked" "$OUT/split-dir"
python3 - "$SRC" "$OUT" <<'PY'
import json, os, sys, zipfile
src, out = sys.argv[1], sys.argv[2]
z = zipfile.ZipFile(src)
apks = {os.path.basename(n): z.read(n) for n in z.namelist() if n.endswith(".apk")}
names = {"base-master.apk": "base", "feature-master.apk": "feature"}
def split_name(f):
    return names.get(f) or "config." + f[len("base-"):-len(".apk")]
with open(os.path.join(out, "split-fixture.apks"), "wb") as f:
    f.write(open(src, "rb").read())
with zipfile.ZipFile(os.path.join(out, "split-fixture.xapk"), "w", zipfile.ZIP_DEFLATED) as x:
    x.writestr("manifest.json", json.dumps({"package_name": "dev.apksim.splitfixture", "xapk_version": 2,
        "split_apks": [{"file": ("dev.apksim.splitfixture.apk" if split_name(f) == "base" else split_name(f) + ".apk"),
                        "id": split_name(f)} for f in sorted(apks)]}))
    for f, b in sorted(apks.items()):
        x.writestr("dev.apksim.splitfixture.apk" if split_name(f) == "base" else split_name(f) + ".apk", b)
with zipfile.ZipFile(os.path.join(out, "split-fixture.apkm"), "w", zipfile.ZIP_DEFLATED) as x:
    x.writestr("info.json", json.dumps({"pname": "dev.apksim.splitfixture", "apks": [split_name(f) for f in sorted(apks)]}))
    for f, b in sorted(apks.items()):
        x.writestr("base.apk" if split_name(f) == "base" else "split_" + split_name(f) + ".apk", b)
for f, b in apks.items():
    open(os.path.join(out, "split-dir", "base.apk" if split_name(f) == "base" else "split_" + split_name(f) + ".apk"), "wb").write(b)
    open(os.path.join(out, "split-unpacked", f), "wb").write(b)
PY
fail=0
launch() {  # NAME TARGET (relative to OUT): the exit status, the log in OUT/NAME.log
  local code=0
  if [[ -n "${APKSIM:-}" ]]; then
    APKSIM_LOGCAT=1 $APKSIM --exit-after-first-frame --locale de-DE "$2" > "$OUT/$1.log" 2>&1 || code=$?
  else
    APKSIM_LOGCAT=1 "$ROOT/apksim" --headless --exit-after-first-frame --locale de-DE "$OUT/$2" > "$OUT/$1.log" 2>&1 || code=$?
  fi
  return $code
}
for t in split-fixture.apks split-fixture.xapk split-fixture.apkm split-dir; do
  code=0; launch "$t" "$t" || code=$?
  if [[ "$code" == 0 ]] && grep -q "splitfixture: ok" "$OUT/$t.log"; then
    echo "ok   $t: $(grep -o 'splitfixture: ok.*' "$OUT/$t.log" | head -1)"
  else
    echo "FAIL $t did not run as one app (exit $code):"
    grep -m 3 -E "splitfixture|Error|Exception|\[apksim\] (split|archive)" "$OUT/$t.log" || tail -5 "$OUT/$t.log"
    fail=1
  fi
done
code=0; launch base-only split-unpacked/base-master.apk || code=$?
if [[ "$code" == 0 ]]; then
  echo "FAIL the base APK alone reached its first frame: the fixture does not need its splits"; fail=1
else
  echo "ok   the base APK alone fails (exit $code), as it must without its splits"
fi
if [[ -z "${APKSIM:-}" ]] && command -v adb > /dev/null; then
  port=$((7700 + RANDOM % 200)); ctl=$((port + 200))
  "$ROOT/apksim" --headless --locale de-DE --adb "$port" --control "$ctl" "$OUT/split-fixture.apks" > "$OUT/adb.log" 2>&1 &
  pid=$!
  up=""
  for _ in $(seq 1 60); do
    if python3 "$ROOT/scripts/drive.py" "$ctl" settle > /dev/null 2>&1; then up=1; break; fi
    sleep 0.5
  done
  if [[ -z "$up" ]]; then
    echo "FAIL the set did not start with --adb"; tail -5 "$OUT/adb.log"; fail=1
  else
    adb connect "localhost:$port" > /dev/null || true
    U="$OUT/split-unpacked"
    same="$(adb -s "localhost:$port" install-multiple "$U/base-master.apk" "$U/base-de.apk" "$U/base-xhdpi.apk" "$U/base-arm64_v8a.apk" "$U/base-x86_64.apk" "$U/feature-master.apk" 2>&1 || true)"
    paths="$(adb -s "localhost:$port" shell pm path dev.apksim.splitfixture 2>&1 | tr -d '\r' | wc -l | tr -d ' ')"
    # Another build: the German split changed.
    cp "$U/base-de.apk" "$OUT/other-de.apk"; printf 'x' >> "$OUT/other-de.apk"
    other="$(adb -s "localhost:$port" install-multiple "$U/base-master.apk" "$OUT/other-de.apk" 2>&1 || true)"
    adb disconnect "localhost:$port" > /dev/null || true
    if [[ "$same" == *Success* ]]; then echo "ok   adb install-multiple of the running set: Success"
    else echo "FAIL adb install-multiple of the running set: $same"; fail=1; fi
    if [[ "$paths" -ge 2 ]]; then echo "ok   pm path lists the base and its splits ($paths lines)"
    else echo "FAIL pm path listed $paths line(s)"; fail=1; fi
    if [[ "$other" == *Failure* ]]; then echo "ok   adb install-multiple of another build is refused: ${other##*Failure }"
    else echo "FAIL adb install-multiple of another build: $other"; fail=1; fi
  fi
  python3 "$ROOT/scripts/drive.py" "$ctl" quit > /dev/null 2>&1 || true
  wait "$pid" 2>/dev/null || true
fi
exit $fail
