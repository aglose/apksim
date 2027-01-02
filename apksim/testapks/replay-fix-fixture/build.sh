#!/bin/bash
# Builds two separately compiled APKs signed with the same throwaway key (issue 1025):
# - replay-fix-base.apk:  ResultActivity displays "Total: 1.0" after tapping Open Calculator -> Calculate
# - replay-fix-fixed.apk: ResultActivity displays "Total: 8.0" after tapping Open Calculator -> Calculate
# Committed so scripts/pr-evidence-two-apks-check.py runs in CI without the Android SDK; any
# contributor with the Android SDK can rebuild both from source with this script.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}}"
BT="$(ls -d "$SDK"/build-tools/* | sort -V | tail -1)"
ANDROID_JAR="$SDK/platforms/android-36/android.jar"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT

sha256() {
  if command -v shasum >/dev/null 2>&1; then shasum -a 256 "$@"; else sha256sum "$@"; fi
}

KEYSTORE="$OUT/throwaway-debug.jks"
keytool -genkeypair -keystore "$KEYSTORE" -storepass android -keypass android \
  -alias fixture -keyalg RSA -keysize 2048 -validity 10000 \
  -dname "CN=apksim-replay-fix-fixture" >/dev/null 2>&1

build_one() {
  local name="$1" total="$2"
  local dir="$OUT/$name"
  mkdir -p "$dir/src" "$dir/classes" "$dir/dex"
  cp -R "$HERE/src/." "$dir/src/"
  python3 - "$dir/src/dev/apksim/replayfixfixture/ResultActivity.java" "$total" <<'PY'
import sys
path, total = sys.argv[1], sys.argv[2]
with open(path) as f:
    src = f.read()
assert 'CALCULATED_TOTAL = "Total: 1.0";' in src
with open(path, "w") as f:
    f.write(src.replace('CALCULATED_TOTAL = "Total: 1.0";', f'CALCULATED_TOTAL = "{total}";', 1))
PY
  javac --release 11 -nowarn -cp "$ANDROID_JAR" -d "$dir/classes" $(find "$dir/src" -name "*.java")
  (cd "$dir/classes" && jar cf "$dir/in.jar" .)
  java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 28 --lib "$ANDROID_JAR" --output "$dir/dex" "$dir/in.jar"
  "$BT/aapt2" link -o "$dir/unsigned.apk" -I "$ANDROID_JAR" --manifest "$HERE/AndroidManifest.xml"
  (cd "$dir/dex" && zip -q -X -0 "$dir/unsigned.apk" classes.dex)
  "$BT/zipalign" -f -p 4 "$dir/unsigned.apk" "$dir/aligned.apk"
  "$BT/apksigner" sign --ks "$KEYSTORE" --ks-pass pass:android --ks-key-alias fixture --key-pass pass:android \
    --out "$HERE/replay-fix-$name.apk" "$dir/aligned.apk"
  rm -f "$HERE/replay-fix-$name.apk.idsig"
}

build_one base "Total: 1.0"
build_one fixed "Total: 8.0"

base_sha=$(sha256 "$HERE/replay-fix-base.apk" | awk '{print $1}')
fixed_sha=$(sha256 "$HERE/replay-fix-fixed.apk" | awk '{print $1}')
test "$base_sha" != "$fixed_sha"
cert_base=$("$BT/apksigner" verify --print-certs "$HERE/replay-fix-base.apk" | grep "SHA-256 digest" | head -1)
cert_fixed=$("$BT/apksigner" verify --print-certs "$HERE/replay-fix-fixed.apk" | grep "SHA-256 digest" | head -1)
test -n "$cert_base" && test "$cert_base" = "$cert_fixed"
echo "wrote replay-fix-base.apk  ($base_sha)"
echo "wrote replay-fix-fixed.apk ($fixed_sha)"
echo "shared signing $cert_base, build-tools $(basename "$BT")"
